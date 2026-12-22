//! Organization usage from the Anthropic and OpenAI Admin APIs (daily UTC buckets).
use crate::http;
use crate::model::{TokenBreakdown, UsageRecord};
use crate::provider::{num, Provider, ProviderError};
use chrono::{DateTime, SecondsFormat, TimeZone, Utc};
use serde_json::Value;

fn decode(data: &[u8]) -> Result<Value, ProviderError> {
    serde_json::from_slice(data).map_err(|e| ProviderError::Parse(e.to_string()))
}

fn buckets(resp: &Value) -> Result<&Vec<Value>, ProviderError> {
    resp.get("data").and_then(|d| d.as_array()).ok_or_else(|| ProviderError::Parse("no data in the response".into()))
}

fn next_page(resp: &Value) -> Option<String> {
    (resp.get("has_more").and_then(|b| b.as_bool()) == Some(true)).then(|| resp.get("next_page")?.as_str().map(str::to_string)).flatten()
}

// ---- Anthropic Admin API

/// GET /v1/organizations/usage_report/messages (daily buckets, grouped by model)
pub struct AnthropicAdmin;

impl Provider for AnthropicAdmin {
    fn fetch(&mut self, since: DateTime<Utc>, secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        let key = secret.filter(|k| !k.is_empty()).ok_or(ProviderError::MissingSecret)?;
        let mut out = Vec::new();
        let mut page: Option<String> = None;
        for _ in 0..20 {
            let mut query = vec![
                ("starting_at", since.to_rfc3339_opts(SecondsFormat::Secs, true)),
                ("bucket_width", "1d".to_string()),
                ("group_by[]", "model".to_string()),
                ("limit", "31".to_string()),
            ];
            if let Some(p) = &page {
                query.push(("page", p.clone()));
            }
            let data = http::get_query(
                "https://api.anthropic.com/v1/organizations/usage_report/messages",
                &query,
                &[("x-api-key", key), ("anthropic-version", "2023-06-01")],
            )?;
            let resp = decode(&data)?;
            out.extend(anthropic_records(&resp)?);
            page = next_page(&resp);
            if page.is_none() {
                break;
            }
        }
        Ok(out)
    }
}

pub fn anthropic_records(resp: &Value) -> Result<Vec<UsageRecord>, ProviderError> {
    let mut out = Vec::new();
    for b in buckets(resp)? {
        let Some(date) = b.get("starting_at").and_then(|s| s.as_str()).and_then(crate::dates::parse) else { continue };
        for r in b.get("results").and_then(|r| r.as_array()).into_iter().flatten() {
            let creation = r.get("cache_creation").cloned().unwrap_or(Value::Null);
            let tokens = TokenBreakdown {
                input: num(r, "uncached_input_tokens"),
                output: num(r, "output_tokens"),
                cache_read: num(r, "cache_read_input_tokens"),
                cache_write: num(&creation, "ephemeral_1h_input_tokens") + num(&creation, "ephemeral_5m_input_tokens"),
            };
            if tokens.total() == 0 {
                continue;
            }
            let model = r.get("model").and_then(|m| m.as_str()).unwrap_or("unknown").to_string();
            out.push(UsageRecord { date, model, tokens, cost_usd: None, project: None });
        }
    }
    Ok(out)
}

// ---- OpenAI Admin API

/// GET /v1/organization/usage/completions + /v1/organization/costs
pub struct OpenAi;

fn openai_paged(path: &str, extra: &[(&'static str, String)], since: DateTime<Utc>, key: &str) -> Result<Vec<Value>, ProviderError> {
    let mut all = Vec::new();
    let mut page: Option<String> = None;
    for _ in 0..20 {
        let mut query = vec![("start_time", since.timestamp().to_string()), ("bucket_width", "1d".to_string()), ("limit", "31".to_string())];
        query.extend(extra.iter().cloned());
        if let Some(p) = &page {
            query.push(("page", p.clone()));
        }
        let data = http::get_query(&format!("https://api.openai.com/v1/organization/{path}"), &query, &[("Authorization", &format!("Bearer {key}"))])?;
        let resp = decode(&data)?;
        all.extend(buckets(&resp)?.iter().cloned());
        page = next_page(&resp);
        if page.is_none() {
            break;
        }
    }
    Ok(all)
}

fn bucket_date(b: &Value) -> Option<DateTime<Utc>> {
    Utc.timestamp_opt(b.get("start_time")?.as_i64()?, 0).single()
}

pub fn openai_usage_records(buckets: &[Value]) -> Vec<UsageRecord> {
    let mut out = Vec::new();
    for b in buckets {
        let Some(date) = bucket_date(b) else { continue };
        for r in b.get("results").and_then(|r| r.as_array()).into_iter().flatten() {
            let cached = num(r, "input_cached_tokens");
            // In OpenAI's numbers input_tokens includes the cached tokens.
            let tokens = TokenBreakdown { input: num(r, "input_tokens").saturating_sub(cached), output: num(r, "output_tokens"), cache_read: cached, cache_write: 0 };
            if tokens.total() == 0 {
                continue;
            }
            let model = r.get("model").and_then(|m| m.as_str()).unwrap_or("unknown").to_string();
            out.push(UsageRecord { date, model, tokens, cost_usd: None, project: None });
        }
    }
    out
}

/// One cost-only record per day (no model, no tokens).
pub fn openai_cost_records(buckets: &[Value]) -> Vec<UsageRecord> {
    buckets
        .iter()
        .filter_map(|b| {
            let date = bucket_date(b)?;
            let total: f64 = b.get("results")?.as_array()?.iter().filter_map(|r| r.get("amount")?.get("value")?.as_f64()).sum();
            (total > 0.0).then(|| UsageRecord { date, model: String::new(), tokens: TokenBreakdown::default(), cost_usd: Some(total), project: None })
        })
        .collect()
}

impl Provider for OpenAi {
    fn fetch(&mut self, since: DateTime<Utc>, secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        let key = secret.filter(|k| !k.is_empty()).ok_or(ProviderError::MissingSecret)?;
        let usage = openai_paged("usage/completions", &[("group_by", "model".to_string())], since, key)?;
        let mut out = openai_usage_records(&usage);
        // Cost is a separate endpoint; without permission for it the token data still stands.
        if let Ok(costs) = openai_paged("costs", &[], since, key) {
            out.extend(openai_cost_records(&costs));
        }
        Ok(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn anthropic_buckets_become_records_per_model() {
        let resp: Value = serde_json::from_str(
            r#"{"data":[{"starting_at":"2026-12-20T00:00:00Z","results":[
                {"model":"claude-opus-5-6","uncached_input_tokens":100,"output_tokens":20,"cache_read_input_tokens":300,"cache_creation":{"ephemeral_1h_input_tokens":5,"ephemeral_5m_input_tokens":7}},
                {"model":"claude-haiku-5-5","uncached_input_tokens":0,"output_tokens":0}]}],"has_more":true,"next_page":"p2"}"#,
        )
        .unwrap();
        let records = anthropic_records(&resp).unwrap();
        assert_eq!(records.len(), 1);
        assert_eq!(records[0].tokens, TokenBreakdown { input: 100, output: 20, cache_read: 300, cache_write: 12 });
        assert_eq!(next_page(&resp).as_deref(), Some("p2"));
        assert!(anthropic_records(&serde_json::json!({"error": "x"})).is_err());
    }

    #[test]
    fn openai_separates_cached_input_and_adds_daily_cost() {
        let usage: Vec<Value> = serde_json::from_str(r#"[{"start_time":1800000000,"results":[{"model":"gpt-6","input_tokens":1000,"input_cached_tokens":400,"output_tokens":50}]}]"#).unwrap();
        let records = openai_usage_records(&usage);
        assert_eq!(records[0].tokens, TokenBreakdown { input: 600, output: 50, cache_read: 400, cache_write: 0 });
        let costs: Vec<Value> = serde_json::from_str(r#"[{"start_time":1800000000,"results":[{"amount":{"value":1.5}},{"amount":{"value":0.25}}]},{"start_time":1800086400,"results":[]}]"#).unwrap();
        let cost = openai_cost_records(&costs);
        assert_eq!(cost.len(), 1);
        assert_eq!((cost[0].cost_usd, cost[0].tokens.total()), (Some(1.75), 0));
    }
}
