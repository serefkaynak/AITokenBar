import { invoke } from "@tauri-apps/api/core";
import { listen } from "@tauri-apps/api/event";
import { esc, setLanguage, t, tokens, usd } from "./i18n";

interface Row {
  day: string; source: string; model: string; project?: string;
  input: number; output: number; cacheRead: number; cacheWrite: number; cost?: number;
}
interface LimitStat { name: string; reached: number; peakHour: number | null; points: [number, number][] }
interface History { rows: Row[]; firstDay: string | null; today: string; sourceNames: Record<string, string>; limits: LimitStat[] }

const RANGES: [number, string, number?][] = [[7, "7 days"], [30, "30 days"], [90, "90 days"], [365, "1 year"]];

const total = (r: Row) => r.input + r.output + r.cacheRead + r.cacheWrite;

function prettyModel(model: string): string {
  return model.replace(/^claude-/, "").replace(/-\d{8}$/, "").replace(/-(\d+)-(\d+)$/, " $1.$2").replace(/-/g, " ") || "—";
}

/** Every local day from `count - 1` days before `today` up to `today`, as "YYYY-MM-DD". */
function daysBack(today: string, count: number): string[] {
  const [y, m, d] = today.split("-").map(Number);
  const out: string[] = [];
  for (let i = count - 1; i >= 0; i--) {
    const date = new Date(y, m - 1, d - i);
    out.push(`${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`);
  }
  return out;
}

export async function showHistory(root: HTMLElement) {
  document.body.classList.add("settings", "history");
  let days = Number(localStorage.getItem("history.days")) || 30;
  let cost = localStorage.getItem("history.cost") === "1";
  let data: History | null = null;
  let language = "en";

  const value = (r: Row) => (cost ? r.cost ?? 0 : total(r));
  const format = (v: number) => (cost ? `≈ ${usd(v)}` : tokens(v));
  const dayLabel = (day: string, long = false) => {
    const [y, m, d] = day.split("-").map(Number);
    return new Date(y, m - 1, d).toLocaleDateString(language, long ? { weekday: "short", day: "numeric", month: "short", year: "numeric" } : { day: "numeric", month: "short" });
  };

  function chart(h: History): string {
    const list = daysBack(h.today, days);
    const byDay = new Map<string, number>();
    for (const r of h.rows) byDay.set(r.day, (byDay.get(r.day) ?? 0) + value(r));
    const max = Math.max(...list.map((d) => byDay.get(d) ?? 0), 0);
    if (max <= 0) return `<div class="card"><span class="muted">${t("No records in this range.")}</span></div>`;
    const columns = list
      .map((d) => {
        const v = byDay.get(d) ?? 0;
        return `<div class="hcol" title="${esc(dayLabel(d, true))}: ${esc(format(v))}"><i style="height:${v > 0 ? Math.max(1.5, (v / max) * 100) : 0}%"></i></div>`;
      })
      .join("");
    return `<div class="card">
      <div class="hchart-top"><small class="muted">${esc(format(max))}</small></div>
      <div class="hchart ${days > 120 ? "dense" : ""}">${columns}</div>
      <div class="hchart-axis"><small class="muted">${esc(dayLabel(list[0]))}</small><small class="muted">${esc(dayLabel(list[list.length - 1]))}</small></div>
    </div>`;
  }

  function breakdown(h: History, title: string, key: (r: Row) => string): string {
    const sums = new Map<string, number>();
    for (const r of h.rows) {
      const v = value(r);
      if (v > 0) sums.set(key(r), (sums.get(key(r)) ?? 0) + v);
    }
    const sorted = [...sums.entries()].sort((a, b) => b[1] - a[1]);
    if (!sorted.length) return "";
    const top = sorted.slice(0, 8);
    const rest = sorted.slice(8).reduce((n, [, v]) => n + v, 0);
    if (rest > 0) top.push([`+${sorted.length - 8}`, rest]);
    const max = top[0][1];
    return `<h2>${esc(title)}</h2><div class="card models">${top
      .map(([name, v]) => `<div class="model"><span>${esc(name)}</span><span>${esc(format(v))}</span><div class="bar"><i style="width:${Math.max(1, (v / max) * 100)}%"></i></div></div>`)
      .join("")}</div>`;
  }

  /** A small line of one limit's last 7 days. */
  function spark(points: [number, number][]): string {
    if (points.length < 2) return "";
    const end = Date.now() / 1000, start = end - 7 * 86400;
    const path = points.map(([at, f], i) => `${i ? "L" : "M"}${(((at - start) / (end - start)) * 200).toFixed(1)} ${(30 - Math.min(1, f) * 28).toFixed(1)}`).join(" ");
    return `<svg class="spark" viewBox="0 0 200 32" preserveAspectRatio="none" aria-hidden="true"><path d="${path}"/></svg>`;
  }

  function limits(h: History): string {
    const body = h.limits.length
      ? h.limits
          .map((l) => {
            const facts = [t("reached 95% {0}×", l.reached), l.peakHour == null ? "" : t("busiest hour {0}", `${String(l.peakHour).padStart(2, "0")}:00`)].filter(Boolean).join(" · ");
            return `<div class="src"><div class="row"><b>${esc(l.name)}</b><small class="muted">${esc(facts)}</small></div>${spark(l.points)}</div>`;
          })
          .join("")
      : `<div class="src"><small>${t("History is still building up; as the app runs, this shows how your limits move over time.")}</small></div>`;
    return `<h2>${t("Limit history · last 7 days")}</h2><div class="card group">${body}</div>`;
  }

  function render() {
    if (!data) {
      root.innerHTML = `<span class="muted">${t("Loading…")}</span>`;
      return;
    }
    const h = data;
    const sumTokens = h.rows.reduce((n, r) => n + total(r), 0);
    const sumCost = h.rows.reduce((n, r) => n + (r.cost ?? 0), 0);
    const first = h.firstDay && h.firstDay > daysBack(h.today, days)[0]
      ? `<small class="muted">${esc(t("Records start on {0}. Claude Code deletes old session files after 30 days; AI Token Bar keeps the daily totals from here on, so this view fills up over time.", dayLabel(h.firstDay, true)))}</small>`
      : "";
    root.innerHTML = `
      <div class="hbar">
        <div class="tabs">${RANGES.map(([n, label]) => `<button data-days="${n}" class="${n === days ? "on" : ""}">${t(label)}</button>`).join("")}</div>
        <div class="tabs"><button data-cost="0" class="${cost ? "" : "on"}">${t("Tokens")}</button><button data-cost="1" class="${cost ? "on" : ""}">${t("Cost")}</button></div>
      </div>
      <div class="today"><span><b>${tokens(sumTokens)}</b> ${t("tokens")}</span><span class="muted" title="${esc(t("Amounts marked ≈ estimate what the usage would cost at API list prices; with a subscription this is not what you pay."))}">≈ ${usd(sumCost)}</span></div>
      ${chart(h)}
      ${first}
      ${breakdown(h, t("Source"), (r) => h.sourceNames[r.source] ?? r.source)}
      ${breakdown(h, t("Model"), (r) => prettyModel(r.model))}
      ${breakdown(h, t("Project"), (r) => r.project || "—")}
      ${limits(h)}`;
    root.querySelectorAll<HTMLButtonElement>("[data-days]").forEach((b) =>
      b.addEventListener("click", () => { days = Number(b.dataset.days); localStorage.setItem("history.days", String(days)); void load(); }));
    root.querySelectorAll<HTMLButtonElement>("[data-cost]").forEach((b) =>
      b.addEventListener("click", () => { cost = b.dataset.cost === "1"; localStorage.setItem("history.cost", cost ? "1" : "0"); render(); }));
  }

  async function load() {
    language = (await invoke<{ language: string }>("get_state")).language;
    setLanguage(language);
    data = await invoke<History>("get_history", { days });
    render();
  }
  listen("language", load);
  // New usage shows up while the window stays open.
  listen<{ refreshing: boolean }>("state", (e) => { if (!e.payload.refreshing) void load(); });
  render();
  await load();
}
