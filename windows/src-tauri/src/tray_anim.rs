//! What the tray icon does. It rests on the 5-hour limit. After each refresh it turns to the weekly
//! limit, stays there for 30 seconds and turns back. A percentage that changed glides from the old
//! value to the new one while its limit is in front.
use crate::icon::{Frame, Limit};

/// What the icon showed when the last refresh was handled.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Shown {
    /// The limit on screen right now. Between refreshes that is the 5-hour limit, unless a refresh
    /// arrives while the weekly limit is still in front.
    pub limit: Limit,
    pub five: Option<f64>,
    pub week: Option<f64>,
}

impl Default for Shown {
    fn default() -> Self {
        Shown { limit: Limit::FiveHour, five: None, week: None }
    }
}

/// Milliseconds one animation frame stays on screen.
pub const FRAME_MS: u64 = 33;
/// How the icon behaves (from the settings).
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Options {
    /// How long the weekly limit stays in front after a refresh, milliseconds; 0 = it is never shown.
    pub week_ms: u64,
    /// Off: no turning or gliding, the icon just changes.
    pub animate: bool,
}

/// How long a changed 5-hour value stays before the icon turns to the week.
pub const CHANGE_MS: u64 = 1000;
const UNWIND_STEPS: usize = 8;
const GROW_STEPS: usize = 10;
const GLIDE_STEPS: usize = 16;

fn ease_out(x: f64) -> f64 {
    1.0 - (1.0 - x.clamp(0.0, 1.0)).powi(3)
}

fn percent(v: Option<f64>) -> Option<i64> {
    v.map(|f| (f * 100.0).round() as i64)
}

fn rest(limit: Limit, value: Option<f64>) -> Frame {
    Frame { limit, arc: value, number: value, alpha: 1.0 }
}

/// Ring and number move from `from` to `to`.
fn glide(limit: Limit, from: f64, to: f64) -> Vec<Frame> {
    (1..=GLIDE_STEPS)
        .map(|i| {
            let v = from + (to - from) * ease_out(i as f64 / GLIDE_STEPS as f64);
            rest(limit, Some(v))
        })
        .collect()
}

/// The ring of one limit unwinds while its number fades, then the other limit's ring fills up and its number appears.
fn switch(from: Limit, from_value: f64, to: Limit, to_value: f64) -> Vec<Frame> {
    let mut frames = Vec::with_capacity(UNWIND_STEPS + GROW_STEPS);
    for i in 1..=UNWIND_STEPS {
        let k = i as f64 / UNWIND_STEPS as f64;
        frames.push(Frame { limit: from, arc: Some(from_value * (1.0 - ease_out(k))), number: Some(from_value), alpha: (1.0 - k) as f32 });
    }
    for i in 1..=GROW_STEPS {
        let k = i as f64 / GROW_STEPS as f64;
        frames.push(Frame { limit: to, arc: Some(to_value * ease_out(k)), number: Some(to_value), alpha: k as f32 });
    }
    frames
}

/// Called after a refresh with the fresh values. Returns what the icon shows afterwards and
/// the frames that lead there, each with the time it stays on screen (the last one stays).
pub fn step(shown: &Shown, five: Option<f64>, week: Option<f64>, options: &Options) -> (Shown, Vec<(Frame, u64)>) {
    let rested = Shown { limit: Limit::FiveHour, five, week };
    if five.is_none() && week.is_none() {
        return (rested, vec![(rest(Limit::FiveHour, None), 0)]);
    }
    let (old_five, new_five) = (shown.five.unwrap_or(0.0), five.unwrap_or(0.0));
    let (old_week, new_week) = (shown.week.unwrap_or(0.0), week.unwrap_or(0.0));
    let timed = |frames: Vec<Frame>| frames.into_iter().map(|f| (f, FRAME_MS));
    let show_week = options.week_ms > 0;
    let mut frames: Vec<(Frame, u64)> = Vec::new();

    if options.animate {
        // The 5-hour limit is in front (the usual case): show its change first, then turn to the week.
        if shown.limit == Limit::FiveHour {
            if percent(shown.five) != percent(five) {
                frames.extend(timed(glide(Limit::FiveHour, old_five, new_five)));
                if show_week {
                    frames.last_mut().unwrap().1 = CHANGE_MS;
                }
            }
            if show_week {
                frames.extend(timed(switch(Limit::FiveHour, new_five, Limit::Week, old_week)));
            }
        }
        if show_week && percent(shown.week) != percent(week) {
            frames.extend(timed(glide(Limit::Week, old_week, new_week)));
        }
    }
    if show_week {
        // The week stays for a while, then the icon turns back.
        frames.push((rest(Limit::Week, week), options.week_ms));
    }
    if options.animate && (show_week || shown.limit == Limit::Week) {
        frames.extend(timed(switch(Limit::Week, new_week, Limit::FiveHour, new_five)));
    }
    frames.push((rest(Limit::FiveHour, five), 0));
    (rested, frames)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn limits(frames: &[(Frame, u64)]) -> Vec<Limit> {
        let mut out: Vec<Limit> = Vec::new();
        for (f, _) in frames {
            if out.last() != Some(&f.limit) {
                out.push(f.limit);
            }
        }
        out
    }

    const WEEK_MS: u64 = 30_000;
    const DEFAULT: Options = Options { week_ms: WEEK_MS, animate: true };

    fn held(frames: &[(Frame, u64)], ms: u64) -> Vec<(Limit, Option<i64>)> {
        frames.iter().filter(|(_, d)| *d == ms).map(|(f, _)| (f.limit, percent(f.number))).collect()
    }

    #[test]
    fn every_refresh_shows_the_week_for_30_seconds_then_returns() {
        let shown = Shown { limit: Limit::FiveHour, five: Some(0.42), week: Some(0.63) };
        let (next, frames) = step(&shown, Some(0.424), Some(0.63), &DEFAULT);
        assert_eq!(next, Shown { limit: Limit::FiveHour, five: Some(0.424), week: Some(0.63) });
        assert_eq!(limits(&frames), [Limit::FiveHour, Limit::Week, Limit::FiveHour]);
        assert_eq!(held(&frames, WEEK_MS), [(Limit::Week, Some(63))]);
        assert_eq!(frames.last().unwrap().0, Frame { limit: Limit::FiveHour, arc: Some(0.424), number: Some(0.424), alpha: 1.0 });
        // Nothing changed: no glide, only the two turns and the two resting frames.
        assert_eq!(frames.len(), 2 * (UNWIND_STEPS + GROW_STEPS) + 2);
    }

    #[test]
    fn changed_values_glide_while_their_limit_is_in_front() {
        let shown = Shown { limit: Limit::FiveHour, five: Some(0.42), week: Some(0.63) };
        let (_, frames) = step(&shown, Some(0.50), Some(0.70), &DEFAULT);
        // The new 5-hour value stays a moment before the icon turns to the week.
        assert_eq!(held(&frames, CHANGE_MS), [(Limit::FiveHour, Some(50))]);
        assert!((frames[0].0.number.unwrap() - 0.42).abs() < 0.03);
        // The week appears at its old value and glides up to the new one.
        let week: Vec<f64> = frames.iter().filter(|(f, _)| f.limit == Limit::Week && f.alpha == 1.0).map(|(f, _)| f.number.unwrap()).collect();
        assert!((week[0] - 0.63).abs() < 1e-9);
        assert!(week.windows(2).all(|w| w[1] >= w[0]));
        assert_eq!(held(&frames, WEEK_MS), [(Limit::Week, Some(70))]);
        assert_eq!(percent(frames.last().unwrap().0.number), Some(50));
    }

    #[test]
    fn a_refresh_while_the_week_is_in_front_keeps_it_there() {
        let shown = Shown { limit: Limit::Week, five: Some(0.42), week: Some(0.63) };
        let (next, frames) = step(&shown, Some(0.45), Some(0.63), &DEFAULT);
        assert_eq!(limits(&frames), [Limit::Week, Limit::FiveHour]);
        assert_eq!(frames[0], (Frame { limit: Limit::Week, arc: Some(0.63), number: Some(0.63), alpha: 1.0 }, WEEK_MS));
        assert_eq!(next.limit, Limit::FiveHour);
    }

    #[test]
    fn first_data_fills_up_from_zero_and_no_data_shows_the_empty_ring() {
        let (next, frames) = step(&Shown::default(), Some(0.42), Some(0.63), &DEFAULT);
        assert_eq!(next.limit, Limit::FiveHour);
        assert!(frames[0].0.number.unwrap() < 0.2);
        let (next, frames) = step(&next, None, None, &DEFAULT);
        assert_eq!(frames, vec![(Frame { limit: Limit::FiveHour, arc: None, number: None, alpha: 1.0 }, 0)]);
        assert_eq!((next.five, next.week), (None, None));
    }

    #[test]
    fn settings_can_turn_off_the_week_and_the_animations() {
        let shown = Shown { limit: Limit::FiveHour, five: Some(0.42), week: Some(0.63) };
        // No animations: the week simply appears, stays, and the 5-hour limit comes back.
        let (_, frames) = step(&shown, Some(0.50), Some(0.70), &Options { week_ms: 10_000, animate: false });
        assert_eq!(frames.len(), 2);
        assert_eq!((frames[0].0.limit, percent(frames[0].0.number), frames[0].1), (Limit::Week, Some(70), 10_000));
        assert_eq!((frames[1].0.limit, percent(frames[1].0.number)), (Limit::FiveHour, Some(50)));
        // Week never shown: only the 5-hour change glides.
        let (_, frames) = step(&shown, Some(0.50), Some(0.70), &Options { week_ms: 0, animate: true });
        assert_eq!(limits(&frames), [Limit::FiveHour]);
        assert_eq!(frames.len(), GLIDE_STEPS + 1);
        // Neither: one frame.
        let (_, frames) = step(&shown, Some(0.50), Some(0.70), &Options { week_ms: 0, animate: false });
        assert_eq!(frames.len(), 1);
    }
}
