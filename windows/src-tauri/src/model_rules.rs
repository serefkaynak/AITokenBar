//! A rule table that picks Claude Code's model and effort by how full the limit is.
//! Example: from 0% fable · high, from 60% opus · low.
//!
//! Claude Code reads model and effort only when a session starts, so there are two paths:
//!  - new sessions: `model` and `effortLevel` in `~/.claude/settings.json` are written;
//!  - open sessions: an optional UserPromptSubmit hook shows a "type /model … and /effort …"
//!    reminder inside the session on its next message.
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use std::collections::HashMap;
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Rule {
    /// In effect from this percentage on (0…100).
    pub threshold: u32,
    pub model: String,
    pub effort: String,
}

pub const MODELS: [&str; 4] = ["fable", "opus", "sonnet", "haiku"];
pub const EFFORTS: [&str; 4] = ["low", "medium", "high", "xhigh"];

/// `modelSettings` keys are kept under the full model name.
fn canonical(model: &str) -> Option<&'static str> {
    match model {
        "fable" => Some("claude-fable-5-2"),
        "opus" => Some("claude-opus-5-6"),
        "sonnet" => Some("claude-sonnet-5-6"),
        "haiku" => Some("claude-haiku-5-5"),
        _ => None,
    }
}

/// A per-model effort setting may still sit under the previous version's name; a rule updates those too.
fn older(model: &str) -> &'static [&'static str] {
    match model {
        "opus" => &["claude-opus-5-5"],
        "sonnet" => &["claude-sonnet-5-5"],
        _ => &[],
    }
}

pub fn defaults() -> Vec<Rule> {
    vec![
        Rule { threshold: 0, model: "fable".into(), effort: "high".into() },
        Rule { threshold: 60, model: "opus".into(), effort: "low".into() },
    ]
}

/// Claude Code's own settings file.
pub fn settings_path() -> PathBuf {
    std::env::var_os("CLAUDE_CONFIG_DIR").map(PathBuf::from).unwrap_or_else(|| crate::provider::home().join(".claude")).join("settings.json")
}

fn state_path() -> Option<PathBuf> {
    crate::settings::app_file("model-rule.json")
}

fn sessions_path() -> Option<PathBuf> {
    crate::settings::app_file("model-rule-sessions.json")
}

/// The rule in effect at a given fill level: the highest one whose threshold is passed.
pub fn pick(rules: &[Rule], percent: f64) -> Option<&Rule> {
    rules.iter().filter(|r| r.threshold as f64 <= percent).max_by_key(|r| r.threshold)
}

// MARK: settings.json

pub fn object(data: Option<&[u8]>) -> Result<Map<String, Value>, String> {
    match data {
        None => Ok(Map::new()),
        Some(d) if d.iter().all(u8::is_ascii_whitespace) => Ok(Map::new()),
        Some(d) => match serde_json::from_slice::<Value>(d) {
            Ok(Value::Object(map)) => Ok(map),
            _ => Err("settings.json is not a JSON object".into()),
        },
    }
}

fn sorted(value: Value) -> Value {
    match value {
        Value::Object(map) => {
            let mut entries: Vec<(String, Value)> = map.into_iter().collect();
            entries.sort_by(|a, b| a.0.cmp(&b.0));
            Value::Object(entries.into_iter().map(|(k, v)| (k, sorted(v))).collect())
        }
        Value::Array(list) => Value::Array(list.into_iter().map(sorted).collect()),
        other => other,
    }
}

/// Pretty-printed with sorted keys and a final newline, like the Mac app writes it.
pub fn serialize(root: Map<String, Value>) -> Result<Vec<u8>, String> {
    let mut out = serde_json::to_vec_pretty(&sorted(Value::Object(root))).map_err(|e| e.to_string())?;
    out.push(b'\n');
    Ok(out)
}

/// Works the rule into the settings file; None when nothing needs to change. Other keys are left alone.
/// When the file has a `modelSettings` entry for that model, the effort there is updated too (never added).
pub fn applying(rule: &Rule, data: Option<&[u8]>) -> Result<Option<Vec<u8>>, String> {
    let mut root = object(data)?;
    let mut changed = false;
    if root.get("model").and_then(Value::as_str) != Some(&rule.model) {
        root.insert("model".into(), json!(rule.model));
        changed = true;
    }
    if root.get("effortLevel").and_then(Value::as_str) != Some(&rule.effort) {
        root.insert("effortLevel".into(), json!(rule.effort));
        changed = true;
    }
    if let Some(Value::Object(per_model)) = root.get_mut("modelSettings") {
        let keys = [Some(rule.model.as_str()), canonical(&rule.model)].into_iter().flatten().chain(older(&rule.model).iter().copied());
        for key in keys {
            if let Some(Value::Object(entry)) = per_model.get_mut(key) {
                if entry.get("effortLevel").and_then(Value::as_str) != Some(&rule.effort) {
                    entry.insert("effortLevel".into(), json!(rule.effort));
                    changed = true;
                }
            }
        }
    }
    if changed { serialize(root).map(Some) } else { Ok(None) }
}

// MARK: Installing the hook

/// The hook command: this app itself, called with `--model-hook`.
pub fn hook_command(executable: &str) -> String {
    format!("\"{executable}\" --model-hook")
}

fn is_ours(command: Option<&str>) -> bool {
    command.is_some_and(|c| c.ends_with("--model-hook"))
}

/// Adds the UserPromptSubmit hook (`install`) or removes it; None when nothing changes. Other people's hooks are left alone.
pub fn setting_hook(install: bool, executable: &str, data: Option<&[u8]>) -> Result<Option<Vec<u8>>, String> {
    let mut root = object(data)?;
    let mut hooks = root.get("hooks").and_then(Value::as_object).cloned().unwrap_or_default();
    let before: Vec<Value> = hooks.get("UserPromptSubmit").and_then(Value::as_array).cloned().unwrap_or_default();
    // Take our entry out; in a group that holds other commands too, only ours goes.
    let mut groups: Vec<Value> = before
        .iter()
        .filter_map(|group| {
            let Some(list) = group.get("hooks").and_then(Value::as_array) else { return Some(group.clone()) };
            let kept: Vec<Value> = list.iter().filter(|h| !is_ours(h.get("command").and_then(Value::as_str))).cloned().collect();
            if kept.len() == list.len() {
                return Some(group.clone());
            }
            if kept.is_empty() {
                return None;
            }
            let mut g = group.clone();
            g["hooks"] = Value::Array(kept);
            Some(g)
        })
        .collect();
    if install {
        groups.push(json!({ "hooks": [{ "type": "command", "command": hook_command(executable) }] }));
    }
    if groups == before {
        return Ok(None);
    }
    if groups.is_empty() {
        hooks.remove("UserPromptSubmit");
    } else {
        hooks.insert("UserPromptSubmit".into(), Value::Array(groups));
    }
    if hooks.is_empty() {
        root.remove("hooks");
    } else {
        root.insert("hooks".into(), Value::Object(hooks));
    }
    serialize(root).map(Some)
}

/// Reads the file, transforms it and writes it when it changed; a backup is made once, before the first change.
pub fn rewrite(path: &Path, transform: impl FnOnce(Option<&[u8]>) -> Result<Option<Vec<u8>>, String>) -> Result<bool, String> {
    let old = std::fs::read(path).ok();
    let Some(new) = transform(old.as_deref())? else { return Ok(false) };
    if let Some(old) = &old {
        let backup = path.with_file_name("settings.json.aitokenbar-backup");
        if !backup.exists() {
            std::fs::write(&backup, old).map_err(|e| e.to_string())?;
        }
    }
    crate::settings::write_atomic(path, &new).map_err(|e| e.to_string())?;
    Ok(true)
}

// MARK: Reminding open sessions (the hook)

/// What the app leaves for the hook.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct State {
    pub model: String,
    pub effort: String,
    pub percent: i64,
    /// When the rule last changed (Unix seconds).
    pub changed: f64,
}

/// The hook's answer. A session that started before the rule changed, and has not been reminded of this
/// change yet, gets the message once; `sessions` keeps (first seen, last reminded) per session.
pub fn hook_reply(session: &str, state: Option<&State>, sessions: &mut HashMap<String, Vec<f64>>, now: f64) -> Option<String> {
    let seen = sessions.get(session).cloned();
    let Some(state) = state else {
        if seen.is_none() {
            sessions.insert(session.into(), vec![now, 0.0]);
        }
        return None;
    };
    let Some(seen) = seen.filter(|s| s.len() == 2) else {
        // First message: the session has just started and read the settings as they are now.
        sessions.insert(session.into(), vec![now, state.changed]);
        return None;
    };
    if !(state.changed > seen[0] && state.changed > seen[1]) {
        return None;
    }
    sessions.insert(session.into(), vec![seen[0], state.changed]);
    let percent = state.percent.to_string();
    let text = crate::i18n::tf(
        "AI Token Bar: limit {0}% → {1} · {2}. To switch this session type /model {1} and then /effort {2}. New sessions already start with it.",
        &[&percent, &state.model, &state.effort],
    );
    Some(json!({ "systemMessage": text }).to_string())
}

/// `aitokenbar --model-hook`: Claude Code calls it on every message. It never blocks the message.
pub fn run_hook() {
    use std::io::Read;
    let mut input = Vec::new();
    let _ = std::io::stdin().read_to_end(&mut input);
    let settings = crate::settings::Settings::load();
    if !(settings.model_rules_enabled && settings.model_rules_remind) {
        return;
    }
    let Some(session) = serde_json::from_slice::<Value>(&input).ok().and_then(|v| v.get("session_id")?.as_str().map(str::to_string)) else { return };
    let (Some(state_file), Some(sessions_file)) = (state_path(), sessions_path()) else { return };
    crate::i18n::set(&settings.language);
    let state: Option<State> = std::fs::read(state_file).ok().and_then(|d| serde_json::from_slice(&d).ok());
    let mut sessions: HashMap<String, Vec<f64>> = std::fs::read(&sessions_file).ok().and_then(|d| serde_json::from_slice(&d).ok()).unwrap_or_default();
    let now = chrono::Utc::now().timestamp_millis() as f64 / 1000.0;
    let reply = hook_reply(&session, state.as_ref(), &mut sessions, now);
    // Session records older than a week go.
    sessions.retain(|_, seen| now - seen.first().copied().unwrap_or(0.0) < 7.0 * 86400.0);
    if let Ok(data) = serde_json::to_vec(&sessions) {
        let _ = crate::settings::write_atomic(&sessions_file, &data);
    }
    if let Some(reply) = reply {
        println!("{reply}");
    }
}

// MARK: The app's side

/// Installs the hook while the rules (and reminders) are on, removes it otherwise.
pub fn sync_hook(want: bool) -> Result<(), String> {
    // A development build's path does not last (and on a Mac the hook entry belongs to the Mac app).
    if cfg!(debug_assertions) {
        return Ok(());
    }
    let Some(exe) = crate::proc::own_path() else { return Ok(()) };
    // Nothing to remove from a file that does not exist; do not create one for that.
    if !want && !settings_path().exists() {
        return Ok(());
    }
    rewrite(&settings_path(), |data| setting_hook(want, &exe, data)).map(|_| ())
}

/// Called after a refresh: writes the rule in effect to the settings file. Returns the rule when it changed.
pub fn evaluate(rules: &[Rule], applied: &mut Option<String>, percent: f64, now: f64) -> Result<Option<Rule>, String> {
    let Some(rule) = pick(rules, percent) else { return Ok(None) };
    let tag = format!("{}/{}", rule.model, rule.effort);
    let rule_changed = applied.as_deref() != Some(&tag);
    rewrite(&settings_path(), |data| applying(rule, data))?;
    if !rule_changed {
        return Ok(None);
    }
    *applied = Some(tag);
    let state = State { model: rule.model.clone(), effort: rule.effort.clone(), percent: percent.round() as i64, changed: now };
    if let (Some(path), Ok(data)) = (state_path(), serde_json::to_vec(&state)) {
        crate::settings::write_atomic(&path, &data).map_err(|e| e.to_string())?;
    }
    Ok(Some(rule.clone()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text(data: Option<Vec<u8>>) -> Value {
        serde_json::from_slice(&data.expect("a change")).unwrap()
    }

    #[test]
    fn picks_the_highest_passed_threshold() {
        let rules = defaults();
        assert_eq!(pick(&rules, 0.0).unwrap().model, "fable");
        assert_eq!(pick(&rules, 59.9).unwrap().model, "fable");
        assert_eq!(pick(&rules, 60.0).unwrap().model, "opus");
        assert_eq!(pick(&[Rule { threshold: 50, model: "opus".into(), effort: "low".into() }], 10.0), None);
    }

    #[test]
    fn writes_model_and_effort_and_keeps_other_keys() {
        let rule = Rule { threshold: 60, model: "opus".into(), effort: "low".into() };
        let old = br#"{"theme":"dark","model":"fable","modelSettings":{"claude-opus-5-6":{"effortLevel":"high"},"claude-opus-5-5":{"effortLevel":"high"},"claude-sonnet-5-6":{"effortLevel":"high"}}}"#;
        let new = text(applying(&rule, Some(old)).unwrap());
        assert_eq!(new["theme"], "dark");
        assert_eq!((new["model"].as_str(), new["effortLevel"].as_str()), (Some("opus"), Some("low")));
        assert_eq!(new["modelSettings"]["claude-opus-5-6"]["effortLevel"], "low");
        assert_eq!(new["modelSettings"]["claude-opus-5-5"]["effortLevel"], "low");
        assert_eq!(new["modelSettings"]["claude-sonnet-5-6"]["effortLevel"], "high");
        // Already as wanted: nothing to write.
        let again = serde_json::to_vec(&new).unwrap();
        assert_eq!(applying(&rule, Some(&again)).unwrap(), None);
        // No file yet.
        assert_eq!(text(applying(&rule, None).unwrap())["model"], "opus");
        assert!(applying(&rule, Some(b"[1]")).is_err());
    }

    #[test]
    fn installs_and_removes_only_its_own_hook() {
        let old = br#"{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"my-hook"}]}]}}"#;
        let installed = setting_hook(true, "C:/Apps/aitokenbar.exe", Some(old)).unwrap().unwrap();
        let v = text(Some(installed.clone()));
        let groups = v["hooks"]["UserPromptSubmit"].as_array().unwrap();
        assert_eq!(groups.len(), 2);
        assert_eq!(groups[1]["hooks"][0]["command"], "\"C:/Apps/aitokenbar.exe\" --model-hook");
        // Installing again changes nothing.
        assert_eq!(setting_hook(true, "C:/Apps/aitokenbar.exe", Some(&installed)).unwrap(), None);
        let removed = text(setting_hook(false, "x", Some(&installed)).unwrap());
        assert_eq!(removed["hooks"]["UserPromptSubmit"].as_array().unwrap().len(), 1);
        assert_eq!(removed["hooks"]["UserPromptSubmit"][0]["hooks"][0]["command"], "my-hook");
        // Ours was the only hook: the whole key goes.
        let only = setting_hook(true, "x", None).unwrap().unwrap();
        assert_eq!(text(setting_hook(false, "x", Some(&only)).unwrap()), json!({}));
        assert_eq!(setting_hook(false, "x", None).unwrap(), None);
    }

    #[test]
    fn reminds_an_open_session_once_per_change() {
        let mut sessions = HashMap::new();
        let state = State { model: "opus".into(), effort: "low".into(), percent: 62, changed: 100.0 };
        // A session that starts after the change already has the new settings.
        assert_eq!(hook_reply("new", Some(&state), &mut sessions, 200.0), None);
        assert_eq!(hook_reply("new", Some(&state), &mut sessions, 210.0), None);
        // A session that was open before the change is told once.
        sessions.insert("open".into(), vec![50.0, 0.0]);
        let reply = hook_reply("open", Some(&state), &mut sessions, 220.0).unwrap();
        assert!(reply.contains("/model opus") && reply.contains("62%"));
        assert_eq!(hook_reply("open", Some(&state), &mut sessions, 230.0), None);
        let later = State { changed: 300.0, ..state };
        assert!(hook_reply("open", Some(&later), &mut sessions, 310.0).is_some());
        assert_eq!(hook_reply("fresh", None, &mut sessions, 1.0), None);
        assert_eq!(sessions["fresh"], vec![1.0, 0.0]);
    }

    #[test]
    fn rewrite_backs_up_once_and_reports_changes() {
        let dir = std::env::temp_dir().join(format!("aitb-rules-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("settings.json");
        std::fs::write(&path, br#"{"model":"fable"}"#).unwrap();
        let rule = Rule { threshold: 0, model: "opus".into(), effort: "low".into() };
        assert!(rewrite(&path, |d| applying(&rule, d)).unwrap());
        assert!(!rewrite(&path, |d| applying(&rule, d)).unwrap());
        assert_eq!(std::fs::read(dir.join("settings.json.aitokenbar-backup")).unwrap(), br#"{"model":"fable"}"#);
        assert!(String::from_utf8(std::fs::read(&path).unwrap()).unwrap().ends_with("}\n"));
        let _ = std::fs::remove_dir_all(dir);
    }
}
