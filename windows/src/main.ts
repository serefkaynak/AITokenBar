import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { esc, setLanguage, span, t, tokens, usd } from "./i18n";

interface Win { fraction: number; resetsAt: string | null }
interface Plan { fiveHour: Win; week: Win; models: { name: string; window: Win }[] }
interface Tokens { input: number; output: number; cacheRead: number; cacheWrite: number }
interface Usage {
  today: Tokens; todayCost: number | null;
  days: { day: string; total: number }[];
  monthTotal: number; monthCost: number | null;
  topModels: { model: string; total: number }[];
  currentModel: string | null;
}
interface Source {
  id: string; name: string; today: number; todayCost: number | null; currentModel: string | null;
  balance: string | null; limits: { name: string; window: Win }[]; error: string | null; fix: string | null; loading: boolean;
}
interface Snapshot {
  plan: Plan | null; planError: string | null; planUpdated: string | null;
  fiveFullAt: string | null; weekFullAt: string | null; fivePace: number | null; weekPace: number | null;
  usage: Usage | null; sources: Source[]; updated: string | null; refreshing: boolean;
  planLimits: boolean; planSource: string;
  budgets: { id: string; name: string; spent: number; budget: number }[];
  planValue: { spent: number; price: number } | null;
  issues: { service: string; detail: string }[]; errors: string[];
  updateVersion: string | null; updateStatus: string | null; updating: boolean;
  autoStartStatus: string | null; keepingAwake: boolean;
  staleAfter: number; ringPace: boolean; language: string; version: string;
}

const app = document.querySelector<HTMLElement>("#app")!;
let snapshot: Snapshot | null = null;

/** Time until a moment, "2h 14m"; null once it has passed. */
function remaining(iso: string | null): string | null {
  if (!iso) return null;
  const minutes = Math.floor((new Date(iso).getTime() - Date.now()) / 60000);
  return minutes < 0 ? null : span(minutes);
}

const secondsSince = (iso: string | null) => (iso ? (Date.now() - new Date(iso).getTime()) / 1000 : 0);
const since = (iso: string | null) => span(Math.max(1, Math.floor(secondsSince(iso) / 60)));

const level = (f: number) => (f >= 0.995 ? 100 : f >= 0.95 ? 95 : f >= 0.8 ? 80 : 0);
const percent = (f: number) => Math.round(f * 100);

/** "claude-opus-5-6-20261101" → "opus 5.6" */
function prettyModel(model: string): string {
  const m = model.replace(/^claude-/, "").replace(/-\d{8}$/, "");
  return m.replace(/-(\d+)-(\d+)$/, " $1.$2").replace(/-/g, " ");
}

/** A clock time today ("14:20"), with the weekday when it is another day. */
function when(iso: string): string {
  const d = new Date(iso);
  const time = d.toLocaleTimeString(snapshot?.language, { hour: "2-digit", minute: "2-digit" });
  return d.toDateString() === new Date().toDateString() ? time : `${d.toLocaleDateString(snapshot?.language, { weekday: "short" })} ${time}`;
}

function ring(radius: number, width: number, fraction: number, gradient: string, lvl: number, pace: number | null): string {
  const c = 2 * Math.PI * radius;
  const p = Math.min(Math.max(fraction, 0), 1);
  const stroke = lvl >= 95 ? "var(--red)" : lvl >= 80 ? "var(--amber)" : `url(#${gradient})`;
  // The pace notch: how much of the window has passed. An arc ahead of it fills the limit before it resets.
  const notch = pace == null ? "" : `<line class="notch" x1="56" y1="${56 - radius - width / 2 - 1}" x2="56" y2="${56 - radius + width / 2 + 1}" transform="rotate(${pace * 360} 56 56)"/>`;
  return `<circle class="track" cx="56" cy="56" r="${radius}" stroke-width="${width}"/>
    <circle class="arc" cx="56" cy="56" r="${radius}" stroke-width="${width}" stroke="${stroke}"
      stroke-dasharray="${c}" stroke-dashoffset="${c * (1 - p)}" transform="rotate(-90 56 56)" opacity="${p > 0 ? 1 : 0}"/>${notch}`;
}

function limitRow(name: string, w: Win, dot: string, fullAt: string | null): string {
  const left = remaining(w.resetsAt);
  return `<div class="limit level-${level(w.fraction)}">
    <div class="name"><span class="dot" style="background:${dot}"></span>${esc(name)}</div>
    <b>${percent(w.fraction)}%</b>
    <small>${left ? t("resets in {0}", left) : t("idle")}</small>
    ${fullAt ? `<small class="warn">${esc(t("At this pace, runs out: {0}", when(fullAt)))}</small>` : ""}
  </div>`;
}

function bars(list: { name: string; window: Win }[]): string {
  return list
    .map((m) => {
      const left = remaining(m.window.resetsAt);
      return `<div class="model"><span>${esc(t(m.name))}${left ? ` <small class="muted">· ${t("resets in {0}", left)}</small>` : ""}</span><span>${percent(m.window.fraction)}%</span>
        <div class="bar level-bar-${level(m.window.fraction)}"><i style="width:${Math.min(100, percent(m.window.fraction))}%"></i></div></div>`;
    })
    .join("");
}

function limits(s: Snapshot): string {
  if (!s.planLimits) return "";
  if (!s.plan) {
    return `<div class="card">${s.planError ? `<div class="error">${esc(s.planError)}</div>` : `<span class="muted">${t("Loading…")}</span>`}</div>`;
  }
  const p = s.plan;
  const bridge = s.planSource === "statusline";
  // With the bridge the limits only move when Claude Code is used; they are not stale just because they are old.
  const stale = !bridge && secondsSince(s.planUpdated) > s.staleAfter;
  const note = s.planError
    ? `<div class="error">${esc(s.planError)}${s.planUpdated ? ` ${esc(t("The limits shown are from {0} ago.", since(s.planUpdated)))}` : ""}</div>`
    : stale
      ? `<small class="muted">${esc(t("The limits shown are from {0} ago.", since(s.planUpdated)))}</small>`
      : bridge && secondsSince(s.planUpdated) > 600
        ? `<small class="muted">${esc(t("Limits were updated {0} ago; they refresh when you send a message in Claude Code.", since(s.planUpdated)))}</small>`
        : "";
  return `<div class="limits ${stale ? "stale" : ""}">
    <svg class="rings" viewBox="0 0 112 112" role="img" aria-label="${t("Claude plan limits")}">
      <defs>
        <linearGradient id="g-week" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stop-color="#21dbf2"/><stop offset="0.4" stop-color="#4080ff"/>
          <stop offset="0.75" stop-color="#945cfa"/><stop offset="1" stop-color="#fa4d9e"/>
        </linearGradient>
        <linearGradient id="g-five" x1="1" y1="0" x2="0" y2="1">
          <stop offset="0" stop-color="#fa4d9e"/><stop offset="0.5" stop-color="#945cfa"/><stop offset="1" stop-color="#4080ff"/>
        </linearGradient>
      </defs>
      ${ring(49, 11, p.week.fraction, "g-week", level(p.week.fraction), s.ringPace ? s.weekPace : null)}
      ${ring(34, 11, p.fiveHour.fraction, "g-five", level(p.fiveHour.fraction), s.ringPace ? s.fivePace : null)}
    </svg>
    <div class="rows">
      ${limitRow(t("5 Hours"), p.fiveHour, "#945cfa", s.fiveFullAt)}
      ${limitRow(t("Week"), p.week, "#4080ff", s.weekFullAt)}
    </div>
  </div>
  ${p.models.length ? `<div class="card models">${bars(p.models)}</div>` : ""}
  ${note}`;
}

/** What the corner badge of the tray icon is about, next to a dot of the same colour. */
function notices(s: Snapshot): string {
  const rows: string[] = [];
  if (s.errors.length) rows.push(`<div class="notice"><span class="dot red"></span><span><b>${t("Source error")}</b> · ${esc(s.errors.join(", "))}</span></div>`);
  for (const issue of s.issues) {
    rows.push(`<div class="notice"><span class="dot amber"></span><span><b>${t("Service incident")}</b> · ${esc(issue.service)}: ${esc(issue.detail)}</span></div>`);
  }
  if (s.updateVersion) {
    rows.push(`<div class="notice"><span class="dot blue"></span><span><b>${t("Update available")}</b> · ${esc(s.updating && s.updateStatus ? s.updateStatus : t("Version {0}", s.updateVersion))}</span>
      <button id="update" ${s.updating ? "disabled" : ""}>${t("Update")}</button></div>`);
  }
  return rows.length ? `<div class="card notices">${rows.join("")}</div>` : "";
}

function money(s: Snapshot): string {
  const rows = s.budgets.map((b) => {
    const f = b.budget > 0 ? b.spent / b.budget : 0;
    return `<div class="model"><span>${esc(b.name)}</span><span>≈${usd(b.spent)} / ${usd(b.budget)}</span>
      <div class="bar level-bar-${f >= 1 ? 100 : f >= 0.8 ? 80 : 0}"><i style="width:${Math.min(100, Math.round(f * 100))}%"></i></div></div>`;
  });
  if (s.planValue) {
    const m = s.planValue.spent / s.planValue.price;
    rows.push(`<div class="model" title="${esc(t("What this month's Claude Code usage would cost at API list prices, and how many times your monthly subscription price that is. Not a bill."))}">
      <span>${t("Plan value (this month)")}</span><span>≈${usd(s.planValue.spent)} · ${m >= 10 ? m.toFixed(0) : m.toFixed(1)}×</span></div>`);
  }
  return rows.length ? `<div class="card models">${rows.join("")}</div>` : "";
}

function usage(s: Snapshot): string {
  if (!s.usage) return "";
  const u = s.usage;
  const total = u.today.input + u.today.output + u.today.cacheRead + u.today.cacheWrite;
  const max = Math.max(1, ...u.days.map((d) => d.total));
  const columns = u.days
    .map((d, i) => {
      const [y, m, day] = d.day.split("-").map(Number);
      const label = new Date(y, m - 1, day).toLocaleDateString(s.language, { weekday: "short" });
      return `<div class="col ${i === u.days.length - 1 ? "today-col" : ""}" title="${d.day}: ${tokens(d.total)} ${t("tokens")}">
        <div class="bar" style="height:${Math.round((d.total / max) * 100)}%"></div><small>${esc(label)}</small></div>`;
    })
    .join("");
  const estimate = esc(t("Amounts marked ≈ estimate what the usage would cost at API list prices; with a subscription this is not what you pay."));
  return `<div class="card">
      <div class="today">
        <span>${t("Today")}</span>
        <span><b>${tokens(total)}</b> <small class="muted" title="${estimate}">≈ ${usd(u.todayCost)}</small></span>
      </div>
      <div class="breakdown">
        <span><b>${tokens(u.today.input)}</b>${t("Input")}</span><span><b>${tokens(u.today.output)}</b>${t("Output")}</span>
        <span><b>${tokens(u.today.cacheRead)}</b>${t("Cache read")}</span><span><b>${tokens(u.today.cacheWrite)}</b>${t("Cache write")}</span>
      </div>
    </div>
    <div class="card">
      <div class="week">${columns}</div>
    </div>
    <small class="muted" title="${estimate}">${t("This month")}: ${tokens(u.monthTotal)} ${t("tokens")} · ≈ ${usd(u.monthCost)}</small>`;
}

/** One row per source that is on: today's tokens and cost, or its balance, its own limits, or its error. */
function sources(s: Snapshot): string {
  if (!s.sources.length) return `<div class="card"><span class="muted">${t("No source is turned on. Choose sources in Settings.")}</span></div>`;
  const rows = s.sources.map((src) => {
    const model = src.currentModel ? ` <small class="muted">· ${esc(prettyModel(src.currentModel))}</small>` : "";
    let value = "";
    if (src.loading) value = `<small class="muted">…</small>`;
    else if (src.balance) value = `<span>${esc(src.balance)}</span>`;
    else if (src.today > 0 || src.todayCost != null) value = `<span><b>${tokens(src.today)}</b> <small class="muted">≈ ${usd(src.todayCost)}</small></span>`;
    else if (!src.limits.length && !src.error) value = `<small class="muted">${t("nothing today")}</small>`;
    const error = src.error
      ? `<div class="error">${esc(src.error)}</div>${src.fix ? `<button class="fix" data-fix="${src.id}">${esc(src.fix)}</button>` : ""}`
      : "";
    return `<div class="source"><div class="source-head"><span>${esc(src.name)}${model}</span>${value}</div>
      ${bars(src.limits)}${error}</div>`;
  });
  return `<div class="card sources">${rows.join("")}</div>`;
}

function render() {
  const s = snapshot;
  if (!s) {
    app.innerHTML = `<span class="muted">${t("Loading…")}</span>`;
    return;
  }
  const scroll = app.querySelector(".scroll")?.scrollTop ?? 0;
  const stale = !s.refreshing && secondsSince(s.updated) > s.staleAfter;
  const stamp = s.refreshing ? t("Refreshing") + "…" : s.updated ? t("Updated {0} ago", since(s.updated)) : "";
  const extra = [s.keepingAwake ? t("Keeping the PC awake") : "", s.autoStartStatus ?? ""].filter(Boolean).map(esc).join(" · ");
  app.innerHTML = `
    <div class="head"><h1>AI Token Bar</h1><small>${esc(s.version)}</small></div>
    <div class="scroll ${stale ? "stale" : ""}">
    ${notices(s)}
    ${limits(s)}
    ${money(s)}
    ${usage(s)}
    ${sources(s)}
    ${extra ? `<small class="muted">${extra}</small>` : ""}
    </div>
    <small class="stamp">${esc(stamp)}</small>
    <footer>
      <button id="refresh" ${s.refreshing ? "disabled" : ""}>${t("Refresh")}</button>
      <button id="history">${t("History")}</button>
      <button id="settings">${t("Settings")}</button>
      <button id="quit">${t("Quit")}</button>
    </footer>`;
  const list = app.querySelector(".scroll");
  if (list) list.scrollTop = scroll;
  document.querySelector("#refresh")?.addEventListener("click", () => invoke("refresh_now"));
  document.querySelector("#history")?.addEventListener("click", () => invoke("open_history"));
  document.querySelector("#settings")?.addEventListener("click", () => invoke("open_settings"));
  document.querySelector("#quit")?.addEventListener("click", () => invoke("quit"));
  document.querySelector("#update")?.addEventListener("click", () => invoke("install_update_now"));
  document.querySelectorAll<HTMLButtonElement>("[data-fix]").forEach((b) =>
    b.addEventListener("click", () => invoke("fix_source", { id: b.dataset.fix }).catch((e) => { b.textContent = String(e); })));
}

function show(s: Snapshot) {
  snapshot = s;
  setLanguage(s.language);
  render();
}

window.addEventListener("contextmenu", (e) => e.preventDefault());

// The same page serves every window: the popover, and the settings and history windows (opened with a #name).
if (location.hash === "#settings") {
  void import("./settings").then((m) => m.showSettings(app));
} else if (location.hash === "#history") {
  void import("./history").then((m) => m.showHistory(app));
} else {
  window.addEventListener("keydown", (e) => {
    if (e.key === "Escape") void import("@tauri-apps/api/window").then((w) => w.getCurrentWindow().hide());
  });
  listen<Snapshot>("state", (e) => show(e.payload));
  listen("language", () => invoke<Snapshot>("get_state").then(show));
  invoke<Snapshot>("get_state").then(show);
  // Keeps "resets in…" and "updated … ago" current while the popover is open.
  setInterval(render, 30_000);
  render();
}
