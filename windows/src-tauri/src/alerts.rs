//! Limit thresholds (80%, 95%) and resets, and the pace projection.
use crate::plan::Window;
use chrono::{DateTime, Duration, Utc};
use serde::{Deserialize, Serialize};

pub const THRESHOLDS: [u32; 2] = [80, 95];

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct State {
    pub level: u32,
    pub reset: Option<f64>,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Event {
    Threshold(u32),
    Reset,
}

/// Produces an event when a threshold is crossed, and when a window that was warned about resets.
/// Only once per threshold in the same window.
pub fn evaluate(window: &Window, state: &mut State) -> Vec<Event> {
    let mut events = Vec::new();
    let reset = window.resets_at.map(|d| d.timestamp() as f64);
    let same_window = match (reset, state.reset) {
        (Some(a), Some(b)) => (a - b).abs() < 300.0,
        (None, None) => true,
        _ => false,
    };
    if !same_window {
        if state.level > 0 {
            events.push(Event::Reset);
        }
        *state = State { level: 0, reset };
    }
    let percent = window.fraction * 100.0;
    let level = THRESHOLDS.iter().copied().filter(|t| percent >= *t as f64).last().unwrap_or(0);
    if level > state.level {
        state.level = level;
        events.push(Event::Threshold(level));
    }
    events
}

pub const FIVE_HOURS: f64 = 5.0 * 3600.0;
pub const WEEK: f64 = 7.0 * 86400.0;

/// The moment the limit fills up at the current pace. None when it will not fill before the window
/// resets, or when it is too early to tell.
pub fn exhaustion(fraction: f64, resets_at: Option<DateTime<Utc>>, length: f64, now: DateTime<Utc>) -> Option<DateTime<Utc>> {
    let resets_at = resets_at?;
    if !(0.05..1.0).contains(&fraction) {
        return None;
    }
    let start = resets_at - Duration::milliseconds((length * 1000.0) as i64);
    let elapsed = (now - start).num_milliseconds() as f64 / 1000.0;
    if elapsed < length * 0.05 || now >= resets_at {
        return None;
    }
    let full = start + Duration::milliseconds((elapsed / fraction * 1000.0) as i64);
    (full < resets_at).then_some(full)
}

/// How much of the window has passed (0…1): where the "pace" notch sits on the ring. Usage ahead of
/// it means the limit fills before it resets.
pub fn pace(resets_at: Option<DateTime<Utc>>, length: Option<f64>, now: DateTime<Utc>) -> Option<f64> {
    let (resets_at, length) = (resets_at?, length.filter(|l| *l > 0.0)?);
    if now >= resets_at {
        return None;
    }
    let elapsed = length - (resets_at - now).num_milliseconds() as f64 / 1000.0;
    (elapsed >= 0.0).then(|| (elapsed / length).min(1.0))
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    fn t0() -> DateTime<Utc> {
        Utc.timestamp_opt(1_800_000_000, 0).unwrap()
    }

    fn window(fraction: f64, reset: Option<DateTime<Utc>>) -> Window {
        Window { fraction, resets_at: reset }
    }

    #[test]
    fn notifies_each_threshold_once_per_window() {
        let mut s = State::default();
        let reset = t0() + Duration::hours(1);
        assert_eq!(evaluate(&window(0.5, Some(reset)), &mut s), []);
        assert_eq!(evaluate(&window(0.81, Some(reset)), &mut s), [Event::Threshold(80)]);
        assert_eq!(evaluate(&window(0.9, Some(reset)), &mut s), []);
        assert_eq!(evaluate(&window(0.97, Some(reset + Duration::seconds(30))), &mut s), [Event::Threshold(95)]);
        assert_eq!(evaluate(&window(1.2, Some(reset)), &mut s), []);
    }

    #[test]
    fn jumps_straight_to_highest_threshold() {
        let mut s = State::default();
        assert_eq!(evaluate(&window(0.99, Some(t0())), &mut s), [Event::Threshold(95)]);
    }

    #[test]
    fn announces_reset_only_after_a_warning() {
        let mut quiet = State::default();
        evaluate(&window(0.4, Some(t0())), &mut quiet);
        assert_eq!(evaluate(&window(0.0, None), &mut quiet), []);

        let mut warned = State::default();
        evaluate(&window(0.85, Some(t0())), &mut warned);
        let next = Some(t0() + Duration::seconds(18_000));
        assert_eq!(evaluate(&window(0.02, next), &mut warned), [Event::Reset]);
        assert_eq!(evaluate(&window(0.02, next), &mut warned), []);
    }

    #[test]
    fn projects_exhaustion_before_reset() {
        // 50% in the first hour of a 5-hour window → full at the end of the second hour.
        let reset = Some(t0() + Duration::hours(5));
        assert_eq!(exhaustion(0.5, reset, FIVE_HOURS, t0() + Duration::hours(1)), Some(t0() + Duration::hours(2)));
        assert_eq!(exhaustion(0.2, reset, FIVE_HOURS, t0() + Duration::hours(3)), None);
        assert_eq!(exhaustion(0.3, reset, FIVE_HOURS, t0() + Duration::seconds(60)), None); // too early
        assert_eq!(exhaustion(1.1, reset, FIVE_HOURS, t0() + Duration::hours(1)), None); // already full
        assert_eq!(exhaustion(0.5, None, FIVE_HOURS, t0()), None);
    }

    #[test]
    fn pace_is_elapsed_share_of_window() {
        let reset = Some(t0() + Duration::hours(5));
        assert_eq!(pace(reset, Some(FIVE_HOURS), t0() + Duration::hours(1)), Some(0.2));
        assert_eq!(pace(reset, Some(FIVE_HOURS), t0() + Duration::hours(6)), None);
        assert_eq!(pace(reset, None, t0()), None);
    }
}
