//! The frame rate held by detail (OurPort): while the card cannot draw the title's frames in the time they have, the
//! title's object detail distance is shortened a little each second, and given back where there is room.
//!
//! A street full of cars takes the card half as long again as an empty one. A distance that fits the street wastes the
//! rest of the city, one that fits the rest drops frames in the street.
//!
//! shortcut: the detail distance alone, crowds and traffic have options of their own. If the log's line shows a street
//! too slow at [`LEAST`], scale those the same way.

use std::sync::atomic::{AtomicBool, AtomicU32, Ordering::Relaxed};
use std::sync::{Mutex, PoisonError};
use std::time::{Duration, Instant};

/// The least part of the distance asked for: under it things near the player turn coarse.
const LEAST: f32 = 0.4;
/// The card's share of a frame's time: over [`FULL`] the distance is shortened towards [`AIM`], under [`ROOM`] it grows.
const FULL: f32 = 0.94;
const AIM: f32 = 0.9;
const ROOM: f32 = 0.84;
/// The frames that may come late in a second (a street loaded in, a pipeline made) before it counts.
const LATE: f32 = 0.1;

static ON: AtomicBool = AtomicBool::new(true);
static SHARE: AtomicU32 = AtomicU32::new(1.0f32.to_bits());

/// Whether the frame rate is held (the option `hold_frame_rate`).
pub fn hold(on: bool) {
    ON.store(on, Relaxed);
    if !on {
        SHARE.store(1.0f32.to_bits(), Relaxed);
    }
}

/// The part of the object detail distance asked for that the title is to draw with.
pub fn share() -> f32 {
    f32::from_bits(SHARE.load(Relaxed))
}

/// The part for the next second, after one in which the card worked `busy` of a frame's time for each frame (`None`:
/// not known) and `late` of the frames came late.
fn next(share: f32, busy: Option<f32>, late: f32) -> f32 {
    let busy = busy.unwrap_or(0.0);
    if busy > FULL {
        (share * (AIM / busy).max(0.85)).max(LEAST)
    } else if late > LATE {
        (share * 0.95).max(LEAST)
    } else if busy < ROOM && late == 0.0 {
        (share + 0.02).min(1.0)
    } else {
        share
    }
}

/// The second under way.
struct Second {
    since: Instant,
    last: Instant,
    frames: u32,
    late: u32,
    /// The card's idle time since the start, as of `since`.
    idle: Option<Duration>,
    /// What the last second of the world showed, for [`line`]: the card's and the late frames' shares.
    seen: Option<(Option<f32>, f32)>,
}

static SECOND: Mutex<Option<Second>> = Mutex::new(None);

/// Each present of the title's.
pub(crate) fn present() {
    let now = Instant::now();
    let idle = crate::host::card_idle();
    let interval = crate::frame::interval().as_secs_f32();
    let mut second = SECOND.lock().unwrap_or_else(PoisonError::into_inner);
    let s = second.get_or_insert(Second { since: now, last: now, frames: 0, late: 0, idle, seen: None });
    s.frames += 1;
    s.late += u32::from((now - s.last).as_secs_f32() > interval * 1.25);
    s.last = now;
    let time = now - s.since;
    if time < Duration::from_secs(1) {
        return;
    }
    let frames = s.frames as f32;
    let busy = idle.zip(s.idle).map(|(now, then)| time.saturating_sub(now.saturating_sub(then)).as_secs_f32() / frames / interval);
    let late = s.late as f32 / frames;
    let world = crate::sessionwatch::in_world();
    if world && ON.load(Relaxed) {
        SHARE.store(next(share(), busy, late).to_bits(), Relaxed);
    }
    *s = Second { since: now, last: now, frames: 0, late: 0, idle, seen: world.then_some((busy, late)) };
}

/// For the frame-rate line: the detail drawn with, and why.
pub(crate) fn line() {
    let second = SECOND.lock().unwrap_or_else(PoisonError::into_inner);
    let Some((busy, late)) = second.as_ref().and_then(|s| s.seen) else { return };
    let card = busy.map_or("unknown".to_owned(), |b| format!("{:.0}%", b * 100.0));
    tracing::info!(
        "frame rate held by detail: object detail distance at {:.0}% of the asked{}; the card took {card} of a frame's time, \
         {:.0}% of the frames came late",
        share() * 100.0,
        if ON.load(Relaxed) { "" } else { " (off)" },
        late * 100.0,
    );
}

#[cfg(test)]
mod tests {
    use super::{AIM, LEAST, ROOM, next};

    /// A street whose frames take the card `fixed` of the time and `by_detail` at the full distance: where the distance
    /// settles, how long that takes, and the card's share there.
    fn settle(fixed: f32, by_detail: f32, from: f32) -> (f32, f32, u32) {
        let (mut share, mut still, mut secs) = (from, 0, 0);
        while still < 5 {
            let busy = fixed + by_detail * share;
            let then = next(share, Some(busy), if busy > 1.0 { 0.5 } else { 0.0 });
            still = if then == share { still + 1 } else { 0 };
            share = then;
            secs += 1;
            assert!(secs < 200, "the distance never settles");
        }
        (share, fixed + by_detail * share, secs)
    }

    #[test]
    fn a_busy_street_fits_within_seconds_and_an_empty_one_gets_its_detail_back() {
        // 40 ms of 33.3 at the full distance, as measured in the busiest streets.
        let (share, busy, secs) = settle(0.5, 0.7, 1.0);
        assert!(busy <= 0.94 && share > LEAST && secs < 12, "{share} {busy} {secs}");
        let (share, busy, _) = settle(0.5, 0.2, share);
        assert_eq!(share, 1.0);
        assert!(busy < ROOM);
        // Between the two nothing moves: no detail coming and going.
        assert_eq!(next(0.7, Some(AIM), 0.0), 0.7);
    }

    #[test]
    fn it_stops_at_the_least_and_a_single_hitch_changes_nothing() {
        assert_eq!(settle(1.2, 0.1, 1.0).0, LEAST);
        assert_eq!(next(0.8, Some(0.9), 1.0 / 30.0), 0.8);
        // The processor too slow, the card idle half the time: fewer draws help it too.
        assert!(next(0.8, Some(0.5), 0.5) < 0.8);
        // No clock of the card's: the late frames alone decide.
        assert!(next(0.8, None, 0.5) < 0.8 && next(0.8, None, 0.0) > 0.8);
    }
}
