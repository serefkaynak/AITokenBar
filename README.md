<img src="Support/icon.png" width="96" align="right" alt="AI Token Bar icon">

# AI Token Bar

[![Release](https://img.shields.io/github/v/release/serefkaynak/AITokenBar)](https://github.com/serefkaynak/AITokenBar/releases/latest) [![Downloads](https://img.shields.io/github/downloads/serefkaynak/AITokenBar/total)](https://github.com/serefkaynak/AITokenBar/releases) [![Tests](https://github.com/serefkaynak/AITokenBar/actions/workflows/ci.yml/badge.svg)](https://github.com/serefkaynak/AITokenBar/actions) [![License: MIT](https://img.shields.io/github/license/serefkaynak/AITokenBar)](LICENSE) ![macOS 14+](https://img.shields.io/badge/macOS-14%2B-blue)

A native SwiftUI app that shows your AI token usage in the macOS menu bar. · [Türkçe](README.tr.md)

**[⬇ Download AITokenBar.dmg](https://github.com/serefkaynak/AITokenBar/releases/latest/download/AITokenBar.dmg)** — Apple Silicon and Intel, macOS 14+. Open the DMG and drag the app to Applications. The app is signed with a Developer ID and notarized by Apple, so it opens without a warning.

Or with [Homebrew](https://brew.sh):

```sh
brew tap serefkaynak/aitokenbar https://github.com/serefkaynak/AITokenBar
brew trust --cask serefkaynak/aitokenbar/aitokenbar   # recent Homebrew versions require this for third-party taps
brew install --cask aitokenbar
```

[Website](https://serefkaynak.github.io/AITokenBar/) · [Releases](https://github.com/serefkaynak/AITokenBar/releases)

<p align="center">
  <img src="Support/screenshots/menubar-en.png" width="150" alt="Menu bar rings with two percentages"><br>
  <img src="Support/screenshots/menubar-states-en.png" width="460" alt="Icon states: normal, 80% warning, 95%, limit used up, reset sparkle, error badge, work in progress"><br><br>
  <img src="Support/screenshots/popover-en.png" width="280" alt="Popover: Claude limits, weekly usage and sources">
  &nbsp;&nbsp;
  <img src="Support/screenshots/popover-multi-en.png" width="280" alt="Popover: Claude and ChatGPT limits together at the top">
  <br><br>
  <img src="Support/screenshots/settings-en.png" width="460" alt="Settings window">
</p>
<p align="center"><img src="Support/screenshots/history-en.png" width="460" alt="History window: daily usage with source, model and project breakdown"></p>
<p align="center"><sub>Top: the menu bar icon and its states (normal, 80% warning, 95%, limit used up, reset, error badge, work in progress). Left: the default view. Right: Claude and ChatGPT together at the top. Below: Settings. The numbers are sample data; regenerate with <code>scripts/make-screenshots.sh</code>.</sub></p>

**Sources:** Claude Code · ChatGPT (Codex CLI + live plan limits) · GitHub Copilot · OpenRouter · Ollama · Gemini CLI · Qwen Code · OpenCode · DeepSeek (balance) · Anthropic Admin API · OpenAI Admin API · Cursor

**Interface languages:** English (default on first install), Türkçe, Español, Français, Deutsch, 中文

## What it shows
- **Menu bar:** two nested rings and two percentages. The inner ring is your Claude plan's 5-hour limit, the outer ring is the weekly limit — the same data as `/usage` in Claude Code.
- **Popover:** the same rings, larger; percentage and time until reset for both limits; token bars for the last 7 days; today's token total (with cost when known).
- **Colorful animated rings:** the popover rings carry the icon's gradient and rotate slowly. Turn this off in Settings → General for plain, static rings; with macOS "Reduce motion" on they do not rotate.
- **Colorful menu bar icon:** the menu bar rings are colorful too. Settings → General → "Menu bar icon" switches to monochrome or to always-turning colors (about 4% CPU on a three-display Mac).
- **The icon moves only when something happens** (Settings → General → "Menu bar animations", each with a preview button): when a percentage changes, the numbers animate too: a colored strip appears behind the number that changed, its digits roll like a counter from the old value to the new one, the ring empties and a light runs around it and fills it up again, then the number and the icon bounce; at 80%, 95% and 100% the same happens in amber or red and the ring stays that color; when a limit resets the digits roll down in a green strip, the arc unwinds and sparkles (once per window, only after the reset time has really passed); a manual refresh, starting a window or installing an update shows a spinner (5 seconds at most); a source that was working and then fails twice in a row shakes the icon. A small corner badge stays while something needs attention: red for a source that stopped working, amber for a service incident, blue for an available update. The popover says what it is, next to a dot of the same color. If nothing changed, the icon stays still. Off by default: a light that runs around the ring every 15 seconds while an AI tool works, a green check disc when it stops, a flip when the model rules switch the model. The animations are meant to be noticed: about two to five seconds each by default, with an emphasis that repeats; "Repeats" (1×, 2×, 3×) makes them shorter or longer, and "Look" switches between Bold (the default) and Subtle, where only the rings move (the arc glides and the ring pulses). Nothing plays while the display sleeps, in Low Power Mode or with macOS "Reduce motion" on — the colors and the badge still show the right state.
- **ChatGPT plan limits:** if you use Codex CLI with your ChatGPT account, your ChatGPT limits (5 hours, week, or month depending on the plan) appear on their own row. With the "ChatGPT (plan limits)" source enabled they are queried live; otherwise they are read from the latest Codex session log.
- **You choose what sits at the top:** every limit source (Claude, ChatGPT, Copilot) has a "Show at the top of the popover" switch in Settings. Selected sources get rings at the top, the others keep their limits on their own row in the source list below, and the menu bar rings follow the first top source. Default: Claude.
- **One-click fix:** when a source cannot deliver data, an orange exclamation button appears next to the error. For command-line tools (Claude Code, Codex, Gemini CLI, Qwen Code) it opens the tool in Terminal; if the tool is missing it shows the install command and asks, installs only if you agree, then opens the tool. For Cursor it opens the app, and for API-key sources the key page. That source is then retried every half minute until it delivers data (15 minutes at most).
- **History window** ("History" in the popover): a 7-, 30- or 90-day or 1-year daily usage chart (tokens or estimated cost), a breakdown by source / model / project, and how your limits moved over the last 7 days: how often you passed 95% and your busiest hour.
- **Estimated cost for every source:** when a source reports no cost, it is computed from the model price. Current prices are downloaded every few days from a public list (the LiteLLM price file on GitHub); this can be turned off in Settings. With a subscription this is the API equivalent, not your actual bill. If Qwen Code points at a local server, its cost counts as 0.
- **Notifications for every limit:** besides Claude, ChatGPT and Copilot limits also notify at 80% / 95% and on reset; DeepSeek and OpenRouter balances warn when they fall below the amount you choose.
- **Budget** (Settings → Notifications & budget): a daily and a monthly dollar limit. The popover shows how much is spent, you are notified at 80% and 100%, and the cost chart in History gets a daily budget line. It is compared with the estimated cost.
- **Claude Code model rules** (Settings → Sources, off by default): a table that picks Claude Code's model and effort from how full the 5-hour (or weekly) limit is, for example `fable · high` up to 60% and `opus · low` after that. New sessions switch by themselves (the app updates `model` and `effortLevel` in `~/.claude/settings.json`, after making a backup); Claude Code cannot change the model of a running session from outside, so open sessions get a one-time reminder inside the session to type `/model` and `/effort`. An experimental option types those two commands for you into Claude Code sessions running in iTerm2, but only while a session is idle and its input line is empty.
- **Keep Mac awake** (Settings → General, off by default): like `caffeinate`, the Mac does not sleep when idle while the app is running, so long AI command-line jobs keep going; optionally keeps the display on too. You can choose **Only while AI is working**: the app watches the CPU use of the AI command-line tools (Claude Code, Codex, Gemini, Qwen, Copilot, Ollama), keeps the Mac awake while one of them is busy and lets it sleep again 2 minutes after they go idle. A cup icon in the popover shows it is active. A separate switch, **Stay awake with the lid closed**, keeps a laptop running with the lid shut: it asks for the administrator password and changes a system setting (`pmset disablesleep`) that stays on until you turn it off there, even if the app quits.
- **Global keyboard shortcut** (Settings → General, off by default): opens and closes the same content in a panel under the menu bar item; click outside or press Esc to close.
- **Pace projection:** if you would run out before the limit resets at the current pace, a line shows when. Otherwise nothing is shown.
- **Pace marker and reset time in the menu bar** (Settings → General, both off by default): a small notch on each ring shows how much of the window has passed, so an arc ahead of the notch means you are using the limit faster than it resets; the menu bar can also show the time left until the 5-hour limit resets ("2:14").
- **Menu bar content** (Settings → General): both limits (default), only the first, only the second, or just the rings. When the data is old (three missed refreshes, at least 15 minutes) the numbers are drawn dimmed, and the app refreshes right after the Mac wakes from sleep.
- **Extra usage:** if extra usage is enabled on your Claude account, its percentage appears as a small row under the limits.
- **Per-model weekly limits** (for example Opus): shown as small rows when your account has them.
- **History beyond 30 days:** Claude Code deletes its session files after 30 days by default, so an app that only reads them can never show more. AI Token Bar keeps its own daily totals (day, source, model, project name and token counts; no message content) in `~/Library/Application Support/AITokenBar/usage-history.json` for 400 days. The 90-day and 1-year views fill up from the day you install this version.
- **Status line bridge** (Settings → Sources, off by default): a second way to get the Claude limits that touches neither the Keychain nor the session token and makes no network request. Claude Code hands the 5-hour and weekly percentages to its [status line](https://code.claude.com/docs/en/statusline) command after every reply; with the bridge installed that command is this app, which saves the numbers and shows them the moment they change. If you already have a status line it keeps running unchanged, and the limits can be appended to it ("5 Hours 42% · Week 63%"). "Remove bridge" restores your `settings.json` entry.
- **No repeated Keychain prompt** (Settings → Sources → "Read the session with Claude Code's own tool", on by default): Claude Code rewrites its Keychain item every time it renews its session, which drops the "Always Allow" you gave other apps, so a macOS password dialog would come back every few hours. The app therefore reads the item through the macOS `security` tool that Claude Code itself uses, and no dialog appears. If you turn the option off, the item is read directly and macOS asks for permission; the app still keeps that dialog rare: the session is read once and kept in memory, the Keychain is read again only after Claude Code has renewed its session, and a dialog you refuse is not shown again until you press Refresh.
- **Plan value** (Settings → Notifications & budget → "Claude plan price"): enter what you pay per month and the popover shows what this month's Claude Code usage would cost at API prices and how many times your plan price that is. Hover any "≈" amount to see what the estimate means.
- **Current model:** next to each source's name the popover shows the model you are using there right now (the newest record of the last 24 hours).
- **Details:** click the "Today" row for an input / output / cache breakdown, today's most-used models and the month total.
- **Notifications** (on by default): a macOS notification when the 5-hour or weekly limit reaches 80% and 95%, and when a limit you were warned about resets; also when a limit will run out within an hour at the current pace, and when a relevant service incident starts and ends (each can be turned off). Settings has a button to send a test notification.
- **Service incidents** (on by default): an amber dot on the icon and a line in the popover when the Claude or OpenAI status page reports a problem with Claude Code, Codex or the APIs (incidents in other products are ignored). Checked every 5 minutes by default (Settings → General → "Status check interval": 1 to 30 minutes), without credentials.
- **Language** (Settings): System / English / Türkçe / Español / Français / Deutsch / 中文. English is the default on first install; "System" follows the first supported language in your macOS preferences. Changes apply immediately, no restart needed.
- **Settings:** three pages — General, Sources, Notifications & budget. Turn plan limits and sources on or off, enter API keys (stored in the Keychain), set the refresh interval and launch at login.
- **Auto-start** (off by default): when the 5-hour window ends, sends a short message with `claude -p` so the next window starts counting right away. The message text and a "Send now" button are in the same place. It tries at most every 15 minutes and does not run while the Mac sleeps.
- **Updates:** the app checks GitHub for a new release at launch and every 6 hours. When there is one, "Update" appears in Settings and in the popover; one click downloads it, replaces the app and reopens it. With "Install updates automatically" on (off by default) this happens without asking. From 1.18 the app is signed with a stable Developer ID, so macOS asks for Keychain permission once (choose "Always Allow") and not again after updates.

## Build from source
Requires macOS 14+ and the Xcode Command Line Tools (`xcode-select --install`), Swift 5.9+.

```bash
./scripts/build-app.sh   # dist/AITokenBar.app (universal binary)
./scripts/make-dmg.sh    # dist/AITokenBar.dmg (builds the app too)
./scripts/test.sh        # unit tests
./scripts/make-icon.sh   # regenerate the icon (Support/AppIcon.icns)
open dist/AITokenBar.app # or: cp -R dist/AITokenBar.app /Applications/
```

The scripts work with only the Command Line Tools installed; a plain `swift build` needs full Xcode. To build by hand without Xcode:
`SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk swift build --build-system native`
During development: `swift run` (or `open Package.swift` to open it in Xcode → Run).

## Where the data comes from
| Source | Data | Credentials |
|---|---|---|
| Claude plan limits | `GET api.anthropic.com/api/oauth/usage` (unofficial) | Claude Code's session in the Keychain, read through the macOS `security` tool (no dialog); read directly, with a macOS permission dialog, if you turn that option off |
| Claude plan limits (status line bridge) | `rate_limits` in the JSON Claude Code passes to its status line command (documented); 5-hour and weekly limits | None |
| Claude Code | `~/.claude/projects/**/*.jsonl` (+ `~/.config/claude/projects`, `CLAUDE_CONFIG_DIR`) | None |
| Codex CLI | `~/.codex/sessions/**/*.jsonl` + `~/.codex/archived_sessions` (`CODEX_HOME`); tokens only, no cost | None |
| Anthropic | `GET /v1/organizations/usage_report/messages` | Admin key (`sk-ant-admin…`) |
| OpenAI | `GET /v1/organization/usage/completions` + `/v1/organization/costs` | Admin key |
| Cursor | `GET cursor.com/api/dashboard/export-usage-events-csv?strategy=tokens` (unofficial) | Local Cursor session, or the `WorkosCursorSessionToken` cookie |
| ChatGPT (plan limits) | `GET chatgpt.com/backend-api/wham/usage` (unofficial); 5-hour and weekly limits | Codex CLI's `~/.codex/auth.json` session |
| GitHub Copilot | `GET api.github.com/copilot_internal/user` (unofficial); monthly premium request quota | The editor plugin's `~/.config/github-copilot` session |
| OpenRouter | `GET openrouter.ai/api/v1/key` (and `/credits` when readable); remaining credit, today's spend | API key |
| Ollama | `127.0.0.1:11434/api/tags` and `/api/ps`; installed and running models (no tokens) | None |
| Model prices | `raw.githubusercontent.com/BerriAI/litellm/…/model_prices_and_context_window.json`; only the file is downloaded | None |
| Gemini CLI | session logs under `~/.gemini/tmp/<project>/chats/` (subagents included); tokens only | None |
| Qwen Code | `~/.qwen/projects/<project>/chats/*.jsonl`; tokens only | None |
| OpenCode | `~/.local/share/opencode/opencode.db` (`XDG_DATA_HOME`), opened read-only; tokens and the cost OpenCode calculated | None |
| DeepSeek | `GET api.deepseek.com/user/balance`; account balance only (DeepSeek has no token usage query) | API key |
| Service status | `status.claude.com` and `status.openai.com` (`/api/v2/status.json`) | None |

API keys you enter are stored in the macOS Keychain. The Claude session token is sent only to `api.anthropic.com` and is never written anywhere; it is kept in memory while the app runs.

## Notes
- **Chat app usage cannot be read.** chatgpt.com, gemini.google.com, chat.deepseek.com and chat.qwen.ai do not expose usage data; the app sees these services only through the local logs of their command-line tools (Codex CLI, Gemini CLI, Qwen Code) and their APIs. Antigravity usage cannot be read either.
- **The live Copilot limit has not been tried with a valid session**; the response format follows documented fields. ChatGPT and Copilot are off by default: these session files are not read unless you enable the source in Settings.
- **The Gemini CLI reader follows the source code of Gemini CLI 0.74** (session log, patch and rewrite records, subagent files). It has not yet been tried on a file from a real Gemini session.
- **The status line bridge only updates while you use Claude Code.** Usage from claude.ai, the desktop app or another computer shows up with your next Claude Code message. Per-model weekly limits, extra usage and auto-starting the 5-hour window are not available from the bridge; switch the limit source back to "Query with the session" for those. The bridge edits the `statusLine` entry in `~/.claude/settings.json` (a backup is made before the first change); remove the bridge in Settings before deleting the app, otherwise Claude Code keeps calling a command that no longer exists. It has been tried with sample input in the documented format, not yet in a live Claude Code session.
- **"Read the session with Claude Code's own tool" skips the macOS permission dialog** because the `security` tool is already allowed to read that item. It is on by default since 1.27, because the dialog otherwise comes back every few hours; turn it off in Settings → Sources if you want macOS to ask before this app reads the session. Either way the token is used the same way (sent only to `api.anthropic.com`, never stored).
- **Anthropic's terms restrict what third-party tools may do with Claude subscription sign-ins.** The default limit source reads Claude Code's session token on your Mac and uses it only to ask Anthropic for your own usage numbers. If you prefer not to have any tool touch that token, use the status line bridge.
- **Long sessions are read incrementally:** when a Claude Code transcript grows, only the appended lines are parsed (re-reading a 100 MB transcript after one new line went from about a second to about a millisecond).
- **The OpenCode reader was checked against OpenCode 1.18's database.** Older versions that stored JSON files are not read.
- **Plan limits are queried at most every 3 minutes.** The endpoint can return 429 when polled often; the app then backs off from 5 minutes up to 1 hour, keeps the last good value on screen and says how old it is. The "Refresh" button skips the 3-minute wait but not the rate-limit backoff.
- **Cost is an estimate** computed from the downloaded price list, or from the built-in table in `Core/Pricing.swift` when that is unavailable.
- The Anthropic Admin API exists only for organization accounts, and it reports tokens, not cost.
- API sources return daily UTC buckets, so "Today" is approximate in local time.
- The Cursor endpoint is **unofficial** and may change without notice. Columns are matched by name.
- If you use Claude Code with an API key, the same tokens appear under both "Claude Code" and "Anthropic API" and are counted twice in the total. Disable one of them.
- The app is not sandboxed (it reads local files). The released app is signed with a Developer ID; a build you compile yourself without one is ad-hoc signed, so macOS may ask for Keychain access again after each rebuild.

## Structure
```
Sources/AITokenBar/
  AITokenBarApp.swift          Status item (NSStatusItem) + settings window
  Core/Models.swift            ProviderID, TokenBreakdown, the UsageProvider protocol
  Core/UsageStore.swift        Refresh, timer, totals
  Core/Limits.swift            Query throttling, notification thresholds, pace projection
  Core/Pricing.swift           Model prices and cost estimates
  Core/Budget.swift            Daily / monthly budget thresholds
  Core/Notifier.swift          macOS notifications
  Core/ServiceStatus.swift     Status pages
  Core/Localization.swift      Language choice and the `L("tr", "en", es:, fr:, de:, zh:)` translation helper
  Core/Utilities.swift         Formatting, dates, HTTP, Keychain, CSV
  Providers/                   One UsageProvider per source
  Views/                       Popover, settings and history
```
To add a source: add a case to `ProviderID`, write a struct that implements `UsageProvider`, and register it in `UsageStore.providers`.

## Support
AI Token Bar is free and open source. If it is useful to you, you can [support its development on GitHub Sponsors](https://github.com/sponsors/serefkaynak).

## License
[MIT](LICENSE)
