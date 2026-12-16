<img src="Support/icon.png" width="96" align="right" alt="AI Token Bar icon">

# AI Token Bar

A native SwiftUI app that shows your AI token usage in the macOS menu bar. · [Türkçe](README.md)

**[⬇ Download AITokenBar.dmg](https://github.com/serefkaynak/AITokenBar/releases/latest/download/AITokenBar.dmg)** — Apple Silicon and Intel, macOS 14+. Open the DMG and drag the app to Applications. The app is not notarized by Apple, so the first launch may need right-click → Open.

<p align="center">
  <img src="Support/screenshots/menubar-en.png" width="150" alt="Menu bar rings with two percentages"><br><br>
  <img src="Support/screenshots/popover-en.png" width="280" alt="Popover: Claude limits, weekly usage and sources">
  &nbsp;&nbsp;
  <img src="Support/screenshots/popover-multi-en.png" width="280" alt="Popover: Claude and ChatGPT limits together at the top">
  <br><br>
  <img src="Support/screenshots/settings-en.png" width="460" alt="Settings window">
</p>
<p align="center"><img src="Support/screenshots/history-en.png" width="460" alt="History window: daily usage with source, model and project breakdown"></p>
<p align="center"><sub>Left: the default view. Right: Claude and ChatGPT together at the top. Below: Settings. The numbers are sample data; regenerate with <code>scripts/make-screenshots.sh</code>.</sub></p>

**Sources:** Claude Code · ChatGPT (Codex CLI + live plan limits) · GitHub Copilot · OpenRouter · Ollama · Gemini CLI · Qwen Code · DeepSeek (balance) · Anthropic Admin API · OpenAI Admin API · Cursor

**Interface languages:** English (default on first install), Türkçe, Español, Français, Deutsch, 中文

## What it shows
- **Menu bar:** two nested rings and two percentages. The inner ring is your Claude plan's 5-hour limit, the outer ring is the weekly limit — the same data as `/usage` in Claude Code.
- **Popover:** the same rings, larger; percentage and time until reset for both limits; token bars for the last 7 days; today's token total (with cost when known).
- **Colorful animated rings:** the popover rings carry the icon's gradient and rotate slowly. Turn this off in Settings → General for plain, static rings; with macOS "Reduce motion" on they do not rotate.
- **Colorful menu bar icon:** the menu bar rings are colorful too and turn for a few seconds whenever the data refreshes. Settings → General → "Menu bar icon" switches to monochrome or to always-on animation (about 2% CPU).
- **ChatGPT plan limits:** if you use Codex CLI with your ChatGPT account, the 5-hour and weekly limits from the latest Codex session appear as "GPT 5h" / "GPT week" rows. The data comes from Codex's own log, so it only updates when you use Codex, and expired windows are hidden.
- **You choose what sits at the top:** every limit source (Claude, ChatGPT, Copilot) has a "Show at the top of the popover" switch in Settings. Selected sources get rings at the top, the others keep their limits on their own row in the source list below, and the menu bar rings follow the first top source. Default: Claude.
- **One-click fix:** when a source cannot deliver data, an orange exclamation button appears next to the error. For command-line tools (Claude Code, Codex, Gemini CLI, Qwen Code) it opens the tool in Terminal; if the tool is missing it shows the install command and asks, installs only if you agree, then opens the tool. For Cursor it opens the app, and for API-key sources the key page. That source is then retried every half minute until it delivers data (15 minutes at most).
- **History window** ("History" in the popover): a 7- or 30-day daily usage chart (tokens or estimated cost), a breakdown by source / model / project, and how your limits moved over the last 7 days: how often you passed 95% and your busiest hour.
- **Estimated cost for every source:** when a source reports no cost, it is computed from the model price. Current prices are downloaded every few days from a public list (the LiteLLM price file on GitHub); this can be turned off in Settings. With a subscription this is the API equivalent, not your actual bill. If Qwen Code points at a local server, its cost counts as 0.
- **Notifications for every limit:** besides Claude, ChatGPT and Copilot limits also notify at 80% / 95% and on reset; DeepSeek and OpenRouter balances warn when they fall below the amount you choose.
- **Budget** (Settings → Notifications & budget): a daily and a monthly dollar limit. The popover shows how much is spent, you are notified at 80% and 100%, and the cost chart in History gets a daily budget line. It is compared with the estimated cost.
- **Global keyboard shortcut** (Settings → General, off by default): opens and closes the same content in a panel under the menu bar item; click outside or press Esc to close.
- **Pace projection:** if you would run out before the limit resets at the current pace, a line shows when. Otherwise nothing is shown.
- **Per-model weekly limits** (for example Opus): shown as small rows when your account has them.
- **Details:** click the "Today" row for an input / output / cache breakdown, today's most-used models and the month total.
- **Notifications** (on by default): a macOS notification when the 5-hour or weekly limit reaches 80% and 95%, and when a limit you were warned about resets.
- **Service incidents** (on by default): a line in the popover when the Claude or OpenAI status page reports a problem. Checked every 10 minutes, without credentials.
- **Auto-start** (off by default): when the 5-hour window ends, sends a short message with `claude -p` so the next window starts counting right away.
- **Updates:** the app checks GitHub for a new release at launch and every 6 hours, and can install it in one click.

## Build from source
Requires macOS 14+ and the Xcode Command Line Tools (`xcode-select --install`), Swift 5.9+.

```bash
./scripts/build-app.sh   # dist/AITokenBar.app (universal binary)
./scripts/make-dmg.sh    # dist/AITokenBar.dmg (builds the app too)
./scripts/test.sh        # unit tests
./scripts/make-icon.sh   # regenerate the icon (Support/AppIcon.icns)
```

The scripts work with only the Command Line Tools installed; a plain `swift build` needs full Xcode.

## Where the data comes from
| Source | Data | Credentials |
|---|---|---|
| Claude plan limits | `GET api.anthropic.com/api/oauth/usage` (unofficial) | Claude Code's session in the Keychain; macOS asks for permission on first read |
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
| DeepSeek | `GET api.deepseek.com/user/balance`; account balance only (DeepSeek has no token usage query) | API key |
| Service status | `status.claude.com` and `status.openai.com` (`/api/v2/status.json`) | None |

API keys you enter are stored in the macOS Keychain. The Claude session token is sent only to `api.anthropic.com` and is never written anywhere.

## Notes
- **Chat app usage cannot be read.** chatgpt.com, gemini.google.com, chat.deepseek.com and chat.qwen.ai do not expose usage data; the app sees these services only through the local logs of their command-line tools (Codex CLI, Gemini CLI, Qwen Code) and their APIs. Antigravity usage cannot be read either.
- **The live ChatGPT and Copilot limits have not been tried against a real account**; the response format follows documented fields. Both are off by default: these session files are not read unless you enable the source in Settings.
- **The Gemini CLI reader follows the source code of Gemini CLI 0.74** (session log, patch and rewrite records, subagent files). It has not yet been tried on a file from a real Gemini session.
- **Plan limits are queried at most every 3 minutes.** The endpoint can return 429 when polled often; the app then backs off from 5 minutes up to 1 hour, keeps the last good value on screen and says how old it is.
- **Claude Code cost is an estimate** computed from the price table in `Core/Utilities.swift`.
- If you use Claude Code with an API key, the same tokens appear under both "Claude Code" and "Anthropic API" and are counted twice in the total. Disable one of them.
- The app is not sandboxed (it reads local files) and is ad-hoc signed, so macOS may ask for Keychain access again after each update.

## License
[MIT](LICENSE)
