//! The user's own spending limit (on the estimated cost, in dollars).
use chrono::{DateTime, Datelike, Local, Utc};
use serde::{Deserialize, Serialize};

pub const THRESHOLDS: [u32; 2] = [80, 100];

/// Which thresholds were announced for one period (a day or a month).
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct State {
    pub period: String,
    pub notified: Vec<u32>,
}

/// Returns the threshold newly crossed (only the highest when several were crossed at once).
/// The state resets when the period changes or the budget is turned off.
pub fn evaluate(spent: f64, budget: f64, period: &str, state: &mut State) -> Option<u32> {
    if budget <= 0.0 {
        *state = State::default();
        return None;
    }
    if state.period != period {
        *state = State { period: period.to_string(), notified: Vec::new() };
    }
    let percent = spent / budget * 100.0;
    let highest = THRESHOLDS.iter().copied().filter(|t| percent >= *t as f64 && !state.notified.contains(t)).max()?;
    // The lower thresholds count as announced too.
    state.notified = THRESHOLDS.iter().copied().filter(|t| *t <= highest).collect();
    Some(highest)
}

pub fn day_period(date: DateTime<Utc>) -> String {
    let d = date.with_timezone(&Local);
    format!("d-{:04}-{:02}-{:02}", d.year(), d.month(), d.day())
}

pub fn month_period(date: DateTime<Utc>) -> String {
    let d = date.with_timezone(&Local);
    format!("m-{:04}-{:02}", d.year(), d.month())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn notifies_each_threshold_once_per_period() {
        let mut s = State::default();
        assert_eq!(evaluate(5.0, 10.0, "d1", &mut s), None);
        assert_eq!(evaluate(8.5, 10.0, "d1", &mut s), Some(80));
        assert_eq!(evaluate(9.0, 10.0, "d1", &mut s), None);
        assert_eq!(evaluate(10.5, 10.0, "d1", &mut s), Some(100));
        assert_eq!(evaluate(12.0, 10.0, "d1", &mut s), None);
        // A new day starts over.
        assert_eq!(evaluate(9.0, 10.0, "d2", &mut s), Some(80));
    }

    #[test]
    fn jump_past_both_thresholds_notifies_once() {
        let mut s = State::default();
        assert_eq!(evaluate(15.0, 10.0, "d1", &mut s), Some(100));
        assert_eq!(evaluate(16.0, 10.0, "d1", &mut s), None);
    }

    #[test]
    fn disabled_budget_never_notifies_and_resets() {
        let mut s = State { period: "d1".into(), notified: vec![80] };
        assert_eq!(evaluate(100.0, 0.0, "d1", &mut s), None);
        assert_eq!(s, State::default());
    }
}
