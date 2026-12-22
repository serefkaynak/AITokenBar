//! The app's languages. Texts are written in English in the code and looked up in two tables:
//! `mac.json` (the Mac app's own translations, collected by `scripts/extract-i18n.py`) and
//! `windows.json` (texts only this app has). A text without a translation stays English.
use std::collections::HashMap;
use std::sync::{OnceLock, RwLock};

type Table = HashMap<String, HashMap<String, String>>;

pub const LANGUAGES: [&str; 6] = ["en", "tr", "es", "fr", "de", "zh"];

fn tables() -> &'static [Table; 2] {
    static TABLES: OnceLock<[Table; 2]> = OnceLock::new();
    TABLES.get_or_init(|| {
        [
            serde_json::from_str(include_str!("../../src/i18n/windows.json")).unwrap_or_default(),
            serde_json::from_str(include_str!("../../src/i18n/mac.json")).unwrap_or_default(),
        ]
    })
}

static CURRENT: RwLock<&'static str> = RwLock::new("en");

/// The language for a setting ("system", "tr"…) and the system's locale ("tr-TR", "zh-Hans-CN"…).
pub fn resolve(setting: &str, system: Option<&str>) -> &'static str {
    let wanted = if setting == "system" { system.unwrap_or("en") } else { setting };
    let code = wanted.split(['-', '_']).next().unwrap_or("en").to_lowercase();
    LANGUAGES.into_iter().find(|l| *l == code).unwrap_or("en")
}

/// Applies the language setting. Returns the language now in use.
pub fn set(setting: &str) -> &'static str {
    let lang = resolve(setting, sys_locale::get_locale().as_deref());
    *CURRENT.write().unwrap() = lang;
    lang
}

pub fn current() -> &'static str {
    *CURRENT.read().unwrap()
}

fn lookup(lang: &str, en: &str) -> Option<&'static str> {
    if lang == "en" {
        return None;
    }
    tables().iter().find_map(|t| t.get(en)?.get(lang)).map(String::as_str)
}

fn fill(text: &str, args: &[&str]) -> String {
    let mut out = text.to_string();
    for (i, arg) in args.iter().enumerate() {
        out = out.replace(&format!("{{{i}}}"), arg);
    }
    out
}

pub fn translate(lang: &str, en: &str, args: &[&str]) -> String {
    fill(lookup(lang, en).unwrap_or(en), args)
}

/// The text in the current language.
pub fn t(en: &str) -> String {
    translate(current(), en, &[])
}

/// The text in the current language, with `{0}`, `{1}`… filled in.
pub fn tf(en: &str, args: &[&str]) -> String {
    translate(current(), en, args)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resolves_the_language() {
        assert_eq!(resolve("system", Some("tr-TR")), "tr");
        assert_eq!(resolve("system", Some("zh-Hans-CN")), "zh");
        assert_eq!(resolve("system", Some("ja-JP")), "en");
        assert_eq!(resolve("system", None), "en");
        assert_eq!(resolve("de", Some("tr-TR")), "de");
        assert_eq!(resolve("xx", None), "en");
    }

    #[test]
    fn translates_with_the_mac_apps_wording_and_fills_slots() {
        assert_eq!(translate("tr", "Week", &[]), "Hafta");
        assert_eq!(translate("en", "{0}: {1}% of the limit used", &["Claude · Week", "80"]), "Claude · Week: 80% of the limit used");
        assert!(translate("de", "{0}: {1}% of the limit used", &["Claude", "80"]).contains("80"));
        // No translation: the English text stays.
        assert_eq!(translate("fr", "no such text {0}", &["x"]), "no such text x");
    }

    #[test]
    fn every_table_row_has_every_language() {
        for table in tables() {
            for (en, row) in table {
                for lang in &LANGUAGES[1..] {
                    assert!(row.contains_key(*lang), "{en:?} lacks {lang}");
                }
            }
        }
    }
}
