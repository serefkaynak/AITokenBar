//! The one step that takes the user to the cure when a source cannot deliver data:
//! opening the tool in a terminal, opening the app, or going to the key page.
use crate::i18n::{t, tf};
use crate::provider::ProviderId;

#[derive(Debug, Clone, PartialEq)]
pub enum Fix {
    /// Opens the command-line tool in a terminal; when it is not installed, asks there and installs it on a yes.
    /// `package`: the npm package. `winget`: a winget command usable without npm (if any).
    /// Without `package` the tool is not installed with npm (Ollama). `launch`: what to run once installed (default: `command`).
    Terminal { tool: &'static str, command: &'static str, package: Option<&'static str>, winget: Option<&'static str>, launch: Option<&'static str> },
    /// Opens the app; when it is not installed, goes to its web page.
    App { name: &'static str, fallback: &'static str },
    /// Opens a page in the browser (API key, account setting).
    Url { title: &'static str, address: &'static str },
}

const KEY_PAGE: &str = "Open the key page";

pub fn fix_for(id: ProviderId) -> Fix {
    let terminal = |tool, command, package| Fix::Terminal { tool, command, package: Some(package), winget: None, launch: None };
    match id {
        ProviderId::ClaudeCode => terminal("Claude Code", "claude", "@anthropic-ai/claude-code"),
        ProviderId::Codex | ProviderId::Chatgpt => terminal("Codex", "codex", "@openai/codex"),
        ProviderId::Gemini => terminal("Gemini CLI", "gemini", "@google/gemini-cli"),
        ProviderId::Qwen => terminal("Qwen Code", "qwen", "@qwen-code/qwen-code"),
        ProviderId::Opencode => terminal("OpenCode", "opencode", "opencode-ai"),
        ProviderId::Cursor => Fix::App { name: "Cursor", fallback: "https://cursor.com" },
        ProviderId::Copilot => Fix::Url { title: "Open Copilot settings", address: "https://github.com/settings/copilot" },
        ProviderId::Anthropic => Fix::Url { title: KEY_PAGE, address: "https://console.anthropic.com/settings/admin-keys" },
        ProviderId::Openai => Fix::Url { title: KEY_PAGE, address: "https://platform.openai.com/settings/organization/admin-keys" },
        ProviderId::Deepseek => Fix::Url { title: KEY_PAGE, address: "https://platform.deepseek.com/api_keys" },
        ProviderId::Openrouter => Fix::Url { title: KEY_PAGE, address: "https://openrouter.ai/settings/keys" },
        ProviderId::Ollama => Fix::Terminal { tool: "Ollama", command: "ollama", package: None, winget: Some("winget install Ollama.Ollama"), launch: Some("ollama serve") },
    }
}

impl Fix {
    /// The button's name.
    pub fn label(&self) -> String {
        match self {
            Fix::Terminal { tool, .. } => tf("Open or install {0} in a terminal", &[tool]),
            Fix::App { name, .. } => tf("Open {0}", &[name]),
            Fix::Url { title, .. } => t(title),
        }
    }
}

/// Text that `echo` prints as it is: batch files give meaning to these characters.
fn echo(text: &str) -> String {
    if text.is_empty() {
        return "echo.".into();
    }
    let mut out = String::from("echo ");
    for c in text.chars() {
        match c {
            '%' => out.push_str("%%"),
            '^' | '&' | '|' | '<' | '>' | '(' | ')' | '"' => {
                out.push('^');
                out.push(c);
            }
            _ => out.push(c),
        }
    }
    out
}

/// The batch file that runs in the terminal. When the tool is installed it starts it. Otherwise it shows the
/// install command and asks; only a "y" (or "e") installs, and the tool opens when the installation is done.
pub fn script(tool: &str, command: &str, package: Option<&str>, winget: Option<&str>, launch: Option<&str>) -> String {
    let start = launch.unwrap_or(command);
    let mut lines: Vec<String> = vec![
        "@echo off".into(),
        "chcp 65001 >nul".into(),
        "cd /d \"%USERPROFILE%\"".into(),
        echo(&tf("AI Token Bar picks up the usage on its own once you have run a session in {0}.", &[tool])),
        "echo.".into(),
        format!("where {command} >nul 2>nul"),
        "if not errorlevel 1 goto run".into(),
        "set \"installer=\"".into(),
    ];
    // Choosing the installer: npm when there is an npm package, otherwise (or without npm) winget.
    if let Some(package) = package {
        lines.push("where npm >nul 2>nul".into());
        lines.push(format!("if not errorlevel 1 set \"installer=npm install -g {package}\""));
    }
    if let Some(winget) = winget {
        lines.push("if defined installer goto ask".into());
        lines.push("where winget >nul 2>nul".into());
        lines.push(format!("if not errorlevel 1 set \"installer={winget}\""));
    }
    let unavailable = if package.is_some() {
        t("Installing it needs Node.js 20 or later: https://nodejs.org — after installing, press this button again.")
    } else {
        t("To install: https://ollama.com/download")
    };
    lines.extend([
        "if defined installer goto ask".into(),
        echo(&unavailable),
        "goto end".into(),
        ":ask".into(),
        echo(&tf("{0} is not installed on this PC. Install command:", &[tool])),
        "echo.".into(),
        "echo   %installer%".into(),
        "echo.".into(),
        "set \"reply=n\"".into(),
        format!("set /p \"reply={}\"", t("Install it now? [y/n] ").replace(['%', '"', '^', '&', '|', '<', '>'], "")),
        "if /i \"%reply:~0,1%\"==\"y\" goto install".into(),
        "if /i \"%reply:~0,1%\"==\"e\" goto install".into(),
        echo(&t("Not installed. You can run the command above yourself whenever you like.")),
        "goto end".into(),
        ":install".into(),
        "call %installer%".into(),
        format!("where {command} >nul 2>nul"),
        "if not errorlevel 1 goto run".into(),
        echo(&t("The installation did not complete; see the error above.")),
        "goto end".into(),
        ":run".into(),
        format!("call {start}"),
        ":end".into(),
    ]);
    lines.join("\r\n") + "\r\n"
}

/// Carries out the fix.
pub fn run(id: ProviderId) -> Result<(), String> {
    match fix_for(id) {
        Fix::Url { address, .. } => crate::proc::open_url(address),
        Fix::App { name, fallback } => {
            let installed = dirs::data_local_dir().map(|d| d.join("Programs").join(name.to_lowercase()).join(format!("{name}.exe"))).filter(|p| p.is_file());
            match installed {
                Some(exe) => std::process::Command::new(exe).spawn().map(|_| ()).map_err(|e| e.to_string()),
                None => crate::proc::open_url(fallback),
            }
        }
        Fix::Terminal { tool, command, package, winget, launch } => {
            if !cfg!(windows) {
                return Err("The terminal helper runs only on Windows.".into());
            }
            let file = std::env::temp_dir().join(format!("AITokenBar-{command}.cmd"));
            std::fs::write(&file, script(tool, command, package, winget, launch)).map_err(|e| e.to_string())?;
            // `start` opens a new console window that stays open (`cmd /K`) after the batch file ends.
            crate::proc::quiet("cmd").args(["/C", "start", "AI Token Bar", "cmd", "/K"]).arg(&file).spawn().map(|_| ()).map_err(|e| e.to_string())
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_source_has_a_fix() {
        for id in ProviderId::ALL {
            assert!(!fix_for(id).label().is_empty());
        }
        assert_eq!(fix_for(ProviderId::Openrouter), Fix::Url { title: KEY_PAGE, address: "https://openrouter.ai/settings/keys" });
    }

    #[test]
    fn the_script_installs_only_after_a_yes() {
        let s = script("Claude Code", "claude", Some("@anthropic-ai/claude-code"), None, None);
        assert!(s.contains("where claude >nul 2>nul\r\nif not errorlevel 1 goto run"));
        assert!(s.contains("set \"installer=npm install -g @anthropic-ai/claude-code\""));
        assert!(s.contains("if /i \"%reply:~0,1%\"==\"y\" goto install"));
        assert!(s.ends_with(":run\r\ncall claude\r\n:end\r\n"));
        // Ollama: no npm package, winget instead, and the server is what gets started.
        let o = script("Ollama", "ollama", None, Some("winget install Ollama.Ollama"), Some("ollama serve"));
        assert!(!o.contains("npm") && o.contains("set \"installer=winget install Ollama.Ollama\"") && o.contains("call ollama serve"));
    }

    #[test]
    fn echo_escapes_what_batch_files_would_interpret() {
        assert_eq!(echo("50% done (really) & more"), "echo 50%% done ^(really^) ^& more");
        assert_eq!(echo(""), "echo.");
    }
}
