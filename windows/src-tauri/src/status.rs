//! Asks the public status pages of Claude and OpenAI (Statuspage format). No credentials are sent.
//! Only components this app's tools depend on count; an incident elsewhere does not light the badge.
use serde::Serialize;
use serde_json::Value;
use std::collections::HashMap;

/// An active problem reported on a provider's status page.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Issue {
    pub service: String,
    pub detail: String,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Answer {
    Fine,
    Issue(String),
    /// The page could not be reached or understood: the state is unknown.
    Unreachable,
}

pub const SERVICES: [&str; 2] = ["Claude", "OpenAI"];
pub const CHOICES: [u64; 6] = [1, 2, 5, 10, 15, 30];
pub const DEFAULT_MINUTES: u64 = 5;

/// A stored value that is not one of the choices falls back to the default.
pub fn minutes(stored: u64) -> u64 {
    if CHOICES.contains(&stored) { stored } else { DEFAULT_MINUTES }
}

fn page(service: &str) -> &'static str {
    match service {
        "Claude" => "https://status.claude.com/api/v2/summary.json",
        _ => "https://status.openai.com/api/v2/summary.json",
    }
}

fn relevant(service: &str) -> &'static [&'static str] {
    match service {
        "Claude" => &["Claude Code", "Claude API"],
        _ => &["Codex", "Responses", "Chat Completions"],
    }
}

/// Reads the status summary: there is a problem when a relevant component is not operational.
/// The detail is the title of the open incident that affects it; without one, the component's name and state.
pub fn summary(data: &[u8], relevant: &[&str]) -> Answer {
    let Ok(root) = serde_json::from_slice::<Value>(data) else { return Answer::Unreachable };
    let Some(components) = root.get("components").and_then(|c| c.as_array()) else { return Answer::Unreachable };
    let matters = |c: &Value| {
        c.get("name").and_then(|n| n.as_str()).is_some_and(|name| relevant.iter().any(|r| name.to_lowercase().contains(&r.to_lowercase())))
    };
    let state = |c: &Value| c.get("status").and_then(|s| s.as_str()).unwrap_or("operational").to_string();
    let Some(first) = components.iter().find(|c| matters(c) && state(c) != "operational") else { return Answer::Fine };
    let name = first.get("name").and_then(|n| n.as_str()).unwrap_or_default();
    let title = root
        .get("incidents")
        .and_then(|i| i.as_array())
        .into_iter()
        .flatten()
        .find(|incident| incident.get("components").and_then(|c| c.as_array()).is_some_and(|list| list.iter().any(matters)))
        .and_then(|incident| incident.get("name")?.as_str().map(str::to_string));
    Answer::Issue(title.unwrap_or_else(|| format!("{name} ({})", state(first).replace('_', " "))))
}

/// Asks the wanted services. A service that is not asked is not in the result. Blocks.
pub fn fetch(wanted: &[&'static str]) -> HashMap<&'static str, Answer> {
    wanted
        .iter()
        .map(|&service| {
            let answer = match crate::http::get(page(service), &[("Accept", "application/json")]) {
                Ok(data) => summary(&data, relevant(service)),
                Err(_) => Answer::Unreachable,
            };
            (service, answer)
        })
        .collect()
}

/// How long an unreachable service's last known problem still counts: three intervals, at least 15 minutes.
pub fn keep(interval: f64) -> f64 {
    (interval * 3.0).max(900.0)
}

/// Merges fresh answers with the known problems. A service that was not asked drops out. An unreachable
/// service keeps its known problem (a brief network drop must not flicker the badge) unless its last answer
/// is older than `keep` seconds.
pub fn merge(known: &[Issue], answers: &HashMap<&'static str, Answer>, last_answer: &HashMap<&'static str, f64>, now: f64, keep: f64) -> Vec<Issue> {
    SERVICES
        .iter()
        .filter_map(|&name| match answers.get(name)? {
            Answer::Fine => None,
            Answer::Issue(detail) => Some(Issue { service: name.to_string(), detail: detail.clone() }),
            Answer::Unreachable => {
                let old = known.iter().find(|i| i.service == name)?;
                (now - *last_answer.get(name)? <= keep).then(|| old.clone())
            }
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_relevant_components_count_and_the_incident_is_named() {
        let page = br#"{"components":[{"name":"claude.ai","status":"major_outage"},{"name":"Claude Code","status":"degraded_performance"},{"name":"Claude API (api.anthropic.com)","status":"operational"}],
            "incidents":[{"name":"iOS login broken","components":[{"name":"claude.ai"}]},{"name":"Elevated errors in Claude Code","components":[{"name":"Claude Code"}]}]}"#;
        assert_eq!(summary(page, relevant("Claude")), Answer::Issue("Elevated errors in Claude Code".into()));
        let elsewhere = br#"{"components":[{"name":"claude.ai","status":"major_outage"},{"name":"Claude Code","status":"operational"}],"incidents":[]}"#;
        assert_eq!(summary(elsewhere, relevant("Claude")), Answer::Fine);
        let unnamed = br#"{"components":[{"name":"Codex","status":"partial_outage"}]}"#;
        assert_eq!(summary(unnamed, relevant("OpenAI")), Answer::Issue("Codex (partial outage)".into()));
        assert_eq!(summary(b"<html>", relevant("Claude")), Answer::Unreachable);
    }

    #[test]
    fn unreachable_keeps_a_known_issue_for_a_while() {
        let known = vec![Issue { service: "Claude".into(), detail: "Elevated errors".into() }];
        let answers = HashMap::from([("Claude", Answer::Unreachable), ("OpenAI", Answer::Fine)]);
        let recent = HashMap::from([("Claude", 1000.0)]);
        assert_eq!(merge(&known, &answers, &recent, 1500.0, 900.0), known);
        assert_eq!(merge(&known, &answers, &recent, 2000.0, 900.0), vec![]);
        // Not asked: drops out.
        assert_eq!(merge(&known, &HashMap::new(), &recent, 1500.0, 900.0), vec![]);
        assert_eq!(minutes(7), 5);
        assert_eq!(keep(60.0), 900.0);
    }
}
