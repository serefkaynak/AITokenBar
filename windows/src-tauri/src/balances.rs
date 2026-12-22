//! Sources that report a balance or a status instead of token records: DeepSeek, OpenRouter, Ollama.
use crate::http;
use crate::model::UsageRecord;
use crate::provider::{usd, Extras, Provider, ProviderError};
use chrono::{DateTime, Utc};
use serde_json::Value;

fn json(data: &[u8]) -> Option<Value> {
    serde_json::from_slice::<Value>(data).ok().filter(|v| v.is_object())
}

// ---- DeepSeek

/// DeepSeek has no usage (token) endpoint; with an API key only the account balance can be asked.
pub struct DeepSeek;

impl Provider for DeepSeek {
    fn fetch(&mut self, _since: DateTime<Utc>, _secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        Ok(Vec::new())
    }

    fn extras(&mut self, secret: Option<&str>) -> Result<Extras, ProviderError> {
        let key = secret.filter(|k| !k.is_empty()).ok_or(ProviderError::MissingSecret)?;
        let data = http::get("https://api.deepseek.com/user/balance", &[("Authorization", &format!("Bearer {key}")), ("Accept", "application/json")])?;
        let balance = deepseek_balance(&data).ok_or_else(|| ProviderError::Parse("balance data is not in the expected format".into()))?;
        Ok(Extras { balance: Some(balance), balance_value: deepseek_balance_value(&data), limits: Vec::new() })
    }
}

fn amount(info: &Value) -> Option<String> {
    let v = info.get("total_balance")?;
    v.as_str().map(str::to_string).or_else(|| v.as_f64().map(|n| n.to_string()))
}

/// The dollar balance (None when there is none; another currency is not compared with a dollar threshold).
pub fn deepseek_balance_value(data: &[u8]) -> Option<f64> {
    let root = json(data)?;
    let usd = root.get("balance_infos")?.as_array()?.iter().find(|i| i.get("currency").and_then(|c| c.as_str()) == Some("USD"))?;
    amount(usd)?.parse().ok()
}

/// `{"balance_infos":[{"currency":"USD","total_balance":"12.34",…}]}` → "$12.34"
pub fn deepseek_balance(data: &[u8]) -> Option<String> {
    let root = json(data)?;
    let parts: Vec<String> = root
        .get("balance_infos")?
        .as_array()?
        .iter()
        .filter_map(|info| {
            let amount = amount(info)?;
            Some(match info.get("currency").and_then(|c| c.as_str()) {
                Some("USD") => format!("${amount}"),
                Some("CNY") => format!("¥{amount}"),
                Some(other) => format!("{amount} {other}"),
                None => amount,
            })
        })
        .collect();
    (!parts.is_empty()).then(|| parts.join(" · "))
}

// ---- OpenRouter

/// OpenRouter: remaining credit and today's spend for an API key (`GET /api/v1/key`, and `/api/v1/credits` when readable).
pub struct OpenRouter;

#[derive(Debug, PartialEq)]
pub struct OpenRouterInfo {
    pub text: String,
    pub remaining: Option<f64>,
}

impl Provider for OpenRouter {
    fn fetch(&mut self, _since: DateTime<Utc>, _secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        Ok(Vec::new())
    }

    fn extras(&mut self, secret: Option<&str>) -> Result<Extras, ProviderError> {
        let key = secret.filter(|k| !k.is_empty()).ok_or(ProviderError::MissingSecret)?;
        let bearer = format!("Bearer {key}");
        let headers = [("Authorization", bearer.as_str()), ("Accept", "application/json")];
        let key_data = http::get("https://openrouter.ai/api/v1/key", &headers)?;
        // The account's total credit is readable only with some keys; otherwise the key's own info is enough.
        let credits = http::get("https://openrouter.ai/api/v1/credits", &headers).ok();
        let info = openrouter_info(&key_data, credits.as_deref()).ok_or_else(|| ProviderError::Parse("credit data is not in the expected format".into()))?;
        Ok(Extras { balance: Some(info.text), balance_value: info.remaining, limits: Vec::new() })
    }
}

/// What is left: the account's credit (total − used), else what is left of the key's spending limit.
/// With neither, only the spend is shown.
pub fn openrouter_info(key: &[u8], credits: Option<&[u8]>) -> Option<OpenRouterInfo> {
    let object = |d: &[u8]| json(d).map(|root| root.get("data").filter(|d| d.is_object()).cloned().unwrap_or(root));
    let num = |d: Option<&Value>, k: &str| d.and_then(|d| d.get(k)).and_then(|n| n.as_f64());
    let k = object(key)?;
    if k.get("error").is_some() {
        return None;
    }
    let c = credits.and_then(object);

    let mut remaining = match (num(c.as_ref(), "total_credits"), num(c.as_ref(), "total_usage")) {
        (Some(total), Some(used)) => Some(total - used),
        _ => None,
    };
    if remaining.is_none() {
        remaining = num(Some(&k), "limit_remaining").or_else(|| num(k.get("effective_budget"), "remaining_usd"));
    }
    let today = num(Some(&k), "usage_daily");
    let used = num(Some(&k), "usage").or_else(|| num(c.as_ref(), "total_usage"));
    if remaining.is_none() && today.is_none() && used.is_none() {
        return None;
    }
    let mut parts = Vec::new();
    if let Some(r) = remaining {
        parts.push(usd(r));
    }
    match (today, used) {
        (Some(t), _) if t > 0.0 => parts.push(format!("{} today", usd(t))),
        (_, Some(u)) if remaining.is_none() => parts.push(format!("{} spent", usd(u))),
        _ => {}
    }
    Some(OpenRouterInfo { text: parts.join(" · "), remaining })
}

// ---- Ollama

/// The local Ollama server (`127.0.0.1:11434`): installed models and those currently loaded.
/// Ollama keeps no token counts; only a status is shown. Nothing leaves this PC.
pub struct Ollama;

const OLLAMA: &str = "http://127.0.0.1:11434";

impl Provider for Ollama {
    fn fetch(&mut self, _since: DateTime<Utc>, _secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        Ok(Vec::new())
    }

    fn extras(&mut self, _secret: Option<&str>) -> Result<Extras, ProviderError> {
        let accept = [("Accept", "application/json")];
        let tags = http::get(&format!("{OLLAMA}/api/tags"), &accept).map_err(|e| match e {
            ProviderError::Network(_) => ProviderError::NotFound("Ollama is not running (127.0.0.1:11434 does not respond).".into()),
            _ => ProviderError::Parse("Ollama returned an unexpected response".into()),
        })?;
        let running = http::get(&format!("{OLLAMA}/api/ps"), &accept).unwrap_or_default();
        Ok(Extras { balance: Some(ollama_status(&ollama_names(&tags), &ollama_names(&running))), ..Extras::default() })
    }
}

/// `{"models":[{"name":"qwen3:8b",…}]}` → names.
pub fn ollama_names(data: &[u8]) -> Vec<String> {
    json(data)
        .and_then(|root| root.get("models")?.as_array().cloned())
        .unwrap_or_default()
        .iter()
        .filter_map(|m| m.get("name").or_else(|| m.get("model"))?.as_str().map(str::to_string))
        .collect()
}

/// "qwen3:8b · 7 models" or "idle · 7 models".
pub fn ollama_status(installed: &[String], running: &[String]) -> String {
    let count = format!("{} models", installed.len());
    match running.first() {
        None => format!("idle · {count}"),
        Some(first) if running.len() > 1 => format!("{first} +{} · {count}", running.len() - 1),
        Some(first) => format!("{first} · {count}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deepseek_formats_balances_and_values_only_dollars() {
        let both = br#"{"balance_infos":[{"currency":"USD","total_balance":"12.34"},{"currency":"CNY","total_balance":"5.00"}]}"#;
        assert_eq!(deepseek_balance(both).as_deref(), Some("$12.34 · ¥5.00"));
        assert_eq!(deepseek_balance_value(both), Some(12.34));
        let cny = br#"{"balance_infos":[{"currency":"CNY","total_balance":"5.00"}]}"#;
        assert_eq!(deepseek_balance_value(cny), None);
        assert_eq!(deepseek_balance(br#"{"balance_infos":[]}"#), None);
        assert_eq!(deepseek_balance(b"nope"), None);
    }

    #[test]
    fn openrouter_prefers_account_credits() {
        let key = br#"{"data":{"usage":3.5,"usage_daily":0.25,"limit_remaining":1.0}}"#;
        let credits = br#"{"data":{"total_credits":20,"total_usage":7.5}}"#;
        let info = openrouter_info(key, Some(credits)).unwrap();
        assert_eq!(info, OpenRouterInfo { text: "$12.50 · $0.25 today".into(), remaining: Some(12.5) });
    }

    #[test]
    fn openrouter_falls_back_to_key_limit_or_spend() {
        let limited = openrouter_info(br#"{"data":{"usage":3.5,"usage_daily":0,"limit_remaining":1.5}}"#, None).unwrap();
        assert_eq!(limited, OpenRouterInfo { text: "$1.50".into(), remaining: Some(1.5) });
        let spend = openrouter_info(br#"{"data":{"usage":3.5}}"#, None).unwrap();
        assert_eq!(spend, OpenRouterInfo { text: "$3.50 spent".into(), remaining: None });
        assert_eq!(openrouter_info(br#"{"error":{"code":401}}"#, None), None);
        assert_eq!(openrouter_info(br#"{"data":{}}"#, None), None);
    }

    #[test]
    fn ollama_status_lists_running_models() {
        let tags = ollama_names(br#"{"models":[{"name":"qwen3:8b"},{"name":"llama4"},{"model":"phi5"}]}"#);
        assert_eq!(tags.len(), 3);
        assert_eq!(ollama_status(&tags, &[]), "idle · 3 models");
        assert_eq!(ollama_status(&tags, &["qwen3:8b".into()]), "qwen3:8b · 3 models");
        assert_eq!(ollama_status(&tags, &["qwen3:8b".into(), "phi5".into()]), "qwen3:8b +1 · 3 models");
    }
}
