//! The real usage limits of the Claude plan: the 5-hour window and the 7-day window, the same
//! data as `/usage` in Claude Code. Claude Code's local session token is read and sent only to
//! api.anthropic.com (an unofficial endpoint); it is never written anywhere and never refreshed.
use chrono::{DateTime, Utc};
use serde::Serialize;
use std::path::PathBuf;

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Window {
    /// 0…1 (above 1 when the limit is exceeded)
    pub fraction: f64,
    pub resets_at: Option<DateTime<Utc>>,
}

/// A per-model weekly limit (for example Opus) or the extra-usage row.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct ModelWindow {
    pub name: String,
    pub window: Window,
    /// The window's length in seconds, when known (for the pace projection).
    #[serde(skip)]
    pub length: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanUsage {
    pub five_hour: Window,
    pub week: Window,
    pub models: Vec<ModelWindow>,
}

#[derive(Debug, PartialEq)]
pub enum PlanError {
    /// No credentials anywhere: never signed in to Claude Code.
    Missing,
    /// A record exists but holds no login (for example only MCP sessions) or is broken.
    NoLogin,
    Expired,
    RateLimited,
    Http(u16, String),
    Parse,
    Network(String),
}

impl std::fmt::Display for PlanError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        use crate::i18n::{t, tf};
        match self {
            PlanError::Missing => write!(f, "{}", t("No Claude Code session found. Run `claude` in a terminal and sign in, then refresh.")),
            PlanError::NoLogin => write!(f, "{}", t("A Claude Code record was found but it holds no login. Run `claude` in a terminal and sign in with `/login`.")),
            PlanError::Expired => write!(f, "{}", t("The session has expired. Run Claude Code once; the limits come back on their own.")),
            PlanError::RateLimited => write!(f, "{}", t("Rate limited — the limits will be asked for again later.")),
            PlanError::Http(code, body) => write!(f, "HTTP {code} {}", body.chars().take(140).collect::<String>()),
            PlanError::Parse => write!(f, "{}", tf("Could not read the response: {0}", &[&t("limit data is not in the expected format")])),
            PlanError::Network(e) => write!(f, "{}", tf("Network error: {0}", &[e])),
        }
    }
}

const ENDPOINT: &str = "https://api.anthropic.com/api/oauth/usage";

fn window(v: Option<&serde_json::Value>) -> Option<Window> {
    let d = v?.as_object()?;
    let pct = d.get("utilization")?.as_f64()?;
    let resets_at = d.get("resets_at").and_then(|s| s.as_str()).and_then(crate::dates::parse);
    Some(Window { fraction: pct / 100.0, resets_at })
}

/// Decodes the endpoint's response.
pub fn parse(data: &[u8]) -> Result<PlanUsage, PlanError> {
    let root: serde_json::Value = serde_json::from_slice(data).map_err(|_| PlanError::Parse)?;
    let root = root.as_object().ok_or(PlanError::Parse)?;
    if !root.contains_key("five_hour") && !root.contains_key("seven_day") {
        return Err(PlanError::Parse);
    }
    // With no active window the field can be null: 0%, no reset time.
    let idle = Window { fraction: 0.0, resets_at: None };
    // "seven_day_opus" → "Opus". Only those with a value; non-model fields are skipped.
    const PREFIX: &str = "seven_day_";
    let mut keys: Vec<&String> = root.keys().collect();
    keys.sort();
    let mut models: Vec<ModelWindow> = keys
        .into_iter()
        .filter(|k| k.starts_with(PREFIX) && !k.contains("oauth"))
        .filter_map(|k| {
            let w = window(root.get(k))?;
            let name = k[PREFIX.len()..].split('_').map(capitalized).collect::<Vec<_>>().join(" ");
            Some(ModelWindow { name, window: w, length: None })
        })
        .collect();
    // Extra usage (paid, above the plan limit): a small row when enabled and a percentage is given.
    if let Some(extra) = root.get("extra_usage").and_then(|v| v.as_object()) {
        if extra.get("is_enabled").and_then(|b| b.as_bool()) == Some(true) {
            if let Some(pct) = extra.get("utilization").and_then(|n| n.as_f64()) {
                let resets_at = extra.get("resets_at").and_then(|s| s.as_str()).and_then(crate::dates::parse);
                models.push(ModelWindow { name: "Extra usage".into(), window: Window { fraction: pct / 100.0, resets_at }, length: None });
            }
        }
    }
    Ok(PlanUsage {
        five_hour: window(root.get("five_hour")).unwrap_or_else(|| idle.clone()),
        week: window(root.get("seven_day")).unwrap_or(idle),
        models,
    })
}

fn capitalized(part: &str) -> String {
    let mut chars = part.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().collect::<String>() + &chars.as_str().to_lowercase(),
        None => String::new(),
    }
}

/// The access token in a credentials record; None when it is broken or holds no login.
pub fn token_in(data: &[u8]) -> Option<String> {
    let root: serde_json::Value = serde_json::from_slice(data).ok()?;
    let token = root.get("claudeAiOauth")?.get("accessToken")?.as_str()?;
    (!token.is_empty()).then(|| token.to_string())
}

fn credential_files() -> Vec<PathBuf> {
    crate::claude_code::config_dirs().into_iter().map(|d| d.join(".credentials.json")).collect()
}

/// On Windows (and Linux) Claude Code keeps its session in `~/.claude/.credentials.json`.
/// On macOS it lives in the Keychain; there it is read with the `security` tool, as the Mac app does,
/// so this code can be tried on a Mac during development.
fn read_token() -> Result<String, PlanError> {
    let mut found_record = false;
    for file in credential_files() {
        if let Ok(data) = std::fs::read(&file) {
            found_record = true;
            if let Some(token) = token_in(&data) {
                return Ok(token);
            }
        }
    }
    #[cfg(target_os = "macos")]
    if let Ok(out) = std::process::Command::new("/usr/bin/security")
        .args(["find-generic-password", "-s", "Claude Code-credentials", "-w"])
        .stdin(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .output()
    {
        if out.status.success() && !out.stdout.is_empty() {
            found_record = true;
            if let Some(token) = token_in(&out.stdout) {
                return Ok(token);
            }
        }
    }
    Err(if found_record { PlanError::NoLogin } else { PlanError::Missing })
}

pub async fn fetch() -> Result<PlanUsage, PlanError> {
    let token = read_token()?;
    let client = reqwest::Client::builder()
        .timeout(std::time::Duration::from_secs(30))
        .build()
        .map_err(|e| PlanError::Network(e.to_string()))?;
    let resp = client
        .get(ENDPOINT)
        .header("Authorization", format!("Bearer {token}"))
        .header("anthropic-beta", "oauth-2025-04-20")
        .header("Accept", "application/json")
        .send()
        .await
        .map_err(|e| PlanError::Network(e.without_url().to_string()))?;
    let status = resp.status().as_u16();
    let body = resp.bytes().await.map_err(|e| PlanError::Network(e.without_url().to_string()))?;
    match status {
        200..=299 => parse(&body),
        401 => Err(PlanError::Expired),
        429 => Err(PlanError::RateLimited),
        _ => Err(PlanError::Http(status, String::from_utf8_lossy(&body[..body.len().min(300)]).into_owned())),
    }
}

/// Limits how often the plan limits are asked for. The endpoint is unofficial and can answer 429
/// for good when polled often, so it is asked at most every `MIN_INTERVAL`, and after a 429 the
/// wait doubles. Times are Unix seconds.
#[derive(Debug, Default)]
pub struct PlanThrottle {
    next_allowed: f64,
    /// Non-zero means we hit the rate limit; not even `force` gets past it.
    pub backoff: f64,
}

impl PlanThrottle {
    pub const MIN_INTERVAL: f64 = 180.0;
    pub const FIRST_BACKOFF: f64 = 300.0;
    pub const MAX_BACKOFF: f64 = 3600.0;

    pub fn should_fetch(&self, now: f64, force: bool) -> bool {
        if self.backoff > 0.0 {
            return now >= self.next_allowed;
        }
        force || now >= self.next_allowed
    }

    pub fn succeeded(&mut self, now: f64) {
        self.backoff = 0.0;
        self.next_allowed = now + Self::MIN_INTERVAL;
    }

    pub fn rate_limited(&mut self, now: f64) {
        self.backoff = (self.backoff * 2.0).max(Self::FIRST_BACKOFF).min(Self::MAX_BACKOFF);
        self.next_allowed = now + self.backoff;
    }

    pub fn failed(&mut self, now: f64) {
        self.backoff = 0.0;
        self.next_allowed = now + 60.0;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const T0: f64 = 1_800_000_000.0;

    #[test]
    fn respects_minimum_interval_unless_forced() {
        let mut t = PlanThrottle::default();
        assert!(t.should_fetch(T0, false));
        t.succeeded(T0);
        assert!(!t.should_fetch(T0 + 60.0, false));
        assert!(t.should_fetch(T0 + 60.0, true));
        assert!(t.should_fetch(T0 + PlanThrottle::MIN_INTERVAL, false));
    }

    #[test]
    fn backs_off_exponentially_on_rate_limit() {
        let mut t = PlanThrottle::default();
        t.rate_limited(T0);
        assert_eq!(t.backoff, 300.0);
        assert!(!t.should_fetch(T0 + 299.0, true)); // force cannot pass the rate limit
        assert!(t.should_fetch(T0 + 300.0, false));
        t.rate_limited(T0);
        assert_eq!(t.backoff, 600.0);
        for _ in 0..10 {
            t.rate_limited(T0);
        }
        assert_eq!(t.backoff, PlanThrottle::MAX_BACKOFF);
        t.succeeded(T0);
        assert_eq!(t.backoff, 0.0);
    }

    #[test]
    fn parses_windows_and_model_limits() {
        let json = br#"{"five_hour":{"utilization":12.5,"resets_at":"2026-12-16T15:00:00Z"},
         "seven_day":{"utilization":40,"resets_at":"2026-12-20T09:00:00Z"},
         "seven_day_opus":{"utilization":66,"resets_at":"2026-12-20T09:00:00Z"},
         "seven_day_sonnet":null,
         "seven_day_oauth_apps":{"utilization":1,"resets_at":null}}"#;
        let plan = parse(json).unwrap();
        assert_eq!(plan.five_hour.fraction, 0.125);
        assert!(plan.five_hour.resets_at.is_some());
        assert_eq!(plan.week.fraction, 0.4);
        assert_eq!(plan.models.iter().map(|m| m.name.as_str()).collect::<Vec<_>>(), ["Opus"]);
        assert_eq!(plan.models[0].window.fraction, 0.66);
    }

    #[test]
    fn treats_missing_window_as_idle() {
        let plan = parse(br#"{"five_hour":null,"seven_day":{"utilization":3,"resets_at":null}}"#).unwrap();
        assert_eq!(plan.five_hour, Window { fraction: 0.0, resets_at: None });
        assert!(plan.models.is_empty());
    }

    #[test]
    fn rejects_unexpected_payload() {
        assert!(parse(br#"{"error":"nope"}"#).is_err());
    }

    #[test]
    fn extra_usage_row_only_when_enabled() {
        let on = parse(br#"{"five_hour":{"utilization":10,"resets_at":null},"seven_day":{"utilization":20,"resets_at":null},"extra_usage":{"is_enabled":true,"utilization":37.5,"monthly_limit":5000,"used_credits":1875}}"#).unwrap();
        assert_eq!(on.models.len(), 1);
        assert_eq!(on.models[0].window.fraction, 0.375);
        let off = parse(br#"{"five_hour":{"utilization":10,"resets_at":null},"extra_usage":{"is_enabled":false,"utilization":null}}"#).unwrap();
        assert!(off.models.is_empty());
        let missing = parse(br#"{"five_hour":{"utilization":10,"resets_at":null},"extra_usage":{"is_enabled":true,"utilization":null}}"#).unwrap();
        assert!(missing.models.is_empty());
    }

    #[test]
    fn finds_the_token_only_in_a_real_login() {
        assert_eq!(token_in(br#"{"claudeAiOauth":{"accessToken":"abc"}}"#).as_deref(), Some("abc"));
        assert_eq!(token_in(br#"{"mcpOAuth":{"x":1}}"#), None);
        assert_eq!(token_in(br#"{"claudeAiOauth":{"accessToken":""}}"#), None);
        assert_eq!(token_in(b"{\"claudeAiOauth\":{\"acc"), None);
    }
}
