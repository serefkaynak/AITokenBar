mod account_limits;
mod alerts;
mod api_usage;
mod archive;
mod balances;
mod budget;
mod claude_code;
mod codex;
mod cursor;
mod dates;
mod health;
mod http;
mod i18n;
mod icon;
mod jsonl_tail;
mod keep_awake;
mod limit_history;
mod local_cli;
mod logscan;
mod model;
mod model_rules;
mod opencode;
mod persist;
mod plan;
mod pricing;
mod proc;
mod provider;
mod secrets;
mod settings;
mod source_fix;
mod status;
mod status_bridge;
mod tray_anim;
mod updater;
mod usage;
mod window_starter;

use chrono::{DateTime, Utc};
use i18n::{t, tf};
use provider::{Provider, ProviderId};
use serde::Serialize;
use std::collections::{BTreeSet, HashMap};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use tauri::menu::{Menu, MenuBuilder, MenuItemBuilder};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, WebviewUrl, WebviewWindow, WebviewWindowBuilder, WindowEvent};
use tauri_plugin_autostart::ManagerExt;
use tauri_plugin_global_shortcut::{GlobalShortcutExt, ShortcutState};
use tauri_plugin_notification::NotificationExt;

const TRAY_ID: &str = "main";
const CLAUDE_GROUP: &str = "claude";

/// What the popover shows.
#[derive(Debug, Clone, Default, Serialize)]
#[serde(rename_all = "camelCase")]
struct Snapshot {
    plan: Option<plan::PlanUsage>,
    plan_error: Option<String>,
    plan_updated: Option<DateTime<Utc>>,
    /// When each Claude limit fills up at the current pace, if that is before it resets.
    five_full_at: Option<DateTime<Utc>>,
    week_full_at: Option<DateTime<Utc>>,
    /// How much of each Claude window has passed, 0…1 (the pace notch on the rings).
    five_pace: Option<f64>,
    week_pace: Option<f64>,
    /// Totals over every source that is on.
    usage: Option<usage::Summary>,
    /// One row per source that is on.
    sources: Vec<SourceView>,
    updated: Option<DateTime<Utc>>,
    refreshing: bool,
    /// False when the plan limits are turned off in the settings.
    plan_limits: bool,
    /// "query" or "statusline".
    plan_source: String,
    /// The budgets that are on.
    budgets: Vec<BudgetLine>,
    /// This month's Claude Code usage at API prices, against the subscription price.
    plan_value: Option<PlanValue>,
    /// Incidents reported on the services' status pages.
    issues: Vec<status::Issue>,
    /// The sources that were working and stopped (by display name).
    errors: Vec<String>,
    /// A newer version, when there is one.
    update_version: Option<String>,
    update_status: Option<String>,
    updating: bool,
    auto_start_status: Option<String>,
    /// The PC is being kept awake right now.
    keeping_awake: bool,
    /// Data older than this many seconds is shown as stale.
    stale_after: u64,
    ring_pace: bool,
    language: &'static str,
    version: &'static str,
}

#[derive(Debug, Clone, Serialize)]
struct BudgetLine {
    id: &'static str,
    name: String,
    spent: f64,
    budget: f64,
}

#[derive(Debug, Clone, Serialize)]
struct PlanValue {
    spent: f64,
    price: f64,
}

/// One source's row in the popover.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct SourceView {
    id: ProviderId,
    name: &'static str,
    /// Today's tokens and estimated cost.
    today: u64,
    today_cost: Option<f64>,
    #[serde(skip)]
    month_cost: Option<f64>,
    current_model: Option<String>,
    /// Account balance or status text, for sources without token usage.
    balance: Option<String>,
    /// The source's own plan limits (ChatGPT, Copilot).
    limits: Vec<plan::ModelWindow>,
    error: Option<String>,
    /// The name of the button that helps with the error.
    fix: Option<String>,
    /// Not read yet.
    loading: bool,
}

/// What one source last delivered. After a failed refresh the last good data stays, with the error.
#[derive(Default)]
struct SourceData {
    records: Vec<model::UsageRecord>,
    extras: provider::Extras,
    error: Option<String>,
    loaded: bool,
    /// It has delivered data at least once since the app started.
    succeeded: bool,
}

/// A source as the settings window lists it.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct SourceInfo {
    id: ProviderId,
    name: &'static str,
    hint: String,
    needs_secret: bool,
    secret_label: String,
    has_secret: bool,
    /// It can be chosen for the tray icon: it has plan limits of its own.
    has_limits: bool,
}

/// The limits of one account: Claude, ChatGPT, Copilot…
struct LimitGroup {
    id: String,
    name: String,
    windows: Vec<plan::ModelWindow>,
}

type SharedProvider = Arc<Mutex<Box<dyn Provider>>>;

fn make_providers() -> HashMap<ProviderId, SharedProvider> {
    ProviderId::ALL
        .into_iter()
        .map(|id| {
            let provider: Box<dyn Provider> = match id {
                ProviderId::ClaudeCode => Box::new(claude_code::ClaudeCode::default()),
                ProviderId::Anthropic => Box::new(api_usage::AnthropicAdmin),
                ProviderId::Openai => Box::new(api_usage::OpenAi),
                ProviderId::Cursor => Box::new(cursor::Cursor),
                ProviderId::Codex => Box::new(codex::Codex::default()),
                ProviderId::Chatgpt => Box::new(account_limits::ChatGpt),
                ProviderId::Copilot => Box::new(account_limits::Copilot),
                ProviderId::Gemini => Box::new(local_cli::Gemini::default()),
                ProviderId::Qwen => Box::new(local_cli::Qwen::default()),
                ProviderId::Opencode => Box::new(opencode::OpenCode::default()),
                ProviderId::Deepseek => Box::new(balances::DeepSeek),
                ProviderId::Openrouter => Box::new(balances::OpenRouter),
                ProviderId::Ollama => Box::new(balances::Ollama),
            };
            (id, Arc::new(Mutex::new(provider)))
        })
        .collect()
}

/// The settings as the settings window sees them: the stored ones plus launch at login.
#[derive(Debug, Clone, Serialize, serde::Deserialize)]
#[serde(rename_all = "camelCase")]
struct SettingsView {
    #[serde(flatten)]
    settings: settings::Settings,
    launch_at_login: bool,
}

/// What the settings window shows besides the settings themselves.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct Info {
    version: &'static str,
    language: &'static str,
    bridge_installed: bool,
    /// False when the app runs from a temporary folder: the bridge would break later.
    bridge_stable: bool,
    /// Whether the PC stays awake with the lid closed; None when this PC has no such setting.
    lid_awake: Option<bool>,
    keeping_awake: bool,
    ai_working: bool,
    /// "62% → opus · low": what the model rules say right now.
    model_rule_now: Option<String>,
    model_rule_error: Option<String>,
    auto_start_status: Option<String>,
    update_version: Option<String>,
    update_status: Option<String>,
    updating: bool,
    models: [&'static str; 4],
    efforts: [&'static str; 4],
}

#[derive(Default)]
struct UpdateState {
    available: Option<updater::Release>,
    status: Option<String>,
    working: bool,
}

#[derive(Default)]
struct AppState {
    snapshot: Mutex<Snapshot>,
    settings: Mutex<settings::Settings>,
    /// Wakes the refresh loop when a setting changed.
    wake: tokio::sync::Notify,
    /// The next refresh the loop makes counts as asked for by the user.
    force_next: AtomicBool,
    throttle: Mutex<plan::PlanThrottle>,
    providers: HashMap<ProviderId, SharedProvider>,
    sources: Mutex<HashMap<ProviderId, SourceData>>,
    refreshing: AtomicBool,
    /// What the tray icon shows; it moves only after a refresh (see `tray_anim`).
    shown: Mutex<tray_anim::Shown>,
    /// The frame on the icon right now, for redrawing it when only the badge changes.
    last_frame: Mutex<Option<icon::Frame>>,
    /// Counts tray animations, so a new one stops the one still playing.
    animation: AtomicU64,
    /// When the popover last hid itself; a tray click right after that closed it, so it must not reopen it.
    hidden_at: Mutex<Option<Instant>>,
    persisted: Mutex<persist::Persisted>,
    archive: Mutex<Vec<archive::DayTotal>>,
    archive_saved: Mutex<f64>,
    limit_samples: Mutex<Vec<limit_history::Sample>>,
    error_streaks: Mutex<HashMap<String, u32>>,
    confirmed_errors: Mutex<BTreeSet<String>>,
    issues: Mutex<Vec<status::Issue>>,
    status_answered: Mutex<HashMap<&'static str, f64>>,
    status_wake: tokio::sync::Notify,
    update: Mutex<UpdateState>,
    holder: keep_awake::Holder,
    monitor: Mutex<keep_awake::Monitor>,
    ai_working: AtomicBool,
    keeping_awake: AtomicBool,
    awake_wake: tokio::sync::Notify,
    /// Counts the timers set for the end of the 5-hour window, so only the newest one fires.
    window_timer: AtomicU64,
    starting_window: AtomicBool,
    auto_start_status: Mutex<Option<String>>,
    model_rule_error: Mutex<Option<String>>,
    /// The bridge file as last seen, to notice when Claude Code writes new limits.
    bridge_seen: Mutex<Option<std::time::SystemTime>>,
}

/// "2h 14m", "3d 4h", "12m"; None once the moment has passed.
fn remaining(until: Option<DateTime<Utc>>, now: DateTime<Utc>) -> Option<String> {
    let minutes = (until? - now).num_minutes();
    if minutes < 0 {
        return None;
    }
    let (d, h, m) = ((minutes / 1440).to_string(), (minutes % 1440 / 60).to_string(), minutes % 60);
    Some(if minutes >= 1440 {
        tf("{0}d {1}h", &[&d, &h])
    } else if minutes >= 60 {
        tf("{0}h {1}m", &[&h, &m.to_string()])
    } else {
        tf("{0}m", &[&m.max(1).to_string()])
    })
}

/// Every limit group that has data: Claude first, then the others in source order.
fn limit_groups(state: &AppState) -> Vec<LimitGroup> {
    let mut groups = Vec::new();
    let enabled = state.settings.lock().unwrap().enabled_sources();
    if let Some(plan) = &state.snapshot.lock().unwrap().plan {
        let mut windows = vec![
            plan::ModelWindow { name: provider::window_title(300), window: plan.five_hour.clone(), length: Some(alerts::FIVE_HOURS) },
            plan::ModelWindow { name: provider::window_title(10080), window: plan.week.clone(), length: Some(alerts::WEEK) },
        ];
        windows.extend(plan.models.iter().cloned());
        groups.push(LimitGroup { id: CLAUDE_GROUP.into(), name: "Claude".into(), windows });
    }
    let sources = state.sources.lock().unwrap();
    for id in enabled {
        if let Some(data) = sources.get(&id).filter(|d| !d.extras.limits.is_empty()) {
            groups.push(LimitGroup { id: id.key().into(), name: id.display_name().into(), windows: data.extras.limits.clone() });
        }
    }
    groups
}

/// The limits the tray icon follows (Settings → General → "Show in the tray").
fn tray_group(state: &AppState) -> Option<LimitGroup> {
    let wanted = state.settings.lock().unwrap().tray_group.clone();
    limit_groups(state).into_iter().find(|g| g.id == wanted)
}

/// The tray tooltip: the first two limits with the time until they reset. Windows cuts tooltips at 127 characters.
fn tooltip(group: Option<&LimitGroup>, fallback: &str, now: DateTime<Utc>) -> String {
    let mut lines = vec!["AI Token Bar".to_string()];
    match group {
        Some(group) => {
            for w in group.windows.iter().take(2) {
                let pct = icon::percent_text(Some(w.window.fraction)).unwrap_or_default();
                let name = t(&w.name);
                lines.push(match remaining(w.window.resets_at, now) {
                    Some(left) => format!("{name}: {pct}% · {}", tf("resets in {0}", &[&left])),
                    None => format!("{name}: {pct}%"),
                });
            }
        }
        None => lines.push(fallback.to_string()),
    }
    lines.join("\n").chars().take(127).collect()
}

/// The tray icon is drawn at the size it is shown, so the number stays sharp:
/// 16 px at 100% display scaling, 24 px at 150%, 32 px at 200%.
fn icon_size(app: &AppHandle) -> u32 {
    let scale = app.primary_monitor().ok().flatten().map(|m| m.scale_factor()).unwrap_or(2.0);
    let base = if cfg!(target_os = "macos") { 22.0 } else { 16.0 };
    ((base * scale).round() as u32).clamp(16, 64)
}

/// The dot on the icon's corner: a broken source first, then an incident, then an update.
fn badge(state: &AppState) -> Option<icon::Badge> {
    if !state.settings.lock().unwrap().tray_badge {
        None
    } else if !state.confirmed_errors.lock().unwrap().is_empty() {
        Some(icon::Badge::Error)
    } else if !state.issues.lock().unwrap().is_empty() {
        Some(icon::Badge::Incident)
    } else if state.update.lock().unwrap().available.is_some() {
        Some(icon::Badge::Update)
    } else {
        None
    }
}

fn draw_tray(app: &AppHandle, frame: &icon::Frame) {
    let Some(tray) = app.tray_by_id(TRAY_ID) else { return };
    let state = app.state::<AppState>();
    // Remembered so that a refresh arriving mid-animation continues from what is on screen.
    state.shown.lock().unwrap().limit = frame.limit;
    *state.last_frame.lock().unwrap() = Some(*frame);
    let (colorful, number, second) = {
        let s = state.settings.lock().unwrap();
        (s.colorful, s.tray_number, s.tray_content == "second")
    };
    let mut frame = *frame;
    if second {
        // Only the second limit is shown: it wears the second limit's colours.
        frame.limit = icon::Limit::Week;
    }
    if !number {
        frame.number = None;
    }
    let size = icon_size(app);
    let mut rgba = icon::render_frame(&frame, size, icon::light_taskbar(), colorful);
    if let Some(badge) = badge(&state) {
        icon::stamp_badge(&mut rgba, size, badge);
    }
    let _ = tray.set_icon(Some(tauri::image::Image::new_owned(rgba, size, size)));
}

/// Draws the icon again as it is (a badge appeared or went, a look setting changed).
fn redraw_tray(app: &AppHandle) {
    let frame = *app.state::<AppState>().last_frame.lock().unwrap();
    if let Some(frame) = frame {
        draw_tray(app, &frame);
    }
}

/// After a refresh: the icon turns to the second limit for a while, then back to the first.
fn advance_tray(app: &AppHandle) {
    let state = app.state::<AppState>();
    let group = tray_group(&state);
    let value = |index: usize| group.as_ref().and_then(|g| g.windows.get(index)).map(|w| w.window.fraction);
    let (content, week_seconds, animate) = {
        let s = state.settings.lock().unwrap();
        (s.tray_content.clone(), s.week_seconds, s.animations)
    };
    let (five, week, week_ms) = match content.as_str() {
        "first" => (value(0), value(1), 0),
        "second" => (value(1), None, 0),
        _ => (value(0), value(1), week_seconds * 1000),
    };
    let options = tray_anim::Options { week_ms, animate };
    let frames = {
        let mut shown = state.shown.lock().unwrap();
        let (next, frames) = tray_anim::step(&shown, five, week, &options);
        // `limit` keeps tracking what is on screen (set in `draw_tray`); only the values move on.
        (shown.five, shown.week) = (next.five, next.week);
        frames
    };
    let ticket = state.animation.fetch_add(1, Ordering::SeqCst) + 1;
    let app = app.clone();
    tauri::async_runtime::spawn(async move {
        for (frame, ms) in frames {
            if app.state::<AppState>().animation.load(Ordering::SeqCst) != ticket {
                return;
            }
            draw_tray(&app, &frame);
            if ms > 0 {
                tokio::time::sleep(Duration::from_millis(ms)).await;
            }
        }
    });
}

/// The display name of a confirmed error ("plan" → Claude limits).
fn error_name(key: &str) -> String {
    if key == "plan" {
        return t("Claude limits");
    }
    ProviderId::ALL.into_iter().find(|id| id.key() == key).map_or(key.to_string(), |id| id.display_name().to_string())
}

fn current_snapshot(app: &AppHandle) -> Snapshot {
    let state = app.state::<AppState>();
    let mut snapshot = state.snapshot.lock().unwrap().clone();
    let now = Utc::now();
    snapshot.refreshing = state.refreshing.load(Ordering::SeqCst);
    {
        let s = state.settings.lock().unwrap();
        snapshot.plan_limits = s.plan_limits;
        snapshot.plan_source = s.plan_source.clone();
        snapshot.stale_after = health::stale_after(s.refresh_seconds);
        snapshot.ring_pace = s.ring_pace;
        if let Some(usage) = &snapshot.usage {
            for (id, name, spent, budget) in [("daily", "Daily budget", usage.today_cost, s.budget_daily), ("monthly", "Monthly budget", usage.month_cost, s.budget_monthly)] {
                if budget > 0.0 {
                    snapshot.budgets.push(BudgetLine { id, name: t(name), spent: spent.unwrap_or(0.0), budget });
                }
            }
        }
        let spent = snapshot.sources.iter().find(|v| v.id == ProviderId::ClaudeCode).and_then(|v| v.month_cost).unwrap_or(0.0);
        if s.plan_price > 0.0 && spent > 0.0 {
            snapshot.plan_value = Some(PlanValue { spent, price: s.plan_price });
        }
    }
    if let Some(plan) = &snapshot.plan {
        snapshot.five_full_at = alerts::exhaustion(plan.five_hour.fraction, plan.five_hour.resets_at, alerts::FIVE_HOURS, now);
        snapshot.week_full_at = alerts::exhaustion(plan.week.fraction, plan.week.resets_at, alerts::WEEK, now);
        snapshot.five_pace = alerts::pace(plan.five_hour.resets_at, Some(alerts::FIVE_HOURS), now);
        snapshot.week_pace = alerts::pace(plan.week.resets_at, Some(alerts::WEEK), now);
    }
    snapshot.issues = state.issues.lock().unwrap().clone();
    let confirmed = state.confirmed_errors.lock().unwrap().clone();
    let order = std::iter::once("plan").chain(ProviderId::ALL.into_iter().map(|id| id.key()));
    snapshot.errors = order.filter(|key| confirmed.contains(*key)).map(error_name).collect();
    {
        let update = state.update.lock().unwrap();
        snapshot.update_version = update.available.as_ref().map(|r| r.version.clone());
        snapshot.update_status = update.status.clone();
        snapshot.updating = update.working;
    }
    snapshot.auto_start_status = state.auto_start_status.lock().unwrap().clone();
    snapshot.keeping_awake = state.keeping_awake.load(Ordering::SeqCst);
    snapshot.language = i18n::current();
    snapshot.version = updater::current();
    snapshot
}

/// Sends the state to the popover and updates the tooltip. The icon itself changes in `advance_tray`.
fn publish(app: &AppHandle) {
    let snapshot = current_snapshot(app);
    if let Some(tray) = app.tray_by_id(TRAY_ID) {
        let state = app.state::<AppState>();
        let fallback = if !snapshot.plan_limits {
            t("Claude limits are turned off")
        } else if snapshot.plan_error.is_some() {
            t("Claude limits unavailable")
        } else {
            t("Loading…")
        };
        let _ = tray.set_tooltip(Some(tooltip(tray_group(&state).as_ref(), &fallback, Utc::now())));
    }
    let _ = app.emit("state", snapshot);
}

fn source_view(id: ProviderId, data: Option<&SourceData>, now: DateTime<Utc>) -> SourceView {
    let summary = data.map(|d| usage::summarize(&d.records, now));
    let error = data.and_then(|d| d.error.clone());
    SourceView {
        id,
        name: id.display_name(),
        today: summary.as_ref().map_or(0, |s| s.today.total()),
        today_cost: summary.as_ref().and_then(|s| s.today_cost),
        month_cost: summary.as_ref().and_then(|s| s.month_cost),
        current_model: summary.and_then(|s| s.current_model),
        balance: data.and_then(|d| d.extras.balance.clone()),
        limits: data.map(|d| d.extras.limits.clone()).unwrap_or_default(),
        fix: error.as_ref().map(|_| source_fix::fix_for(id).label()),
        error,
        loading: !data.is_some_and(|d| d.loaded),
    }
}

fn notify(app: &AppHandle, title: &str, body: &str) {
    if app.state::<AppState>().settings.lock().unwrap().notify_enabled {
        let _ = app.notification().builder().title(title).body(body).show();
    }
}

/// Threshold and reset notifications for every limit group (Claude, ChatGPT, Copilot…); the low-balance warning.
/// What was already announced is always kept up to date; a notification goes out only when they are on.
fn notify_limits(app: &AppHandle) {
    let state = app.state::<AppState>();
    let groups = limit_groups(&state);
    let floor = state.settings.lock().unwrap().balance_below;
    let balances: Vec<(ProviderId, f64)> = state.sources.lock().unwrap().iter().filter_map(|(id, d)| Some((*id, d.extras.balance_value?))).collect();
    let now = Utc::now();
    let mut notes: Vec<(String, String)> = Vec::new();
    {
        let mut persisted = state.persisted.lock().unwrap();
        let before = persisted.clone();
        for group in &groups {
            for (index, item) in group.windows.iter().enumerate() {
                let alert = persisted.alerts.entry(format!("{}.{index}", group.id)).or_default();
                let what = format!("{} · {}", group.name, t(&item.name));
                for event in alerts::evaluate(&item.window, alert) {
                    notes.push(match event {
                        alerts::Event::Threshold(level) => (
                            tf("{0}: {1}% of the limit used", &[&what, &level.to_string()]),
                            remaining(item.window.resets_at, now).map(|left| tf("resets in {0}", &[&left])).unwrap_or_default(),
                        ),
                        alerts::Event::Reset => (tf("{0}: the limit has reset", &[&what]), t("You have full capacity again.")),
                    });
                }
            }
        }
        // Balance: once when it first drops below the line; cleared when it rises above it again.
        for (id, value) in balances {
            let low = floor > 0.0 && value < floor;
            let was = persisted.low_balance.insert(id.key().into(), low).unwrap_or(false);
            if low && !was {
                notes.push((tf("{0}: balance is low", &[id.display_name()]), tf("Remaining: {0}", &[&provider::usd(value)])));
            }
        }
        if *persisted != before {
            persisted.save();
        }
    }
    for (title, body) in notes {
        notify(app, &title, &body);
    }
}

/// Announces 80% and 100% of a budget, once each per period.
fn notify_budgets(app: &AppHandle) {
    let state = app.state::<AppState>();
    let now = Utc::now();
    let (daily, monthly) = {
        let s = state.settings.lock().unwrap();
        (s.budget_daily, s.budget_monthly)
    };
    let (today, month) = match &state.snapshot.lock().unwrap().usage {
        Some(u) => (u.today_cost.unwrap_or(0.0), u.month_cost.unwrap_or(0.0)),
        None => return,
    };
    let mut notes = Vec::new();
    {
        let mut persisted = state.persisted.lock().unwrap();
        let before = persisted.clone();
        for (id, name, limit, spent, period) in [
            ("daily", "Daily budget", daily, today, budget::day_period(now)),
            ("monthly", "Monthly budget", monthly, month, budget::month_period(now)),
        ] {
            let crossed = budget::evaluate(spent, limit, &period, persisted.budgets.entry(id.into()).or_default());
            if let Some(crossed) = crossed {
                let title = if crossed >= 100 { tf("{0} exceeded", &[&t(name)]) } else { tf("{0}: {1}% spent", &[&t(name), &crossed.to_string()]) };
                notes.push((title, format!("≈{} / {}", provider::usd(spent), provider::usd(limit))));
            }
        }
        if *persisted != before {
            persisted.save();
        }
    }
    for (title, body) in notes {
        notify(app, &title, &body);
    }
}

/// The fill level the model rules look at; None without plan data.
fn model_rule_percent(state: &AppState) -> Option<f64> {
    // For trying it out: AITOKENBAR_DEBUG_PERCENT=62 sets the level by hand.
    if let Some(forced) = std::env::var("AITOKENBAR_DEBUG_PERCENT").ok().and_then(|v| v.parse().ok()) {
        return Some(forced);
    }
    let week = state.settings.lock().unwrap().model_rules_metric == "week";
    let snapshot = state.snapshot.lock().unwrap();
    let plan = snapshot.plan.as_ref()?;
    let window = if week { &plan.week } else { &plan.five_hour };
    // A window past its reset counts as reset.
    if window.resets_at.is_some_and(|r| r < Utc::now()) {
        return Some(0.0);
    }
    Some(window.fraction * 100.0)
}

/// Writes Claude Code's model and effort to its settings file by the fill level; announces a change.
fn apply_model_rules(app: &AppHandle) {
    let state = app.state::<AppState>();
    let (enabled, remind, rules) = {
        let s = state.settings.lock().unwrap();
        (s.model_rules_enabled, s.model_rules_remind, s.model_rules.clone())
    };
    if !enabled {
        *state.model_rule_error.lock().unwrap() = None;
        return;
    }
    let Some(percent) = model_rule_percent(&state) else { return };
    let result = model_rules::sync_hook(remind).and_then(|_| {
        let mut persisted = state.persisted.lock().unwrap();
        let changed = model_rules::evaluate(&rules, &mut persisted.model_rule_applied, percent, Utc::now().timestamp() as f64)?;
        if changed.is_some() {
            persisted.save();
        }
        Ok(changed)
    });
    match result {
        Ok(changed) => {
            *state.model_rule_error.lock().unwrap() = None;
            if let Some(rule) = changed {
                notify(
                    app,
                    &tf("Claude Code model: {0} · {1}", &[&rule.model, &rule.effort]),
                    &tf("Limit at {0}%. New sessions start with this; in an open session type /model {1}.", &[&(percent.round() as i64).to_string(), &rule.model]),
                );
            }
        }
        Err(e) => *state.model_rule_error.lock().unwrap() = Some(e),
    }
}

/// Writes the current limit values and the daily usage totals to the history.
fn record_history(app: &AppHandle) {
    let state = app.state::<AppState>();
    let now = Utc::now();
    let stamp = now.timestamp() as f64;
    // When the Claude limit could not be read, the old value on screen is not written again.
    let plan_failed = state.snapshot.lock().unwrap().plan_error.is_some();
    let new: Vec<limit_history::Sample> = limit_groups(&state)
        .into_iter()
        .filter(|g| !(g.id == CLAUDE_GROUP && plan_failed))
        .flat_map(|g| {
            g.windows.into_iter().enumerate().map(move |(index, w)| limit_history::Sample {
                t: stamp,
                group: g.id.clone(),
                index,
                name: w.name,
                fraction: w.window.fraction,
                resets_at: w.window.resets_at.map(|r| r.timestamp() as f64),
            })
        })
        .collect();
    {
        let mut samples = state.limit_samples.lock().unwrap();
        let updated = limit_history::appended(&samples, &new, stamp);
        if updated != *samples {
            limit_history::save(&updated);
            *samples = updated;
        }
    }

    // Daily totals: written to disk at most every 10 minutes, or when a new day appears.
    let fresh = {
        let sources = state.sources.lock().unwrap();
        let entries: Vec<(ProviderId, &model::UsageRecord)> = sources.iter().flat_map(|(id, d)| d.records.iter().map(move |r| (*id, r))).collect();
        archive::totals(&entries)
    };
    let mut stored = state.archive.lock().unwrap();
    let updated = archive::merged(&stored, &fresh, now);
    if updated == *stored {
        return;
    }
    let days = |rows: &[archive::DayTotal]| rows.iter().map(|r| r.day.clone()).collect::<BTreeSet<_>>();
    let new_day = days(&updated) != days(&stored);
    *stored = updated;
    let mut saved = state.archive_saved.lock().unwrap();
    if new_day || stamp - *saved > 600.0 {
        archive::save(&stored);
        *saved = stamp;
    }
}

/// Counts the sources that fail. `immediately`: a manual refresh confirms an error at once.
fn confirm_errors(app: &AppHandle, immediately: bool) {
    let state = app.state::<AppState>();
    let mut failing: BTreeSet<String> = state
        .sources
        .lock()
        .unwrap()
        .iter()
        .filter(|(_, d)| health::is_broken(d.error.is_some(), d.succeeded))
        .map(|(id, _)| id.key().to_string())
        .collect();
    {
        let snapshot = state.snapshot.lock().unwrap();
        if snapshot.plan_error.is_some() && snapshot.plan_updated.is_some() {
            failing.insert("plan".into());
        }
    }
    let mut streaks = state.error_streaks.lock().unwrap();
    *streaks = health::streaks(&streaks, &failing);
    let mut confirmed = state.confirmed_errors.lock().unwrap();
    *confirmed = health::confirmed(&streaks, &confirmed, immediately);
}

/// Asks the refresh loop for a refresh that counts as asked for by the user.
fn request_refresh(app: &AppHandle) {
    let state = app.state::<AppState>();
    state.force_next.store(true, Ordering::SeqCst);
    state.wake.notify_one();
}

/// While the 5-hour window runs, sets a timer for its end (for fresh data and the reset notification);
/// when it is over and auto-start is on, starts the next one.
fn schedule_auto_start(app: &AppHandle) {
    let state = app.state::<AppState>();
    let ticket = state.window_timer.fetch_add(1, Ordering::SeqCst) + 1;
    let (limits, bridge, auto) = {
        let s = state.settings.lock().unwrap();
        (s.plan_limits, s.plan_source == "statusline", s.auto_start)
    };
    // Without any limit data no message is sent blindly.
    let Some(reset) = state.snapshot.lock().unwrap().plan.as_ref().map(|p| p.five_hour.resets_at) else { return };
    if !limits {
        return;
    }
    let now = Utc::now();
    if let Some(reset) = reset.filter(|r| *r > now) {
        // Ask again shortly after the end; if the window really is over, the branch below runs then.
        let wait = (reset - now).to_std().unwrap_or_default() + Duration::from_secs(20);
        let app = app.clone();
        tauri::async_runtime::spawn(async move {
            tokio::time::sleep(wait).await;
            if app.state::<AppState>().window_timer.load(Ordering::SeqCst) == ticket {
                request_refresh(&app);
            }
        });
        return;
    }
    // With the bridge the window is known only from what Claude Code reports; that the message started a new
    // window cannot be seen. To never send it twice, auto-start works only in query mode.
    if bridge || !auto {
        return;
    }
    let last = state.persisted.lock().unwrap().auto_start_last_sent;
    if now.timestamp() as f64 - last >= window_starter::MIN_INTERVAL {
        tauri::async_runtime::spawn(start_window(app.clone()));
    }
}

/// Sends Claude Code the message that starts a new 5-hour window.
async fn start_window(app: AppHandle) {
    let state = app.state::<AppState>();
    if state.starting_window.swap(true, Ordering::SeqCst) {
        return;
    }
    {
        let mut persisted = state.persisted.lock().unwrap();
        persisted.auto_start_last_sent = Utc::now().timestamp() as f64;
        persisted.save();
    }
    *state.auto_start_status.lock().unwrap() = Some(t("Sending…"));
    publish(&app);
    let message = state.settings.lock().unwrap().auto_start_message.clone();
    let result = tauri::async_runtime::spawn_blocking(move || window_starter::send(&message)).await.unwrap_or_else(|e| Err(e.to_string()));
    let time = chrono::Local::now().format("%H:%M").to_string();
    *state.auto_start_status.lock().unwrap() = Some(match result {
        Ok(()) => tf("Last message {0} — sent.", &[&time]),
        Err(e) => tf("Last attempt {0} — {1}", &[&time, &e]),
    });
    state.starting_window.store(false, Ordering::SeqCst);
    publish(&app);
    tokio::time::sleep(Duration::from_secs(5)).await;
    request_refresh(&app);
}

/// Builds the Claude limits from the record the bridge wrote. No network, no session token.
fn apply_bridge(state: &AppState, now: DateTime<Utc>) {
    let missing = (!status_bridge::installed()).then(|| t("The status line bridge is not installed: Settings → Claude Code → \"Install bridge\"."));
    let record = status_bridge::snapshot_path().as_deref().and_then(status_bridge::read_snapshot);
    let mut s = state.snapshot.lock().unwrap();
    match record {
        Some(record) => {
            s.plan = Some(status_bridge::plan_usage(&record, now.timestamp() as f64));
            s.plan_updated = DateTime::<Utc>::from_timestamp(record.updated as i64, 0);
            s.plan_error = missing;
        }
        None => {
            (s.plan, s.plan_updated) = (None, None);
            s.plan_error = Some(missing.unwrap_or_else(|| t("The bridge is installed. Your limits show up here once you send a message in Claude Code.")));
        }
    }
}

/// What follows new limit data: warnings, model rules, history, the timer for the window's end.
fn after_limits(app: &AppHandle) {
    notify_limits(app);
    apply_model_rules(app);
    record_history(app);
    schedule_auto_start(app);
}

/// `force`: the user asked. It skips the 3-minute wait between limit queries, but not a rate-limit backoff.
async fn refresh(app: AppHandle, force: bool) {
    let state = app.state::<AppState>();
    if state.refreshing.swap(true, Ordering::SeqCst) {
        return;
    }
    publish(&app);
    let now = Utc::now();

    // Every source that is on, each in its own blocking task (files, HTTP).
    let since = usage::since(now);
    let (enabled, live_prices) = {
        let settings = state.settings.lock().unwrap();
        (settings.enabled_sources(), settings.live_prices)
    };
    let prices = tauri::async_runtime::spawn_blocking(move || pricing::refresh_if_due(live_prices));
    let tasks: Vec<_> = enabled
        .iter()
        .map(|&id| {
            let provider = state.providers[&id].clone();
            let task = tauri::async_runtime::spawn_blocking(move || {
                let secret = if id.needs_secret() { secrets::get(id) } else { None };
                let mut provider = provider.lock().unwrap();
                let records = provider.fetch(since, secret.as_deref())?;
                let extras = provider.extras(secret.as_deref())?;
                Ok::<_, provider::ProviderError>((records, extras))
            });
            (id, task)
        })
        .collect();
    let _ = prices.await;
    let mut results = Vec::new();
    for (id, task) in tasks {
        results.push((id, task.await));
    }
    {
        let mut sources = state.sources.lock().unwrap();
        sources.retain(|id, _| enabled.contains(id));
        for (id, result) in results {
            let data = sources.entry(id).or_default();
            data.loaded = true;
            match result {
                Ok(Ok((records, extras))) => {
                    (data.records, data.extras, data.error, data.succeeded) = (records, extras, None, true);
                }
                Ok(Err(e)) => data.error = Some(e.to_string()),
                Err(e) => data.error = Some(e.to_string()),
            }
        }
        let all: Vec<model::UsageRecord> = enabled.iter().filter_map(|id| sources.get(id)).flat_map(|d| d.records.iter().cloned()).collect();
        let views = enabled.iter().map(|&id| source_view(id, sources.get(&id), now)).collect();
        let mut s = state.snapshot.lock().unwrap();
        s.usage = Some(usage::summarize(&all, now));
        s.sources = views;
        s.updated = Some(now);
    }

    // Plan limits. AITOKENBAR_NO_PLAN skips the query: no session token is read, no request is made.
    let stamp = now.timestamp() as f64;
    let (enabled, bridge) = {
        let s = state.settings.lock().unwrap();
        (s.plan_limits, s.plan_source == "statusline")
    };
    if !enabled {
        // Turned off in the settings: the session token is not read and nothing old stays on screen.
        let mut s = state.snapshot.lock().unwrap();
        (s.plan, s.plan_error, s.plan_updated) = (None, None, None);
    } else if bridge {
        apply_bridge(&state, now);
    } else if std::env::var_os("AITOKENBAR_NO_PLAN").is_none() && state.throttle.lock().unwrap().should_fetch(stamp, force) {
        let result = plan::fetch().await;
        let mut throttle = state.throttle.lock().unwrap();
        let mut s = state.snapshot.lock().unwrap();
        match result {
            Ok(usage) => {
                throttle.succeeded(stamp);
                s.plan = Some(usage);
                s.plan_error = None;
                s.plan_updated = Some(now);
            }
            // The last good value stays on screen; the popover says how old it is.
            Err(plan::PlanError::RateLimited) => {
                throttle.rate_limited(stamp);
                s.plan_error = Some(plan::PlanError::RateLimited.to_string());
            }
            Err(e) => {
                throttle.failed(stamp);
                s.plan_error = Some(e.to_string());
            }
        }
    }

    notify_budgets(&app);
    confirm_errors(&app, force);
    after_limits(&app);
    state.refreshing.store(false, Ordering::SeqCst);
    publish(&app);
    advance_tray(&app);
}

/// Asks the status pages of the services whose sources are on.
async fn check_status(app: &AppHandle) {
    let state = app.state::<AppState>();
    let (wanted, interval) = {
        let s = state.settings.lock().unwrap();
        let on = |ids: &[ProviderId]| ids.iter().any(|id| s.source_enabled(*id));
        let mut wanted: Vec<&'static str> = Vec::new();
        if s.plan_limits || on(&[ProviderId::ClaudeCode, ProviderId::Anthropic]) {
            wanted.push("Claude");
        }
        if on(&[ProviderId::Codex, ProviderId::Chatgpt, ProviderId::Openai]) {
            wanted.push("OpenAI");
        }
        (wanted, s.status_minutes as f64 * 60.0)
    };
    let Ok(answers) = tauri::async_runtime::spawn_blocking(move || status::fetch(&wanted)).await else { return };
    let now = Utc::now().timestamp() as f64;
    let changed = {
        let mut answered = state.status_answered.lock().unwrap();
        for (service, answer) in &answers {
            if *answer != status::Answer::Unreachable {
                answered.insert(service, now);
            }
        }
        let mut issues = state.issues.lock().unwrap();
        let merged = status::merge(&issues, &answers, &answered, now, status::keep(interval));
        let changed = merged != *issues;
        *issues = merged;
        changed
    };
    if changed {
        publish(app);
        redraw_tray(app);
    }
}

/// Asks for the latest release. With automatic updates on, a newer one is installed at once.
async fn check_update(app: AppHandle, manual: bool) {
    let state = app.state::<AppState>();
    {
        let mut update = state.update.lock().unwrap();
        if update.working {
            return;
        }
        update.working = true;
    }
    let result = tauri::async_runtime::spawn_blocking(updater::check).await.unwrap_or_else(|e| Err(e.to_string()));
    let found = {
        let mut update = state.update.lock().unwrap();
        update.working = false;
        match result {
            Ok(Some(release)) => {
                update.status = Some(tf("New version: {0}", &[&release.version]));
                update.available = Some(release);
            }
            Ok(None) => {
                update.available = None;
                update.status = manual.then(|| tf("Up to date ({0}).", &[updater::current()]));
            }
            Err(e) => {
                if manual {
                    update.status = Some(tf("Check failed: {0}", &[&e]));
                }
            }
        }
        update.available.is_some()
    };
    publish(&app);
    redraw_tray(&app);
    if found && state.settings.lock().unwrap().update_auto {
        install_update(app.clone()).await;
    }
}

/// Downloads the new version, starts its installer and quits so it can replace the app.
async fn install_update(app: AppHandle) {
    let state = app.state::<AppState>();
    let release = {
        let mut update = state.update.lock().unwrap();
        let Some(release) = update.available.clone().filter(|_| !update.working) else { return };
        update.working = true;
        update.status = Some(t("Downloading…"));
        release
    };
    publish(&app);
    let result = tauri::async_runtime::spawn_blocking(move || updater::install(&release)).await.unwrap_or_else(|e| Err(e.to_string()));
    match result {
        Ok(()) => app.exit(0),
        Err(e) => {
            let mut update = state.update.lock().unwrap();
            update.working = false;
            update.status = Some(tf("Update failed: {0}", &[&e]));
        }
    }
    publish(&app);
}

/// Takes, changes or drops the "stay awake" request by the settings and by what the AI tools are doing.
async fn apply_keep_awake(app: &AppHandle) {
    let state = app.state::<AppState>();
    let (enabled, mode, display) = {
        let s = state.settings.lock().unwrap();
        (s.keep_awake, s.keep_awake_mode.clone(), s.keep_awake_display)
    };
    let working = if enabled && mode == keep_awake::MODE_WORKING {
        let handle = app.clone();
        let now = Utc::now().timestamp_millis() as f64 / 1000.0;
        tauri::async_runtime::spawn_blocking(move || handle.state::<AppState>().monitor.lock().unwrap().sample(now)).await.unwrap_or(false)
    } else {
        state.monitor.lock().unwrap().reset();
        false
    };
    let hold = keep_awake::should_hold(enabled, &mode, working);
    state.holder.set(hold.then_some(display));
    let was_working = state.ai_working.swap(working, Ordering::SeqCst);
    let was_holding = state.keeping_awake.swap(hold, Ordering::SeqCst);
    if was_working != working || was_holding != hold {
        publish(app);
        let _ = app.emit("info", ());
    }
}

/// Registers the shortcut from the settings (again).
fn apply_hotkey(app: &AppHandle) {
    let preset = app.state::<AppState>().settings.lock().unwrap().hotkey.clone();
    let shortcuts = app.global_shortcut();
    let _ = shortcuts.unregister_all();
    let Some((_, keys)) = settings::HOTKEYS.into_iter().find(|(id, keys)| *id == preset && !keys.is_empty()) else { return };
    let _ = shortcuts.on_shortcut(keys, |app, _, event| {
        if event.state == ShortcutState::Pressed {
            toggle_popover(app, None);
        }
    });
}

fn build_menu(app: &AppHandle) -> tauri::Result<Menu<tauri::Wry>> {
    let open = MenuItemBuilder::with_id("open", t("Open")).build(app)?;
    let refresh_item = MenuItemBuilder::with_id("refresh", t("Refresh")).build(app)?;
    let history_item = MenuItemBuilder::with_id("history", format!("{}…", t("History"))).build(app)?;
    let settings_item = MenuItemBuilder::with_id("settings", format!("{}…", t("Settings"))).build(app)?;
    let quit_item = MenuItemBuilder::with_id("quit", t("Quit")).build(app)?;
    MenuBuilder::new(app).items(&[&open, &refresh_item, &history_item, &settings_item]).separator().item(&quit_item).build()
}

/// Applies a new language everywhere outside the web pages: tray menu, tooltip, window titles.
fn apply_language(app: &AppHandle) {
    let setting = app.state::<AppState>().settings.lock().unwrap().language.clone();
    i18n::set(&setting);
    if let (Some(tray), Ok(menu)) = (app.tray_by_id(TRAY_ID), build_menu(app)) {
        let _ = tray.set_menu(Some(menu));
    }
    for (label, title) in [("settings", "AI Token Bar — Settings"), ("history", "AI Token Bar — History")] {
        if let Some(window) = app.get_webview_window(label) {
            let _ = window.set_title(&t(title));
        }
    }
}

fn info(app: &AppHandle) -> Info {
    let state = app.state::<AppState>();
    let (enabled, rules) = {
        let s = state.settings.lock().unwrap();
        (s.model_rules_enabled, s.model_rules.clone())
    };
    let model_rule_now = enabled.then(|| model_rule_percent(&state)).flatten().and_then(|percent| {
        let rule = model_rules::pick(&rules, percent)?;
        Some(format!("{}% → {} · {}", percent.round() as i64, rule.model, rule.effort))
    });
    let update = state.update.lock().unwrap();
    let info = Info {
        version: updater::current(),
        language: i18n::current(),
        bridge_installed: status_bridge::installed(),
        bridge_stable: status_bridge::stable_location(),
        lid_awake: keep_awake::lid::current().map(|actions| actions == (0, 0)),
        keeping_awake: state.keeping_awake.load(Ordering::SeqCst),
        ai_working: state.ai_working.load(Ordering::SeqCst),
        model_rule_now,
        model_rule_error: state.model_rule_error.lock().unwrap().clone(),
        auto_start_status: state.auto_start_status.lock().unwrap().clone(),
        update_version: update.available.as_ref().map(|r| r.version.clone()),
        update_status: update.status.clone(),
        updating: update.working,
        models: model_rules::MODELS,
        efforts: model_rules::EFFORTS,
    };
    info
}

#[tauri::command]
fn get_state(app: AppHandle) -> Snapshot {
    current_snapshot(&app)
}

#[tauri::command]
fn get_settings(app: AppHandle) -> SettingsView {
    SettingsView {
        settings: app.state::<AppState>().settings.lock().unwrap().clone(),
        launch_at_login: app.autolaunch().is_enabled().unwrap_or(false),
    }
}

#[tauri::command(async)]
fn get_info(app: AppHandle) -> Info {
    info(&app)
}

/// Saves the settings and applies them at once. Returns what is now in effect.
#[tauri::command]
fn set_settings(app: AppHandle, settings: SettingsView) -> Result<SettingsView, String> {
    let state = app.state::<AppState>();
    let new = settings.settings.sanitized();
    new.save()?;
    let old = std::mem::replace(&mut *state.settings.lock().unwrap(), new.clone());

    let launcher = app.autolaunch();
    if launcher.is_enabled().unwrap_or(false) != settings.launch_at_login {
        if settings.launch_at_login { launcher.enable() } else { launcher.disable() }.map_err(|e| e.to_string())?;
    }
    if old.language != new.language {
        apply_language(&app);
        let _ = app.emit("language", i18n::current());
    }
    if old.hotkey != new.hotkey {
        apply_hotkey(&app);
    }
    if (old.keep_awake, &old.keep_awake_mode, old.keep_awake_display) != (new.keep_awake, &new.keep_awake_mode, new.keep_awake_display) {
        state.awake_wake.notify_one();
    }
    if (old.status_enabled, old.status_minutes) != (new.status_enabled, new.status_minutes) {
        state.status_wake.notify_one();
    }
    let rules = |s: &settings::Settings| (s.model_rules_enabled, s.model_rules_remind, s.model_rules_metric.clone(), s.model_rules.clone());
    if rules(&old) != rules(&new) {
        // The next refresh writes the rule in effect again; with the rules off, the hook goes.
        let mut persisted = state.persisted.lock().unwrap();
        persisted.model_rule_applied = None;
        persisted.save();
        if !new.model_rules_enabled || !new.model_rules_remind {
            *state.model_rule_error.lock().unwrap() = model_rules::sync_hook(false).err();
        }
    }
    redraw_tray(&app);
    // The refresh loop starts over with the new interval; the refresh redraws the tray icon.
    state.wake.notify_one();
    Ok(get_settings(app))
}

#[tauri::command(async)]
fn get_sources(app: AppHandle) -> Vec<SourceInfo> {
    let with_limits: Vec<ProviderId> = app.state::<AppState>().sources.lock().unwrap().iter().filter(|(_, d)| !d.extras.limits.is_empty()).map(|(id, _)| *id).collect();
    ProviderId::ALL
        .into_iter()
        .map(|id| SourceInfo {
            id,
            name: id.display_name(),
            hint: t(id.hint()),
            needs_secret: id.needs_secret(),
            secret_label: t(id.secret_label()),
            has_secret: id.needs_secret() && secrets::get(id).is_some(),
            has_limits: with_limits.contains(&id) || matches!(id, ProviderId::Chatgpt | ProviderId::Copilot),
        })
        .collect()
}

/// Stores an API key in the system's credential store (empty = remove it) and refreshes.
#[tauri::command(async)]
fn set_secret(app: AppHandle, id: ProviderId, value: String) -> Result<(), String> {
    if !id.needs_secret() {
        return Err("This source takes no key.".into());
    }
    secrets::set(id, &value)?;
    app.state::<AppState>().wake.notify_one();
    Ok(())
}

#[tauri::command]
fn test_notification(app: AppHandle) -> Result<(), String> {
    app.notification().builder().title("AI Token Bar").body(t("Notifications are working.")).show().map_err(|e| e.to_string())
}

#[tauri::command]
async fn check_update_now(app: AppHandle) {
    check_update(app, true).await;
}

#[tauri::command]
async fn install_update_now(app: AppHandle) {
    install_update(app).await;
}

/// Installs or removes the status line bridge in Claude Code's settings.
#[tauri::command(async)]
fn set_bridge(app: AppHandle, install: bool) -> Result<Info, String> {
    if install {
        if !status_bridge::stable_location() {
            return Err(t("Install the app first; the bridge uses the app's path."));
        }
        status_bridge::install()?;
    } else {
        status_bridge::uninstall()?;
    }
    request_refresh(&app);
    Ok(info(&app))
}

#[tauri::command]
async fn send_window_now(app: AppHandle) {
    start_window(app).await;
}

/// Opens the tool, the app or the page that helps with a source's error.
#[tauri::command(async)]
fn fix_source(id: ProviderId) -> Result<(), String> {
    source_fix::run(id)
}

/// Turns "stay awake with the lid closed" on or off. Returns the system's real state afterwards.
#[tauri::command(async)]
fn set_lid_awake(app: AppHandle, on: bool) -> Result<bool, String> {
    let state = app.state::<AppState>();
    let current = keep_awake::lid::current().ok_or_else(|| t("This PC has no lid setting."))?;
    if on {
        if current != (0, 0) {
            let mut persisted = state.persisted.lock().unwrap();
            persisted.lid_previous = Some(current);
            persisted.save();
        }
        keep_awake::lid::set((0, 0))?;
    } else {
        // Back to what it was before; "sleep" when that is not known.
        let previous = state.persisted.lock().unwrap().lid_previous.filter(|p| *p != (0, 0)).unwrap_or((1, 1));
        keep_awake::lid::set(previous)?;
    }
    Ok(keep_awake::lid::current() == Some((0, 0)))
}

/// What the history window shows.
#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct History {
    /// Daily totals in the asked range, for the sources that are on.
    rows: Vec<archive::DayTotal>,
    /// The first day there are records for at all.
    first_day: Option<String>,
    today: String,
    source_names: HashMap<&'static str, &'static str>,
    limits: Vec<LimitStat>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct LimitStat {
    name: String,
    /// In how many windows of the last 7 days the limit passed 95%.
    reached: usize,
    /// The hour of the day (0–23) in which the limit grew most.
    peak_hour: Option<u32>,
    /// The values of the last 7 days, oldest first: (Unix seconds, 0…1).
    points: Vec<(f64, f64)>,
}

#[tauri::command(async)]
fn get_history(app: AppHandle, days: i64) -> History {
    let state = app.state::<AppState>();
    let now = Utc::now();
    let enabled = state.settings.lock().unwrap().enabled_sources();
    let from = archive::day_string(now - chrono::Duration::days(days.clamp(1, archive::KEEP_DAYS) - 1));
    let on = |row: &&archive::DayTotal| enabled.iter().any(|id| id.key() == row.source);
    let stored = state.archive.lock().unwrap();
    let rows: Vec<archive::DayTotal> = stored.iter().filter(on).filter(|r| r.day >= from).cloned().collect();
    let first_day = stored.iter().filter(on).map(|r| r.day.clone()).min();
    drop(stored);

    let since = now.timestamp() as f64 - 7.0 * 86400.0;
    let samples = state.limit_samples.lock().unwrap();
    let mut seen: Vec<(String, usize, String)> = Vec::new();
    for s in samples.iter().filter(|s| s.t >= since) {
        match seen.iter_mut().find(|(group, index, _)| *group == s.group && *index == s.index) {
            Some(entry) => entry.2 = s.name.clone(),
            None => seen.push((s.group.clone(), s.index, s.name.clone())),
        }
    }
    let limits = seen
        .into_iter()
        .map(|(group, index, name)| {
            let owner = if group == CLAUDE_GROUP { "Claude".to_string() } else { error_name(&group) };
            LimitStat {
                name: format!("{owner} · {}", t(&name)),
                reached: limit_history::times_reached(&samples, &group, index, 0.95, since),
                peak_hour: limit_history::peak_hour(&samples, &group, index, since),
                points: samples.iter().filter(|s| s.group == group && s.index == index && s.t >= since).map(|s| (s.t, s.fraction)).collect(),
            }
        })
        .collect();
    History { rows, first_day, today: archive::day_string(now), source_names: ProviderId::ALL.into_iter().map(|id| (id.key(), id.display_name())).collect(), limits }
}

#[tauri::command]
fn open_settings(app: AppHandle) -> Result<(), String> {
    show_window(&app, "settings", "AI Token Bar — Settings", (520.0, 640.0), false).map_err(|e| e.to_string())
}

#[tauri::command]
fn open_history(app: AppHandle) -> Result<(), String> {
    show_window(&app, "history", "AI Token Bar — History", (720.0, 640.0), true).map_err(|e| e.to_string())
}

/// Opens one of the ordinary windows (settings, history), or brings it to the front.
fn show_window(app: &AppHandle, label: &str, title: &str, size: (f64, f64), resizable: bool) -> tauri::Result<()> {
    if let Some(window) = app.get_webview_window(label) {
        window.unminimize()?;
        window.show()?;
        return window.set_focus();
    }
    WebviewWindowBuilder::new(app, label, WebviewUrl::App(format!("index.html#{label}").into()))
        .title(t(title))
        .inner_size(size.0, size.1)
        .min_inner_size(420.0, 400.0)
        .resizable(resizable)
        .maximizable(resizable)
        .center()
        .build()?;
    Ok(())
}

#[tauri::command]
async fn refresh_now(app: AppHandle) {
    // The status pages are asked in their own task: a slow answer must not hold up the refresh.
    app.state::<AppState>().status_wake.notify_one();
    refresh(app, true).await;
}

#[tauri::command]
fn quit(app: AppHandle) {
    app.exit(0);
}

/// Where the popover goes: centred on the tray icon, above it when the taskbar is at the bottom,
/// below it when the icon sits in the top half of the screen. Kept inside the screen.
/// `icon` and `screen` are (x, y, width, height) in physical pixels.
fn popover_position(icon: (f64, f64, f64, f64), window: (f64, f64), screen: (f64, f64, f64, f64), gap: f64) -> (f64, f64) {
    let (ix, iy, iw, ih) = icon;
    let (w, h) = window;
    let (sx, sy, sw, sh) = screen;
    let x = (ix + iw / 2.0 - w / 2.0).min(sx + sw - w - gap).max(sx + gap);
    let below = iy + ih / 2.0 < sy + sh / 2.0;
    let y = if below { iy + ih + gap } else { iy - h - gap };
    (x, y.min(sy + sh - h - gap).max(sy + gap))
}

fn show_popover(window: &WebviewWindow, icon: Option<(f64, f64, f64, f64)>) {
    // Opened by the shortcut or the menu: the icon's place is asked from the tray itself.
    let icon = icon.or_else(|| {
        let rect = window.app_handle().tray_by_id(TRAY_ID)?.rect().ok()??;
        let (position, size) = (rect.position.to_physical::<f64>(1.0), rect.size.to_physical::<f64>(1.0));
        Some((position.x, position.y, size.width, size.height))
    });
    if let (Some(icon), Ok(size)) = (icon, window.outer_size()) {
        let monitor = window
            .app_handle()
            .monitor_from_point(icon.0 + icon.2 / 2.0, icon.1 + icon.3 / 2.0)
            .ok()
            .flatten()
            .or_else(|| window.primary_monitor().ok().flatten());
        if let Some(m) = monitor {
            let screen = (m.position().x as f64, m.position().y as f64, m.size().width as f64, m.size().height as f64);
            let (x, y) = popover_position(icon, (size.width as f64, size.height as f64), screen, 8.0 * m.scale_factor());
            let _ = window.set_position(PhysicalPosition::new(x.round() as i32, y.round() as i32));
        }
    }
    let _ = window.show();
    let _ = window.set_focus();
}

fn toggle_popover(app: &AppHandle, icon: Option<(f64, f64, f64, f64)>) {
    let Some(window) = app.get_webview_window("main") else { return };
    if window.is_visible().unwrap_or(false) {
        let _ = window.hide();
        return;
    }
    // The click that lands on the tray icon first takes focus away from the popover and hides it.
    let just_hidden = app.state::<AppState>().hidden_at.lock().unwrap().is_some_and(|t| t.elapsed() < Duration::from_millis(300));
    if !just_hidden {
        show_popover(&window, icon);
    }
}

/// `aitokenbar --statusline`: see `status_bridge`.
pub fn run_statusline() {
    status_bridge::run();
}

/// `aitokenbar --model-hook`: see `model_rules`.
pub fn run_model_hook() {
    model_rules::run_hook();
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_autostart::init(tauri_plugin_autostart::MacosLauncher::LaunchAgent, None))
        .plugin(tauri_plugin_notification::init())
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        .manage({
            let settings = settings::Settings::load();
            pricing::load_cached(settings.live_prices);
            i18n::set(&settings.language);
            AppState {
                settings: Mutex::new(settings),
                providers: make_providers(),
                persisted: Mutex::new(persist::Persisted::load()),
                archive: Mutex::new(archive::load()),
                limit_samples: Mutex::new(limit_history::load()),
                ..AppState::default()
            }
        })
        .invoke_handler(tauri::generate_handler![
            get_state,
            refresh_now,
            quit,
            get_settings,
            set_settings,
            get_info,
            open_settings,
            open_history,
            get_sources,
            set_secret,
            test_notification,
            check_update_now,
            install_update_now,
            set_bridge,
            send_window_now,
            fix_source,
            set_lid_awake,
            get_history
        ])
        .on_window_event(|window, event| match event {
            // Only the popover behaves this way; the other windows are ordinary windows.
            _ if window.label() != "main" => {}
            // A popover: it closes when you click elsewhere, and closing only hides it.
            WindowEvent::Focused(false) => {
                *window.state::<AppState>().hidden_at.lock().unwrap() = Some(Instant::now());
                let _ = window.hide();
            }
            WindowEvent::CloseRequested { api, .. } => {
                api.prevent_close();
                let _ = window.hide();
            }
            _ => {}
        })
        .setup(|app| {
            #[cfg(target_os = "macos")]
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);

            let menu = build_menu(app.handle())?;
            let size = icon_size(app.handle());
            let empty = icon::Frame { limit: icon::Limit::FiveHour, arc: None, number: None, alpha: 1.0 };
            let colorful = app.state::<AppState>().settings.lock().unwrap().colorful;
            let rgba = icon::render_frame(&empty, size, icon::light_taskbar(), colorful);
            TrayIconBuilder::with_id(TRAY_ID)
                .icon(tauri::image::Image::new_owned(rgba, size, size))
                .tooltip("AI Token Bar")
                .menu(&menu)
                .show_menu_on_left_click(false)
                .on_menu_event(|app, event| match event.id().as_ref() {
                    "open" => {
                        if let Some(window) = app.get_webview_window("main") {
                            show_popover(&window, None);
                        }
                    }
                    "refresh" => request_refresh(app),
                    "history" => {
                        let _ = open_history(app.clone());
                    }
                    "settings" => {
                        let _ = open_settings(app.clone());
                    }
                    "quit" => app.exit(0),
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click { button: MouseButton::Left, button_state: MouseButtonState::Up, rect, .. } = event {
                        let position = rect.position.to_physical::<f64>(1.0);
                        let size = rect.size.to_physical::<f64>(1.0);
                        toggle_popover(tray.app_handle(), Some((position.x, position.y, size.width, size.height)));
                    }
                })
                .build(app)?;
            apply_hotkey(app.handle());

            // Usage and limits, at the refresh interval.
            let handle = app.handle().clone();
            tauri::async_runtime::spawn(async move {
                loop {
                    let state = handle.state::<AppState>();
                    refresh(handle.clone(), state.force_next.swap(false, Ordering::SeqCst)).await;
                    let every = Duration::from_secs(state.settings.lock().unwrap().refresh_seconds);
                    // Sleeps until the next refresh is due, or until a setting changes.
                    let _ = tokio::time::timeout(every, state.wake.notified()).await;
                }
            });

            // The services' status pages, at their own interval.
            let handle = app.handle().clone();
            tauri::async_runtime::spawn(async move {
                loop {
                    let state = handle.state::<AppState>();
                    let (enabled, minutes) = {
                        let s = state.settings.lock().unwrap();
                        (s.status_enabled, s.status_minutes)
                    };
                    if enabled {
                        check_status(&handle).await;
                    } else if !std::mem::take(&mut *state.issues.lock().unwrap()).is_empty() {
                        publish(&handle);
                        redraw_tray(&handle);
                    }
                    let _ = tokio::time::timeout(Duration::from_secs(minutes * 60), state.status_wake.notified()).await;
                }
            });

            // Updates: at launch and every 6 hours.
            let handle = app.handle().clone();
            tauri::async_runtime::spawn(async move {
                loop {
                    check_update(handle.clone(), false).await;
                    tokio::time::sleep(Duration::from_secs(6 * 3600)).await;
                }
            });

            // Keep awake: applied when its settings change, and sampled while it depends on the AI tools.
            let handle = app.handle().clone();
            tauri::async_runtime::spawn(async move {
                loop {
                    apply_keep_awake(&handle).await;
                    let state = handle.state::<AppState>();
                    let watching = {
                        let s = state.settings.lock().unwrap();
                        s.keep_awake && s.keep_awake_mode == keep_awake::MODE_WORKING
                    };
                    if !watching {
                        state.awake_wake.notified().await;
                        continue;
                    }
                    // The first decision needs two samples; the second one follows quickly.
                    let wait = if state.monitor.lock().unwrap().primed() { keep_awake::SAMPLE_INTERVAL } else { 3 };
                    let _ = tokio::time::timeout(Duration::from_secs(wait), state.awake_wake.notified()).await;
                }
            });

            // The status line bridge: when Claude Code writes new limits they show up without waiting for a refresh.
            let handle = app.handle().clone();
            tauri::async_runtime::spawn(async move {
                loop {
                    tokio::time::sleep(Duration::from_secs(2)).await;
                    let state = handle.state::<AppState>();
                    let selected = {
                        let s = state.settings.lock().unwrap();
                        s.plan_limits && s.plan_source == "statusline"
                    };
                    if !selected || state.refreshing.load(Ordering::SeqCst) {
                        continue;
                    }
                    let modified = status_bridge::snapshot_path().and_then(|p| std::fs::metadata(p).ok()).and_then(|m| m.modified().ok());
                    if std::mem::replace(&mut *state.bridge_seen.lock().unwrap(), modified) == modified {
                        continue;
                    }
                    let before = state.snapshot.lock().unwrap().plan.clone();
                    apply_bridge(&state, Utc::now());
                    if state.snapshot.lock().unwrap().plan != before {
                        after_limits(&handle);
                        publish(&handle);
                        advance_tray(&handle);
                    }
                }
            });
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("error while running AI Token Bar");
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::Duration as D;

    #[test]
    fn remaining_time_is_compact() {
        let now = dates::parse("2026-12-22T10:00:00Z").unwrap();
        assert_eq!(remaining(Some(now + D::minutes(134)), now).as_deref(), Some("2h 14m"));
        assert_eq!(remaining(Some(now + D::hours(76)), now).as_deref(), Some("3d 4h"));
        assert_eq!(remaining(Some(now + D::seconds(20)), now).as_deref(), Some("1m"));
        assert_eq!(remaining(Some(now - D::minutes(5)), now), None);
        assert_eq!(remaining(None, now), None);
    }

    #[test]
    fn tooltip_names_the_first_two_limits() {
        let now = dates::parse("2026-12-22T10:00:00Z").unwrap();
        assert_eq!(tooltip(None, "Loading…", now), "AI Token Bar\nLoading…");
        let window = |name: &str, fraction, resets_at| plan::ModelWindow { name: name.into(), window: plan::Window { fraction, resets_at }, length: None };
        let group = LimitGroup {
            id: CLAUDE_GROUP.into(),
            name: "Claude".into(),
            windows: vec![window("5 Hours", 0.42, Some(now + D::minutes(134))), window("Week", 0.63, None), window("Opus", 0.9, None)],
        };
        assert_eq!(tooltip(Some(&group), "", now), "AI Token Bar\n5 Hours: 42% · resets in 2h 14m\nWeek: 63%");
    }

    #[test]
    fn popover_sits_above_a_bottom_taskbar_and_stays_on_screen() {
        let screen = (0.0, 0.0, 1920.0, 1080.0);
        // Icon near the right end of a bottom taskbar.
        let (x, y) = popover_position((1800.0, 1040.0, 24.0, 40.0), (340.0, 500.0), screen, 8.0);
        assert_eq!((x, y), (1572.0, 532.0));
        // Icon in a top bar: the popover opens below it.
        let (_, y) = popover_position((900.0, 0.0, 24.0, 24.0), (340.0, 500.0), screen, 8.0);
        assert_eq!(y, 32.0);
    }
}
