//! Which source errors are worth a badge on the tray icon. One-off hiccups (waking from sleep, a brief
//! network drop) must not show: an error counts only once it is seen on two refreshes in a row; a manual
//! refresh does not wait.
use std::collections::{BTreeSet, HashMap};

/// The icon only warns about "it worked, then broke": a source that has never delivered data since the
/// app started (not installed, not signed in) shows its error in the popover but keeps no badge lit.
pub fn is_broken(error: bool, had_success: bool) -> bool {
    error && had_success
}

pub fn streaks(old: &HashMap<String, u32>, failing: &BTreeSet<String>) -> HashMap<String, u32> {
    failing.iter().map(|key| (key.clone(), old.get(key).copied().unwrap_or(0) + 1)).collect()
}

/// Confirmed errors: those lasting two refreshes (or seen on a manual refresh), and those confirmed before that still last.
pub fn confirmed(streaks: &HashMap<String, u32>, previous: &BTreeSet<String>, immediately: bool) -> BTreeSet<String> {
    let needed = if immediately { 1 } else { 2 };
    streaks.iter().filter(|(key, n)| **n >= needed || previous.contains(*key)).map(|(key, _)| key.clone()).collect()
}

/// How old data may get before it is shown as stale: three refresh intervals, at least 15 minutes.
pub fn stale_after(interval: u64) -> u64 {
    (interval * 3).max(900)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn set(keys: &[&str]) -> BTreeSet<String> {
        keys.iter().map(|k| k.to_string()).collect()
    }

    #[test]
    fn an_error_needs_two_refreshes_unless_manual() {
        let first = streaks(&HashMap::new(), &set(&["codex"]));
        assert_eq!(confirmed(&first, &set(&[]), false), set(&[]));
        assert_eq!(confirmed(&first, &set(&[]), true), set(&["codex"]));
        let second = streaks(&first, &set(&["codex"]));
        assert_eq!(confirmed(&second, &set(&[]), false), set(&["codex"]));
        // Fixed: the streak is gone, and so is the confirmed error.
        let third = streaks(&second, &set(&[]));
        assert_eq!(confirmed(&third, &set(&["codex"]), false), set(&[]));
    }

    #[test]
    fn never_worked_is_not_broken() {
        assert!(!is_broken(true, false));
        assert!(is_broken(true, true));
        assert!(!is_broken(false, true));
        assert_eq!(stale_after(60), 900);
        assert_eq!(stale_after(600), 1800);
    }
}
