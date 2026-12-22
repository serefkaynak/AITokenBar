//! What every source has in common: its identity, what it can deliver and how it fails.
use crate::model::UsageRecord;
use crate::plan::ModelWindow;
use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum ProviderId {
    ClaudeCode,
    Anthropic,
    Openai,
    Cursor,
    Codex,
    Chatgpt,
    Copilot,
    Gemini,
    Qwen,
    Opencode,
    Deepseek,
    Openrouter,
    Ollama,
}

impl ProviderId {
    pub const ALL: [ProviderId; 13] = [
        ProviderId::ClaudeCode,
        ProviderId::Anthropic,
        ProviderId::Openai,
        ProviderId::Cursor,
        ProviderId::Codex,
        ProviderId::Chatgpt,
        ProviderId::Copilot,
        ProviderId::Gemini,
        ProviderId::Qwen,
        ProviderId::Opencode,
        ProviderId::Deepseek,
        ProviderId::Openrouter,
        ProviderId::Ollama,
    ];

    /// The name used in the settings file and the credential store (same as the Mac app's raw values).
    pub fn key(self) -> &'static str {
        match self {
            ProviderId::ClaudeCode => "claudeCode",
            ProviderId::Anthropic => "anthropic",
            ProviderId::Openai => "openai",
            ProviderId::Cursor => "cursor",
            ProviderId::Codex => "codex",
            ProviderId::Chatgpt => "chatgpt",
            ProviderId::Copilot => "copilot",
            ProviderId::Gemini => "gemini",
            ProviderId::Qwen => "qwen",
            ProviderId::Opencode => "opencode",
            ProviderId::Deepseek => "deepseek",
            ProviderId::Openrouter => "openrouter",
            ProviderId::Ollama => "ollama",
        }
    }

    pub fn display_name(self) -> &'static str {
        match self {
            ProviderId::ClaudeCode => "Claude Code",
            ProviderId::Anthropic => "Anthropic API",
            ProviderId::Openai => "OpenAI API",
            ProviderId::Cursor => "Cursor",
            ProviderId::Codex => "ChatGPT (Codex CLI)",
            ProviderId::Chatgpt => "ChatGPT (plan limits)",
            ProviderId::Copilot => "GitHub Copilot",
            ProviderId::Gemini => "Gemini CLI",
            ProviderId::Qwen => "Qwen Code",
            ProviderId::Opencode => "OpenCode",
            ProviderId::Deepseek => "DeepSeek",
            ProviderId::Openrouter => "OpenRouter",
            ProviderId::Ollama => "Ollama (local models)",
        }
    }

    pub fn needs_secret(self) -> bool {
        matches!(self, ProviderId::Anthropic | ProviderId::Openai | ProviderId::Cursor | ProviderId::Deepseek | ProviderId::Openrouter)
    }

    pub fn secret_label(self) -> &'static str {
        match self {
            ProviderId::Openrouter => "API key (sk-or-…)",
            ProviderId::Deepseek => "API key (sk-…)",
            ProviderId::Anthropic => "Admin API key (sk-ant-admin…)",
            ProviderId::Openai => "Admin API key (sk-admin-…)",
            ProviderId::Cursor => "WorkosCursorSessionToken (optional)",
            _ => "",
        }
    }

    pub fn hint(self) -> &'static str {
        match self {
            ProviderId::ClaudeCode => "Reads the JSONL logs under ~/.claude/projects and ~/.config/claude/projects. No key needed. Cost is an estimate from the model price table.",
            ProviderId::Anthropic => "Console → Settings → Admin Keys. Only available for organization accounts. If you use Claude Code with an API key, the same tokens show up here too (and may be counted twice in the total).",
            ProviderId::Openai => "platform.openai.com → Settings → Organization → Admin keys. Tokens come from the Usage API, cost from the Costs API.",
            ProviderId::Cursor => "Leave empty to read the Cursor app's local session (state.vscdb) automatically. If that fails, paste the WorkosCursorSessionToken value from cursor.com → DevTools → Cookies. Unofficial endpoint, may break.",
            ProviderId::Codex => "Reads the Codex CLI session logs under ~/.codex/sessions. No key needed. If you use Codex with your ChatGPT account, the ChatGPT plan limits (5-hour / weekly) from the latest session are shown too.",
            ProviderId::Chatgpt => "Queries your ChatGPT plan's 5-hour and weekly limits live. Codex CLI's session on this PC (~/.codex/auth.json) is read and sent only to chatgpt.com. Unofficial endpoint, may break. The session is not refreshed; if it expires, run Codex once.",
            ProviderId::Copilot => "Queries Copilot's monthly premium request quota live. The editor plugin's session on this PC is read and sent only to api.github.com. Unofficial endpoint, may break.",
            ProviderId::Gemini => "Reads the Gemini CLI session files under ~/.gemini/tmp. No key needed. It only sees Gemini CLI usage; gemini.google.com and Antigravity usage cannot be read.",
            ProviderId::Qwen => "Reads the Qwen Code chat logs under ~/.qwen/projects. No key needed. It only sees Qwen Code usage; chat.qwen.ai usage cannot be read.",
            ProviderId::Opencode => "Opens OpenCode's local database (opencode.db) read-only: token counts per reply and the cost OpenCode calculated. No key needed; message content is not read.",
            ProviderId::Deepseek => "platform.deepseek.com → API keys. DeepSeek offers no token usage query; only the account balance is shown.",
            ProviderId::Openrouter => "openrouter.ai → Settings → Keys. Shows remaining credit and today's spend; OpenRouter gives no token breakdown for a key.",
            ProviderId::Ollama => "Asks the Ollama server on this PC (127.0.0.1:11434): installed models and those currently loaded. Ollama keeps no token counts; if you use a tool like Qwen Code with Ollama, the tokens appear on that tool's row.",
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum ProviderError {
    MissingSecret,
    Http(u16, String),
    NotFound(String),
    Parse(String),
    /// The request never got an answer (offline, refused, timed out).
    Network(String),
}

impl std::fmt::Display for ProviderError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        use crate::i18n::{t, tf};
        match self {
            ProviderError::MissingSecret => write!(f, "{}", t("No key entered (Settings).")),
            ProviderError::Http(code, body) => {
                let hint = match code {
                    401 | 403 => t("Unauthorized — check the key."),
                    429 => t("Rate limited — try again in a moment."),
                    _ => String::new(),
                };
                write!(f, "HTTP {code} {hint} {}", body.chars().take(140).collect::<String>())
            }
            ProviderError::NotFound(s) => write!(f, "{}", t(s)),
            ProviderError::Parse(s) => write!(f, "{}", tf("Could not read the response: {0}", &[&t(s)])),
            ProviderError::Network(s) => write!(f, "{}", tf("Network error: {0}", &[s])),
        }
    }
}

/// What a source can deliver besides token records.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Extras {
    /// Account balance or status text (e.g. "$12.34"), for sources without token usage.
    pub balance: Option<String>,
    /// The balance in dollars when known; for the low-balance warning.
    pub balance_value: Option<f64>,
    /// The source's own plan limits (e.g. ChatGPT 5 hours / week).
    pub limits: Vec<ModelWindow>,
}

/// One source. Everything here blocks (files, HTTP), so it is always called off the UI thread.
pub trait Provider: Send {
    fn fetch(&mut self, since: DateTime<Utc>, secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError>;

    /// Called after `fetch`.
    fn extras(&mut self, _secret: Option<&str>) -> Result<Extras, ProviderError> {
        Ok(Extras::default())
    }
}

/// Row name by window length: "5 Hours", "Week", "Month", "30 days"…
pub fn window_title(minutes: i64) -> String {
    match minutes {
        300 => "5 Hours".into(),
        10080 => "Week".into(),
        40320..=44640 => "Month".into(),
        1440.. => format!("{} days", minutes / 1440),
        _ => format!("{}h", (minutes / 60).max(1)),
    }
}

/// "$12.34"; "<$0.01" for tiny amounts.
pub fn usd(v: f64) -> String {
    if v > 0.0 && v < 0.01 {
        "<$0.01".into()
    } else {
        format!("${v:.2}")
    }
}

/// The user's home folder; every local source lives under it.
pub fn home() -> std::path::PathBuf {
    dirs::home_dir().unwrap_or_default()
}

/// The folder name of a working directory. Logs can come from Windows or from WSL, so both separators count.
pub fn project_name(cwd: &str) -> Option<String> {
    cwd.rsplit(['/', '\\']).find(|part| !part.is_empty()).map(str::to_string)
}

/// A number from loosely typed JSON (missing or not a number = 0; negative = 0).
pub fn num(v: &serde_json::Value, key: &str) -> u64 {
    v.get(key).and_then(|n| n.as_f64()).map(|n| n.max(0.0) as u64).unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn common_windows_get_distinct_readable_names() {
        assert_eq!(window_title(300), "5 Hours");
        assert_eq!(window_title(10080), "Week");
        assert_eq!(window_title(43200), "Month");
        assert_eq!(window_title(2880), "2 days");
        assert_eq!(window_title(180), "3h");
        assert_eq!(window_title(10), "1h");
    }

    #[test]
    fn keys_match_the_serialized_names() {
        for id in ProviderId::ALL {
            assert_eq!(serde_json::to_string(&id).unwrap(), format!("\"{}\"", id.key()));
        }
    }
}
