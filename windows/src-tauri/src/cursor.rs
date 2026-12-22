//! Cursor: the (unofficial) CSV export endpoint its web dashboard uses.
//! GET https://cursor.com/api/dashboard/export-usage-events-csv?strategy=tokens
use crate::http;
use crate::model::{TokenBreakdown, UsageRecord};
use crate::provider::{Provider, ProviderError};
use base64::Engine;
use chrono::{DateTime, Utc};

pub struct Cursor;

const COOKIE: &str = "WorkosCursorSessionToken=";

impl Provider for Cursor {
    fn fetch(&mut self, since: DateTime<Utc>, secret: Option<&str>) -> Result<Vec<UsageRecord>, ProviderError> {
        let token = match secret.map(str::trim).filter(|s| !s.is_empty()) {
            Some(pasted) => pasted.strip_prefix(COOKIE).unwrap_or(pasted).replace("::", "%3A%3A"),
            None => session_token_from_local_db()
                .ok_or_else(|| ProviderError::NotFound("Cursor session not found. Sign in to Cursor or paste the cookie in Settings.".into()))?,
        };
        let data = http::get(
            "https://cursor.com/api/dashboard/export-usage-events-csv?strategy=tokens",
            &[
                ("Cookie", &format!("{COOKIE}{token}")),
                ("Accept", "text/csv,*/*"),
                ("Referer", "https://cursor.com/dashboard"),
                ("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"),
            ],
        )?;
        let text = String::from_utf8(data).map_err(|_| ProviderError::Parse("not UTF-8".into()))?;
        records(&text, since)
    }
}

/// Turns the exported CSV into records. Columns are found by name (Cursor adds columns over time).
pub fn records(text: &str, since: DateTime<Utc>) -> Result<Vec<UsageRecord>, ProviderError> {
    let head = text.trim_start_matches('\u{FEFF}').trim();
    if head.starts_with('<') || head.starts_with('{') {
        return Err(ProviderError::Parse("got HTML/JSON instead of CSV — the session token may be invalid.".into()));
    }
    let rows = parse_csv(text);
    let Some(header) = rows.first().map(|r| r.iter().map(|c| c.to_lowercase().trim().to_string()).collect::<Vec<_>>()) else {
        return Ok(Vec::new());
    };
    let col = |pred: &dyn Fn(&str) -> bool| header.iter().position(|h| pred(h));
    let Some(i_date) = col(&|h| h.starts_with("date")) else {
        return Err(ProviderError::Parse(format!("no Date column. Header: {}", header.join(", "))));
    };
    let i_model = col(&|h| h == "model");
    let i_input = col(&|h| h.contains("w/o cache write"));
    let i_cache_write = col(&|h| h.contains("w/ cache write"));
    let i_cache_read = col(&|h| h.contains("cache read"));
    let i_output = col(&|h| h.contains("output"));
    let i_cost = col(&|h| h.starts_with("cost"));

    let cell = |row: &[String], i: Option<usize>| i.and_then(|i| row.get(i)).map(|c| c.replace([',', '$'], "").trim().to_string());
    let int = |row: &[String], i: Option<usize>| cell(row, i).and_then(|c| c.parse::<u64>().ok()).unwrap_or(0);

    let mut out = Vec::new();
    for row in rows.iter().skip(1).filter(|r| r.len() > i_date) {
        let Some(date) = crate::dates::parse(&row[i_date]).filter(|d| *d >= since) else { continue };
        let tokens = TokenBreakdown { input: int(row, i_input), output: int(row, i_output), cache_read: int(row, i_cache_read), cache_write: int(row, i_cache_write) };
        if tokens.total() == 0 {
            continue;
        }
        let model = i_model.and_then(|i| row.get(i)).cloned().unwrap_or_else(|| "unknown".into());
        out.push(UsageRecord { date, model, tokens, cost_usd: cell(row, i_cost).and_then(|c| c.parse().ok()), project: None });
    }
    Ok(out)
}

/// CSV with quoted fields ("" inside quotes is a quote).
pub fn parse_csv(text: &str) -> Vec<Vec<String>> {
    let mut rows = Vec::new();
    let mut row: Vec<String> = Vec::new();
    let mut field = String::new();
    let mut in_quotes = false;
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        if in_quotes {
            match c {
                '"' if chars.peek() == Some(&'"') => {
                    field.push('"');
                    chars.next();
                }
                '"' => in_quotes = false,
                _ => field.push(c),
            }
        } else {
            match c {
                '"' => in_quotes = true,
                ',' => row.push(std::mem::take(&mut field)),
                '\n' => {
                    row.push(std::mem::take(&mut field));
                    rows.push(std::mem::take(&mut row));
                }
                '\r' | '\u{FEFF}' => {}
                _ => field.push(c),
            }
        }
    }
    if !field.is_empty() || !row.is_empty() {
        row.push(field);
        rows.push(row);
    }
    rows
}

/// Reads the access token from the Cursor desktop app's local SQLite store
/// (`%APPDATA%\Cursor\User\globalStorage\state.vscdb`).
fn session_token_from_local_db() -> Option<String> {
    let path = dirs::config_dir()?.join("Cursor").join("User").join("globalStorage").join("state.vscdb");
    if !path.is_file() {
        return None;
    }
    let db = rusqlite::Connection::open_with_flags(&path, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY).ok()?;
    let value: String = db.query_row("SELECT value FROM ItemTable WHERE key = 'cursorAuth/accessToken' LIMIT 1", [], |row| row.get(0)).ok()?;
    cookie_from_jwt(value.trim_matches(|c| matches!(c, '"' | ' ' | '\n' | '\r')))
}

/// `sub` is usually "auth0|user_XXXX"; the cookie wants "user_XXXX::<jwt>".
pub fn cookie_from_jwt(jwt: &str) -> Option<String> {
    let sub = jwt_sub(jwt)?;
    let user = sub.rsplit('|').next().unwrap_or(&sub);
    Some(format!("{user}%3A%3A{jwt}"))
}

pub fn jwt_sub(jwt: &str) -> Option<String> {
    let payload = jwt.split('.').nth(1)?;
    let bytes = base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(payload.trim_end_matches('=')).ok()?;
    serde_json::from_slice::<serde_json::Value>(&bytes).ok()?.get("sub")?.as_str().map(str::to_string)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn csv_handles_quoted_fields() {
        assert_eq!(parse_csv("a,b\n\"x, y\",\"he said \"\"hi\"\"\"\n"), vec![vec!["a", "b"], vec!["x, y", "he said \"hi\""]]);
    }

    #[test]
    fn export_rows_become_records_by_column_name() {
        let csv = "Date,Kind,Model,Max Mode,Input (w/ Cache Write),Input (w/o Cache Write),Cache Read,Output Tokens,Total Tokens,Cost\n\
                   2026-12-20T10:00:00.000Z,Included,claude-sonnet-5-6,No,10,\"1,200\",300,45,1555,$0.42\n\
                   2026-12-20T11:00:00.000Z,Included,auto,No,0,0,0,0,0,$0.00\n\
                   2020-01-01T00:00:00.000Z,Included,old,No,1,1,1,1,4,$0.01\n";
        let since = crate::dates::parse("2026-01-01").unwrap();
        let out = records(csv, since).unwrap();
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].tokens, TokenBreakdown { input: 1200, output: 45, cache_read: 300, cache_write: 10 });
        assert_eq!((out[0].model.as_str(), out[0].cost_usd), ("claude-sonnet-5-6", Some(0.42)));
        assert!(records("<!DOCTYPE html><html>", since).is_err());
        assert!(records("Model,Cost\nx,1\n", since).is_err());
    }

    #[test]
    fn local_token_becomes_the_dashboard_cookie() {
        // {"sub":"auth0|user_ABC"}
        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJhdXRoMHx1c2VyX0FCQyJ9.sig";
        assert_eq!(jwt_sub(jwt).as_deref(), Some("auth0|user_ABC"));
        assert_eq!(cookie_from_jwt(jwt).as_deref(), Some("user_ABC%3A%3AeyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJhdXRoMHx1c2VyX0FCQyJ9.sig"));
        assert_eq!(jwt_sub("not-a-jwt"), None);
    }
}
