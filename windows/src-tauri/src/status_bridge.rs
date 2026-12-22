//! A second source for the Claude limits: the `rate_limits` data Claude Code hands to its status line command.
//!
//! After every reply Claude Code runs the status line command and gives it a JSON; for subscribers it holds
//! `rate_limits.five_hour` and `rate_limits.seven_day` (`used_percentage`, `resets_at`)
//! (https://code.claude.com/docs/en/statusline). With the bridge installed the command is this app itself
//! (`aitokenbar --statusline`): it writes the data to a small file, runs the user's previous status line
//! command (if any) unchanged and, if wanted, adds the limits to the line.
//! On this path the session token is not touched and no network request is made.
use crate::model_rules::{object, rewrite, serialize, settings_path};
use crate::plan::{PlanUsage, Window as PlanWindow};
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::path::{Path, PathBuf};

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Window {
    /// 0…100 (more when the limit is exceeded).
    pub used: f64,
    /// The reset moment (Unix seconds).
    pub resets_at: f64,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    pub five_hour: Option<Window>,
    pub week: Option<Window>,
    /// When the data last came from Claude Code (Unix seconds).
    pub updated: f64,
}

pub fn snapshot_path() -> Option<PathBuf> {
    crate::settings::app_file("statusline.json")
}

fn previous_path() -> Option<PathBuf> {
    crate::settings::app_file("statusline-previous.json")
}

/// Reset moments this close together are the same window.
const SAME_WINDOW: f64 = 300.0;
/// While the old value is this fresh, a lower value for the same window is ignored: sessions open side by
/// side each report the (slightly old) percentage of their own last reply; the number must not jump back and forth.
const SETTLE: f64 = 600.0;

fn window(v: Option<&Value>) -> Option<Window> {
    let d = v?.as_object()?;
    Some(Window { used: d.get("used_percentage")?.as_f64()?, resets_at: d.get("resets_at")?.as_f64()? })
}

/// Merges the status line input with the record at hand. None when the input holds no limit data (the record
/// stays): the data comes only for subscribers, and only after a session's first reply.
pub fn merged(old: Option<&Snapshot>, input: &Value, now: f64) -> Option<Snapshot> {
    let limits = input.get("rate_limits")?.as_object()?;
    let (five, week) = (window(limits.get("five_hour")), window(limits.get("seven_day")));
    if five.is_none() && week.is_none() {
        return None;
    }
    let recent = old.is_some_and(|o| now - o.updated < SETTLE);
    let pick = |o: Option<Window>, n: Option<Window>| -> Option<Window> {
        let Some(n) = n else { return o };
        let Some(o) = o.filter(|_| recent) else { return Some(n) };
        if (n.resets_at - o.resets_at).abs() < SAME_WINDOW {
            return Some(Window { used: o.used.max(n.used), resets_at: n.resets_at });
        }
        Some(if n.resets_at > o.resets_at { n } else { o })
    };
    Some(Snapshot { five_hour: pick(old.and_then(|o| o.five_hour), five), week: pick(old.and_then(|o| o.week), week), updated: now })
}

/// Turns the record into the limit view. A window whose reset moment has passed is over: 0%, no reset time.
pub fn plan_usage(s: &Snapshot, now: f64) -> PlanUsage {
    let window = |w: Option<Window>| match w.filter(|w| w.resets_at > now) {
        Some(w) => PlanWindow { fraction: w.used / 100.0, resets_at: DateTime::<Utc>::from_timestamp(w.resets_at as i64, 0) },
        None => PlanWindow { fraction: 0.0, resets_at: None },
    };
    PlanUsage { five_hour: window(s.five_hour), week: window(s.week), models: Vec::new() }
}

pub fn read_snapshot(path: &Path) -> Option<Snapshot> {
    serde_json::from_slice(&std::fs::read(path).ok()?).ok()
}

// MARK: The status line command

/// The short text added to Claude Code's status line: "5 Hours 42% · Week 63%". None without an active window.
pub fn line(s: &Snapshot, now: f64) -> Option<String> {
    let part = |w: Option<Window>, minutes: i64| {
        let w = w.filter(|w| w.resets_at > now)?;
        Some(format!("{} {}%", crate::i18n::t(&crate::provider::window_title(minutes)), (w.used.round() as i64)))
    };
    let parts: Vec<String> = [part(s.five_hour, 300), part(s.week, 10080)].into_iter().flatten().collect();
    (!parts.is_empty()).then(|| parts.join(" · "))
}

/// Joins the output of the user's previous command with our text: ours goes at the end of the first line.
pub fn compose(previous: Option<&str>, ours: Option<&str>) -> String {
    let prev = previous.unwrap_or("").trim_matches(['\n', '\r']);
    let Some(ours) = ours.filter(|o| !o.is_empty()) else { return prev.to_string() };
    if prev.is_empty() {
        return ours.to_string();
    }
    let mut lines: Vec<String> = prev.split('\n').map(str::to_string).collect();
    let first = lines[0].trim_end_matches('\r').to_string();
    lines[0] = format!("{first}  {ours}");
    lines.join("\n")
}

/// `aitokenbar --statusline`: Claude Code calls it after every reply. It never fails; at worst it prints an empty line.
pub fn run() {
    use std::io::Read;
    let mut input = Vec::new();
    let _ = std::io::stdin().read_to_end(&mut input);
    let json: Value = serde_json::from_slice(&input).unwrap_or(Value::Null);
    let now = Utc::now().timestamp_millis() as f64 / 1000.0;
    let path = snapshot_path();
    let mut snapshot = path.as_deref().and_then(read_snapshot);
    if let Some(new) = merged(snapshot.as_ref(), &json, now) {
        if let (Some(path), Ok(data)) = (&path, serde_json::to_vec(&new)) {
            let _ = crate::settings::write_atomic(path, &data);
        }
        snapshot = Some(new);
    }
    let previous = previous_path().and_then(|p| previous_command(&p)).and_then(|c| run_previous(&c, &input));
    let settings = crate::settings::Settings::load();
    crate::i18n::set(&settings.language);
    let ours = if settings.statusline_show_limits { snapshot.as_ref().and_then(|s| line(s, now)) } else { None };
    println!("{}", compose(previous.as_deref(), ours.as_deref()));
}

/// The status line command the bridge took the place of (if any).
pub fn previous_command(path: &Path) -> Option<String> {
    let entry: Value = serde_json::from_slice(&std::fs::read(path).ok()?).ok()?;
    entry.get("command")?.as_str().filter(|c| !c.is_empty()).map(str::to_string)
}

/// Runs the previous command with the same input and returns its output, in a shell like Claude Code does:
/// Git Bash when it is there (Claude Code on Windows uses it), otherwise cmd.
fn run_previous(command: &str, input: &[u8]) -> Option<String> {
    use std::io::{Read, Write};
    use std::process::Stdio;
    let mut shell = if cfg!(windows) {
        let bash = std::env::var_os("CLAUDE_CODE_GIT_BASH_PATH").map(PathBuf::from).filter(|p| p.exists());
        match bash {
            Some(bash) => {
                let mut c = crate::proc::quiet(bash);
                c.args(["-c", command]);
                c
            }
            None => {
                let mut c = crate::proc::quiet("cmd");
                c.args(["/C", command]);
                c
            }
        }
    } else {
        let mut c = std::process::Command::new("/bin/sh");
        c.args(["-c", command]);
        c
    };
    let mut child = shell.stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().ok()?;
    let mut stdin = child.stdin.take()?;
    let data = input.to_vec();
    // Written on its own thread: a command that never reads its input must not block this one.
    std::thread::spawn(move || {
        let _ = stdin.write_all(&data);
    });
    let mut stdout = child.stdout.take()?;
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || {
        let mut out = Vec::new();
        let _ = stdout.read_to_end(&mut out);
        let _ = tx.send(out);
    });
    let out = rx.recv_timeout(std::time::Duration::from_secs(5)).ok();
    if out.is_none() {
        let _ = child.kill();
    }
    let _ = child.wait();
    out.map(|o| String::from_utf8_lossy(&o).into_owned())
}

// MARK: Installing (statusLine in ~/.claude/settings.json)

pub fn command(executable: &str) -> String {
    format!("\"{executable}\" --statusline")
}

pub fn is_ours(entry: Option<&Value>) -> bool {
    entry.and_then(|e| e.get("command")?.as_str()).is_some_and(|c| c.ends_with("--statusline") && c.to_lowercase().contains("aitokenbar"))
}

/// What happens to the user's entry that the bridge replaces.
#[derive(Debug, PartialEq)]
pub enum Previous {
    /// The bridge was already installed: the stored entry stays as it is.
    Keep,
    /// The user had no status line.
    None,
    /// The user's entry (JSON); it is stored and put back on removal.
    Entry(Vec<u8>),
}

/// Works the bridge into the settings file. The first value is the new content (None when nothing changes). Other keys are left alone.
pub fn installing(executable: &str, data: Option<&[u8]>) -> Result<(Option<Vec<u8>>, Previous), String> {
    let mut root = object(data)?;
    let current = root.get("statusLine").cloned();
    let ours = command(executable);
    if is_ours(current.as_ref()) {
        let mut entry = current.unwrap_or(Value::Null);
        if entry.get("command").and_then(Value::as_str) == Some(&ours) {
            return Ok((None, Previous::Keep));
        }
        entry["command"] = json!(ours); // the app has moved: only the path is updated
        root.insert("statusLine".into(), entry);
        return Ok((Some(serialize(root)?), Previous::Keep));
    }
    let mut entry = json!({ "type": "command", "command": ours });
    if let Some(padding) = current.as_ref().and_then(|c| c.get("padding")) {
        entry["padding"] = padding.clone();
    }
    root.insert("statusLine".into(), entry);
    let previous = match current.filter(Value::is_object) {
        Some(c) => Previous::Entry(serde_json::to_vec(&c).map_err(|e| e.to_string())?),
        None => Previous::None,
    };
    Ok((Some(serialize(root)?), previous))
}

/// Removes the bridge: the stored user entry is put back, or the key is deleted.
/// When the status line is not ours (the user changed it since) nothing is touched and None comes back.
pub fn removing(data: Option<&[u8]>, previous: Option<&[u8]>) -> Result<Option<Vec<u8>>, String> {
    let mut root = object(data)?;
    if !is_ours(root.get("statusLine")) {
        return Ok(None);
    }
    match previous.and_then(|p| serde_json::from_slice::<Value>(p).ok()).filter(Value::is_object) {
        Some(entry) => root.insert("statusLine".into(), entry),
        None => root.remove("statusLine"),
    };
    serialize(root).map(Some)
}

/// Is the bridge installed right now? (The settings file is only read.)
pub fn installed() -> bool {
    std::fs::read(settings_path()).ok().and_then(|d| object(Some(&d)).ok()).is_some_and(|root| is_ours(root.get("statusLine")))
}

/// The bridge command holds this app's path. From a temporary folder (a download run in place, an unpacked
/// archive) the command would stop working later, so the bridge is not installed from there.
pub fn is_stable_location(executable: &str, temp: &str) -> bool {
    let (exe, temp) = (executable.replace('\\', "/").to_lowercase(), temp.replace('\\', "/").to_lowercase());
    let temp = temp.trim_end_matches('/');
    temp.is_empty() || !exe.starts_with(&format!("{temp}/"))
}

pub fn stable_location() -> bool {
    // A development build sits in the build folder: that path does not last, and on a Mac it would take
    // over the Mac app's own bridge.
    !cfg!(debug_assertions) && crate::proc::own_path().is_some_and(|exe| is_stable_location(&exe, &std::env::temp_dir().to_string_lossy()))
}

/// Installs the bridge (or updates its path when the app has moved). A backup of the settings file is made before the first change.
pub fn install_at(settings: &Path, previous_file: &Path, executable: &str) -> Result<(), String> {
    // The replaced entry is stored first; the settings file changes after that.
    match installing(executable, std::fs::read(settings).ok().as_deref())?.1 {
        Previous::Keep => {}
        Previous::None => {
            let _ = std::fs::remove_file(previous_file);
        }
        Previous::Entry(data) => crate::settings::write_atomic(previous_file, &data).map_err(|e| e.to_string())?,
    }
    rewrite(settings, |data| installing(executable, data).map(|r| r.0)).map(|_| ())
}

pub fn uninstall_at(settings: &Path, previous_file: &Path) -> Result<(), String> {
    let previous = std::fs::read(previous_file).ok();
    if rewrite(settings, |data| removing(data, previous.as_deref()))? {
        let _ = std::fs::remove_file(previous_file);
    }
    Ok(())
}

pub fn install() -> Result<(), String> {
    let (Some(exe), Some(previous)) = (crate::proc::own_path(), previous_path()) else { return Err("no app folder".into()) };
    install_at(&settings_path(), &previous, &exe)
}

pub fn uninstall() -> Result<(), String> {
    let Some(previous) = previous_path() else { return Err("no app folder".into()) };
    uninstall_at(&settings_path(), &previous)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn input(five: f64, reset: f64) -> Value {
        json!({ "rate_limits": { "five_hour": { "used_percentage": five, "resets_at": reset }, "seven_day": { "used_percentage": 63.0, "resets_at": 900_000.0 } } })
    }

    #[test]
    fn merges_side_by_side_sessions_without_jumping_back() {
        assert_eq!(merged(None, &json!({ "model": "opus" }), 10.0), None);
        let first = merged(None, &input(42.0, 20_000.0), 1000.0).unwrap();
        assert_eq!(first.five_hour, Some(Window { used: 42.0, resets_at: 20_000.0 }));
        // Another session reports an older, lower value shortly after: the higher one stays.
        let second = merged(Some(&first), &input(40.0, 20_010.0), 1100.0).unwrap();
        assert_eq!(second.five_hour.unwrap().used, 42.0);
        // Once the record is old, the new value is taken as it is.
        let later = merged(Some(&first), &input(40.0, 20_000.0), 5000.0).unwrap();
        assert_eq!(later.five_hour.unwrap().used, 40.0);
        // A new window replaces the old one.
        let next = merged(Some(&first), &input(3.0, 38_000.0), 1200.0).unwrap();
        assert_eq!(next.five_hour, Some(Window { used: 3.0, resets_at: 38_000.0 }));
    }

    #[test]
    fn a_window_past_its_reset_is_empty() {
        let s = merged(None, &input(42.0, 20_000.0), 1000.0).unwrap();
        let live = plan_usage(&s, 1000.0);
        assert_eq!(live.five_hour.fraction, 0.42);
        assert!(live.five_hour.resets_at.is_some());
        let over = plan_usage(&s, 30_000.0);
        assert_eq!(over.five_hour, PlanWindow { fraction: 0.0, resets_at: None });
        assert_eq!(over.week.fraction, 0.63);
        assert_eq!(line(&s, 1000.0).as_deref(), Some("5 Hours 42% · Week 63%"));
        assert_eq!(line(&s, 30_000.0).as_deref(), Some("Week 63%"));
        assert_eq!(line(&s, 950_000.0), None);
    }

    #[test]
    fn our_text_goes_at_the_end_of_the_first_line() {
        assert_eq!(compose(Some("main ✓\nline 2\n"), Some("5 Hours 42%")), "main ✓  5 Hours 42%\nline 2");
        assert_eq!(compose(None, Some("5 Hours 42%")), "5 Hours 42%");
        assert_eq!(compose(Some("main\n"), None), "main");
        assert_eq!(compose(None, None), "");
    }

    #[test]
    fn install_keeps_the_users_status_line_and_uninstall_restores_it() {
        let dir = std::env::temp_dir().join(format!("aitb-bridge-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let (settings, previous) = (dir.join("settings.json"), dir.join("previous.json"));
        std::fs::write(&settings, br#"{"theme":"dark","statusLine":{"type":"command","command":"my-line.sh","padding":2}}"#).unwrap();

        install_at(&settings, &previous, "C:/Apps/AI Token Bar/aitokenbar.exe").unwrap();
        let v: Value = serde_json::from_slice(&std::fs::read(&settings).unwrap()).unwrap();
        assert_eq!(v["statusLine"]["command"], "\"C:/Apps/AI Token Bar/aitokenbar.exe\" --statusline");
        assert_eq!((v["statusLine"]["padding"].as_i64(), v["theme"].as_str()), (Some(2), Some("dark")));
        assert_eq!(previous_command(&previous).as_deref(), Some("my-line.sh"));

        // The app moved: only the path changes, the stored entry stays.
        install_at(&settings, &previous, "D:/aitokenbar.exe").unwrap();
        assert_eq!(previous_command(&previous).as_deref(), Some("my-line.sh"));

        uninstall_at(&settings, &previous).unwrap();
        let v: Value = serde_json::from_slice(&std::fs::read(&settings).unwrap()).unwrap();
        assert_eq!(v["statusLine"], json!({ "type": "command", "command": "my-line.sh", "padding": 2 }));
        assert!(!previous.exists());
        // Not ours any more: removing again touches nothing.
        assert_eq!(removing(std::fs::read(&settings).ok().as_deref(), None).unwrap(), None);
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn without_a_previous_status_line_the_key_is_removed_again() {
        let (new, previous) = installing("C:/aitokenbar.exe", None).unwrap();
        assert_eq!(previous, Previous::None);
        assert_eq!(removing(new.as_deref(), None).unwrap().unwrap(), b"{}\n");
        assert!(is_stable_location("C:/Program Files/AI Token Bar/aitokenbar.exe", "C:\\Users\\me\\AppData\\Local\\Temp\\"));
        assert!(!is_stable_location("C:\\Users\\me\\AppData\\Local\\Temp\\x\\aitokenbar.exe", "C:\\Users\\me\\AppData\\Local\\Temp\\"));
    }
}
