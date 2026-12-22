//! Gemini CLI and Qwen Code: local chat logs.
use crate::logscan::{self, FileKey};
use crate::model::{TokenBreakdown, UsageRecord};
use crate::provider::{self, num, Provider, ProviderError};
use chrono::{DateTime, Utc};
use serde_json::Value;
use std::collections::{HashMap, HashSet};
use std::path::{Path, PathBuf};

pub struct Entry {
    pub key: Option<String>,
    pub record: UsageRecord,
}

/// A log reader with a per-file cache: unchanged files are not parsed again, and records with
/// the same key (repeated lines of one message) count once.
#[derive(Default)]
pub struct LogCache {
    cache: HashMap<PathBuf, (FileKey, Vec<Entry>)>,
}

impl LogCache {
    pub fn records(
        &mut self,
        roots: &[PathBuf],
        extensions: &[&str],
        since: DateTime<Utc>,
        include: &dyn Fn(&Path) -> bool,
        project: &dyn Fn(&Path) -> Option<String>,
        parse: &dyn Fn(&[u8]) -> Vec<Entry>,
    ) -> Vec<UsageRecord> {
        let mut seen: HashSet<String> = HashSet::new();
        let mut alive: HashSet<PathBuf> = HashSet::new();
        let mut out = Vec::new();
        for root in roots {
            for (path, key) in logscan::files(root, extensions, since.into()) {
                if !include(&path) {
                    continue;
                }
                alive.insert(path.clone());
                if !self.cache.get(&path).is_some_and(|c| c.0 == key) {
                    let name = project(&path);
                    let mut entries = parse(&std::fs::read(&path).unwrap_or_default());
                    for e in &mut entries {
                        e.record.project = name.clone();
                    }
                    self.cache.insert(path.clone(), (key, entries));
                }
                for e in self.cache[&path].1.iter().filter(|e| e.record.date >= since) {
                    if let Some(k) = &e.key {
                        if !seen.insert(k.clone()) {
                            continue;
                        }
                    }
                    out.push(e.record.clone());
                }
            }
        }
        self.cache.retain(|path, _| alive.contains(path));
        out
    }
}

/// Gemini-style counters: the prompt count includes what was read from the cache; thinking tokens count as output.
fn gemini_style(prompt: u64, cached: u64, output: u64, thoughts: u64) -> TokenBreakdown {
    TokenBreakdown { input: prompt.saturating_sub(cached), output: output + thoughts, cache_read: cached, cache_write: 0 }
}

fn in_chats(path: &Path) -> bool {
    path.parent().is_some_and(|dir| dir.components().any(|c| c.as_os_str() == "chats"))
}

/// The name of the folder right after the folder `marker` in the path.
pub fn folder_after(marker: &str, path: &Path) -> Option<String> {
    let parts: Vec<String> = path.components().map(|c| c.as_os_str().to_string_lossy().into_owned()).collect();
    let i = parts.iter().rposition(|p| p == marker)?;
    (i + 1 < parts.len() - 1).then(|| parts[i + 1].clone())
}

// ---- Qwen Code

/// Reads Qwen Code's local chat logs: `~/.qwen/projects/<project>/chats/*.jsonl`.
/// Every `assistant` line carries `usageMetadata` (promptTokenCount, candidatesTokenCount, …).
#[derive(Default)]
pub struct Qwen {
    cache: LogCache,
}

impl Provider for Qwen {
    fn fetch(&mut self, since: DateTime<Utc>, _secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        let root = provider::home().join(".qwen").join("projects");
        if !root.is_dir() {
            return Err(ProviderError::NotFound("~/.qwen/projects not found. Is Qwen Code installed?".into()));
        }
        // When Qwen Code points at a local server (such as Ollama), usage is free.
        let free = qwen_uses_local_server();
        let mut records = self.cache.records(
            &[root],
            &["jsonl"],
            since,
            &in_chats,
            &|path| folder_after("projects", path).map(|name| name.rsplit('-').next().unwrap_or(&name).to_string()),
            &parse_qwen,
        );
        if free {
            for r in &mut records {
                r.cost_usd = Some(0.0);
            }
        }
        Ok(records)
    }
}

/// Does the server address in `~/.qwen/settings.json` point at this PC?
fn qwen_uses_local_server() -> bool {
    let Ok(data) = std::fs::read(provider::home().join(".qwen").join("settings.json")) else { return false };
    serde_json::from_slice::<Value>(&data)
        .ok()
        .and_then(|root| root.get("security")?.get("auth")?.get("baseUrl")?.as_str().map(|url| url.contains("127.0.0.1") || url.contains("localhost")))
        .unwrap_or(false)
}

pub fn parse_qwen(data: &[u8]) -> Vec<Entry> {
    const MARKER: &[u8] = b"\"usageMetadata\"";
    let mut out = Vec::new();
    for line in data.split(|b| *b == b'\n') {
        if !line.windows(MARKER.len()).any(|w| w == MARKER) {
            continue;
        }
        let Ok(obj) = serde_json::from_slice::<Value>(line) else { continue };
        if obj.get("type").and_then(|t| t.as_str()) != Some("assistant") {
            continue;
        }
        let Some(usage) = obj.get("usageMetadata").filter(|u| u.is_object()) else { continue };
        let Some(date) = obj.get("timestamp").and_then(|t| t.as_str()).and_then(crate::dates::parse) else { continue };
        let tokens = gemini_style(num(usage, "promptTokenCount"), num(usage, "cachedContentTokenCount"), num(usage, "candidatesTokenCount"), num(usage, "thoughtsTokenCount"));
        if tokens.total() == 0 {
            continue;
        }
        let model = obj.get("model").and_then(|m| m.as_str()).filter(|m| !m.is_empty()).unwrap_or("qwen").to_string();
        let key = obj.get("uuid").and_then(|u| u.as_str()).map(str::to_string);
        out.push(Entry { key, record: UsageRecord { date, model, tokens, cost_usd: None, project: None } });
    }
    out
}

// ---- Gemini CLI

/// Reads Gemini CLI's local session files: `~/.gemini/tmp/<project>/chats/`.
/// The format follows `chatRecordingService` in the Gemini CLI 0.74 source:
/// - The main session is `session-<time>-<id>.jsonl`, subagents are `chats/<parent session>/<id>.jsonl`.
/// - The file is an append-only log: the first line is the session info (`sessionId`), then message records.
///   The same message (same `id`) is written first without tokens and again with `tokens`; there can also be
///   `$patch` (message update), `$set` (message list) and `$rewindTo` records.
/// - Older versions wrote a single JSON document (`session-*.json`, a `messages` array).
/// Every message id counts once, with the last token value seen. Rewound messages count too: those tokens were spent.
#[derive(Default)]
pub struct Gemini {
    cache: LogCache,
}

impl Provider for Gemini {
    fn fetch(&mut self, since: DateTime<Utc>, _secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        let root = provider::home().join(".gemini").join("tmp");
        if !root.is_dir() {
            return Err(ProviderError::NotFound("~/.gemini/tmp not found. No Gemini CLI session has been run yet.".into()));
        }
        Ok(self.cache.records(&[root], &["json", "jsonl"], since, &in_chats, &|path| folder_after("tmp", path), &parse_gemini))
    }
}

#[derive(Default)]
struct Message {
    date: Option<DateTime<Utc>>,
    model: Option<String>,
    tokens: Option<Value>,
    is_gemini: bool,
}

#[derive(Default)]
struct Session {
    id: String,
    order: Vec<String>,
    messages: HashMap<String, Message>,
}

impl Session {
    /// Applies a message record or a patch: later fields overwrite earlier ones.
    fn upsert(&mut self, m: &Value) {
        let Some(id) = m.get("id").and_then(|i| i.as_str()) else { return };
        if !self.messages.contains_key(id) {
            self.order.push(id.to_string());
        }
        let cur = self.messages.entry(id.to_string()).or_default();
        if let Some(kind) = m.get("type").and_then(|t| t.as_str()) {
            cur.is_gemini = kind == "gemini";
        }
        if let Some(d) = m.get("timestamp").and_then(|t| t.as_str()).and_then(crate::dates::parse) {
            cur.date = Some(d);
        }
        if let Some(model) = m.get("model").and_then(|t| t.as_str()).filter(|s| !s.is_empty()) {
            cur.model = Some(model.to_string());
        }
        if let Some(t) = m.get("tokens").filter(|t| t.is_object()) {
            cur.tokens = Some(t.clone());
        }
    }

    fn upsert_all(&mut self, list: Option<&Value>) {
        for m in list.and_then(|l| l.as_array()).into_iter().flatten() {
            self.upsert(m);
        }
    }

    fn apply(&mut self, record: &Value) {
        if let Some(patch) = record.get("$patch").filter(|p| p.is_object()) {
            self.upsert(patch);
            self.upsert_all(patch.get("updates"));
        } else if let Some(set) = record.get("$set").filter(|p| p.is_object()) {
            self.upsert_all(set.get("messages"));
        } else if record.get("$rewindTo").is_some() {
            // A rewind: the tokens were spent, the count does not change.
        } else if record.get("sessionId").is_some_and(|s| s.is_string()) && record.get("type").is_none() {
            if self.id.is_empty() {
                self.id = record["sessionId"].as_str().unwrap_or_default().to_string();
            }
            self.upsert_all(record.get("messages"));
        } else {
            self.upsert(record);
        }
    }
}

pub fn parse_gemini(data: &[u8]) -> Vec<Entry> {
    let mut session = Session::default();
    match serde_json::from_slice::<Value>(data) {
        // The old single-document format (or a one-line log).
        Ok(whole @ Value::Object(_)) => session.apply(&whole),
        Ok(Value::Array(list)) => list.iter().for_each(|m| session.upsert(m)),
        _ => {
            for line in data.split(|b| *b == b'\n') {
                if let Ok(obj @ Value::Object(_)) = serde_json::from_slice::<Value>(line) {
                    session.apply(&obj);
                }
            }
        }
    }
    let mut out = Vec::new();
    for id in &session.order {
        let m = &session.messages[id];
        let (true, Some(t), Some(date)) = (m.is_gemini, &m.tokens, m.date) else { continue };
        // `input` includes what was read from the cache; tool prompt tokens are counted separately.
        let tokens = gemini_style(num(t, "input") + num(t, "tool"), num(t, "cached"), num(t, "output"), num(t, "thoughts"));
        if tokens.total() == 0 {
            continue;
        }
        let model = m.model.clone().unwrap_or_else(|| "gemini".into());
        out.push(Entry { key: Some(format!("{}:{id}", session.id)), record: UsageRecord { date, model, tokens, cost_usd: None, project: None } });
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn qwen_reads_assistant_usage_and_skips_other_lines() {
        let log = r#"{"type":"user","timestamp":"2026-12-20T10:00:00Z","usageMetadata":{"promptTokenCount":5}}
{"type":"assistant","uuid":"a1","model":"qwen3-coder","timestamp":"2026-12-20T10:00:01Z","usageMetadata":{"promptTokenCount":1000,"cachedContentTokenCount":300,"candidatesTokenCount":50,"thoughtsTokenCount":20}}
{"type":"assistant","uuid":"a2","timestamp":"2026-12-20T10:00:02Z","usageMetadata":{}}
"#;
        let entries = parse_qwen(log.as_bytes());
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].record.tokens, TokenBreakdown { input: 700, output: 70, cache_read: 300, cache_write: 0 });
        assert_eq!(entries[0].key.as_deref(), Some("a1"));
        assert_eq!(entries[0].record.model, "qwen3-coder");
    }

    #[test]
    fn gemini_reads_a_single_json_document() {
        let doc = r#"{"sessionId":"s1","messages":[
            {"id":"m1","type":"user","timestamp":"2026-12-20T10:00:00Z"},
            {"id":"m2","type":"gemini","model":"gemini-3-pro","timestamp":"2026-12-20T10:00:05Z","tokens":{"input":900,"cached":400,"output":60,"thoughts":40,"tool":100}}]}"#;
        let entries = parse_gemini(doc.as_bytes());
        assert_eq!(entries.len(), 1);
        assert_eq!(entries[0].record.tokens, TokenBreakdown { input: 600, output: 100, cache_read: 400, cache_write: 0 });
        assert_eq!(entries[0].key.as_deref(), Some("s1:m2"));
    }

    #[test]
    fn gemini_reads_a_session_log_with_repeats_patches_and_rewinds() {
        let log = r#"{"sessionId":"s2","startTime":"2026-12-20T10:00:00Z"}
{"id":"m1","type":"gemini","timestamp":"2026-12-20T10:00:01Z","model":"gemini-3-flash"}
{"id":"m1","type":"gemini","timestamp":"2026-12-20T10:00:02Z","tokens":{"input":100,"output":10}}
{"$patch":{"id":"m1","tokens":{"input":100,"output":25}}}
{"$rewindTo":"m0"}
{"$set":{"messages":[{"id":"m2","type":"gemini","timestamp":"2026-12-20T10:01:00Z","tokens":{"input":7,"output":3}}]}}
{"id":"m3","type":"gemini","timestamp":"2026-12-20T10:02:00Z"}
"#;
        let entries = parse_gemini(log.as_bytes());
        assert_eq!(entries.len(), 2);
        assert_eq!(entries[0].record.tokens.total(), 125);
        assert_eq!(entries[0].record.model, "gemini-3-flash");
        assert_eq!(entries[1].record.model, "gemini");
    }

    #[test]
    fn folder_after_names_the_project() {
        let p = Path::new("/home/me/.gemini/tmp/shop/chats/session-1.jsonl");
        assert_eq!(folder_after("tmp", p).as_deref(), Some("shop"));
        assert!(in_chats(p));
        assert!(!in_chats(Path::new("/home/me/.gemini/tmp/shop/logs.json")));
        assert_eq!(folder_after("tmp", Path::new("/x/tmp/file.json")), None);
    }
}
