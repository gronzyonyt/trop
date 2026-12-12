//! Game data into spare RAM ahead of its use.
//!
//! The title's storage reads go through Windows' file cache, so a part of an
//! archive read once is served from RAM after. What costs is the first read
//! in a run: a SATA drive gives ~500 MB/s at best, in the middle of a drive
//! through the city. This module keeps a list of the 1 MiB blocks each run
//! read (`reads.txt` in the cache's `dstorage` folder), and at the next start
//! one thread reads the most recent of them, after the decoded-result store's
//! `data.bin`, so that they are in the file cache before the title asks.
//!
//! It only fills RAM that is free at the start past [`KEEP_FREE`]: cached
//! pages are the first Windows gives up, so the title's own memory never
//! competes with them. Its reads are of low priority: the title's go first.

use std::collections::HashMap;
use std::io::{Read, Seek, SeekFrom};
use std::os::windows::io::AsRawHandle;
use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, Instant};

const BLOCK: u64 = 1 << 20;
/// Left free at the start for the title and the layer (10.5 GB private was
/// measured in play, 2026-12-11).
const KEEP_FREE: u64 = 11 << 30;
/// A block read in this run; a run later it is worth [`aged`] of that.
const FRESH: u8 = 255;
const SAVE_EVERY: Duration = Duration::from_secs(60);

/// By file (the path the title opened it by, lower case): how recently each
/// block was read, 0 for not at all.
type Reads = HashMap<Box<str>, Vec<u8>>;

static READS: Mutex<Option<Reads>> = Mutex::new(None);

/// The title read `len` bytes of `path` at `offset` from the drive or its cache.
pub(super) fn note(path: &str, offset: u64, len: usize) {
    if len == 0 {
        return;
    }
    let mut g = READS.lock().unwrap_or_else(|e| e.into_inner());
    let Some(reads) = g.as_mut() else { return };
    if !reads.contains_key(path) {
        reads.insert(path.into(), Vec::new());
    }
    if let Some(blocks) = reads.get_mut(path) {
        mark(blocks, offset, len as u64);
    }
}

fn mark(blocks: &mut Vec<u8>, offset: u64, len: u64) {
    let (from, to) = ((offset / BLOCK) as usize, ((offset + len - 1) / BLOCK) as usize);
    if blocks.len() <= to {
        blocks.resize(to + 1, 0);
    }
    blocks[from..=to].fill(FRESH);
}

/// A block's worth one run later; gone after about twenty runs without a read.
fn aged(score: u8) -> u8 {
    (u16::from(score) * 3 / 4) as u8
}

/// One line a file: its path, a tab, then `block:score` for each block read.
fn to_text(reads: &Reads) -> String {
    use std::fmt::Write;
    let mut text = String::new();
    for (path, blocks) in reads {
        let _ = write!(text, "{path}\t");
        for (i, s) in blocks.iter().enumerate().filter(|&(_, &s)| s != 0) {
            let _ = write!(text, "{i}:{s} ");
        }
        text.push('\n');
    }
    text
}

/// [`to_text`] read back, each score [`aged`]. What does not parse is left out.
fn from_text(text: &str) -> Reads {
    /// 1 TiB of a file: a damaged list must not make a huge table.
    const MOST_BLOCKS: usize = 1 << 20;
    let mut reads = Reads::new();
    for (path, list) in text.lines().filter_map(|l| l.split_once('\t')) {
        let mut blocks = Vec::new();
        for (i, s) in list.split_whitespace().filter_map(|e| e.split_once(':')) {
            let (Ok(i), Ok(s)) = (i.parse::<usize>(), s.parse::<u8>()) else { continue };
            if i < MOST_BLOCKS {
                if blocks.len() <= i {
                    blocks.resize(i + 1, 0);
                }
                blocks[i] = aged(s);
            }
        }
        reads.insert(path.into(), blocks);
    }
    reads
}

/// The most recently read blocks that fit `room` bytes, in file order (one
/// pass over each file).
fn chosen(reads: &Reads, room: u64) -> Vec<(Box<str>, usize)> {
    let mut all: Vec<(u8, &str, usize)> = reads
        .iter()
        .flat_map(|(p, b)| b.iter().enumerate().filter(|&(_, &s)| s != 0).map(move |(i, &s)| (s, &**p, i)))
        .collect();
    all.sort_unstable_by(|a, b| b.0.cmp(&a.0).then_with(|| (a.1, a.2).cmp(&(b.1, b.2))));
    all.truncate((room / BLOCK) as usize);
    all.sort_unstable_by(|a, b| (a.1, a.2).cmp(&(b.1, b.2)));
    all.into_iter().map(|(_, p, i)| (p.into(), i)).collect()
}

fn free_ram() -> u64 {
    use windows_sys::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
    // SAFETY: a plain query into a struct that says its size.
    unsafe {
        let mut m: MEMORYSTATUSEX = std::mem::zeroed();
        m.dwLength = size_of::<MEMORYSTATUSEX>() as u32;
        if GlobalMemoryStatusEx(&mut m) == 0 { 0 } else { m.ullAvailPhys }
    }
}

/// `path` opened to read, its reads behind the title's on the drive.
fn open_low(path: &Path) -> std::io::Result<std::fs::File> {
    use windows_sys::Win32::Storage::FileSystem::{
        FILE_IO_PRIORITY_HINT_INFO, FileIoPriorityHintInfo, IoPriorityHintLow, SetFileInformationByHandle,
    };
    /// The call wants the struct on 8 bytes.
    #[repr(align(8))]
    struct Hint(FILE_IO_PRIORITY_HINT_INFO);
    let file = std::fs::File::open(path)?;
    let hint = Hint(FILE_IO_PRIORITY_HINT_INFO { PriorityHint: IoPriorityHintLow });
    // SAFETY: an open handle; `hint` outlives the call. Refused: normal priority.
    unsafe {
        SetFileInformationByHandle(
            file.as_raw_handle(),
            FileIoPriorityHintInfo,
            (&raw const hint.0).cast(),
            size_of::<FILE_IO_PRIORITY_HINT_INFO>() as u32,
        );
    }
    Ok(file)
}

/// Reads up to `room` bytes of the whole of `path`; how many.
fn warm_whole(path: &Path, room: u64, buffer: &mut [u8]) -> u64 {
    let Ok(mut file) = open_low(path) else { return 0 };
    let mut done = 0;
    while done < room {
        match file.read(buffer) {
            Ok(0) | Err(_) => break,
            Ok(n) => done += n as u64,
        }
    }
    done
}

fn warm_blocks(blocks: &[(Box<str>, usize)], buffer: &mut [u8]) -> u64 {
    let mut done = 0;
    for of_file in blocks.chunk_by(|a, b| a.0 == b.0) {
        let Ok(mut file) = open_low(Path::new(&*of_file[0].0)) else { continue };
        for &(_, i) in of_file {
            if file.seek(SeekFrom::Start(i as u64 * BLOCK)).is_err() {
                break;
            }
            match file.read(buffer) {
                Ok(0) | Err(_) => break,
                Ok(n) => done += n as u64,
            }
        }
    }
    done
}

fn save(list: &Path) -> std::io::Result<()> {
    let text = {
        let g = READS.lock().unwrap_or_else(|e| e.into_inner());
        g.as_ref().map(to_text).unwrap_or_default()
    };
    // Beside, then in its place: a run killed while writing keeps the old list.
    let new = list.with_extension("new");
    std::fs::write(&new, text)?;
    std::fs::rename(&new, list)
}

/// Starts the thread: what earlier runs read goes into the file cache, then
/// this run's reads are kept in `dir` as it goes.
pub(super) fn open(dir: PathBuf) {
    let spawned = std::thread::Builder::new().name("assets to RAM".into()).spawn(move || {
        use windows_sys::Win32::System::Threading::{GetCurrentThread, SetThreadPriority, THREAD_PRIORITY_LOWEST};
        // SAFETY: this thread's own priority.
        unsafe { SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_LOWEST) };
        let list = dir.join("reads.txt");
        let reads = std::fs::read_to_string(&list).map(|t| from_text(&t)).unwrap_or_default();
        let room = free_ram().saturating_sub(KEEP_FREE);
        let plan = chosen(&reads, room);
        *READS.lock().unwrap_or_else(|e| e.into_inner()) = Some(reads);
        let mut buffer = vec![0u8; BLOCK as usize];
        let began = Instant::now();
        let decoded = warm_whole(&dir.join("data.bin"), room, &mut buffer);
        let left = ((room - decoded.min(room)) / BLOCK) as usize;
        let archives = warm_blocks(&plan[..plan.len().min(left)], &mut buffer);
        drop(buffer);
        tracing::info!(
            "assets to RAM: {} MB of decoded textures and {} MB of the archives read ahead in {:.0} s (room {} MB)",
            decoded >> 20,
            archives >> 20,
            began.elapsed().as_secs_f64(),
            room >> 20
        );
        loop {
            std::thread::sleep(SAVE_EVERY);
            if let Err(error) = save(&list) {
                tracing::warn!(%error, "assets to RAM: the list of reads was not written");
                return;
            }
        }
    });
    if let Err(error) = spawned {
        tracing::warn!(%error, "assets to RAM: no thread; nothing is read ahead");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_read_marks_every_block_it_touches() {
        let mut b = Vec::new();
        mark(&mut b, BLOCK - 1, 2);
        assert_eq!(b, [FRESH, FRESH]);
        mark(&mut b, 3 * BLOCK, BLOCK);
        assert_eq!(b, [FRESH, FRESH, 0, FRESH]);
    }

    #[test]
    fn the_list_comes_back_aged_and_damage_is_left_out() {
        let mut reads = Reads::new();
        reads.insert(r"c:\some games\a.rpf".into(), vec![0, FRESH, 0, 4]);
        let back = from_text(&to_text(&reads));
        assert_eq!(back[r"c:\some games\a.rpf"], [0, aged(FRESH), 0, 3]);
        let damaged = from_text("no tab\nx\t1:7 bad 9999999999:1 2:999 :\n");
        assert_eq!(damaged["x"], [0, aged(7)]);
    }

    #[test]
    fn the_most_recent_blocks_fill_the_room_in_file_order() {
        let mut reads = Reads::new();
        reads.insert("b".into(), vec![FRESH, 10, FRESH]);
        reads.insert("a".into(), vec![100]);
        let got = chosen(&reads, 3 * BLOCK);
        assert_eq!(got, [("a".into(), 0), ("b".into(), 0), ("b".into(), 2)]);
        assert!(chosen(&reads, BLOCK - 1).is_empty());
    }

    #[test]
    fn blocks_are_read_and_a_missing_file_is_passed_over() {
        let path = std::env::temp_dir().join(format!("larp-ram-{}", std::process::id()));
        std::fs::write(&path, vec![1u8; BLOCK as usize + 5]).unwrap();
        let name: Box<str> = path.to_str().unwrap().into();
        let plan = [("no such file".into(), 0), (name.clone(), 0), (name, 1)];
        let mut buffer = vec![0u8; BLOCK as usize];
        assert_eq!(warm_blocks(&plan, &mut buffer), BLOCK + 5);
        assert_eq!(warm_whole(&path, u64::MAX, &mut buffer), BLOCK + 5);
        let _ = std::fs::remove_file(&path);
    }
}
