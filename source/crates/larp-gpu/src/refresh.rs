//! Pictures held for whole refreshes of the screen (OurPort).
//!
//! Presented at interval 0 without tearing, a picture stays up until the first refresh after the next one is done.
//! Frames 33.3 ms apart by a clock of their own slide along a 60 Hz screen's refreshes and stay up one, two or three
//! of them by turns: a judder no frame rate shows. So each picture is presented with the refreshes it is to stay up
//! ([`hold`]), the title's frame clock keeps to the screen's ([`crate::frame::keep_to`]), and how long the pictures
//! really stayed up is in the log ([`line`]).
//!
//! Only where tearing is not allowed (a screen of variable refresh follows the presents by itself) and the frame rate
//! is a whole share of the refresh; elsewhere the presents go out as before.
//!
//! shortcut: the refresh is the main screen's, as the desktop's compositor has it; the game on a second screen of
//! another rate needs that output's own (`IDXGIOutput::WaitForVBlank`).

use std::sync::{Mutex, MutexGuard, PoisonError};
use std::time::{Duration, Instant};

use windows::Win32::Foundation::HWND;
use windows::Win32::Graphics::Dwm::{DWM_TIMING_INFO, DwmGetCompositionTimingInfo};
use windows::Win32::Graphics::Dxgi::{DXGI_FRAME_STATISTICS, IDXGISwapChain3};
use windows_sys::Win32::System::Performance::{QueryPerformanceCounter, QueryPerformanceFrequency};

/// How often the refresh is read again: the screen's mode can change while the title runs.
const READ_EVERY: Duration = Duration::from_secs(1);
/// The most refreshes a present can ask for.
const MOST: u32 = 4;
/// Pictures are counted by the refreshes they stayed up, so many or more together in the last.
const LONGEST: usize = 8;

#[derive(Default)]
struct Screen {
    read: Option<Instant>,
    /// One refresh in seconds, 0 while it is not known.
    refresh: f64,
    /// The refreshes a frame of the title has, as last said in the log.
    said: Option<u32>,
    /// The last picture seen on the screen: its number, and the second it came up.
    last: Option<(u32, f64)>,
    /// Pictures by the refreshes they stayed up, since the last line.
    stayed: [u32; LONGEST + 1],
}

static SCREEN: Mutex<Screen> =
    Mutex::new(Screen { read: None, refresh: 0.0, said: None, last: None, stayed: [0; LONGEST + 1] });

fn screen() -> MutexGuard<'static, Screen> {
    SCREEN.lock().unwrap_or_else(PoisonError::into_inner)
}

/// The refreshes each of the `pictures` that show one frame of the title stays up: the interval to present it with.
/// 0 where they have no whole number each.
pub(crate) fn hold(pictures: u32) -> u32 {
    share(crate::frame::refreshes(), pictures)
}

fn share(refreshes: u32, pictures: u32) -> u32 {
    if refreshes.is_multiple_of(pictures.max(1)) { (refreshes / pictures.max(1)).min(MOST) } else { 0 }
}

fn ticks_a_second() -> f64 {
    let mut ticks = 0;
    // SAFETY: a number to fill; it cannot fail on Windows XP or later.
    unsafe { QueryPerformanceFrequency(&mut ticks) };
    ticks.max(1) as f64
}

/// One refresh of the screen, and when one began.
fn read() -> Option<(Duration, Instant)> {
    let mut info = DWM_TIMING_INFO { cbSize: size_of::<DWM_TIMING_INFO>() as u32, ..Default::default() };
    // SAFETY: a structure of the size it names; no window asks for the desktop's own timing.
    unsafe { DwmGetCompositionTimingInfo(HWND::default(), &mut info) }.ok()?;
    let mut ticks = 0;
    // SAFETY: a number to fill.
    unsafe { QueryPerformanceCounter(&mut ticks) };
    let now = Instant::now();
    let second = ticks_a_second();
    let refresh = info.qpcRefreshPeriod as f64 / second;
    let since = (ticks - info.qpcVBlank as i64) as f64 / second;
    // 20 to 1000 Hz, and a refresh of the last ten seconds: anything else is no screen's.
    if !(0.001..=0.05).contains(&refresh) || since.abs() > 10.0 {
        return None;
    }
    let began = if since >= 0.0 {
        now.checked_sub(Duration::from_secs_f64(since))?
    } else {
        now + Duration::from_secs_f64(-since)
    };
    Some((Duration::from_secs_f64(refresh), began))
}

/// After each present of `chain`, which does not tear: keeps the title's clock to the screen's, and counts how long the
/// pictures before stayed up.
pub(crate) fn shown(chain: &IDXGISwapChain3) {
    let now = Instant::now();
    let mut screen = screen();
    if screen.read.is_none_or(|read| now.saturating_duration_since(read) >= READ_EVERY) {
        screen.read = Some(now);
        let (refresh, began) = read().unwrap_or((Duration::ZERO, now));
        screen.refresh = refresh.as_secs_f64();
        crate::frame::keep_to(refresh, began);
        let refreshes = crate::frame::refreshes();
        if screen.said.replace(refreshes) != Some(refreshes) {
            let hz = if refresh.is_zero() { 0.0 } else { refresh.as_secs_f64().recip() };
            if refreshes == 0 {
                tracing::warn!(
                    "frame pacing: the title's frame rate is no whole share of the screen's {hz:.2} Hz: frames stay up unevenly (judder); \
                     60 Hz fits 30 frames a second"
                );
            } else {
                tracing::info!(
                    "frame pacing: synced to the screen: {refreshes} refreshes of {hz:.2} Hz for each frame of the title"
                );
            }
        }
    }
    let mut now = DXGI_FRAME_STATISTICS::default();
    // SAFETY: a live swap chain and a structure to fill.
    if unsafe { chain.GetFrameStatistics(&mut now) }.is_err() || now.SyncQPCTime <= 0 || screen.refresh <= 0.0 {
        screen.last = None;
        return;
    }
    // When the picture came up: the refresh the clock was read at, less those since it did.
    let since = f64::from(now.SyncRefreshCount.saturating_sub(now.PresentRefreshCount)) * screen.refresh;
    let up = now.SyncQPCTime as f64 / ticks_a_second() - since;
    let before = screen.last.replace((now.PresentCount, up));
    if let Some((number, came)) = before
        && now.PresentCount != number
    {
        let refreshes = ((up - came) / screen.refresh).round().max(0.0) as u32;
        count(&mut screen.stayed, now.PresentCount.wrapping_sub(number), refreshes);
    }
}

/// `pictures` that came up one after the other stayed up `refreshes` between them: as evenly as that can be.
fn count(stayed: &mut [u32; LONGEST + 1], pictures: u32, refreshes: u32) {
    // More at once are no pictures of one stretch: the swap chain was made again.
    if pictures == 0 || pictures > 64 {
        return;
    }
    let (each, over) = (refreshes / pictures, refreshes % pictures);
    stayed[(each as usize).min(LONGEST)] += pictures - over;
    stayed[(each as usize + 1).min(LONGEST)] += over;
}

/// The log's line of how long the pictures stayed on the screen since the last: the judder itself, which the times
/// between presents do not say.
pub(crate) fn line() {
    let (stayed, refresh) = {
        let mut screen = screen();
        (std::mem::take(&mut screen.stayed), screen.refresh)
    };
    let pictures: u32 = stayed.iter().sum();
    if pictures == 0 || refresh <= 0.0 {
        return;
    }
    let most = stayed.iter().copied().max().unwrap_or(0);
    let by: Vec<String> = stayed
        .iter()
        .enumerate()
        .filter(|(_, n)| **n != 0)
        .map(|(i, n)| format!("{i}{} x{n}", if i == LONGEST { "+" } else { "" }))
        .collect();
    tracing::info!(
        "on the screen at {:.2} Hz: {:.1}% of {pictures} pictures stayed up equally long; by refreshes: {}",
        refresh.recip(),
        f64::from(most) * 100.0 / f64::from(pictures),
        by.join(", "),
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn each_picture_has_its_whole_share_of_refreshes() {
        // 30 frames a second at 60 Hz: two refreshes a frame, one a picture with one generated.
        assert_eq!((share(2, 1), share(2, 2)), (2, 1));
        // At 120 Hz: four, or two each.
        assert_eq!((share(4, 1), share(4, 2)), (4, 2));
        // 90 Hz has no whole number for two pictures; no refreshes known, none for any.
        assert_eq!((share(3, 2), share(0, 1), share(0, 2)), (0, 0, 0));
        // A present asks for four at most.
        assert_eq!(share(8, 1), 4);
    }

    #[test]
    fn pictures_are_counted_by_how_long_they_stayed() {
        let mut stayed = [0; LONGEST + 1];
        count(&mut stayed, 1, 2);
        // Two over three refreshes: one of them stayed twice as long. Two over two: even.
        count(&mut stayed, 2, 3);
        count(&mut stayed, 2, 2);
        // A load, and a swap chain made again.
        count(&mut stayed, 1, 90);
        count(&mut stayed, 4_000_000_000, 2);
        assert_eq!(stayed, [0, 3, 2, 0, 0, 0, 0, 0, 1]);
    }

    /// The title's clock and our presents on this PC's screen, each frame late by up to a third of a refresh more or
    /// less than the one before: every picture stays up as long as the others, alone and with a second one a frame.
    #[test]
    #[ignore = "covers the screen for 12 s"]
    fn pictures_stay_up_evenly_on_this_screen() {
        use windows::Win32::Graphics::Direct3D12::{D3D12_COMMAND_LIST_TYPE_DIRECT, D3D12_COMMAND_QUEUE_DESC, ID3D12CommandQueue};
        use windows::Win32::Graphics::Dxgi::Common::{DXGI_FORMAT_R8G8B8A8_UNORM, DXGI_SAMPLE_DESC};
        use windows::Win32::Graphics::Dxgi::*;
        use windows::Win32::UI::WindowsAndMessaging::*;
        use windows::core::{Interface, w};
        let null = std::ptr::null_mut;
        let host = crate::host::host().expect("a D3D12 device");
        let (refresh, _) = read().expect("the screen's refresh");
        // SAFETY: plain object creation; the window and the swap chain live to the test's end.
        let (hwnd, chain) = unsafe {
            let (wide, high) = (GetSystemMetrics(SM_CXSCREEN), GetSystemMetrics(SM_CYSCREEN));
            let style = WS_POPUP | WS_VISIBLE;
            let hwnd = CreateWindowExW(WS_EX_TOPMOST, w!("STATIC"), w!("refresh test"), style, 0, 0, wide, high, None, None, None, None).unwrap();
            let _ = SetForegroundWindow(hwnd);
            let desc = D3D12_COMMAND_QUEUE_DESC { Type: D3D12_COMMAND_LIST_TYPE_DIRECT, ..Default::default() };
            let queue: ID3D12CommandQueue = host.device.CreateCommandQueue(&desc).unwrap();
            let factory: IDXGIFactory2 = CreateDXGIFactory2(DXGI_CREATE_FACTORY_FLAGS(0)).unwrap();
            let desc = DXGI_SWAP_CHAIN_DESC1 {
                Width: wide as u32,
                Height: high as u32,
                Format: DXGI_FORMAT_R8G8B8A8_UNORM,
                SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
                BufferUsage: DXGI_USAGE_RENDER_TARGET_OUTPUT,
                BufferCount: 4,
                SwapEffect: DXGI_SWAP_EFFECT_FLIP_DISCARD,
                ..Default::default()
            };
            let chain = factory.CreateSwapChainForHwnd(&queue, hwnd, &desc, None, None).unwrap();
            (hwnd, chain.cast::<IDXGISwapChain3>().unwrap())
        };
        // Two refreshes a frame as the title would ask for them, a little off the screen's.
        crate::frame::set_interval(null(), null(), (refresh.as_secs_f64() * 2e6 * 0.998) as u32, 0, 0);
        let mut even = Vec::new();
        for pictures in [1, 2] {
            // Two seconds to find the screen's pace, then four that count.
            for seconds in [2.0, 4.0] {
                std::mem::take(&mut screen().stayed);
                for frame in 0..(seconds / refresh.as_secs_f64() / 2.0) as u32 {
                    crate::frame::wait(null(), 2, 1000, std::ptr::null(), 0, std::ptr::null_mut());
                    std::thread::sleep(refresh.mul_f64([0.0, 0.3, 0.1, 0.33, 0.2][frame as usize % 5]));
                    for _ in 0..pictures {
                        crate::host::present_for(&chain, hold(pictures));
                    }
                    // SAFETY: the window's messages, on its own thread.
                    unsafe {
                        let mut m = MSG::default();
                        while PeekMessageW(&mut m, None, 0, 0, PM_REMOVE).as_bool() {
                            DispatchMessageW(&m);
                        }
                    }
                }
            }
            let stayed = screen().stayed;
            println!("{pictures} a frame, held {}: by refreshes {stayed:?}", hold(pictures));
            even.push(f64::from(stayed[2 / pictures as usize]) / f64::from(stayed.iter().sum::<u32>()));
        }
        // SAFETY: our window.
        unsafe { DestroyWindow(hwnd) }.unwrap();
        assert!(even.iter().all(|share| *share > 0.98), "{even:?}");
    }
}
