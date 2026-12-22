//! Opens OpenCode's local database read-only: `~/.local/share/opencode/opencode.db`.
//! Every assistant message's `data` column is a JSON object:
//! `{"role":"assistant","modelID":"…","cost":0.0,"tokens":{"input":…,"output":…,"reasoning":…,"cache":{"read":…,"write":…}},
//!   "time":{"created":<ms>},"path":{"cwd":"…"}}`.
//! The format was checked against OpenCode 1.18. Message text is not in this table and is not read.
use crate::logscan::{self, FileKey};
use crate::model::{TokenBreakdown, UsageRecord};
use crate::provider::{self, num, Provider, ProviderError};
use chrono::{DateTime, TimeZone, Utc};
use serde_json::Value;
use std::path::{Path, PathBuf};

#[derive(Default)]
pub struct OpenCode {
    fixed: Option<PathBuf>,
    cached: Option<(Vec<Option<FileKey>>, DateTime<Utc>, Vec<UsageRecord>)>,
}

/// `XDG_DATA_HOME`, then `~/.local/share` (OpenCode uses it on Windows too), then `%LOCALAPPDATA%`.
fn database_candidates() -> Vec<PathBuf> {
    let mut bases: Vec<PathBuf> = Vec::new();
    if let Some(xdg) = std::env::var_os("XDG_DATA_HOME").filter(|v| !v.is_empty()) {
        bases.push(PathBuf::from(xdg));
    }
    bases.push(provider::home().join(".local").join("share"));
    if let Some(local) = dirs::data_local_dir() {
        bases.push(local);
    }
    bases.into_iter().map(|b| b.join("opencode").join("opencode.db")).collect()
}

fn unsupported() -> ProviderError {
    ProviderError::NotFound("Could not read the OpenCode database; its format may differ from what this version knows.".into())
}

impl OpenCode {
    #[cfg(test)]
    fn at(path: PathBuf) -> Self {
        OpenCode { fixed: Some(path), cached: None }
    }
}

impl Provider for OpenCode {
    fn fetch(&mut self, since: DateTime<Utc>, _secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        let path = self
            .fixed
            .clone()
            .or_else(|| database_candidates().into_iter().find(|p| p.is_file()))
            .filter(|p| p.is_file())
            .ok_or_else(|| ProviderError::NotFound("OpenCode database not found (~/.local/share/opencode). Is OpenCode installed?".into()))?;
        // Database and write-ahead log unchanged: do not query again.
        let mut wal = path.clone().into_os_string();
        wal.push("-wal");
        let key = vec![logscan::key_of(&path), logscan::key_of(Path::new(&wal))];
        if let Some((k, s, records)) = &self.cached {
            if *k == key && *s == since {
                return Ok(records.clone());
            }
        }
        let records: Vec<UsageRecord> = rows(&path, since)?.into_iter().filter_map(|(created, data)| record(created, &data)).collect();
        self.cached = Some((key, since, records.clone()));
        Ok(records)
    }
}

/// Message rows created since `since` (creation time in milliseconds).
fn rows(path: &Path, since: DateTime<Utc>) -> Result<Vec<(i64, Vec<u8>)>, ProviderError> {
    let db = rusqlite::Connection::open_with_flags(path, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY).map_err(|_| unsupported())?;
    let _ = db.busy_timeout(std::time::Duration::from_secs(1));
    let mut stmt = db.prepare("SELECT time_created, data FROM message WHERE time_created >= ?1").map_err(|_| unsupported())?;
    let found = stmt
        .query_map([since.timestamp_millis()], |row| {
            // The column is text in practice; a blob is accepted too.
            let data = match row.get_ref(1)? {
                rusqlite::types::ValueRef::Text(t) | rusqlite::types::ValueRef::Blob(t) => t.to_vec(),
                _ => Vec::new(),
            };
            Ok((row.get::<_, i64>(0)?, data))
        })
        .map_err(|_| unsupported())?;
    Ok(found.filter_map(Result::ok).collect())
}

/// Turns a message row into a record; None when it is not an assistant message or has no tokens.
pub fn record(created: i64, data: &[u8]) -> Option<UsageRecord> {
    let obj: Value = serde_json::from_slice(data).ok()?;
    if obj.get("role").and_then(|r| r.as_str()) != Some("assistant") {
        return None;
    }
    let tokens = obj.get("tokens").filter(|t| t.is_object())?;
    let cache = tokens.get("cache").cloned().unwrap_or(Value::Null);
    // Thinking (reasoning) tokens are charged as output.
    let t = TokenBreakdown {
        input: num(tokens, "input"),
        output: num(tokens, "output") + num(tokens, "reasoning"),
        cache_read: num(&cache, "read"),
        cache_write: num(&cache, "write"),
    };
    if t.total() == 0 {
        return None;
    }
    let ms = obj.get("time").and_then(|t| t.get("created")).and_then(|n| n.as_f64()).unwrap_or(created as f64);
    let model = obj.get("modelID").and_then(|m| m.as_str()).filter(|m| !m.is_empty()).unwrap_or("unknown").to_string();
    let project = obj.get("path").and_then(|p| p.get("cwd")).and_then(|c| c.as_str()).and_then(provider::project_name);
    // OpenCode calculates the cost itself (0 for free models).
    Some(UsageRecord {
        date: Utc.timestamp_millis_opt(ms as i64).single()?,
        model,
        tokens: t,
        cost_usd: obj.get("cost").and_then(|c| c.as_f64()),
        project,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_assistant_messages_from_the_database() {
        let path = std::env::temp_dir().join(format!("aitokenbar-opencode-{}.db", std::process::id()));
        let _ = std::fs::remove_file(&path);
        {
            let db = rusqlite::Connection::open(&path).unwrap();
            db.execute("CREATE TABLE message (id TEXT, time_created INTEGER, data TEXT)", []).unwrap();
            let rows: [(&str, i64, &str); 4] = [
                ("a", 1_800_000_000_000, r#"{"role":"assistant","modelID":"claude-sonnet-5-6","cost":0.12,"tokens":{"input":100,"output":20,"reasoning":5,"cache":{"read":300,"write":10}},"time":{"created":1800000000500},"path":{"cwd":"/home/me/shop"}}"#),
                ("b", 1_800_000_001_000, r#"{"role":"user","tokens":{"input":9}}"#),
                ("c", 1_800_000_002_000, r#"{"role":"assistant","tokens":{"input":0,"output":0}}"#),
                ("d", 1_700_000_000_000, r#"{"role":"assistant","modelID":"old","tokens":{"input":1,"output":1}}"#),
            ];
            for (id, created, data) in rows {
                db.execute("INSERT INTO message VALUES (?1, ?2, ?3)", rusqlite::params![id, created, data]).unwrap();
            }
        }
        let since = Utc.timestamp_opt(1_790_000_000, 0).unwrap();
        let mut provider = OpenCode::at(path.clone());
        let records = provider.fetch(since, None).unwrap();
        assert_eq!(records.len(), 1);
        assert_eq!(records[0].tokens, TokenBreakdown { input: 100, output: 25, cache_read: 300, cache_write: 10 });
        assert_eq!(records[0].cost_usd, Some(0.12));
        assert_eq!(records[0].project.as_deref(), Some("shop"));
        assert_eq!(records[0].date.timestamp_millis(), 1_800_000_000_500);
        // Unchanged database: served from memory.
        assert_eq!(provider.fetch(since, None).unwrap().len(), 1);
        std::fs::remove_file(&path).ok();

        let mut missing = OpenCode::at(path);
        assert!(matches!(missing.fetch(since, None), Err(ProviderError::NotFound(_))));
    }
}
