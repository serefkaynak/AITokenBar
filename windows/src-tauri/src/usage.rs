//! Totals shown in the popover, computed from the usage records.
use crate::model::{TokenBreakdown, UsageRecord};
use chrono::{DateTime, Duration, Local, NaiveDate, Utc};
use serde::Serialize;
use std::collections::HashMap;

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct Day {
    /// Local calendar day, "2026-12-22".
    pub day: String,
    pub total: u64,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct ModelTotal {
    pub model: String,
    pub total: u64,
}

#[derive(Debug, Clone, Serialize, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Summary {
    pub today: TokenBreakdown,
    pub today_cost: Option<f64>,
    /// The last 7 local days, oldest first, today last.
    pub days: Vec<Day>,
    pub month_total: u64,
    pub month_cost: Option<f64>,
    /// Today's most-used models.
    pub top_models: Vec<ModelTotal>,
    /// The model of the newest record of the last 24 hours.
    pub current_model: Option<String>,
}

fn local_day(date: &DateTime<Utc>) -> NaiveDate {
    date.with_timezone(&Local).date_naive()
}

/// How far back records are needed: the start of this month or 7 days, whichever is earlier.
pub fn since(now: DateTime<Utc>) -> DateTime<Utc> {
    now - Duration::days(32)
}

pub fn summarize(records: &[UsageRecord], now: DateTime<Utc>) -> Summary {
    use chrono::Datelike;
    let today = local_day(&now);
    let mut by_day: HashMap<NaiveDate, u64> = HashMap::new();
    let mut today_tokens = TokenBreakdown::default();
    let mut today_cost: Option<f64> = None;
    let mut month_total = 0u64;
    let mut month_cost: Option<f64> = None;
    let mut models: HashMap<&str, u64> = HashMap::new();
    let mut newest: Option<&UsageRecord> = None;

    for r in records {
        let day = local_day(&r.date);
        *by_day.entry(day).or_default() += r.tokens.total();
        let cost = r.estimated_cost();
        if day == today {
            today_tokens.add(&r.tokens);
            if let Some(c) = cost {
                today_cost = Some(today_cost.unwrap_or(0.0) + c);
            }
            // Cost-only records (a day's bill without a model) are not a model.
            if r.tokens.total() > 0 {
                *models.entry(r.model.as_str()).or_default() += r.tokens.total();
            }
        }
        if day.year() == today.year() && day.month() == today.month() {
            month_total += r.tokens.total();
            if let Some(c) = cost {
                month_cost = Some(month_cost.unwrap_or(0.0) + c);
            }
        }
        if r.tokens.total() > 0 && r.model != "<synthetic>" && r.date > now - Duration::hours(24) && newest.is_none_or(|n| r.date > n.date) {
            newest = Some(r);
        }
    }

    let days = (0..7)
        .rev()
        .map(|back| {
            let day = today - Duration::days(back);
            Day { day: day.format("%Y-%m-%d").to_string(), total: by_day.get(&day).copied().unwrap_or(0) }
        })
        .collect();
    let mut top_models: Vec<ModelTotal> = models.into_iter().map(|(m, total)| ModelTotal { model: m.to_string(), total }).collect();
    top_models.sort_by(|a, b| b.total.cmp(&a.total).then_with(|| a.model.cmp(&b.model)));
    top_models.truncate(3);

    Summary {
        today: today_tokens,
        today_cost,
        days,
        month_total,
        month_cost,
        top_models,
        current_model: newest.map(|r| r.model.clone()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn record(date: DateTime<Utc>, model: &str, input: u64) -> UsageRecord {
        UsageRecord { date, model: model.into(), tokens: TokenBreakdown { input, ..Default::default() }, cost_usd: None, project: None }
    }

    #[test]
    fn totals_today_week_and_current_model() {
        // Local noon, so the test holds in every time zone.
        let now = Local::now().date_naive().and_hms_opt(12, 0, 0).unwrap().and_local_timezone(Local).unwrap().with_timezone(&Utc);
        let records = vec![
            record(now - Duration::hours(1), "claude-sonnet-5-6", 1_000_000),
            record(now - Duration::minutes(5), "claude-opus-5-6", 500_000),
            record(now - Duration::days(2), "claude-opus-5-6", 300),
            record(now - Duration::days(10), "claude-opus-5-6", 7),
        ];
        let s = summarize(&records, now);
        assert_eq!(s.today.total(), 1_500_000);
        assert_eq!(s.days.len(), 7);
        assert_eq!(s.days[6].total, 1_500_000);
        assert_eq!(s.days[4].total, 300);
        assert_eq!(s.days.iter().map(|d| d.total).sum::<u64>(), 1_500_300);
        assert_eq!(s.current_model.as_deref(), Some("claude-opus-5-6"));
        assert_eq!(s.top_models[0].model, "claude-sonnet-5-6");
        // 1M sonnet 5.6 input = $2, 0.5M opus 5.6 input = $2.
        assert!((s.today_cost.unwrap() - 4.0).abs() < 1e-9);
    }
}
