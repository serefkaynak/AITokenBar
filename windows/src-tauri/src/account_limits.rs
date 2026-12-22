//! Sources that give no token records and ask for the account's plan limits live: ChatGPT and GitHub Copilot.
//! Both read the session the user's own tools left on this PC and send it only to the service it belongs to.
//! The endpoints are unofficial; nothing is read unless the source is enabled.
use crate::http;
use crate::model::UsageRecord;
use crate::plan::{ModelWindow, Window};
use crate::provider::{self, Extras, Provider, ProviderError};
use chrono::{DateTime, Duration, TimeZone, Utc};
use serde_json::Value;

// ---- ChatGPT

/// ChatGPT plan limits (5 hours / week): `chatgpt.com/backend-api/wham/usage` is asked with Codex CLI's
/// `~/.codex/auth.json` session. The token is not refreshed (so as not to break Codex's own session).
pub struct ChatGpt;

impl Provider for ChatGpt {
    fn fetch(&mut self, _since: DateTime<Utc>, _secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        Ok(Vec::new())
    }

    fn extras(&mut self, _secret: Option<&str>) -> Result<Extras, ProviderError> {
        let missing = || ProviderError::NotFound("Codex session not found. Sign in to Codex CLI with your ChatGPT account.".into());
        let data = std::fs::read(crate::codex::codex_home().join("auth.json")).map_err(|_| missing())?;
        let root: Value = serde_json::from_slice(&data).map_err(|_| missing())?;
        let tokens = root.get("tokens").ok_or_else(missing)?;
        let access = tokens.get("access_token").and_then(|t| t.as_str()).filter(|t| !t.is_empty()).ok_or_else(missing)?;
        let bearer = format!("Bearer {access}");
        let mut headers = vec![("Authorization", bearer.as_str()), ("Accept", "application/json"), ("User-Agent", "AITokenBar")];
        if let Some(account) = tokens.get("account_id").and_then(|t| t.as_str()).filter(|t| !t.is_empty()) {
            headers.push(("ChatGPT-Account-Id", account));
        }
        let body = http::get("https://chatgpt.com/backend-api/wham/usage", &headers).map_err(|e| match e {
            ProviderError::Http(401, _) => ProviderError::NotFound("The ChatGPT session has expired. Run Codex once, then refresh.".into()),
            other => other,
        })?;
        let limits = parse_chatgpt(&body, Utc::now()).ok_or_else(|| ProviderError::Parse("limit data is not in the expected format".into()))?;
        Ok(Extras { limits, ..Extras::default() })
    }
}

/// `rate_limit.primary_window` (5 hours) and `secondary_window` (week). None when the response cannot be
/// decoded; an empty list when it can but there is no active window.
pub fn parse_chatgpt(data: &[u8], now: DateTime<Utc>) -> Option<Vec<ModelWindow>> {
    let root: Value = serde_json::from_slice(data).ok()?;
    let limit = root.get("rate_limit").filter(|l| l.is_object())?;
    Some(
        ["primary_window", "secondary_window"]
            .iter()
            .filter_map(|name| {
                let w = limit.get(name)?;
                let used = w.get("used_percent")?.as_f64()?;
                let seconds = w.get("limit_window_seconds").and_then(|n| n.as_f64()).map(|n| n as i64).unwrap_or(if *name == "primary_window" { 18_000 } else { 604_800 });
                let resets_at = match (w.get("reset_at").and_then(|n| n.as_f64()), w.get("reset_after_seconds").and_then(|n| n.as_f64())) {
                    (Some(at), _) if at > 0.0 => Utc.timestamp_opt(at as i64, 0).single(),
                    (_, Some(after)) => Some(now + Duration::seconds(after as i64)),
                    _ => None,
                };
                Some(ModelWindow {
                    name: provider::window_title(seconds / 60),
                    window: Window { fraction: used / 100.0, resets_at },
                    length: Some(seconds as f64),
                })
            })
            .collect(),
    )
}

// ---- GitHub Copilot

/// Copilot's monthly "premium request" quota: `api.github.com/copilot_internal/user` is asked with the
/// session the editor plugin left in its `github-copilot` folder.
pub struct Copilot;

impl Provider for Copilot {
    fn fetch(&mut self, _since: DateTime<Utc>, _secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        Ok(Vec::new())
    }

    fn extras(&mut self, _secret: Option<&str>) -> Result<Extras, ProviderError> {
        let token = copilot_token().ok_or_else(|| ProviderError::NotFound("Copilot session not found. Sign in to the Copilot plugin in your editor.".into()))?;
        let body = http::get(
            "https://api.github.com/copilot_internal/user",
            &[
                ("Authorization", &format!("token {token}")),
                ("Accept", "application/json"),
                ("Editor-Version", "vscode/1.96.2"),
                ("Editor-Plugin-Version", "copilot-chat/0.26.7"),
                ("User-Agent", "GitHubCopilotChat/0.26.7"),
                ("X-Github-Api-Version", "2025-04-01"),
            ],
        )
        .map_err(|e| match e {
            ProviderError::Http(401, _) => ProviderError::NotFound(
                "The Copilot session on this PC is invalid or outdated. Sign out and back in to the Copilot plugin in your editor.".into(),
            ),
            other => other,
        })?;
        let limits = parse_copilot(&body).ok_or_else(|| ProviderError::Parse("quota data is not in the expected format".into()))?;
        Ok(Extras { limits, ..Extras::default() })
    }
}

/// Where the editor plugins keep their session: `%LOCALAPPDATA%\github-copilot` on Windows,
/// `~/.config/github-copilot` elsewhere.
fn copilot_dirs() -> Vec<std::path::PathBuf> {
    let mut dirs_ = Vec::new();
    if cfg!(windows) {
        if let Some(local) = dirs::data_local_dir() {
            dirs_.push(local.join("github-copilot"));
        }
    }
    dirs_.push(provider::home().join(".config").join("github-copilot"));
    dirs_
}

fn copilot_token() -> Option<String> {
    for dir in copilot_dirs() {
        for name in ["apps.json", "hosts.json"] {
            if let Some(token) = std::fs::read(dir.join(name)).ok().and_then(|data| copilot_token_in(&data)) {
                return Some(token);
            }
        }
    }
    None
}

/// The first `oauth_token` in `hosts.json` (old) or `apps.json` (new).
pub fn copilot_token_in(data: &[u8]) -> Option<String> {
    let root: Value = serde_json::from_slice(data).ok()?;
    root.as_object()?.values().filter_map(|v| v.get("oauth_token")?.as_str()).find(|t| !t.is_empty()).map(str::to_string)
}

/// `quota_snapshots.premium_interactions.percent_remaining` → the share used. Unlimited quotas are not shown.
pub fn parse_copilot(data: &[u8]) -> Option<Vec<ModelWindow>> {
    let root: Value = serde_json::from_slice(data).ok()?;
    let snapshots = root.get("quota_snapshots").or_else(|| root.get("quotaSnapshots")).filter(|s| s.is_object())?;
    let resets_at = root.get("quota_reset_date_utc").or_else(|| root.get("quota_reset_date")).and_then(|s| s.as_str()).and_then(crate::dates::parse);
    let premium = snapshots.get("premium_interactions").or_else(|| snapshots.get("premiumInteractions"));
    let remaining = premium
        .filter(|p| p.get("unlimited").and_then(|u| u.as_bool()) != Some(true))
        .and_then(|p| p.get("percent_remaining").or_else(|| p.get("percentRemaining"))?.as_f64());
    let Some(remaining) = remaining else { return Some(Vec::new()) };
    Some(vec![ModelWindow {
        name: provider::window_title(43200),
        window: Window { fraction: (1.0 - remaining / 100.0).max(0.0), resets_at },
        length: None,
    }])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_chatgpt_windows() {
        let now = Utc.timestamp_opt(1_800_000_000, 0).unwrap();
        let body = br#"{"rate_limit":{"primary_window":{"used_percent":37,"limit_window_seconds":18000,"reset_at":1800003600},
            "secondary_window":{"used_percent":12.5,"limit_window_seconds":604800,"reset_after_seconds":7200}}}"#;
        let windows = parse_chatgpt(body, now).unwrap();
        assert_eq!(windows.iter().map(|w| w.name.as_str()).collect::<Vec<_>>(), ["5 Hours", "Week"]);
        assert_eq!(windows[0].window.fraction, 0.37);
        assert_eq!(windows[0].window.resets_at.unwrap().timestamp(), 1_800_003_600);
        assert_eq!(windows[1].window.resets_at.unwrap().timestamp(), 1_800_007_200);
        assert_eq!(windows[1].length, Some(604_800.0));
    }

    #[test]
    fn chatgpt_handles_idle_and_unexpected_payloads() {
        let now = Utc::now();
        assert_eq!(parse_chatgpt(br#"{"rate_limit":{"primary_window":null}}"#, now), Some(vec![]));
        assert_eq!(parse_chatgpt(br#"{"detail":"nope"}"#, now), None);
    }

    #[test]
    fn parses_copilot_premium_quota() {
        let body = br#"{"quota_reset_date_utc":"2027-01-01T00:00:00Z","quota_snapshots":{"chat":{"unlimited":true},"premium_interactions":{"percent_remaining":62.5,"unlimited":false}}}"#;
        let windows = parse_copilot(body).unwrap();
        assert_eq!(windows.len(), 1);
        assert_eq!((windows[0].name.as_str(), windows[0].window.fraction), ("Month", 0.375));
        assert!(windows[0].window.resets_at.is_some());
    }

    #[test]
    fn copilot_hides_unlimited_and_rejects_unexpected() {
        assert_eq!(parse_copilot(br#"{"quota_snapshots":{"premium_interactions":{"unlimited":true,"percent_remaining":100}}}"#), Some(vec![]));
        assert_eq!(parse_copilot(br#"{"message":"Bad credentials"}"#), None);
        assert_eq!(copilot_token_in(br#"{"github.com:Iv1.abc":{"user":"me","oauth_token":"gho_x"}}"#).as_deref(), Some("gho_x"));
        assert_eq!(copilot_token_in(br#"{"github.com":{"user":"me"}}"#), None);
    }
}
