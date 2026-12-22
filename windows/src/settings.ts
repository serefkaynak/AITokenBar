import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { esc, setLanguage, t } from "./i18n";

interface Rule { threshold: number; model: string; effort: string }
interface Settings {
  refreshSeconds: number; weekSeconds: number; animations: boolean; colorful: boolean;
  planLimits: boolean; sources: Record<string, boolean>; livePrices: boolean; language: string;
  trayGroup: string; trayContent: string; trayNumber: boolean; trayBadge: boolean; ringPace: boolean;
  notifyEnabled: boolean; balanceBelow: number; budgetDaily: number; budgetMonthly: number; planPrice: number;
  statusEnabled: boolean; statusMinutes: number;
  keepAwake: boolean; keepAwakeDisplay: boolean; keepAwakeMode: string; hotkey: string; updateAuto: boolean;
  planSource: string; statuslineShowLimits: boolean; autoStart: boolean; autoStartMessage: string;
  modelRulesEnabled: boolean; modelRulesMetric: string; modelRulesRemind: boolean; modelRules: Rule[];
  launchAtLogin: boolean;
}
interface SourceInfo { id: string; name: string; hint: string; needsSecret: boolean; secretLabel: string; hasSecret: boolean; hasLimits: boolean }
interface Info {
  version: string; language: string; bridgeInstalled: boolean; bridgeStable: boolean; lidAwake: boolean | null;
  keepingAwake: boolean; aiWorking: boolean; modelRuleNow: string | null; modelRuleError: string | null;
  autoStartStatus: string | null; updateVersion: string | null; updateStatus: string | null; updating: boolean;
  models: string[]; efforts: string[];
}

type Options = [string | number, string][];

const LANGUAGES: Options = [["system", "System"], ["en", "English"], ["tr", "Türkçe"], ["es", "Español"], ["fr", "Français"], ["de", "Deutsch"], ["zh", "中文"]];
const HOTKEYS: Options = [["off", "Off"], ["ctrlAltT", "Ctrl + Alt + T"], ["ctrlAltShiftT", "Ctrl + Alt + Shift + T"], ["ctrlAltU", "Ctrl + Alt + U"]];
const TABS = ["General", "Sources", "Claude Code", "Notifications & budget"];

export async function showSettings(root: HTMLElement) {
  document.body.classList.add("settings");
  let settings = await invoke<Settings>("get_settings");
  let sources = await invoke<SourceInfo[]>("get_sources");
  let info = await invoke<Info>("get_info");
  setLanguage(info.language);
  let tab = 0;
  let error = "";
  let note = "";

  const enabled = (id: string) => settings.sources[id] ?? id === "claudeCode";
  const seconds = (n: number) => (n < 60 ? t("{0} seconds", n) : n === 60 ? t("1 minute") : t("{0} minutes", n / 60));
  const minutes = (n: number) => (n === 1 ? t("1 minute") : t("{0} minutes", n));

  /** Saved and applied at once; what comes back is what is really in effect. */
  const save = async (change: Partial<Settings>) => {
    try {
      settings = await invoke<Settings>("set_settings", { settings: { ...settings, ...change } });
      error = "";
    } catch (e) {
      settings = await invoke<Settings>("get_settings");
      error = `${t("Could not save")}: ${e}`;
    }
    info = await invoke<Info>("get_info");
    setLanguage(info.language);
    render();
  };

  /** Runs a command and shows what went wrong, if anything. */
  const run = async (command: string, args: Record<string, unknown> = {}) => {
    try {
      const result = await invoke<unknown>(command, args);
      error = "";
      return result;
    } catch (e) {
      error = String(e);
      return undefined;
    } finally {
      info = await invoke<Info>("get_info");
      render();
    }
  };

  const head = (title: string, hint: string) => `<span><b>${esc(t(title))}</b>${hint ? `<small>${esc(t(hint))}</small>` : ""}</span>`;
  const toggle = (id: keyof Settings, title: string, hint = "") =>
    `<label class="row">${head(title, hint)}<input type="checkbox" data-flag="${id}" ${settings[id] ? "checked" : ""}></label>`;
  const select = (id: keyof Settings, title: string, hint: string, list: Options, numeric = false) => {
    const current = settings[id] as string | number;
    // A value set by hand in the file still shows up, so saving does not silently change it.
    const all = list.some(([v]) => v === current) ? list : [...list, [current, String(current)] as [string | number, string]];
    return `<label class="row">${head(title, hint)}<select data-choice="${id}" ${numeric ? "data-numeric" : ""}>${all
      .map(([v, label]) => `<option value="${v}" ${v === current ? "selected" : ""}>${esc(label)}</option>`)
      .join("")}</select></label>`;
  };
  const amount = (id: keyof Settings, title: string, hint = "") =>
    `<label class="row">${head(title, hint)}<input type="number" class="num" min="0" step="1" data-amount="${id}" value="${settings[id]}"></label>`;
  const action = (title: string, hint: string, id: string, label: string, disabled = false) =>
    `<div class="row">${head(title, hint)}<button data-action="${id}" ${disabled ? "disabled" : ""}>${esc(t(label))}</button></div>`;

  const general = () => {
    const groups: Options = [["claude", "Claude"], ...sources.filter((s) => s.hasLimits && enabled(s.id)).map((s) => [s.id, s.name] as [string, string])];
    const awake = settings.keepAwake
      ? `${select("keepAwakeMode", "When", settings.keepAwakeMode === "working" ? (info.aiWorking ? "Now: AI is working, keeping the PC awake." : "Now: AI is idle, the PC can sleep normally.") : "", [["always", t("Always")], ["working", t("Only while AI is working")]])}
         ${toggle("keepAwakeDisplay", "Keep the display on too")}`
      : "";
    const lid = info.lidAwake == null ? "" : `<label class="row">${head("Stay awake with the lid closed", "Sets the lid-close action of the active power plan to \"do nothing\" and puts it back when turned off. This is a Windows setting: it stays even when AI Token Bar is not running.")}
      <input type="checkbox" data-lid ${info.lidAwake ? "checked" : ""}></label>`;
    return `
    <h2>${t("Language")}</h2>
    <div class="card group">${select("language", "Language", "", LANGUAGES.map(([v, l]) => [v, v === "system" ? t("System") : l]))}</div>
    <h2>${t("Tray icon")}</h2>
    <div class="card group">
      ${select("trayGroup", "Show in the tray", "Whose limits the tray icon follows.", groups)}
      ${select("trayContent", "Limits", "", [["both", t("Both limits")], ["first", t("First limit only (5 hours)")], ["second", t("Second limit only (week)")]])}
      ${settings.trayContent === "both" ? select("weekSeconds", "Show the second limit after a refresh", "The icon rests on the first limit and turns to the second for this long.", [[10, seconds(10)], [30, seconds(30)], [60, seconds(60)], [120, seconds(120)]], true) : ""}
      ${toggle("trayNumber", "Percentage inside the ring", "Off: rings only.")}
      ${toggle("animations", "Animations", "Turning between the limits and gliding to a new value.")}
      ${toggle("colorful", "Colourful icon", "Off: plain taskbar colour. Amber and red warnings stay.")}
      ${toggle("trayBadge", "Corner badge", "Red: a source stopped working · amber: service incident · blue: an update is available.")}
      ${toggle("ringPace", "Pace marker on the rings", "Each ring in the popover gets a small notch showing how much of the window has passed. An arc ahead of the notch means the limit fills before it resets.")}
    </div>
    <h2>${t("Data")}</h2>
    <div class="card group">
      ${select("refreshSeconds", "Refresh interval", "How often the sources are read again. Plan limits are asked for at most every 3 minutes.", [[30, seconds(30)], [60, seconds(60)], [120, seconds(120)], [300, seconds(300)], [600, seconds(600)]], true)}
      ${toggle("statusEnabled", "Show service incidents", "The public status pages of Claude and OpenAI are checked. No credentials are sent. Only problems with Claude Code, the Claude API, Codex and the OpenAI API count.")}
      ${settings.statusEnabled ? select("statusMinutes", "Status check interval", "", [1, 2, 5, 10, 15, 30].map((n) => [n, minutes(n)]), true) : ""}
    </div>
    <h2>${t("System")}</h2>
    <div class="card group">
      ${toggle("launchAtLogin", "Launch at login")}
      ${select("hotkey", "Shortcut to open the popover", "", HOTKEYS.map(([v, l]) => [v, v === "off" ? t("Off") : l]))}
      ${toggle("keepAwake", "Keep the PC awake", "While on, the PC does not go to sleep when idle, so long-running AI command-line jobs keep going. It only applies while AI Token Bar is running.")}
      ${awake}
      ${lid}
    </div>
    <h2>${t("Updates")}</h2>
    <div class="card group">
      ${action(t("Version {0}", info.version), info.updateStatus ?? "", "check", "Check now", info.updating)}
      ${info.updateVersion ? action(t("Update available"), "A new version of AI Token Bar has been released.", "update", t("Update ({0})", info.updateVersion), info.updating) : ""}
      ${toggle("updateAuto", "Install updates automatically")}
    </div>`;
  };

  const sourcesPage = () => `
    <h2>Claude</h2>
    <div class="card group">
      ${toggle("planLimits", "Claude plan limits", "How much of the 5-hour and weekly limits has been used. Where they are read from is chosen on the Claude Code page. Off: nothing is read.")}
    </div>
    <h2>${t("Sources")}</h2>
    <div class="card group">
      ${sources
        .map((s) => {
          const on = enabled(s.id);
          const secret = s.needsSecret && on
            ? `<div class="secret"><input type="password" data-secret="${s.id}" placeholder="${esc(s.secretLabel)}" autocomplete="off" spellcheck="false">
                 <button data-save="${s.id}">${t("Save")}</button>${s.hasSecret ? `<button data-clear="${s.id}">${t("Remove")}</button>` : ""}</div>
               <small>${s.hasSecret ? t("A key is saved in the Windows Credential Manager.") : t("No key saved yet.")}</small>`
            : "";
          return `<div class="src">
            <label class="row"><b>${esc(s.name)}</b><input type="checkbox" data-source="${s.id}" ${on ? "checked" : ""}></label>
            <small>${esc(s.hint)}</small>${secret}</div>`;
        })
        .join("")}
    </div>
    <h2>${t("Prices")}</h2>
    <div class="card group">
      ${toggle("livePrices", "Download current model prices", "For cost estimates, a public price list (the LiteLLM file on GitHub) is downloaded every few days. Only the file is requested; none of your usage is sent.")}
    </div>`;

  const claudePage = () => {
    const bridge = settings.planSource === "statusline";
    const rules = settings.modelRules
      .map((r, i) => `<div class="rule">
        <span>${t("from")}</span><input type="number" class="num" min="0" max="100" data-rule="${i}" data-field="threshold" value="${r.threshold}"><span>%</span>
        <select data-rule="${i}" data-field="model">${info.models.map((m) => `<option ${m === r.model ? "selected" : ""}>${m}</option>`).join("")}</select>
        <select data-rule="${i}" data-field="effort">${info.efforts.map((e) => `<option ${e === r.effort ? "selected" : ""}>${e}</option>`).join("")}</select>
        <button data-remove-rule="${i}" title="${t("Remove rule")}" ${settings.modelRules.length < 2 ? "disabled" : ""}>×</button></div>`)
      .join("");
    return `
    <h2>${t("Limit source")}</h2>
    <div class="card group">
      ${select("planSource", "Limit source", bridge
        ? "Limits are read from the official data Claude Code hands to its status line: the session is not touched and no network request is made. They update when you send a message in Claude Code."
        : "Claude Code's session on this PC is read and sent only to Anthropic, to ask for your limits. It is never stored anywhere else.",
        [["query", t("Query with the session (full detail)")], ["statusline", t("Status line bridge (does not touch the session)")]])}
      ${action("Claude Code status line bridge", info.bridgeInstalled ? "Installed" : info.bridgeStable ? "Not installed" : "Install the app first; the bridge uses the app's path.", "bridge", info.bridgeInstalled ? "Remove bridge" : "Install bridge", !info.bridgeInstalled && !info.bridgeStable)}
      <div class="src"><small>${t("The bridge points the statusLine command in ~/.claude/settings.json at this app. If you already have a status line it is kept and keeps running as before; removing the bridge puts it back. A backup copy (settings.json.aitokenbar-backup) is made before the first change.")}</small></div>
      ${toggle("statuslineShowLimits", "Show the limits in Claude Code's status line")}
    </div>
    <h2>${t("Auto-start the 5-hour window")}</h2>
    <div class="card group">
      ${toggle("autoStart", "Start a new window when the time runs out", "When the 5-hour window ends, this short message is sent to Claude Code (claude -p, Haiku model) so the next 5 hours start counting right away. Each message uses a little of your limit. Works only with the limit source set to query.")}
      <label class="row">${head("Message to send", "")}<input type="text" class="text" data-text="autoStartMessage" value="${esc(settings.autoStartMessage)}" maxlength="200"></label>
      ${action("Send now", info.autoStartStatus ?? "", "send", "Send now")}
    </div>
    <h2>${t("Claude Code model rules")}</h2>
    <div class="card group">
      ${toggle("modelRulesEnabled", "Choose the model automatically by limit", "When the limit passes a threshold, model and effortLevel in ~/.claude/settings.json are changed (a settings.json.aitokenbar-backup copy is made before the first change). New sessions start with them.")}
      ${settings.modelRulesEnabled ? `
        ${select("modelRulesMetric", "Limit to watch", "", [["five", t("5-hour")], ["week", t("Weekly")]])}
        <div class="src">${rules}<div><button data-action="add-rule">${t("Add rule")}</button></div>
          ${info.modelRuleNow ? `<small>${esc(t("Now: {0}", info.modelRuleNow))}</small>` : ""}
          ${info.modelRuleError ? `<div class="error">${esc(info.modelRuleError)}</div>` : ""}</div>
        ${toggle("modelRulesRemind", "Remind running sessions", "A session that is already open keeps its model. With this on, a small hook in Claude Code's settings tells such a session once, on its next message, which /model and /effort to type.")}` : ""}
    </div>`;
  };

  const notifyPage = () => `
    <h2>${t("Notifications")}</h2>
    <div class="card group">
      ${toggle("notifyEnabled", "Notify when a limit is almost used up", "You get a notification when any enabled limit (Claude, ChatGPT, Copilot) reaches 80% and 95%, and when a limit you were warned about resets.")}
      ${action("Send a test notification", note, "test", "Send a test notification")}
      ${amount("balanceBelow", "Notify when a balance drops below", "Dollars; DeepSeek and OpenRouter. 0 = off.")}
    </div>
    <h2>${t("Budget")}</h2>
    <div class="card group">
      ${amount("budgetDaily", "Daily budget ($)")}
      ${amount("budgetMonthly", "Monthly budget ($)", "0 = off. The budget is compared with the estimated cost (API equivalent); with a subscription this is not your actual bill. You are notified at 80% and 100%.")}
      ${amount("planPrice", "Claude plan price ($/month)", "0 = off. With a price set, the popover shows what this month's Claude Code usage would cost at API prices and how many times your monthly price that is.")}
    </div>`;

  function render() {
    const scroll = document.scrollingElement?.scrollTop ?? 0;
    root.innerHTML = `
      <div class="tabs">${TABS.map((name, i) => `<button data-tab="${i}" class="${i === tab ? "on" : ""}">${esc(t(name))}</button>`).join("")}</div>
      ${[general, sourcesPage, claudePage, notifyPage][tab]()}
      ${error ? `<div class="error">${esc(error)}</div>` : ""}`;
    if (document.scrollingElement) document.scrollingElement.scrollTop = scroll;

    const all = <T extends HTMLElement>(selector: string) => root.querySelectorAll<T>(selector);
    all<HTMLButtonElement>("[data-tab]").forEach((b) => b.addEventListener("click", () => { tab = Number(b.dataset.tab); error = ""; render(); window.scrollTo(0, 0); }));
    all<HTMLInputElement>("[data-flag]").forEach((el) => el.addEventListener("change", () => save({ [el.dataset.flag!]: el.checked })));
    all<HTMLSelectElement>("[data-choice]").forEach((el) =>
      el.addEventListener("change", () => save({ [el.dataset.choice!]: el.hasAttribute("data-numeric") ? Number(el.value) : el.value })));
    all<HTMLInputElement>("[data-amount]").forEach((el) => el.addEventListener("change", () => save({ [el.dataset.amount!]: Math.max(0, Number(el.value) || 0) })));
    all<HTMLInputElement>("[data-text]").forEach((el) => el.addEventListener("change", () => save({ [el.dataset.text!]: el.value })));
    all<HTMLInputElement>("[data-source]").forEach((el) => el.addEventListener("change", () => save({ sources: { ...settings.sources, [el.dataset.source!]: el.checked } })));
    all<HTMLInputElement>("[data-lid]").forEach((el) => el.addEventListener("change", () => run("set_lid_awake", { on: el.checked })));

    // Model rules: every edit saves the whole table.
    const rules = () => settings.modelRules.map((r) => ({ ...r }));
    all<HTMLInputElement | HTMLSelectElement>("[data-rule]").forEach((el) =>
      el.addEventListener("change", () => {
        const list = rules();
        const rule = list[Number(el.dataset.rule)];
        if (el.dataset.field === "threshold") rule.threshold = Math.min(100, Math.max(0, Math.round(Number(el.value) || 0)));
        else if (el.dataset.field === "model") rule.model = el.value;
        else rule.effort = el.value;
        void save({ modelRules: list });
      }));
    all<HTMLButtonElement>("[data-remove-rule]").forEach((b) =>
      b.addEventListener("click", () => save({ modelRules: rules().filter((_, i) => i !== Number(b.dataset.removeRule)) })));

    const actions: Record<string, () => unknown> = {
      check: () => run("check_update_now"),
      update: () => run("install_update_now"),
      bridge: () => run("set_bridge", { install: !info.bridgeInstalled }),
      send: () => run("send_window_now"),
      test: async () => { await run("test_notification"); note = error ? "" : "Notifications are working."; render(); },
      "add-rule": () => {
        const last = settings.modelRules[settings.modelRules.length - 1];
        return save({ modelRules: [...rules(), { threshold: Math.min(100, (last?.threshold ?? 0) + 20), model: "sonnet", effort: "medium" }] });
      },
    };
    all<HTMLButtonElement>("[data-action]").forEach((b) => b.addEventListener("click", () => actions[b.dataset.action!]?.()));

    const store = async (id: string, value: string) => {
      await run("set_secret", { id, value });
      sources = await invoke<SourceInfo[]>("get_sources");
      render();
    };
    all<HTMLButtonElement>("[data-save]").forEach((b) =>
      b.addEventListener("click", () => {
        const input = root.querySelector<HTMLInputElement>(`[data-secret="${b.dataset.save}"]`);
        if (input?.value.trim()) void store(b.dataset.save!, input.value);
      }));
    all<HTMLButtonElement>("[data-clear]").forEach((b) => b.addEventListener("click", () => store(b.dataset.clear!, "")));
  }

  /** Status lines (update, auto-start, keep awake) change on their own; typing in a field is not interrupted. */
  const reload = async () => {
    const active = document.activeElement;
    if (active instanceof HTMLInputElement && (active.type === "text" || active.type === "number" || active.type === "password")) return;
    info = await invoke<Info>("get_info");
    sources = await invoke<SourceInfo[]>("get_sources");
    setLanguage(info.language);
    render();
  };
  listen("info", reload);
  listen<{ refreshing: boolean }>("state", (e) => { if (!e.payload.refreshing) void reload(); });
  render();
}
