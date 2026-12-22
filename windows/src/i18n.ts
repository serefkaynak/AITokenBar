// The app's languages. Texts are written in English in the code and looked up in two tables:
// mac.json (the Mac app's own translations) and windows.json (texts only this app has).
import mac from "./i18n/mac.json";
import windows from "./i18n/windows.json";

type Table = Record<string, Record<string, string> | undefined>;
const tables: Table[] = [windows as Table, mac as Table];
let language = "en";

export function setLanguage(code: string) {
  language = code;
  document.documentElement.lang = code;
}

/** The text in the current language; {0}, {1}… are filled from `args`. */
export function t(en: string, ...args: (string | number)[]): string {
  let text = en;
  if (language !== "en") {
    for (const table of tables) {
      const found = table[en]?.[language];
      if (found) { text = found; break; }
    }
  }
  return text.replace(/\{(\d+)\}/g, (_, i) => String(args[Number(i)] ?? ""));
}

export const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]!);

export function tokens(n: number): string {
  if (n >= 1e9) return (n / 1e9).toFixed(2) + "B";
  if (n >= 1e6) return (n / 1e6).toFixed(1) + "M";
  if (n >= 1e3) return (n / 1e3).toFixed(1) + "K";
  return String(Math.round(n));
}

export function usd(v: number | null): string {
  if (v == null) return "—";
  if (v > 0 && v < 0.01) return "<$0.01";
  return "$" + v.toFixed(2);
}

/** "2h 14m", "3d 4h", "12m" for a number of minutes. */
export function span(minutes: number): string {
  const d = Math.floor(minutes / 1440), h = Math.floor((minutes % 1440) / 60), m = minutes % 60;
  return d > 0 ? t("{0}d {1}h", d, h) : h > 0 ? t("{0}h {1}m", h, m) : t("{0}m", Math.max(m, 1));
}
