//! Keeps the PC awake: while on, Windows does not go to sleep when idle, so long-running AI command-line
//! jobs keep going. The system lets go by itself when the app quits. Closing a laptop's lid or choosing
//! "Sleep" by hand still puts it to sleep (unless "stay awake with the lid closed" is on, see `lid`).
use std::collections::HashMap;
use std::sync::mpsc::{channel, Sender};

pub const MODE_WORKING: &str = "working";

/// How often the AI tools are sampled, and how long the PC stays awake after the last activity (seconds).
pub const SAMPLE_INTERVAL: u64 = 20;
pub const GRACE: f64 = 120.0;
/// The CPU share a process needs to count as "working". An idle session uses about 0.25%,
/// one that is producing a reply or waiting for a tool (spinner turning) about 2.5%.
pub const BUSY_SHARE: f64 = 0.01;

/// The command-line tools that are watched (the name of the program, or of the script it runs).
pub fn ai_tools() -> Vec<String> {
    // For testing: AITOKENBAR_DEBUG_TOOLS=name1,name2 replaces the watched names.
    match std::env::var("AITOKENBAR_DEBUG_TOOLS") {
        Ok(custom) => custom.split(',').map(str::to_string).collect(),
        Err(_) => ["claude", "codex", "gemini", "qwen", "opencode", "copilot", "ollama"].map(String::from).to_vec(),
    }
}

/// Should the request be held: never when off; in "working" mode only while AI is working.
pub fn should_hold(enabled: bool, mode: &str, working: bool) -> bool {
    enabled && (mode != MODE_WORKING || working)
}

fn base_name(word: &str) -> String {
    let name = word.rsplit(['/', '\\']).next().unwrap_or("").to_lowercase();
    for ending in [".exe", ".cmd", ".js", ".mjs", ".cjs"] {
        if let Some(stripped) = name.strip_suffix(ending) {
            return stripped.to_string();
        }
    }
    name
}

/// Does the process belong to an AI tool? Looks at the program and, when that is an interpreter
/// (node, bun…), at the script's name: "claude.exe", "node C:\…\gemini.js".
pub fn is_ai_tool(program: &str, args: &[String], tools: &[String]) -> bool {
    let first = base_name(program);
    if tools.contains(&first) {
        return true;
    }
    if !["node", "bun", "deno"].contains(&first.as_str()) {
        return false;
    }
    // The script is the first argument that is not an option.
    args.iter().find(|a| !a.starts_with('-')).is_some_and(|script| tools.contains(&base_name(script)))
}

/// Is there an AI process whose CPU share between two samples passes the threshold?
/// The maps hold CPU seconds per process id.
pub fn any_busy(previous: &HashMap<u32, f64>, current: &HashMap<u32, f64>, interval: f64) -> bool {
    interval > 0.0 && current.iter().any(|(pid, cpu)| previous.get(pid).is_some_and(|before| (cpu - before) / interval >= BUSY_SHARE))
}

/// Watches the CPU time of the AI tools' processes.
pub struct Monitor {
    system: Option<sysinfo::System>,
    last: Option<(f64, HashMap<u32, f64>)>,
    last_busy: Option<f64>,
    tools: Vec<String>,
}

impl Default for Monitor {
    fn default() -> Self {
        Monitor { system: sysinfo::System::new().ok(), last: None, last_busy: None, tools: ai_tools() }
    }
}

impl Monitor {
    /// Has a sample to compare the next one with.
    pub fn primed(&self) -> bool {
        self.last.is_some()
    }

    /// Forgets what it saw, so the next sample starts over.
    pub fn reset(&mut self) {
        (self.last, self.last_busy) = (None, None);
    }

    fn cpu(&mut self) -> HashMap<u32, f64> {
        use sysinfo::{ProcessRefreshKind, ProcessesToUpdate, UpdateKind};
        let Some(system) = &mut self.system else { return HashMap::new() };
        system.refresh_processes_specifics(ProcessesToUpdate::All, true, ProcessRefreshKind::nothing().with_cpu().with_cmd(UpdateKind::OnlyIfNotSet));
        system
            .processes()
            .iter()
            .filter_map(|(pid, process)| {
                let cmd: Vec<String> = process.cmd().iter().map(|a| a.to_string_lossy().into_owned()).collect();
                let program = cmd.first().cloned().unwrap_or_else(|| process.name().to_string_lossy().into_owned());
                let args = cmd.get(1..).unwrap_or_default();
                (is_ai_tool(&program, args, &self.tools) || is_ai_tool(&process.name().to_string_lossy(), args, &self.tools))
                    .then(|| (pid.as_u32(), process.accumulated_cpu_time() as f64 / 1000.0))
            })
            .collect()
    }

    /// Takes a sample. Returns whether an AI tool is working (was busy within the last two minutes).
    pub fn sample(&mut self, now: f64) -> bool {
        let cpu = self.cpu();
        if let Some((at, previous)) = &self.last {
            if any_busy(previous, &cpu, now - at) {
                self.last_busy = Some(now);
            }
        }
        self.last = Some((now, cpu));
        self.last_busy.is_some_and(|t| now - t < GRACE)
    }
}

/// Holds the "stay awake" request. On Windows the request belongs to the thread that made it, so one
/// thread makes and drops it for the whole life of the app.
pub struct Holder {
    tx: Sender<Option<bool>>,
}

impl Default for Holder {
    fn default() -> Self {
        let (tx, rx) = channel::<Option<bool>>();
        std::thread::spawn(move || {
            #[cfg(target_os = "macos")]
            let mut child: Option<std::process::Child> = None;
            // Ends when the app does (the sender is dropped); the system then lets go by itself.
            for want in rx {
                #[cfg(windows)]
                {
                    #[link(name = "kernel32")]
                    extern "system" {
                        fn SetThreadExecutionState(flags: u32) -> u32;
                    }
                    const CONTINUOUS: u32 = 0x8000_0000;
                    const SYSTEM_REQUIRED: u32 = 0x0000_0001;
                    const DISPLAY_REQUIRED: u32 = 0x0000_0002;
                    let flags = match want {
                        None => CONTINUOUS,
                        Some(false) => CONTINUOUS | SYSTEM_REQUIRED,
                        Some(true) => CONTINUOUS | SYSTEM_REQUIRED | DISPLAY_REQUIRED,
                    };
                    // SAFETY: a plain Win32 call that takes flags and has no other requirements.
                    unsafe { SetThreadExecutionState(flags) };
                }
                // The development build on a Mac uses the system's own `caffeinate`.
                #[cfg(target_os = "macos")]
                {
                    if let Some(mut c) = child.take() {
                        let _ = c.kill();
                        let _ = c.wait();
                    }
                    if let Some(display) = want {
                        let pid = std::process::id().to_string();
                        child = std::process::Command::new("/usr/bin/caffeinate").args([if display { "-di" } else { "-i" }, "-w", &pid]).spawn().ok();
                    }
                }
                #[cfg(not(any(windows, target_os = "macos")))]
                let _ = want;
            }
        });
        Holder { tx }
    }
}

impl Holder {
    /// None: let go. Some(display): stay awake, and keep the display on too when `display`.
    pub fn set(&self, want: Option<bool>) {
        let _ = self.tx.send(want);
    }
}

/// "Stay awake with the lid closed": the lid-close action of the active power plan is set to "do nothing"
/// (mains and battery) and put back when turned off. This is a system setting: it stays after the app quits.
pub mod lid {
    /// The `powercfg /query` output ends its setting with two indexes: mains, then battery.
    /// The labels are translated by Windows, the hexadecimal numbers are not.
    #[cfg_attr(not(windows), allow(dead_code))]
    pub fn parse_indexes(output: &str) -> Option<(u32, u32)> {
        let found: Vec<u32> = output
            .split_whitespace()
            .filter_map(|word| word.strip_prefix("0x"))
            .filter(|hex| hex.len() == 8)
            .filter_map(|hex| u32::from_str_radix(hex, 16).ok())
            .collect();
        match found.as_slice() {
            [.., ac, dc] => Some((*ac, *dc)),
            _ => None,
        }
    }

    #[cfg(windows)]
    fn powercfg(args: &[&str]) -> Result<String, String> {
        let out = crate::proc::quiet("powercfg").args(args).output().map_err(|e| e.to_string())?;
        if !out.status.success() {
            return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
        }
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    }

    /// The current lid-close actions (mains, battery); 0 = do nothing. None on a PC without a lid setting.
    #[cfg(windows)]
    pub fn current() -> Option<(u32, u32)> {
        parse_indexes(&powercfg(&["/query", "SCHEME_CURRENT", "SUB_BUTTONS", "LIDACTION"]).ok()?)
    }

    #[cfg(not(windows))]
    pub fn current() -> Option<(u32, u32)> {
        None
    }

    #[cfg(windows)]
    pub fn set(actions: (u32, u32)) -> Result<(), String> {
        powercfg(&["/setacvalueindex", "SCHEME_CURRENT", "SUB_BUTTONS", "LIDACTION", &actions.0.to_string()])?;
        powercfg(&["/setdcvalueindex", "SCHEME_CURRENT", "SUB_BUTTONS", "LIDACTION", &actions.1.to_string()])?;
        powercfg(&["/setactive", "SCHEME_CURRENT"]).map(|_| ())
    }

    #[cfg(not(windows))]
    pub fn set(_actions: (u32, u32)) -> Result<(), String> {
        Err("Only on Windows.".into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recognises_ai_tools_and_scripts_run_by_node() {
        let tools = ["claude", "gemini"].map(String::from).to_vec();
        assert!(is_ai_tool("C:\\Users\\me\\.local\\bin\\claude.exe", &[], &tools));
        assert!(is_ai_tool("/opt/homebrew/bin/claude", &[], &tools));
        assert!(is_ai_tool("node.exe", &["--no-warnings".into(), "C:\\npm\\node_modules\\gemini\\gemini.js".into()], &tools));
        assert!(!is_ai_tool("node", &["server.js".into()], &tools));
        assert!(!is_ai_tool("notepad.exe", &["claude".into()], &tools));
    }

    #[test]
    fn busy_means_a_cpu_share_over_the_threshold() {
        let before = HashMap::from([(1, 10.0), (2, 5.0)]);
        assert!(any_busy(&before, &HashMap::from([(1, 10.5), (2, 5.0)]), 20.0));
        assert!(!any_busy(&before, &HashMap::from([(1, 10.05), (2, 5.0)]), 20.0));
        // A process that was not there before cannot be judged yet.
        assert!(!any_busy(&before, &HashMap::from([(3, 99.0)]), 20.0));
        assert!(!any_busy(&before, &HashMap::from([(1, 99.0)]), 0.0));
    }

    #[test]
    fn holds_only_when_wanted() {
        assert!(should_hold(true, "always", false));
        assert!(!should_hold(true, MODE_WORKING, false));
        assert!(should_hold(true, MODE_WORKING, true));
        assert!(!should_hold(false, "always", true));
    }

    #[test]
    fn reads_the_lid_actions_whatever_the_language() {
        let english = "Power Setting GUID: 5ca83367-6e45-459f-a27b-476b1d01c936  (Lid close action)\n      Possible Setting Index: 000\n    Current AC Power Setting Index: 0x00000001\n    Current DC Power Setting Index: 0x00000002\n";
        assert_eq!(lid::parse_indexes(english), Some((1, 2)));
        let turkish = "    Geçerli AC Güç Ayarı Dizini: 0x00000000\n    Geçerli DC Güç Ayarı Dizini: 0x00000001\n";
        assert_eq!(lid::parse_indexes(turkish), Some((0, 1)));
        assert_eq!(lid::parse_indexes("nothing here"), None);
    }
}
