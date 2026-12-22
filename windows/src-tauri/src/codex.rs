//! Reads Codex CLI's local session logs (`~/.codex/sessions`, `~/.codex/archived_sessions`).
//! Every `token_count` event carries the session's running total; records are the differences
//! between consecutive totals, so repeated events are not counted twice.
use crate::logscan::{self, FileKey};
use crate::model::{TokenBreakdown, UsageRecord};
use crate::plan::{ModelWindow, Window};
use crate::provider::{self, num, Extras, Provider, ProviderError};
use chrono::{DateTime, TimeZone, Utc};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;

#[derive(Debug, Clone, PartialEq)]
pub struct LimitWindow {
    pub minutes: i64,
    pub used_percent: f64,
    pub resets_at: DateTime<Utc>,
}

/// The ChatGPT plan limits in a `token_count` event.
#[derive(Debug, Clone, PartialEq)]
pub struct RateLimits {
    pub at: DateTime<Utc>,
    pub windows: Vec<LimitWindow>,
}

#[derive(Default)]
pub struct Codex {
    cache: HashMap<PathBuf, (FileKey, Vec<UsageRecord>, Option<RateLimits>)>,
    latest_limits: Option<RateLimits>,
}

pub fn codex_home() -> PathBuf {
    std::env::var_os("CODEX_HOME").map(PathBuf::from).unwrap_or_else(|| provider::home().join(".codex"))
}

impl Provider for Codex {
    fn fetch(&mut self, since: DateTime<Utc>, _secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        let home = codex_home();
        let roots: Vec<PathBuf> = ["sessions", "archived_sessions"].iter().map(|d| home.join(d)).filter(|p| p.is_dir()).collect();
        if roots.is_empty() {
            return Err(ProviderError::NotFound("~/.codex/sessions not found. Is Codex CLI installed?".into()));
        }
        let mut seen_names: HashSet<std::ffi::OsString> = HashSet::new(); // an archived session shows up in both folders
        let mut alive: HashSet<PathBuf> = HashSet::new();
        let mut out = Vec::new();
        let mut newest: Option<RateLimits> = None;
        for root in roots {
            for (path, key) in logscan::files(&root, &["jsonl"], since.into()) {
                if !path.file_name().is_some_and(|n| seen_names.insert(n.to_os_string())) {
                    continue;
                }
                alive.insert(path.clone());
                if !self.cache.get(&path).is_some_and(|c| c.0 == key) {
                    let data = std::fs::read(&path).unwrap_or_default();
                    self.cache.insert(path.clone(), (key, parse(&data), parse_limits(&data)));
                }
                let (_, records, limits) = &self.cache[&path];
                out.extend(records.iter().filter(|r| r.date >= since).cloned());
                if let Some(l) = limits {
                    if newest.as_ref().is_none_or(|n| l.at > n.at) {
                        newest = Some(l.clone());
                    }
                }
            }
        }
        self.cache.retain(|path, _| alive.contains(path));
        self.latest_limits = newest;
        Ok(out)
    }

    /// Windows still running; an expired one's percentage no longer holds, so it is not shown.
    fn extras(&mut self, _secret: Option<&str>) -> Result<Extras, ProviderError> {
        let now = Utc::now();
        let limits = self
            .latest_limits
            .iter()
            .flat_map(|l| &l.windows)
            .filter(|w| w.resets_at > now)
            .map(|w| ModelWindow {
                name: provider::window_title(w.minutes),
                window: Window { fraction: w.used_percent / 100.0, resets_at: Some(w.resets_at) },
                length: Some(w.minutes as f64 * 60.0),
            })
            .collect();
        Ok(Extras { limits, ..Extras::default() })
    }
}

fn contains(line: &[u8], marker: &[u8]) -> bool {
    line.windows(marker.len()).any(|w| w == marker)
}

/// The last `rate_limits` block in the file (primary = 5 hours, secondary = week).
pub fn parse_limits(data: &[u8]) -> Option<RateLimits> {
    let mut latest = None;
    for line in data.split(|b| *b == b'\n') {
        if !contains(line, b"\"rate_limits\"") {
            continue;
        }
        let Ok(obj) = serde_json::from_slice::<Value>(line) else { continue };
        let Some(limits) = obj.get("payload").and_then(|p| p.get("rate_limits")).filter(|l| l.is_object()) else { continue };
        let Some(at) = obj.get("timestamp").and_then(|t| t.as_str()).and_then(crate::dates::parse) else { continue };
        let windows: Vec<LimitWindow> = ["primary", "secondary"]
            .iter()
            .filter_map(|name| {
                let w = limits.get(name)?;
                Some(LimitWindow {
                    used_percent: w.get("used_percent")?.as_f64()?,
                    minutes: w.get("window_minutes")?.as_f64()? as i64,
                    resets_at: Utc.timestamp_opt(w.get("resets_at")?.as_f64()? as i64, 0).single()?,
                })
            })
            .collect();
        if !windows.is_empty() {
            latest = Some(RateLimits { at, windows });
        }
    }
    latest
}

/// Extracts usage records from one session file.
pub fn parse(data: &[u8]) -> Vec<UsageRecord> {
    const KEYS: [&str; 4] = ["input_tokens", "cached_input_tokens", "cache_write_input_tokens", "output_tokens"];
    let mut model = "codex".to_string();
    let mut project: Option<String> = None;
    let mut previous = [0i64; 4];
    let mut out = Vec::new();

    for line in data.split(|b| *b == b'\n') {
        if !contains(line, b"\"token_count\"") && !contains(line, b"\"turn_context\"") {
            continue;
        }
        let Ok(obj) = serde_json::from_slice::<Value>(line) else { continue };
        let Some(payload) = obj.get("payload").filter(|p| p.is_object()) else { continue };
        let kind = obj.get("type").and_then(|t| t.as_str());
        if kind == Some("turn_context") {
            if let Some(m) = payload.get("model").and_then(|m| m.as_str()).filter(|m| !m.is_empty()) {
                model = m.to_string();
            }
            if let Some(name) = payload.get("cwd").and_then(|c| c.as_str()).and_then(provider::project_name) {
                project = Some(name);
            }
            continue;
        }
        if kind != Some("event_msg") || payload.get("type").and_then(|t| t.as_str()) != Some("token_count") {
            continue;
        }
        let Some(info) = payload.get("info").filter(|i| i.is_object()) else { continue };
        let Some(total) = info.get("total_token_usage").filter(|t| t.is_object()) else { continue };
        let Some(date) = obj.get("timestamp").and_then(|t| t.as_str()).and_then(crate::dates::parse) else { continue };

        let now: [i64; 4] = KEYS.map(|k| num(total, k) as i64);
        let mut delta: [i64; 4] = std::array::from_fn(|i| now[i] - previous[i]);
        if delta.iter().any(|d| *d < 0) {
            // The total went backwards (the counter restarted): use the last step's own value.
            let last = info.get("last_token_usage").cloned().unwrap_or(Value::Null);
            delta = KEYS.map(|k| num(&last, k) as i64);
        }
        previous = now;

        // In Codex, tokens read from and written to the cache are part of input_tokens.
        let (input, cached, written, output) = (delta[0], delta[1], delta[2], delta[3]);
        let tokens = TokenBreakdown {
            input: (input - cached - written).max(0) as u64,
            output: output.max(0) as u64,
            cache_read: cached.max(0) as u64,
            cache_write: written.max(0) as u64,
        };
        if tokens.total() == 0 {
            continue;
        }
        out.push(UsageRecord { date, model: model.clone(), tokens, cost_usd: None, project: project.clone() });
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn usage(v: [u64; 4]) -> String {
        format!(r#"{{"input_tokens":{},"cached_input_tokens":{},"cache_write_input_tokens":{},"output_tokens":{}}}"#, v[0], v[1], v[2], v[3])
    }

    fn event(ts: &str, total: [u64; 4], last: [u64; 4]) -> String {
        format!(
            r#"{{"timestamp":"{ts}","type":"event_msg","payload":{{"type":"token_count","info":{{"total_token_usage":{},"last_token_usage":{}}}}}}}"#,
            usage(total),
            usage(last)
        ) + "\n"
    }

    #[test]
    fn builds_records_from_running_totals() {
        let mut log = String::from("{\"timestamp\":\"2026-12-20T10:00:00Z\",\"type\":\"turn_context\",\"payload\":{\"model\":\"gpt-6-codex\",\"cwd\":\"C:\\\\dev\\\\shop\"}}\n");
        log += &event("2026-12-20T10:00:01Z", [1000, 400, 0, 50], [1000, 400, 0, 50]);
        log += &event("2026-12-20T10:00:02Z", [1000, 400, 0, 50], [1000, 400, 0, 50]); // repeated event
        log += &event("2026-12-20T10:00:03Z", [1500, 600, 0, 80], [500, 200, 0, 30]);
        let records = parse(log.as_bytes());
        assert_eq!(records.len(), 2);
        assert_eq!(records[0].tokens, TokenBreakdown { input: 600, output: 50, cache_read: 400, cache_write: 0 });
        assert_eq!(records[1].tokens, TokenBreakdown { input: 300, output: 30, cache_read: 200, cache_write: 0 });
        assert_eq!(records[0].model, "gpt-6-codex");
        assert_eq!(records[0].project.as_deref(), Some("shop"));
    }

    #[test]
    fn falls_back_to_last_step_when_totals_restart() {
        let mut log = event("2026-12-20T10:00:01Z", [1000, 0, 0, 100], [1000, 0, 0, 100]);
        log += &event("2026-12-20T10:00:02Z", [200, 0, 0, 20], [200, 0, 0, 20]);
        let records = parse(log.as_bytes());
        assert_eq!(records.len(), 2);
        assert_eq!(records[1].tokens.total(), 220);
        assert_eq!(records[1].model, "codex");
    }

    #[test]
    fn reads_latest_plan_limits() {
        let log = r#"{"timestamp":"2026-12-20T10:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":10,"window_minutes":300,"resets_at":1800000000}}}}
{"timestamp":"2026-12-20T11:00:00Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"primary":{"used_percent":42.5,"window_minutes":300,"resets_at":1800003600},"secondary":{"used_percent":7,"window_minutes":10080,"resets_at":1800500000}}}}
"#;
        let limits = parse_limits(log.as_bytes()).unwrap();
        assert_eq!(limits.windows.len(), 2);
        assert_eq!((limits.windows[0].minutes, limits.windows[0].used_percent), (300, 42.5));
        assert_eq!(limits.windows[1].resets_at.timestamp(), 1_800_500_000);
        assert!(parse_limits(b"{\"type\":\"event_msg\"}\n").is_none());
    }
}
