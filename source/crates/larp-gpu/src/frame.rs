//! Frame pacing: the title sets a frame interval and waits for each frame
//! to begin. Ours is a clock started by the first interval set, ticking
//! once per interval; the token is the frame number. Each event kind
//! (origin, vblank, flip) happens once per tick, so two waits for the same
//! kind never end on the same tick: the title polls the origin
//! with "token on time-out" (starting its next frame at once) and is paced
//! by a blocking wait for the flip before each present.
//!
//! While pictures are held for whole refreshes of the screen
//! ([`crate::refresh`]), an interval is that many of the screen's own
//! refreshes and the ticks come right behind one ([`keep_to`]).
//!
//! shortcut: event offsets are ignored (every event is at the tick).
#![allow(clippy::not_unsafe_ptr_arg_deref)]

use std::sync::Mutex;
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::time::{Duration, Instant};

use crate::object::{HRESULT, S_FALSE, S_OK, This};

/// What a wait returns when its time is up first.
const TIMEOUT: HRESULT = S_FALSE;
/// The frame-origin event: the one that starts frames and makes tokens.
const ORIGIN: u32 = 0;
/// Make the frame's token even if the wait times out (the title starts the
/// frame early).
const TOKEN_ON_TIMEOUT: u32 = 2;
const SIXTIETH: Duration = Duration::from_micros(16_667);

struct Clock {
    start: Instant,
    interval: Duration,
    /// The tick number at `start` (ticks go on across interval changes).
    first: u64,
}

static CLOCK: Mutex<Option<Clock>> = Mutex::new(None);
static FRAME: AtomicU64 = AtomicU64::new(0);
/// When the last frame began, for even pacing ([`even_pacing`]).
static LAST_BEGIN: Mutex<Option<Instant>> = Mutex::new(None);

/// `LARP_EVEN_PACING=1`: frames begin at least one interval apart, never sooner to catch up (see [`wait`]).
/// Off unless set. (VIce2WIN 3.0, from Zelbrad/VIda-LARP 6426a77.)
fn even_pacing() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| {
        let on = std::env::var("LARP_EVEN_PACING").is_ok_and(|v| v.trim() == "1");
        if on {
            tracing::info!("frame pacing: even (a frame begins at least one interval after the last, never sooner to catch up)");
        }
        on
    })
}

/// How long an evenly paced frame waits: until one `interval` after the last began, at once if that has passed.
fn even_wait(begun: Option<Instant>, interval: Duration, now: Instant) -> Duration {
    begun.map_or(Duration::ZERO, |b| (b + interval).saturating_duration_since(now))
}

/// The begin kept for the next evenly paced frame: on the even schedule when on time (a sleep's few hundred
/// microseconds over do not add up), now when late.
fn even_begun(begun: Option<Instant>, interval: Duration, now: Instant) -> Instant {
    let target = begun.map_or(now, |b| b + interval);
    if now.saturating_duration_since(target) < Duration::from_millis(2) { target } else { now }
}

fn clock() -> std::sync::MutexGuard<'static, Option<Clock>> {
    CLOCK.lock().unwrap_or_else(|e| e.into_inner())
}

/// The title's frame-rate cap as its settings last had it, in frames a
/// second (0: none seen, or no cap), and the interval the title last asked
/// for. Both are read and written only with the clock locked, so that a
/// change of one is never overwritten by what was computed before it.
static CAP: AtomicU32 = AtomicU32::new(0);
static ASKED_NS: AtomicU64 = AtomicU64::new(SIXTIETH.as_nanos() as u64);

/// The interval to pace by: the cap's where there is one, else `asked`.
/// After a change of the cap in a run, the title goes on asking for the
/// interval it had (#3556).
fn paced(asked: Duration, cap: u32) -> Duration {
    match cap {
        0 => asked,
        fps => Duration::from_nanos(1_000_000_000 / u64::from(fps)),
    }
}

/// [`paced`] with what is kept.
fn paced_now() -> Duration {
    let asked = Duration::from_nanos(ASKED_NS.load(Ordering::Relaxed));
    paced(asked, CAP.load(Ordering::Relaxed))
}

/// [`paced_now`] in whole refreshes of the screen, where it has them; the caller holds the clock's lock.
fn current_interval() -> Duration {
    let refresh = Duration::from_nanos(REFRESH_NS.load(Ordering::Relaxed));
    match whole_refreshes(paced_now(), refresh) {
        0 => paced_now(),
        whole => refresh * whole,
    }
}

/// The time each frame of the title has.
pub(crate) fn interval() -> Duration {
    let _clock = clock();
    current_interval()
}

/// One refresh of the screen the clock keeps to, 0 for none ([`keep_to`]).
static REFRESH_NS: AtomicU64 = AtomicU64::new(0);
/// The ticks come this long after a refresh: the title presents at one, and the card has nearly a whole refresh to
/// finish that frame in time for the next.
const AFTER_REFRESH: Duration = Duration::from_millis(1);

/// The refreshes a frame of `interval` has, 0 if no whole number is within 2% of it (30 frames a second have two at
/// 59.94 Hz, none at 100 Hz).
fn whole_refreshes(interval: Duration, refresh: Duration) -> u32 {
    if refresh.is_zero() {
        return 0;
    }
    let share = interval.as_secs_f64() / refresh.as_secs_f64();
    let whole = share.round();
    if whole >= 1.0 && (share - whole).abs() <= 0.02 * whole { whole as u32 } else { 0 }
}

/// The refreshes of the screen each frame of the title has; 0 while its clock is its own.
pub(crate) fn refreshes() -> u32 {
    whole_refreshes(paced_now(), Duration::from_nanos(REFRESH_NS.load(Ordering::Relaxed)))
}

/// The screen refreshes every `refresh` (zero: not known), once at `began`: the clock keeps to that from here on, where
/// the title's pace has whole refreshes. Called again and again, it takes up what the two clocks drift apart.
pub(crate) fn keep_to(refresh: Duration, began: Instant) {
    let mut clock = clock();
    REFRESH_NS.store(refresh.as_nanos() as u64, Ordering::Relaxed);
    let interval = current_interval();
    if let Some(c) = clock.as_mut() {
        if refreshes() != 0 {
            align(c, interval, refresh, began, Instant::now());
        } else if c.interval != interval {
            restart(c, interval);
        }
    }
}

/// The clock on `interval`, its ticks [`AFTER_REFRESH`] behind the refreshes; the ticks before `now` keep their numbers.
fn align(c: &mut Clock, interval: Duration, refresh: Duration, began: Instant, now: Instant) {
    let past = (now.saturating_duration_since(c.start).as_nanos() / c.interval.as_nanos().max(1)) as u32;
    c.first += u64::from(past);
    c.start += c.interval * past;
    c.interval = interval;
    let (want, step) = (began + AFTER_REFRESH, refresh.as_nanos() as i128);
    let behind = c.start.saturating_duration_since(want).as_nanos() as i128
        - want.saturating_duration_since(c.start).as_nanos() as i128;
    // To the nearest refresh: by half a one at most.
    let off = (behind + step / 2).rem_euclid(step) - step / 2;
    let by = Duration::from_nanos(off.unsigned_abs() as u64);
    if off >= 0 { c.start -= by } else { c.start += by }
}

/// The title's settings are about to be applied with this cap.
pub fn set_cap(fps: u32) {
    let mut clock = clock();
    if CAP.swap(fps, Ordering::Relaxed) == fps {
        return;
    }
    if let Some(c) = clock.as_mut() {
        let interval = current_interval();
        tracing::info!(?interval, "frame interval: the title's new cap");
        restart(c, interval);
    }
}

/// A new interval starts from now, after the last tick handed out.
fn restart(c: &mut Clock, interval: Duration) {
    c.first = LAST.iter().map(|t| t.load(Ordering::Relaxed)).max().unwrap_or(0);
    c.start = Instant::now();
    c.interval = interval;
}

/// Device method: a frame every `length` microseconds. The period is how
/// many intervals a frame may take to reach the display (pipeline depth),
/// not part of the rate.
pub(crate) extern "system" fn set_interval(
    _: This,
    _output: This,
    length: u32,
    _period: u32,
    _flags: u32,
) -> HRESULT {
    let interval = match length {
        0 => SIXTIETH,
        us => Duration::from_micros(u64::from(us)),
    };
    tracing::info!(?interval, "frame interval: asked by the title");
    let mut clock = clock();
    ASKED_NS.store(interval.as_nanos() as u64, Ordering::Relaxed);
    let interval = current_interval();
    let c = clock.get_or_insert_with(|| Clock {
        start: Instant::now(),
        interval,
        first: 0,
    });
    restart(c, interval);
    S_OK
}

/// Device method: events are scheduled at every tick.
pub(crate) extern "system" fn schedule(
    _: This,
    _kind: u32,
    _offset: u32,
    _list: *const u8,
    _flags: u32,
) -> HRESULT {
    S_OK
}

/// Frames begun so far (frame waits that ended).
pub fn current() -> u64 {
    FRAME.load(Ordering::Relaxed)
}

/// Per event kind (origin, vblank, flip and later kinds): the last tick a
/// wait for it ended on.
static LAST: [AtomicU64; 3] = [const { AtomicU64::new(0) }; 3];

fn last(kind: u32) -> &'static AtomicU64 {
    &LAST[(kind as usize).min(LAST.len() - 1)]
}

/// The next tick after now and after the last one a wait for `kind` ended
/// on (an event happens once per tick: a wait woken a little early must not
/// let the next one end on the same tick), and how long until it.
fn next_tick(kind: u32) -> (u64, Duration, Duration) {
    let mut clock = clock();
    let c = clock.get_or_insert_with(|| Clock {
        start: Instant::now(),
        interval: current_interval(),
        first: 0,
    });
    let elapsed = c.start.elapsed().as_nanos();
    let interval = c.interval;
    let interval_ns = interval.as_nanos().max(1);
    let tick =
        (c.first + (elapsed / interval_ns + 1) as u64).max(last(kind).load(Ordering::Relaxed) + 1);
    let at = u128::from(tick - c.first) * interval_ns;
    (
        tick,
        Duration::from_nanos(at.saturating_sub(elapsed) as u64),
        interval,
    )
}
/// Device method: blocks until the next tick (or the time-out); an origin
/// wait then hands out the new frame's token. Other events keep the token
/// the title passes. Ticks are absolute (start plus whole intervals), so
/// lateness never accumulates.
pub(crate) extern "system" fn wait(
    _: This,
    kind: u32,
    timeout_ms: u32,
    _list: *const u8,
    flags: u32,
    token: *mut u64,
) -> HRESULT {
    larp_tracy::title_thread_name("title: waits for frame events");
    let _zones = crate::submitzones::enter(crate::submitzones::Place::FrameWait);
    let origin = kind == ORIGIN;
    let (mut tick, mut wait, interval) = next_tick(kind);
    let limit = Duration::from_millis(u64::from(timeout_ms));
    // A poll: its time is up before the clock's next tick can come.
    let _timed = crate::framewaits::call(if limit < interval {
        crate::framewaits::Call::EventPoll
    } else {
        crate::framewaits::Call::EventWait
    });
    // A blocking wait for an event that has happened since the last wait
    // for it ended (a frame took longer than a tick) ends at once, on the
    // tick that passed: sleeping on to the next one cost 17 ms of every
    // 730 ms frame (one run: "2.0 frame waits sleeping 16.8 ms"). Polls (a
    // time-out shorter than a tick) answer as before.
    // Even pacing: on the grid a late frame is followed by one begun at once to catch up (presents 21 ms
    // apart after 45 ms ones at a 33 ms cap), which frame generation shows as a judder.
    let even = origin && even_pacing() && limit >= interval;
    if even {
        wait = even_wait(*LAST_BEGIN.lock().unwrap_or_else(|e| e.into_inner()), interval, Instant::now());
    } else if limit >= wait && tick > last(kind).load(Ordering::Relaxed) + 1 {
        tick -= 1;
        wait = Duration::ZERO;
    }
    crate::framewaits::slept(wait.min(limit).as_micros() as u64);
    let hr = if wait > limit {
        std::thread::sleep(limit);
        TIMEOUT
    } else {
        std::thread::sleep(wait);
        last(kind).fetch_max(tick, Ordering::Relaxed);
        if even {
            let mut begun = LAST_BEGIN.lock().unwrap_or_else(|e| e.into_inner());
            *begun = Some(even_begun(*begun, interval, Instant::now()));
        }
        S_OK
    };
    #[cfg(feature = "diagnostics")]
    {
        use crate::copystat::{C, add};
        add(C::PaceWaits, 1);
        add(C::PaceUs, wait.min(limit).as_micros() as u64);
    }
    // A frame begun on a time-out takes no tick: its flip still does.
    if origin && (hr == S_OK || flags & TOKEN_ON_TIMEOUT != 0) {
        // Tokens count frames (consecutive), not ticks.
        let frame = FRAME.fetch_add(1, Ordering::Relaxed) + 1;
        // The title's frame as it begins one: the origin event's new token.
        larp_tracy::frame_mark_named!("title frame (origin event)");
        crate::host::tick();
        crate::stall::start();
        crate::reflex::submit_begin();
        if !token.is_null() {
            // SAFETY: checked non-null; the title passes its token.
            unsafe { token.write(frame) };
        }
    }
    #[cfg(feature = "diagnostics")]
    tracing::trace!(
        kind,
        timeout_ms,
        flags,
        hr,
        tick,
        wait_us = wait.as_micros() as u64,
        frame = current(),
        "frame wait: returned"
    );
    hr
}

/// Device method: no statistics are kept, so none are returned.
pub(crate) extern "system" fn statistics(
    _: This,
    _token: u64,
    _kinds: u32,
    count: *mut u32,
    _out: *mut u8,
) -> HRESULT {
    if !count.is_null() {
        // SAFETY: checked non-null.
        unsafe { count.write(0) };
    }
    S_OK
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_cap_paces_in_place_of_a_stale_interval() {
        let sixtieth = SIXTIETH;
        assert_eq!(paced(sixtieth, 30), Duration::from_nanos(33_333_333));
        assert_eq!(paced(sixtieth, 40), Duration::from_millis(25));
        // No cap seen: the title's own.
        assert_eq!(paced(sixtieth, 0), sixtieth);
    }

    #[test]
    fn a_frame_has_whole_refreshes_or_none() {
        let refreshes = |fps: f64, hz: f64| whole_refreshes(Duration::from_secs_f64(1.0 / fps), Duration::from_secs_f64(1.0 / hz));
        assert_eq!([60.0, 59.94, 120.0, 30.0].map(|hz| refreshes(30.0, hz)), [2, 2, 4, 1]);
        assert_eq!([100.0, 75.0, 50.0].map(|hz| refreshes(30.0, hz)), [0; 3]);
        assert_eq!((refreshes(60.0, 60.0), refreshes(50.0, 100.0)), (1, 2));
        assert_eq!(whole_refreshes(SIXTIETH, Duration::ZERO), 0);
    }

    /// Ticks right behind the refreshes whatever the clock was at, moved by half a refresh at most, their numbers kept.
    #[test]
    fn an_aligned_clock_ticks_right_after_refreshes() {
        let refresh = Duration::from_nanos(16_683_350);
        let interval = refresh * 2;
        let begun = Instant::now();
        for start_us in (0..40_000).step_by(700) {
            let start = begun + Duration::from_micros(start_us);
            let mut c = Clock { start, interval: Duration::from_nanos(33_333_333), first: 7 };
            let now = start + Duration::from_millis(1_010);
            align(&mut c, interval, refresh, begun + refresh * 3, now);
            assert_eq!((c.first, c.interval), (7 + 30, interval));
            let was = start + Duration::from_nanos(33_333_333) * 30;
            let moved = c.start.saturating_duration_since(was) + was.saturating_duration_since(c.start);
            assert!(moved <= refresh / 2 + Duration::from_nanos(1), "{moved:?}");
            let behind = (c.start - begun).as_nanos() % refresh.as_nanos();
            assert_eq!(behind, AFTER_REFRESH.as_nanos());
            // Aligned again a second later, it stays where it is.
            let at = c.start;
            align(&mut c, interval, refresh, begun + refresh * 80, at + interval / 2);
            assert_eq!((c.start, c.first), (at, 37));
        }
    }

    #[test]
    fn the_clock_keeps_to_the_cap_and_to_the_title_without_one() {
        let interval = || clock().as_ref().map(|c| c.interval);
        // A cap seen before the clock is made by a wait.
        set_cap(40);
        next_tick(ORIGIN);
        assert_eq!(interval(), Some(Duration::from_millis(25)));
        // The title asking for another interval does not undo it.
        set_interval(std::ptr::null_mut(), std::ptr::null_mut(), 33_333, 0, 0);
        assert_eq!(interval(), Some(Duration::from_millis(25)));
        // The cap taken away: the title's last interval again.
        set_cap(0);
        assert_eq!(interval(), Some(Duration::from_micros(33_333)));
        *clock() = None;
    }

    /// A late frame (45 ms) is followed by one a whole interval later, not at once on the grid.
    #[test]
    fn even_pacing_never_catches_up() {
        let i = Duration::from_micros(33_333);
        let t0 = Instant::now();
        assert_eq!(even_wait(None, i, t0), Duration::ZERO);
        // On time: waits out the rest of the interval, and the schedule keeps to it.
        assert_eq!(even_wait(Some(t0), i, t0 + Duration::from_millis(20)), i - Duration::from_millis(20));
        assert_eq!(even_begun(Some(t0), i, t0 + i + Duration::from_micros(500)), t0 + i);
        // Late: begun now, and the next is a whole interval after it.
        let late = t0 + Duration::from_millis(45);
        assert_eq!(even_wait(Some(t0), i, late), Duration::ZERO);
        assert_eq!(even_begun(Some(t0), i, late), late);
        assert_eq!(even_wait(Some(late), i, late + Duration::from_millis(5)), i - Duration::from_millis(5));
    }
}