//! When the 5-hour window is over, sends Claude Code a short message to start the next one.
//! The window starts with the first message, so its clock starts running early.
//! The message goes out through the user's own `claude` command (their own session); the app never touches the token.
use std::path::PathBuf;
use std::process::Stdio;
use std::time::{Duration, Instant};

pub const DEFAULT_MESSAGE: &str = "merhaba";
/// The shortest time between attempts (against an error loop), seconds.
pub const MIN_INTERVAL: f64 = 15.0 * 60.0;

/// A tray app's PATH can be narrow; look in the usual install places first.
pub fn claude_path() -> Option<PathBuf> {
    let home = crate::provider::home();
    let mut places = vec![];
    if cfg!(windows) {
        places.push(home.join(".local").join("bin").join("claude.exe"));
        if let Some(roaming) = dirs::config_dir() {
            places.push(roaming.join("npm").join("claude.cmd"));
        }
    } else {
        places.extend([home.join(".local/bin/claude"), home.join(".claude/local/claude"), "/opt/homebrew/bin/claude".into(), "/usr/local/bin/claude".into()]);
    }
    places.into_iter().find(|p| p.is_file())
}

/// Runs `claude -p <message> --model haiku`. The message is passed as its own argument, never through a shell. Blocks.
pub fn send(message: &str) -> Result<(), String> {
    let text = message.trim();
    let text = if text.is_empty() { DEFAULT_MESSAGE } else { text };
    let dir = std::env::temp_dir().join("AITokenBar-ping");
    let _ = std::fs::create_dir_all(&dir);
    // The cheapest model is enough: the only goal is to start the window.
    let program = claude_path().unwrap_or_else(|| PathBuf::from("claude"));
    let mut child = crate::proc::quiet(&program)
        .args(["-p", text, "--model", "haiku"])
        .current_dir(&dir)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| if e.kind() == std::io::ErrorKind::NotFound { crate::i18n::t("claude command not found.") } else { e.to_string() })?;
    let started = Instant::now();
    let status = loop {
        match child.try_wait().map_err(|e| e.to_string())? {
            Some(status) => break status,
            None if started.elapsed() > Duration::from_secs(120) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(crate::i18n::tf("claude failed ({0}). {1}", &["timeout", ""]));
            }
            None => std::thread::sleep(Duration::from_millis(200)),
        }
    };
    if status.success() {
        return Ok(());
    }
    let mut tail = String::new();
    if let Some(mut err) = child.stderr.take() {
        use std::io::Read;
        let _ = err.read_to_string(&mut tail);
    }
    let tail: String = tail.trim().chars().rev().take(160).collect::<String>().chars().rev().collect();
    Err(crate::i18n::tf("claude failed ({0}). {1}", &[&status.code().unwrap_or(-1).to_string(), &tail]))
}
