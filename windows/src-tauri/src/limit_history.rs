//! A 30-day history of the limit percentages: `limit-history.json` in the app's folder.
use chrono::{DateTime, Local, Timelike, Utc};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

/// The value of one limit at one moment.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Sample {
    /// Unix seconds.
    pub t: f64,
    /// The limit group: "claude", "chatgpt", "copilot".
    pub group: String,
    /// Its place in the group: 0 = first window (e.g. 5 hours), 1 = second (week).
    pub index: usize,
    pub name: String,
    pub fraction: f64,
    pub resets_at: Option<f64>,
}

pub const KEEP: f64 = 30.0 * 86400.0;
const MIN_GAP: f64 = 15.0 * 60.0;

/// The id that groups samples of the same window: the reset moment (rounded to 5 minutes); else the day.
pub fn window(s: &Sample) -> i64 {
    match s.resets_at {
        Some(r) => (r / 300.0).round() as i64,
        None => -((s.t / 86400.0) as i64),
    }
}

/// Adds new samples: an unchanged value is written at most every 15 minutes; samples older than 30 days go.
pub fn appended(samples: &[Sample], new: &[Sample], now: f64) -> Vec<Sample> {
    let mut out: Vec<Sample> = samples.iter().filter(|s| now - s.t <= KEEP).cloned().collect();
    for s in new {
        let last = out.iter().rev().find(|o| o.group == s.group && o.index == s.index);
        if last.is_some_and(|l| (l.fraction - s.fraction).abs() < 0.005 && window(l) == window(s) && s.t - l.t < MIN_GAP) {
            continue;
        }
        out.push(s.clone());
    }
    out
}

fn series<'a>(samples: &'a [Sample], group: &str, index: usize, since: f64) -> Vec<&'a Sample> {
    let mut list: Vec<&Sample> = samples.iter().filter(|s| s.group == group && s.index == index && s.t >= since).collect();
    list.sort_by(|a, b| a.t.total_cmp(&b.t));
    list
}

/// In how many separate windows the threshold was reached since `since`.
pub fn times_reached(samples: &[Sample], group: &str, index: usize, threshold: f64, since: f64) -> usize {
    let mut peak: HashMap<i64, f64> = HashMap::new();
    for s in series(samples, group, index, since) {
        let p = peak.entry(window(s)).or_insert(0.0);
        *p = p.max(s.fraction);
    }
    peak.values().filter(|p| **p >= threshold).count()
}

/// The hour (0–23, local) in which usage grew most: increases between consecutive samples of the same window, summed by hour.
pub fn peak_hour(samples: &[Sample], group: &str, index: usize, since: f64) -> Option<u32> {
    let list = series(samples, group, index, since);
    let mut by_hour: HashMap<u32, f64> = HashMap::new();
    for pair in list.windows(2) {
        let (a, b) = (pair[0], pair[1]);
        if window(a) == window(b) && b.fraction > a.fraction {
            let hour = DateTime::<Utc>::from_timestamp(b.t as i64, 0)?.with_timezone(&Local).hour();
            *by_hour.entry(hour).or_insert(0.0) += b.fraction - a.fraction;
        }
    }
    by_hour.into_iter().max_by(|a, b| a.1.total_cmp(&b.1)).map(|(hour, _)| hour)
}

fn file() -> Option<std::path::PathBuf> {
    let name = if cfg!(target_os = "macos") { "limit-history-tauri.json" } else { "limit-history.json" };
    crate::settings::app_dir().map(|d| d.join(name))
}

pub fn load() -> Vec<Sample> {
    file().and_then(|f| std::fs::read(f).ok()).and_then(|data| serde_json::from_slice(&data).ok()).unwrap_or_default()
}

pub fn save(samples: &[Sample]) {
    if let (Some(path), Ok(data)) = (file(), serde_json::to_vec(samples)) {
        let _ = crate::settings::write_atomic(&path, &data);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const T0: f64 = 1_800_000_000.0;

    fn s(minutes: f64, fraction: f64, reset: f64) -> Sample {
        Sample { t: T0 + minutes * 60.0, group: "claude".into(), index: 0, name: "5h".into(), fraction, resets_at: Some(T0 + reset) }
    }

    #[test]
    fn skips_unchanged_samples_and_drops_old_ones() {
        let old = Sample { t: T0 - KEEP - 10.0, ..s(0.0, 0.1, 18_000.0) };
        let list = appended(&[old, s(0.0, 0.10, 18_000.0)], &[s(5.0, 0.10, 18_000.0)], T0 + 300.0);
        assert_eq!(list.len(), 1); // old one gone, unchanged one skipped
        let list = appended(&list, &[s(6.0, 0.20, 18_000.0)], T0 + 360.0);
        assert_eq!(list.len(), 2);
        let list = appended(&list, &[s(30.0, 0.20, 18_000.0)], T0 + 1800.0);
        assert_eq!(list.len(), 3); // unchanged but 15 minutes have passed
    }

    #[test]
    fn counts_windows_that_reached_threshold() {
        let list = vec![s(0.0, 0.5, 18_000.0), s(60.0, 0.96, 18_000.0), s(120.0, 0.99, 18_000.0), s(400.0, 0.3, 36_000.0), s(500.0, 0.97, 54_000.0)];
        assert_eq!(times_reached(&list, "claude", 0, 0.95, T0), 2);
        assert_eq!(times_reached(&list, "claude", 1, 0.95, T0), 0);
    }

    #[test]
    fn finds_hour_with_most_growth() {
        let list = vec![s(0.0, 0.1, 18_000.0), s(10.0, 0.5, 18_000.0), s(70.0, 0.6, 18_000.0)];
        let expected = DateTime::<Utc>::from_timestamp((T0 + 600.0) as i64, 0).unwrap().with_timezone(&Local).hour();
        assert_eq!(peak_hour(&list, "claude", 0, T0), Some(expected));
        assert_eq!(peak_hour(&list[..1], "claude", 0, T0), None);
    }
}
