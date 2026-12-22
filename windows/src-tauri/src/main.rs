// Prevents additional console window on Windows in release, DO NOT REMOVE!!
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

fn main() {
    // Claude Code calls the app itself for its status line and its prompt hook; those calls only read
    // their input, print one line and end. No window, no tray icon.
    match std::env::args().nth(1).as_deref() {
        Some("--statusline") => aitokenbar_lib::run_statusline(),
        Some("--model-hook") => aitokenbar_lib::run_model_hook(),
        _ => aitokenbar_lib::run(),
    }
}
