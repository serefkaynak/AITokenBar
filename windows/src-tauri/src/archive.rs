//! The lasting archive of daily usage totals: `usage-history.json` in the app's folder.
//!
//! Claude Code deletes its session files after 30 days by default; an app that only reads those files can
//! never show more. The archive keeps each day's totals before they disappear. It holds only numbers and
//! names (day, source, model, project folder name); no message content.
use crate::model::UsageRecord;
use crate::provider::ProviderId;
use chrono::{DateTime, Duration, Local, Utc};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

/// One day's token total for one source, one model (and project).
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DayTotal {
    /// Local calendar day: "2026-12-17".
    pub day: String,
    /// The source's key ("claudeCode"…).
    pub source: String,
    pub model: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub project: Option<String>,
    #[serde(default)]
    pub input: u64,
    #[serde(default)]
    pub output: u64,
    #[serde(default)]
    pub cache_read: u64,
    #[serde(default)]
    pub cache_write: u64,
    /// That day's estimated cost (at the prices when it was recorded); None when unknown.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cost: Option<f64>,
}

impl DayTotal {
    pub fn total(&self) -> u64 {
        self.input + self.output + self.cache_read + self.cache_write
    }

    fn key(&self) -> String {
        format!("{}|{}|{}|{}", self.day, self.source, self.model, self.project.as_deref().unwrap_or(""))
    }
}

/// Rows older than this many days are dropped.
pub const KEEP_DAYS: i64 = 400;

pub fn day_string(date: DateTime<Utc>) -> String {
    date.with_timezone(&Local).format("%Y-%m-%d").to_string()
}

/// Reduces records to day / source / model / project totals.
pub fn totals(entries: &[(ProviderId, &UsageRecord)]) -> Vec<DayTotal> {
    let mut out: BTreeMap<String, DayTotal> = BTreeMap::new();
    for (id, r) in entries {
        // Cost-only records (a day's bill without tokens) are kept too, under an empty model.
        if r.tokens.total() == 0 && r.cost_usd.is_none() {
            continue;
        }
        let fresh = DayTotal { day: day_string(r.date), source: id.key().into(), model: r.model.clone(), project: r.project.clone(), input: 0, output: 0, cache_read: 0, cache_write: 0, cost: None };
        let row = out.entry(fresh.key()).or_insert(fresh);
        row.input += r.tokens.input;
        row.output += r.tokens.output;
        row.cache_read += r.tokens.cache_read;
        row.cache_write += r.tokens.cache_write;
        if let Some(c) = r.estimated_cost() {
            row.cost = Some(row.cost.unwrap_or(0.0) + c);
        }
    }
    out.into_values().collect()
}

/// Works fresh totals into the archive. For the same key the larger (or equal) token total stays:
/// as session files are deleted the fresh total shrinks and the archived one is kept.
pub fn merged(archive: &[DayTotal], fresh: &[DayTotal], today: DateTime<Utc>) -> Vec<DayTotal> {
    let cutoff = day_string(today - Duration::days(KEEP_DAYS));
    let mut rows: BTreeMap<String, DayTotal> = BTreeMap::new();
    for r in archive.iter().filter(|r| r.day >= cutoff) {
        rows.insert(r.key(), r.clone());
    }
    for r in fresh.iter().filter(|r| r.day >= cutoff) {
        if rows.get(&r.key()).is_some_and(|old| old.total() > r.total()) {
            continue;
        }
        rows.insert(r.key(), r.clone());
    }
    rows.into_values().collect()
}

#[derive(Serialize, Deserialize)]
struct File {
    version: u32,
    days: Vec<DayTotal>,
}

fn file() -> Option<std::path::PathBuf> {
    // On a Mac the Swift app owns `usage-history.json`; the development build keeps its own.
    let name = if cfg!(target_os = "macos") { "usage-history-tauri.json" } else { "usage-history.json" };
    crate::settings::app_dir().map(|d| d.join(name))
}

pub fn load() -> Vec<DayTotal> {
    file().and_then(|f| std::fs::read(f).ok()).and_then(|data| serde_json::from_slice::<File>(&data).ok()).map(|f| f.days).unwrap_or_default()
}

pub fn save(days: &[DayTotal]) {
    if let (Some(path), Ok(data)) = (file(), serde_json::to_vec(&File { version: 1, days: days.to_vec() })) {
        let _ = crate::settings::write_atomic(&path, &data);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::TokenBreakdown;

    fn record(date: DateTime<Utc>, model: &str, input: u64) -> UsageRecord {
        UsageRecord { date, model: model.into(), tokens: TokenBreakdown { input, ..Default::default() }, cost_usd: Some(1.0), project: Some("shop".into()) }
    }

    #[test]
    fn totals_group_by_day_source_model_project() {
        let noon = Local::now().date_naive().and_hms_opt(12, 0, 0).unwrap().and_local_timezone(Local).unwrap().with_timezone(&Utc);
        let (a, b, c) = (record(noon, "opus", 100), record(noon + Duration::minutes(5), "opus", 50), record(noon, "sonnet", 7));
        let rows = totals(&[(ProviderId::ClaudeCode, &a), (ProviderId::ClaudeCode, &b), (ProviderId::Codex, &c)]);
        assert_eq!(rows.len(), 2);
        let opus = rows.iter().find(|r| r.model == "opus").unwrap();
        assert_eq!((opus.input, opus.cost, opus.source.as_str()), (150, Some(2.0), "claudeCode"));
    }

    #[test]
    fn archive_keeps_the_larger_total_and_drops_old_days() {
        let today = Utc::now();
        let day = day_string(today);
        let row = |day: &str, input: u64| DayTotal { day: day.into(), source: "claudeCode".into(), model: "opus".into(), project: None, input, output: 0, cache_read: 0, cache_write: 0, cost: None };
        let old_day = day_string(today - Duration::days(KEEP_DAYS + 5));
        let archive = vec![row(&day, 500), row(&old_day, 9)];
        // Files were deleted: the fresh total is smaller, the archived one stays.
        assert_eq!(merged(&archive, &[row(&day, 100)], today), vec![row(&day, 500)]);
        assert_eq!(merged(&archive, &[row(&day, 800)], today), vec![row(&day, 800)]);
    }
}
