//! Reads Claude Code's local JSONL session logs. Every assistant message carries `message.usage`.
use crate::jsonl_tail;
use crate::logscan::{self, FileKey};
use crate::model::{TokenBreakdown, UsageRecord};
use crate::provider::{project_name, Provider, ProviderError};
use chrono::{DateTime, Utc};
use serde::Deserialize;
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;

struct Entry {
    dedup_key: Option<String>,
    record: UsageRecord,
}

/// Per file: the records read so far and where reading stopped.
struct Cached {
    key: FileKey,
    entries: Vec<Entry>,
    tail: jsonl_tail::State,
    project: Option<String>,
}

#[derive(Deserialize)]
struct Line {
    timestamp: Option<String>,
    #[serde(rename = "requestId")]
    request_id: Option<String>,
    #[serde(rename = "costUSD")]
    cost_usd: Option<f64>,
    cwd: Option<String>,
    message: Option<Message>,
}

#[derive(Deserialize)]
struct Message {
    id: Option<String>,
    model: Option<String>,
    usage: Option<Usage>,
}

#[derive(Deserialize)]
struct Usage {
    input_tokens: Option<u64>,
    output_tokens: Option<u64>,
    cache_creation_input_tokens: Option<u64>,
    cache_read_input_tokens: Option<u64>,
}

#[derive(Default)]
pub struct ClaudeCode {
    cache: HashMap<PathBuf, Cached>,
    /// Bytes actually read from files by the last `fetch`.
    pub last_bytes_read: usize,
    /// For tests: when set, only these folders are read.
    fixed_roots: Option<Vec<PathBuf>>,
}

/// Claude Code's config folders: `CLAUDE_CONFIG_DIR` (comma-separated), `~/.claude`, `~/.config/claude`.
pub fn config_dirs() -> Vec<PathBuf> {
    let mut out: Vec<PathBuf> = Vec::new();
    if let Ok(env) = std::env::var("CLAUDE_CONFIG_DIR") {
        out.extend(env.split(',').filter(|p| !p.is_empty()).map(PathBuf::from));
    }
    if let Some(home) = dirs::home_dir() {
        out.push(home.join(".claude"));
        out.push(home.join(".config").join("claude"));
    }
    out
}

impl ClaudeCode {
    #[cfg(test)]
    fn with_roots(roots: Vec<PathBuf>) -> Self {
        Self { fixed_roots: Some(roots), ..Self::default() }
    }

    pub fn roots() -> Vec<PathBuf> {
        config_dirs().into_iter().map(|d| d.join("projects")).filter(|p| p.is_dir()).collect()
    }

}

impl Provider for ClaudeCode {
    fn fetch(&mut self, since: DateTime<Utc>, _secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        let roots = self.fixed_roots.clone().unwrap_or_else(Self::roots);
        if roots.is_empty() {
            return Err(ProviderError::NotFound("~/.claude/projects not found. Is Claude Code installed?".into()));
        }
        let mut seen: HashSet<String> = HashSet::new();
        let mut alive: HashSet<PathBuf> = HashSet::new();
        let mut out = Vec::new();
        let mut bytes = 0usize;

        for root in &roots {
            for (path, key) in logscan::files(root, &["jsonl"], since.into()) {
                alive.insert(path.clone());
                let unchanged = self.cache.get(&path).is_some_and(|c| c.key == key);
                if !unchanged {
                    let old = self.cache.remove(&path);
                    match jsonl_tail::read(&path, old.as_ref().map(|c| &c.tail)) {
                        Some(chunk) => {
                            // When the file only grew, the new lines are appended to the old ones.
                            let (mut entries, mut project) = match old {
                                Some(c) if chunk.incremental => (c.entries, c.project),
                                _ => (Vec::new(), None),
                            };
                            entries.extend(parse(&chunk.data, &mut project));
                            bytes += chunk.data.len();
                            self.cache.insert(path.clone(), Cached { key, entries, tail: chunk.state, project });
                        }
                        // Could not be read right now: keep what we have.
                        None => {
                            if let Some(c) = old {
                                self.cache.insert(path.clone(), c);
                            }
                        }
                    }
                }
                let Some(cached) = self.cache.get(&path) else { continue };
                for e in cached.entries.iter().filter(|e| e.record.date >= since) {
                    if let Some(k) = &e.dedup_key {
                        if !seen.insert(k.clone()) {
                            continue;
                        }
                    }
                    out.push(e.record.clone());
                }
            }
        }
        self.cache.retain(|path, _| alive.contains(path));
        self.last_bytes_read = bytes;
        Ok(out)
    }
}

/// Decodes lines. `project`: the working folder last seen in the file; carries on across incremental reads.
fn parse(data: &[u8], project: &mut Option<String>) -> Vec<Entry> {
    const MARKER: &[u8] = b"\"usage\"";
    let mut out = Vec::new();
    for line in data.split(|b| *b == b'\n') {
        if !line.windows(MARKER.len()).any(|w| w == MARKER) {
            continue;
        }
        let Ok(l) = serde_json::from_slice::<Line>(line) else { continue };
        let Some(message) = l.message else { continue };
        let Some(u) = message.usage else { continue };
        let Some(date) = l.timestamp.as_deref().and_then(crate::dates::parse) else { continue };
        let model = message.model.unwrap_or_else(|| "unknown".into());
        if model == "<synthetic>" {
            continue;
        }
        let tokens = TokenBreakdown {
            input: u.input_tokens.unwrap_or(0),
            output: u.output_tokens.unwrap_or(0),
            cache_read: u.cache_read_input_tokens.unwrap_or(0),
            cache_write: u.cache_creation_input_tokens.unwrap_or(0),
        };
        if tokens.total() == 0 {
            continue;
        }
        // The same message can repeat on several lines because of streaming or resume.
        let dedup_key = message.id.map(|id| format!("{id}:{}", l.request_id.unwrap_or_default()));
        if let Some(name) = l.cwd.as_deref().and_then(project_name) {
            *project = Some(name);
        }
        out.push(Entry { dedup_key, record: UsageRecord { date, model, tokens, cost_usd: l.cost_usd, project: project.clone() } });
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn line(id: &str, ts: &str, model: &str, input: u64, output: u64, cwd: &str) -> String {
        format!(
            r#"{{"type":"assistant","timestamp":"{ts}","requestId":"r-{id}","cwd":{cwd},"message":{{"id":"{id}","model":"{model}","usage":{{"input_tokens":{input},"output_tokens":{output},"cache_read_input_tokens":5}}}}}}"#,
            cwd = serde_json::to_string(cwd).unwrap()
        ) + "\n"
    }

    #[test]
    fn reads_usage_dedups_and_continues_incrementally() {
        let root = std::env::temp_dir().join(format!("aitokenbar-cc-{}", std::process::id()));
        let dir = root.join("proj");
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("session.jsonl");
        let mut text = String::new();
        text += "{\"type\":\"user\",\"timestamp\":\"2026-12-20T10:00:00Z\"}\n";
        text += &line("m1", "2026-12-20T10:00:01Z", "claude-opus-5-6", 100, 50, r"C:\Users\me\dev\MyApp");
        text += &line("m1", "2026-12-20T10:00:02Z", "claude-opus-5-6", 100, 50, r"C:\Users\me\dev\MyApp"); // repeat
        text += &line("m2", "2026-12-20T10:00:03Z", "<synthetic>", 1, 1, "/home/me/x");
        text += &line("m3", "2026-12-20T10:00:04Z", "claude-sonnet-5-6", 0, 0, "/home/me/x").replace("\"cache_read_input_tokens\":5", "\"cache_read_input_tokens\":0");
        std::fs::write(&file, &text).unwrap();

        let since = crate::dates::parse("2026-01-01T00:00:00Z").unwrap();
        let mut provider = ClaudeCode::with_roots(vec![root.clone()]);
        let records = provider.fetch(since, None).unwrap();
        assert_eq!(records.len(), 1);
        assert_eq!(records[0].tokens, TokenBreakdown { input: 100, output: 50, cache_read: 5, cache_write: 0 });
        assert_eq!(records[0].project.as_deref(), Some("MyApp"));
        assert!(provider.last_bytes_read > 0);

        // Unchanged file: nothing is read again.
        assert_eq!(provider.fetch(since, None).unwrap().len(), 1);
        assert_eq!(provider.last_bytes_read, 0);

        // Appended line: only that line is read.
        let extra = line("m4", "2026-12-20T11:00:00Z", "claude-sonnet-5-6", 10, 20, "/home/me/other/");
        std::fs::OpenOptions::new().append(true).open(&file).unwrap().write_all(extra.as_bytes()).unwrap();
        let records = provider.fetch(since, None).unwrap();
        assert_eq!(records.len(), 2);
        assert_eq!(provider.last_bytes_read, extra.len());
        assert_eq!(records[1].project.as_deref(), Some("other"));
        std::fs::remove_dir_all(&root).ok();
    }
}
