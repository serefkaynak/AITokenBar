use chrono::{DateTime, NaiveDate, NaiveDateTime, TimeZone, Utc};

/// Parses the timestamp formats the sources use: ISO 8601 (with or without fractional
/// seconds), Unix seconds or milliseconds, and a few plain formats read as UTC.
pub fn parse(s: &str) -> Option<DateTime<Utc>> {
    let t = s.trim();
    if let Ok(d) = DateTime::parse_from_rfc3339(t) {
        return Some(d.with_timezone(&Utc));
    }
    if let Ok(n) = t.parse::<f64>() {
        let secs = if n > 10_000_000_000.0 { n / 1000.0 } else { n };
        return Utc.timestamp_millis_opt((secs * 1000.0) as i64).single();
    }
    for f in ["%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S"] {
        if let Ok(d) = NaiveDateTime::parse_from_str(t, f) {
            return Some(d.and_utc());
        }
    }
    NaiveDate::parse_from_str(t, "%Y-%m-%d").ok()?.and_hms_opt(0, 0, 0).map(|d| d.and_utc())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_common_formats() {
        assert_eq!(parse("2026-12-16T15:00:00Z").unwrap().timestamp(), 1797433200);
        assert_eq!(parse("2026-12-16T15:00:00.123Z").unwrap().timestamp(), 1797433200);
        assert_eq!(parse("2026-12-16T16:00:00+01:00").unwrap().timestamp(), 1797433200);
        assert_eq!(parse("1797433200").unwrap().timestamp(), 1797433200);
        assert_eq!(parse("1797433200000").unwrap().timestamp(), 1797433200);
        assert_eq!(parse("2026-12-16 15:00:00").unwrap().timestamp(), 1797433200);
        assert!(parse("not a date").is_none());
    }
}
