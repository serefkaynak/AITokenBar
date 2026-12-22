//! What the app remembers between runs that is not a setting: which warnings were already sent,
//! when the last auto-start message went out, and so on. `state.json` in the app's folder.
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct Persisted {
    /// Limit warnings already sent, by "group.index" ("claude.0", "chatgpt.1"…).
    pub alerts: BTreeMap<String, crate::alerts::State>,
    /// Budget warnings already sent ("daily", "monthly").
    pub budgets: BTreeMap<String, crate::budget::State>,
    /// Sources whose balance is below the warning line (warned once until it rises again).
    pub low_balance: BTreeMap<String, bool>,
    /// When the last auto-start message was sent, Unix seconds.
    pub auto_start_last_sent: f64,
    /// The model rule last written to Claude Code's settings: "model/effort".
    pub model_rule_applied: Option<String>,
    /// The lid-close actions (on mains, on battery) before "stay awake with the lid closed" changed them.
    pub lid_previous: Option<(u32, u32)>,
}

fn file() -> Option<std::path::PathBuf> {
    let name = if cfg!(target_os = "macos") { "state-tauri.json" } else { "state.json" };
    crate::settings::app_dir().map(|d| d.join(name))
}

impl Persisted {
    pub fn load() -> Persisted {
        file().and_then(|f| std::fs::read(f).ok()).and_then(|data| serde_json::from_slice(&data).ok()).unwrap_or_default()
    }

    pub fn save(&self) {
        if let (Some(path), Ok(data)) = (file(), serde_json::to_vec_pretty(self)) {
            let _ = crate::settings::write_atomic(&path, &data);
        }
    }
}
