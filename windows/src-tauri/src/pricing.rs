//! Estimated cost: $ per 1M tokens by model name. With a subscription this is the API
//! equivalent, not the actual bill.
use crate::model::TokenBreakdown;
use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};

#[derive(Debug, Clone, Copy, PartialEq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Rate {
    pub input: f64,
    pub output: f64,
    pub cache_write: f64,
    pub cache_read: f64,
}

const fn r(input: f64, output: f64, cache_write: f64, cache_read: f64) -> Rate {
    Rate { input, output, cache_write, cache_read }
}

/// Order matters: more specific matches first. Kept in step with `Core/Pricing.swift`.
pub const BUILT_IN: &[(&str, Rate)] = &[
    ("opus-4-1", r(15.0, 75.0, 18.75, 1.5)),
    ("opus-4-2025", r(15.0, 75.0, 18.75, 1.5)),
    ("opus-5-6", r(4.0, 20.0, 5.0, 0.2)),
    ("sonnet-5-6", r(2.0, 10.0, 2.5, 0.1)),
    ("fable-5-2", r(8.0, 40.0, 10.0, 0.2)),
    ("fable", r(10.0, 50.0, 12.5, 1.0)),
    ("haiku-5-5", r(0.1, 0.5, 0.125, 0.01)),
    ("opus", r(5.0, 25.0, 6.25, 0.5)),
    ("sonnet", r(3.0, 15.0, 3.75, 0.3)),
    ("haiku-3-5", r(0.8, 4.0, 1.0, 0.08)),
    ("haiku", r(1.0, 5.0, 1.25, 0.1)),
    ("gpt-5-mini", r(0.25, 2.0, 0.25, 0.025)),
    ("gpt-5", r(1.25, 10.0, 1.25, 0.125)),
    ("gemini-2.5-flash", r(0.3, 2.5, 0.3, 0.03)),
    ("gemini-2.5-pro", r(1.25, 10.0, 1.25, 0.125)),
    ("deepseek", r(0.28, 0.42, 0.28, 0.028)),
];

fn live() -> &'static Mutex<HashMap<String, Rate>> {
    static LIVE: OnceLock<Mutex<HashMap<String, Rate>>> = OnceLock::new();
    LIVE.get_or_init(|| Mutex::new(HashMap::new()))
}

/// Replaces the downloaded price list (empty = built-in table only).
pub fn install(list: HashMap<String, Rate>) {
    *live().lock().unwrap() = list;
}

pub fn rate_for(model: &str) -> Option<Rate> {
    lookup(&model.to_lowercase(), &live().lock().unwrap())
}

/// Exact name first; then the longest list name the model starts with, when only a version
/// or date suffix remains ("claude-opus-5-5-20261101" → "claude-opus-5-5"); last the built-in table.
pub fn lookup(m: &str, list: &HashMap<String, Rate>) -> Option<Rate> {
    if let Some(exact) = list.get(m) {
        return Some(*exact);
    }
    let mut best: Option<(&str, Rate)> = None;
    for (key, rate) in list {
        if key.len() < 6 || !m.starts_with(key.as_str()) {
            continue;
        }
        // Only a version/date suffix may remain, so "gpt-5" never slides to "gpt-5-mini".
        let rest = &m[key.len()..];
        let mut chars = rest.chars();
        if !matches!(chars.next(), Some('-' | '@' | ':')) {
            continue;
        }
        if !chars.all(|c| c.is_ascii_digit() || matches!(c, '-' | 'v' | '.' | ':')) {
            continue;
        }
        if key.len() > best.map_or(0, |b| b.0.len()) {
            best = Some((key, *rate));
        }
    }
    if let Some((_, rate)) = best {
        return Some(rate);
    }
    BUILT_IN.iter().find(|(needle, _)| m.contains(needle)).map(|(_, rate)| *rate)
}

pub fn estimate(model: &str, t: &TokenBreakdown) -> Option<f64> {
    let rate = rate_for(model)?;
    Some(
        (t.input as f64 * rate.input
            + t.output as f64 * rate.output
            + t.cache_write as f64 * rate.cache_write
            + t.cache_read as f64 * rate.cache_read)
            / 1_000_000.0,
    )
}

const PROVIDERS: &[&str] =
    &["openai", "anthropic", "gemini", "vertex_ai-language-models", "deepseek", "xai", "dashscope", "mistral"];

/// Reduces the LiteLLM price file to first-party chat models: name → $ per 1M tokens.
pub fn parse_price_list(data: &[u8]) -> HashMap<String, Rate> {
    let mut out = HashMap::new();
    let Ok(serde_json::Value::Object(root)) = serde_json::from_slice::<serde_json::Value>(data) else {
        return out;
    };
    // Names without a provider prefix first; prefixed ones ("gemini/gemini-2.5-pro") only fill gaps.
    for prefixed in [false, true] {
        for (key, v) in &root {
            if key.contains('/') != prefixed {
                continue;
            }
            let Some(provider) = v.get("litellm_provider").and_then(|p| p.as_str()) else { continue };
            if !PROVIDERS.contains(&provider) {
                continue;
            }
            let Some(input) = v.get("input_cost_per_token").and_then(|n| n.as_f64()).filter(|n| *n > 0.0) else {
                continue;
            };
            let Some(output) = v.get("output_cost_per_token").and_then(|n| n.as_f64()) else { continue };
            let name = key.rsplit('/').next().unwrap_or(key).to_lowercase();
            if out.contains_key(&name) {
                continue;
            }
            let read = v.get("cache_read_input_token_cost").and_then(|n| n.as_f64()).unwrap_or(input);
            let write = v.get("cache_creation_input_token_cost").and_then(|n| n.as_f64()).unwrap_or(input);
            let write = if write > 0.0 { write } else { input };
            out.insert(name, r(input * 1e6, output * 1e6, write * 1e6, read * 1e6));
        }
    }
    out
}

const LIST_URL: &str = "https://raw.githubusercontent.com/BerriAI/litellm/main/model_prices_and_context_window.json";
const MAX_AGE: std::time::Duration = std::time::Duration::from_secs(3 * 86400);

fn cache_file() -> Option<std::path::PathBuf> {
    crate::settings::app_dir().map(|d| d.join("prices.json"))
}

fn has_live() -> bool {
    !live().lock().unwrap().is_empty()
}

/// Loads the last downloaded list from disk (at launch).
pub fn load_cached(enabled: bool) {
    if !enabled {
        return;
    }
    let list = cache_file().and_then(|f| std::fs::read(f).ok()).and_then(|data| serde_json::from_slice::<HashMap<String, Rate>>(&data).ok());
    if let Some(list) = list {
        install(list);
    }
}

/// Downloads the list again when it is old. Only the price file is requested; no usage data is sent. Blocks.
pub fn refresh_if_due(enabled: bool) {
    if !enabled {
        if has_live() {
            install(HashMap::new());
        }
        return;
    }
    let Some(file) = cache_file() else { return };
    let age = std::fs::metadata(&file).and_then(|m| m.modified()).ok().and_then(|t| t.elapsed().ok());
    if age.is_some_and(|a| a <= MAX_AGE) {
        if !has_live() {
            load_cached(true);
        }
        if has_live() {
            return;
        }
    }
    let Ok(data) = crate::http::get(LIST_URL, &[("Accept", "application/json")]) else { return };
    let list = parse_price_list(&data);
    if list.len() <= 20 {
        return;
    }
    if let (Some(dir), Ok(encoded)) = (file.parent(), serde_json::to_vec(&list)) {
        let _ = std::fs::create_dir_all(dir);
        let _ = std::fs::write(&file, encoded);
    }
    install(list);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn list() -> HashMap<String, Rate> {
        parse_price_list(
            br#"{"sample_spec":{"input_cost_per_token":0,"litellm_provider":"one of ..."},
            "gpt-6-astra":{"input_cost_per_token":1e-05,"output_cost_per_token":5e-05,"cache_read_input_token_cost":1e-06,"cache_creation_input_token_cost":1.25e-05,"litellm_provider":"openai"},
            "gpt-6-astra-mini":{"input_cost_per_token":1e-06,"output_cost_per_token":4e-06,"litellm_provider":"openai"},
            "azure/gpt-6-other":{"input_cost_per_token":1e-05,"output_cost_per_token":5e-05,"litellm_provider":"azure"},
            "gemini/gemini-3-pro":{"input_cost_per_token":2e-06,"output_cost_per_token":1.2e-05,"cache_read_input_token_cost":2e-07,"litellm_provider":"gemini"},
            "claude-opus-5-5":{"input_cost_per_token":5e-06,"output_cost_per_token":2.5e-05,"cache_read_input_token_cost":5e-07,"cache_creation_input_token_cost":6.25e-06,"litellm_provider":"anthropic"}}"#,
        )
    }

    fn close(a: f64, b: f64) -> bool {
        (a - b).abs() < 1e-9
    }

    #[test]
    fn keeps_only_first_party_models_per_million() {
        let list = list();
        assert_eq!(list.len(), 4);
        let astra = list["gpt-6-astra"];
        assert!(close(astra.input, 10.0) && close(astra.output, 50.0) && close(astra.cache_write, 12.5) && close(astra.cache_read, 1.0));
        // Without a cache price the input price is used; the provider prefix is dropped.
        assert!(close(list["gemini-3-pro"].cache_write, 2.0));
        assert!(close(list["gpt-6-astra-mini"].cache_read, 1.0));
    }

    #[test]
    fn matches_exact_then_dated_then_built_in() {
        let list = list();
        assert!(close(lookup("gpt-6-astra", &list).unwrap().input, 10.0));
        assert!(close(lookup("claude-opus-5-5-20261101", &list).unwrap().output, 25.0));
        // "-mini" is not a version suffix, so it never slides to another model.
        assert!(close(lookup("gpt-6-astra-mini", &list).unwrap().input, 1.0));
        assert!(lookup("gpt-6-astra-nano", &list).is_none());
        // Not in the list: built-in table.
        assert!(close(lookup("claude-sonnet-4-6", &list).unwrap().input, 3.0));
        assert!(lookup("qwen3.8", &list).is_none());
    }
}
