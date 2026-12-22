use chrono::{DateTime, Utc};
use serde::Serialize;

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TokenBreakdown {
    pub input: u64,
    pub output: u64,
    pub cache_read: u64,
    pub cache_write: u64,
}

impl TokenBreakdown {
    pub fn total(&self) -> u64 {
        self.input + self.output + self.cache_read + self.cache_write
    }

    pub fn add(&mut self, other: &TokenBreakdown) {
        self.input += other.input;
        self.output += other.output;
        self.cache_read += other.cache_read;
        self.cache_write += other.cache_write;
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct UsageRecord {
    pub date: DateTime<Utc>,
    pub model: String,
    pub tokens: TokenBreakdown,
    /// Cost reported by the source itself; otherwise estimated from the price table.
    pub cost_usd: Option<f64>,
    /// Name of the project folder the usage happened in, when known.
    pub project: Option<String>,
}

impl UsageRecord {
    pub fn estimated_cost(&self) -> Option<f64> {
        self.cost_usd.or_else(|| crate::pricing::estimate(&self.model, &self.tokens))
    }
}
