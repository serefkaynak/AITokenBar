//! The user's settings, kept as JSON in the app's own folder (`%APPDATA%\AITokenBar\settings.json`).
//! Launch at login is not stored here: the system's own entry is the truth.
use crate::provider::ProviderId;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::PathBuf;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Settings {
    /// How often usage is re-read, seconds.
    pub refresh_seconds: u64,
    /// How long the tray icon shows the weekly limit after a refresh, seconds; 0 = never.
    pub week_seconds: u64,
    /// Tray icon animations (turning, gliding). Off: the icon just changes.
    pub animations: bool,
    /// Colourful rings; off = plain taskbar text colour. Warning colours (amber, red) stay either way.
    pub colorful: bool,
    /// Ask Anthropic for the Claude plan limits. Off: the session token is never read.
    pub plan_limits: bool,
    /// Which sources are on, by their key ("claudeCode", "codex"…). A source not listed is on only if it is Claude Code.
    pub sources: BTreeMap<String, bool>,
    /// Download current model prices every few days (the LiteLLM price file on GitHub). Off: built-in table only.
    pub live_prices: bool,
    /// "system" or one of en, tr, es, fr, de, zh.
    pub language: String,

    // Tray icon
    /// Whose limits the tray icon follows: "claude", or a source's key ("chatgpt", "copilot").
    pub tray_group: String,
    /// "both": rests on the first limit and shows the second after a refresh. "first" / "second": only that one.
    pub tray_content: String,
    /// The percentage written inside the ring. Off: the ring alone.
    pub tray_number: bool,
    /// A dot on the icon's corner: red = a source stopped working, amber = service incident, blue = update.
    pub tray_badge: bool,
    /// A notch on the popover's rings showing how much of the window has passed.
    pub ring_pace: bool,

    // Notifications & budget
    pub notify_enabled: bool,
    /// Warn when an account balance drops below this many dollars; 0 = off.
    pub balance_below: f64,
    /// Spending limits on the estimated cost, dollars; 0 = off.
    pub budget_daily: f64,
    pub budget_monthly: f64,
    /// The Claude subscription's monthly price, dollars; 0 = off. For the "plan value" line.
    pub plan_price: f64,

    // Service status
    pub status_enabled: bool,
    pub status_minutes: u64,

    // System
    pub keep_awake: bool,
    pub keep_awake_display: bool,
    /// "always", or "working": only while an AI command-line tool is working.
    pub keep_awake_mode: String,
    /// The shortcut that opens the popover: "off", "ctrlAltT", "ctrlAltShiftT", "ctrlAltU".
    pub hotkey: String,
    pub update_auto: bool,

    // Claude Code
    /// Where the Claude limits come from: "query" (ask Anthropic with the session) or "statusline" (the status line bridge).
    pub plan_source: String,
    pub statusline_show_limits: bool,
    /// Send Claude Code a short message when the 5-hour window is over, so the next one starts counting.
    pub auto_start: bool,
    pub auto_start_message: String,
    pub model_rules_enabled: bool,
    /// Which limit the rules look at: "five" or "week".
    pub model_rules_metric: String,
    pub model_rules_remind: bool,
    pub model_rules: Vec<crate::model_rules::Rule>,
}

pub const HOTKEYS: [(&str, &str); 4] = [("off", ""), ("ctrlAltT", "ctrl+alt+KeyT"), ("ctrlAltShiftT", "ctrl+alt+shift+KeyT"), ("ctrlAltU", "ctrl+alt+KeyU")];

impl Default for Settings {
    fn default() -> Self {
        Settings {
            refresh_seconds: 60,
            week_seconds: 30,
            animations: true,
            colorful: true,
            plan_limits: true,
            sources: BTreeMap::new(),
            live_prices: true,
            language: "system".into(),
            tray_group: "claude".into(),
            tray_content: "both".into(),
            tray_number: true,
            tray_badge: true,
            ring_pace: false,
            notify_enabled: true,
            balance_below: 2.0,
            budget_daily: 0.0,
            budget_monthly: 0.0,
            plan_price: 0.0,
            status_enabled: true,
            status_minutes: crate::status::DEFAULT_MINUTES,
            keep_awake: false,
            keep_awake_display: false,
            keep_awake_mode: "always".into(),
            hotkey: "off".into(),
            update_auto: false,
            plan_source: "query".into(),
            statusline_show_limits: true,
            auto_start: false,
            auto_start_message: crate::window_starter::DEFAULT_MESSAGE.into(),
            model_rules_enabled: false,
            model_rules_metric: "five".into(),
            model_rules_remind: true,
            model_rules: crate::model_rules::defaults(),
        }
    }
}

impl Settings {
    pub fn source_enabled(&self, id: ProviderId) -> bool {
        self.sources.get(id.key()).copied().unwrap_or(id == ProviderId::ClaudeCode)
    }

    /// The sources that are on, in display order.
    pub fn enabled_sources(&self) -> Vec<ProviderId> {
        ProviderId::ALL.into_iter().filter(|id| self.source_enabled(*id)).collect()
    }

    /// Keeps hand-edited or outdated values inside sensible bounds.
    pub fn sanitized(mut self) -> Self {
        self.refresh_seconds = self.refresh_seconds.clamp(15, 3600);
        self.week_seconds = self.week_seconds.min(300);
        self.status_minutes = crate::status::minutes(self.status_minutes);
        let money = |v: f64| if v.is_finite() && v > 0.0 { v.min(1_000_000.0) } else { 0.0 };
        (self.balance_below, self.budget_daily, self.budget_monthly, self.plan_price) =
            (money(self.balance_below), money(self.budget_daily), money(self.budget_monthly), money(self.plan_price));
        let one_of = |value: &mut String, allowed: &[&str]| {
            if !allowed.contains(&value.as_str()) {
                *value = allowed[0].to_string();
            }
        };
        one_of(&mut self.tray_content, &["both", "first", "second"]);
        one_of(&mut self.keep_awake_mode, &["always", crate::keep_awake::MODE_WORKING]);
        one_of(&mut self.plan_source, &["query", "statusline"]);
        one_of(&mut self.model_rules_metric, &["five", "week"]);
        one_of(&mut self.hotkey, &HOTKEYS.map(|h| h.0));
        if self.language != "system" && !crate::i18n::LANGUAGES.contains(&self.language.as_str()) {
            self.language = "system".into();
        }
        // The rules are written into Claude Code's settings: only known models and efforts get through.
        self.model_rules.retain(|r| crate::model_rules::MODELS.contains(&r.model.as_str()) && crate::model_rules::EFFORTS.contains(&r.effort.as_str()));
        for rule in &mut self.model_rules {
            rule.threshold = rule.threshold.min(100);
        }
        self.model_rules.sort_by_key(|r| r.threshold);
        if self.model_rules.is_empty() {
            self.model_rules = crate::model_rules::defaults();
        }
        self.auto_start_message = self.auto_start_message.chars().filter(|c| !c.is_control()).take(200).collect();
        self
    }

    pub fn parse(data: &[u8]) -> Settings {
        serde_json::from_slice::<Settings>(data).unwrap_or_default().sanitized()
    }

    pub fn load() -> Settings {
        file().and_then(|path| std::fs::read(path).ok()).map(|data| Settings::parse(&data)).unwrap_or_default()
    }

    pub fn save(&self) -> Result<(), String> {
        let path = file().ok_or("no settings folder")?;
        if let Some(dir) = path.parent() {
            std::fs::create_dir_all(dir).map_err(|e| e.to_string())?;
        }
        let text = serde_json::to_vec_pretty(self).map_err(|e| e.to_string())?;
        write_atomic(&path, &text).map_err(|e| e.to_string())
    }
}

/// Written next to the file and renamed, so a crash never leaves half a file.
pub fn write_atomic(path: &std::path::Path, data: &[u8]) -> std::io::Result<()> {
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir)?;
    }
    let mut temp = path.as_os_str().to_os_string();
    temp.push(".tmp");
    std::fs::write(&temp, data)?;
    std::fs::rename(&temp, path)
}

/// The app's own files: `%APPDATA%\AITokenBar` (`~/Library/Application Support/AITokenBar` on a Mac).
pub fn app_dir() -> Option<PathBuf> {
    dirs::config_dir().map(|d| d.join("AITokenBar"))
}

/// One of the app's own files. On a Mac the Swift app owns that folder and uses the same names;
/// the development build keeps its files apart ("statusline.json" → "statusline-tauri.json").
pub fn app_file(name: &str) -> Option<PathBuf> {
    let name = if cfg!(target_os = "macos") { name.replacen(".json", "-tauri.json", 1) } else { name.to_string() };
    app_dir().map(|d| d.join(name))
}

fn file() -> Option<PathBuf> {
    // On a Mac the Swift app owns that folder; the development build keeps its settings apart.
    let name = if cfg!(target_os = "macos") { "settings-tauri.json" } else { "settings.json" };
    app_dir().map(|d| d.join(name))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn missing_fields_take_defaults_and_values_are_bounded() {
        assert_eq!(Settings::parse(b"{}"), Settings::default());
        assert_eq!(Settings::parse(b"not json"), Settings::default());
        let s = Settings::parse(br#"{"refreshSeconds":1,"weekSeconds":9999,"colorful":false,"somethingNew":1}"#);
        assert_eq!(s, Settings { refresh_seconds: 15, week_seconds: 300, colorful: false, ..Settings::default() });
    }

    #[test]
    fn round_trips_as_camel_case() {
        let s = Settings { refresh_seconds: 120, week_seconds: 0, animations: false, colorful: true, plan_limits: false, ..Settings::default() };
        let text = serde_json::to_string(&s).unwrap();
        assert!(text.contains("\"refreshSeconds\":120") && text.contains("\"planLimits\":false"));
        assert_eq!(Settings::parse(text.as_bytes()), s);
    }

    #[test]
    fn hand_edited_choices_fall_back_and_rules_are_cleaned() {
        let s = Settings::parse(br#"{"hotkey":"win+L","planSource":"magic","statusMinutes":7,"budgetDaily":-5,"language":"xx",
            "modelRules":[{"threshold":900,"model":"opus","effort":"low"},{"threshold":10,"model":"rm -rf","effort":"low"},{"threshold":0,"model":"haiku","effort":"high"}]}"#);
        assert_eq!((s.hotkey.as_str(), s.plan_source.as_str(), s.status_minutes, s.budget_daily, s.language.as_str()), ("off", "query", 5, 0.0, "system"));
        let rules: Vec<(u32, &str)> = s.model_rules.iter().map(|r| (r.threshold, r.model.as_str())).collect();
        assert_eq!(rules, [(0, "haiku"), (100, "opus")]);
        assert_eq!(Settings::parse(br#"{"modelRules":[]}"#).model_rules, crate::model_rules::defaults());
    }

    #[test]
    fn only_claude_code_is_on_until_the_user_chooses() {
        let mut s = Settings::default();
        assert_eq!(s.enabled_sources(), [ProviderId::ClaudeCode]);
        s.sources.insert("codex".into(), true);
        s.sources.insert("claudeCode".into(), false);
        assert_eq!(s.enabled_sources(), [ProviderId::Codex]);
    }
}
