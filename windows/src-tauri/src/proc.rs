//! Starting other programs without a console window flashing up, and opening pages.
use std::process::Command;

/// A command that shows no console window on Windows.
pub fn quiet(program: impl AsRef<std::ffi::OsStr>) -> Command {
    #[allow(unused_mut)]
    let mut command = Command::new(program);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    command
}

/// Opens a web page in the default browser. Only ever called with addresses written in this code.
pub fn open_url(address: &str) -> Result<(), String> {
    if !address.starts_with("https://") {
        return Err("not a web address".into());
    }
    let mut command = if cfg!(windows) {
        let mut c = quiet("rundll32");
        c.args(["url.dll,FileProtocolHandler", address]);
        c
    } else if cfg!(target_os = "macos") {
        let mut c = Command::new("/usr/bin/open");
        c.arg(address);
        c
    } else {
        let mut c = Command::new("xdg-open");
        c.arg(address);
        c
    };
    command.spawn().map(|_| ()).map_err(|e| e.to_string())
}

/// This program's own path, as written into Claude Code's settings. Forward slashes on Windows,
/// so the same text works in cmd, PowerShell and Git Bash.
pub fn own_path() -> Option<String> {
    let path = std::env::current_exe().ok()?.to_str()?.to_string();
    Some(if cfg!(windows) { path.replace('\\', "/") } else { path })
}
