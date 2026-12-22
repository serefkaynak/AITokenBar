# AI Token Bar for Windows

The Windows version of AI Token Bar: a system tray app built with [Tauri 2](https://tauri.app) (Rust core, web UI).
The macOS app in `Sources/` is the reference; logic is ported file by file and the Swift tests are ported with it.

## What works so far
- **Claude plan limits** (5 hours, week, per-model weekly limits, extra usage), read with Claude Code's session in
  `~/.claude/.credentials.json` and asked from `api.anthropic.com/api/oauth/usage` at most every 3 minutes.
- **All sources of the Mac app**, each switched on in Settings → Sources (only Claude Code is on at first):
  Claude Code, Codex CLI (with the ChatGPT limits from its logs), ChatGPT plan limits, GitHub Copilot, Gemini CLI,
  Qwen Code, OpenCode, Cursor, Anthropic and OpenAI Admin APIs, OpenRouter, DeepSeek, Ollama.
  API keys are kept in the Windows Credential Manager.
- **Estimated cost** from a price list downloaded every few days (LiteLLM), or the built-in table.
- **Tray icon:** a ring with the percentage in the middle, showing one limit at a time. It rests on the 5-hour limit
  (violet ring, plain number); after each refresh it turns to the weekly limit (blue ring, blue number) for
  30 seconds and then back. A percentage that changed glides from the old value to the new one.
  Amber from 80%, red from 95%. The tooltip gives both percentages and the time until each resets.
- **Popover** (left click on the tray icon): both rings with reset times and "at this pace, runs out" projection,
  budgets and plan value, today's tokens and cost over all sources, the last 7 days, and a row per source with a
  one-click fix when it fails. Notices for a broken source, a service incident or an update. Data that is too old is dimmed.
  Right click: Open, Refresh, History, Settings, Quit.
- **Notifications and budget:** limits at 80% and 95% and when they reset (Claude, ChatGPT, Copilot), low balance
  (DeepSeek, OpenRouter), daily and monthly budget at 80% and 100%, plan value against the subscription price.
- **History window:** 7 / 30 / 90 / 365 days in tokens or cost, by source, model and project, and how the limits
  moved over the last 7 days. Daily totals are kept for 400 days in `usage-history.json`, limits for 30 days in
  `limit-history.json`.
- **Service incidents** from the public status pages of Claude and OpenAI, at their own interval.
- **Languages:** English, Türkçe, Español, Français, Deutsch, 中文, or the system's. The Mac app's translations
  are reused (`scripts/extract-i18n.py` collects them into `src/i18n/mac.json`); texts only this app has are in
  `src/i18n/windows.json`. `scripts/missing-i18n.py` lists texts without a translation.
- **System:** launch at login, a global shortcut for the popover, keep the PC awake (always, or only while an AI
  command-line tool is working; display on; lid closed), updates from GitHub Releases (checked at launch and every
  6 hours; a release counts once it carries a `…-setup.exe`).
- **Tray options:** whose limits the icon follows (Claude, ChatGPT, Copilot), both limits or only one, number in the
  ring or ring only, corner badge (red: broken source, amber: incident, blue: update), pace notch on the popover's rings.
- **Claude Code extras:** limits from the status line bridge instead of the session query (`aitokenbar --statusline`),
  model rules by limit with a reminder hook for open sessions (`aitokenbar --model-hook`), auto-start of the next
  5-hour window (`claude -p`). All three change or use Claude Code's own setup only when switched on; a backup of
  `~/.claude/settings.json` is made before the first change.
- **Settings** are kept in `%APPDATA%\AITokenBar\settings.json`; what was already announced in `state.json`.

Not ported: the live model switch (it types into iTerm2 on the Mac), the Mac app's individual menu bar animations
(this app has its own tray animation with one on/off switch), and reading the session through the macOS `security`
tool. Claude Code running inside WSL is not read yet. Where Copilot, Cursor and OpenCode keep their files on Windows
has not been checked on a real machine.

A development build (`pnpm tauri dev`) does not install the status line bridge or the reminder hook: its path does
not last. On a Mac it keeps its files apart from the Mac app's (`…-tauri.json`).

## Develop
Requires Rust, Node 22+ and pnpm. It also runs on macOS for development (there the session is read from the Keychain
with the `security` tool, as the Mac app does).

```sh
pnpm install
pnpm tauri dev              # run with live reload
(cd src-tauri && cargo test) # unit tests
pnpm tauri build            # on Windows: src-tauri/target/release/bundle/nsis/*.exe
```

`AITOKENBAR_NO_PLAN=1` skips the plan limit query (no session token is read, no request is made).

## Structure
```
src-tauri/src/
  lib.rs             tray, windows, refresh and background loops        (AITokenBarApp.swift, UsageStore.swift)
  provider.rs        source ids, the Provider trait, errors              (Core/Models.swift)
  claude_code.rs     Claude Code JSONL reader                            (Providers/ClaudeCodeProvider.swift)
  codex.rs           Codex CLI logs and their ChatGPT limits             (Providers/CodexProvider.swift)
  local_cli.rs       Gemini CLI, Qwen Code                               (Providers/LocalCLIProviders.swift)
  balances.rs        DeepSeek, OpenRouter, Ollama                        (LocalCLIProviders.swift, MoreProviders.swift)
  account_limits.rs  ChatGPT and Copilot plan limits                     (Providers/AccountLimitProviders.swift)
  api_usage.rs       Anthropic and OpenAI Admin APIs                     (Providers/APIProviders.swift)
  opencode.rs        OpenCode database                                   (Providers/OpenCodeProvider.swift)
  cursor.rs          Cursor usage export, CSV                            (Providers/CursorProvider.swift)
  plan.rs            Claude plan limits, query throttle                  (Providers/PlanLimits.swift, Core/Limits.swift)
  pricing.rs         model prices and cost estimates                     (Core/Pricing.swift)
  jsonl_tail.rs      incremental JSONL reading                           (Core/Utilities.swift)
  logscan.rs, http.rs, secrets.rs   file search, HTTP, key storage       (Core/Utilities.swift)
  usage.rs           today / 7 days / month totals
  alerts.rs          limit thresholds, resets, pace projection          (Core/Limits.swift)
  budget.rs          daily and monthly budget                           (Core/Budget.swift)
  status.rs          service status pages                               (Core/ServiceStatus.swift)
  archive.rs         daily totals kept for 400 days                     (Core/UsageArchive.swift)
  limit_history.rs   limit values kept for 30 days                      (Core/LimitHistory.swift)
  health.rs          which source errors light the badge                (UsageStore.swift)
  keep_awake.rs      stay awake, AI tool activity, lid setting          (Core/KeepAwake.swift)
  updater.rs         GitHub Releases update                             (Core/Updater.swift)
  model_rules.rs     model by limit, reminder hook                      (Core/ModelRules.swift)
  status_bridge.rs   status line bridge                                 (Core/StatusBridge.swift)
  window_starter.rs  auto-start of the 5-hour window                    (Core/WindowStarter.swift)
  source_fix.rs      one-click fix for a failing source                 (Core/SourceFix.swift)
  i18n.rs            languages                                          (Core/Localization.swift)
  persist.rs         what was already announced, kept between runs
  settings.rs        settings file
  icon.rs            tray icon drawing
  tray_anim.rs       what the tray icon does after each refresh
src/                 popover, settings and history UI (TypeScript, no framework)
scripts/             translation table tools
```
