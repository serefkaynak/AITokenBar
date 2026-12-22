#!/usr/bin/env python3
"""Lists the texts the Windows app shows that have no translation in mac.json or windows.json.

Texts are found by how the code marks them: t("…") / tf("…") calls, and the title and hint arguments of
the settings rows (toggle, select, amount, action, head). Run:  python3 windows/scripts/missing-i18n.py
"""
import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[1]
STRING = r'"((?:[^"\\]|\\.)*)"'
tables = [json.loads((ROOT / "src" / "i18n" / name).read_text(encoding="utf-8")) for name in ("mac.json", "windows.json")]
known = set().union(*tables)

found = set()
for path in list((ROOT / "src").glob("*.ts")) + list((ROOT / "src-tauri" / "src").glob("*.rs")):
    text = path.read_text(encoding="utf-8")
    if path.suffix == ".rs":
        text = text.split("#[cfg(test)]")[0]
    for m in re.finditer(r'\b(?:t|tf)\(\s*&?' + STRING, text):
        found.add(m.group(1))
    if path.name == "settings.ts":
        for m in re.finditer(r'\b(?:toggle|select|amount|action|head)\(([^;]*?)\)[\s}`<]', text, re.S):
            found.update(s for s in re.findall(STRING, m.group(1)) if " " in s or s[:1].isupper())
    if path.name in ("provider.rs", "plan.rs", "source_fix.rs"):
        found.update(s for s in re.findall(STRING, text) if len(s) > 12 and " " in s and not s.startswith(("http", "~", "{")))

unescape = lambda s: s.replace('\\"', '"').replace("\\n", "\n")
code = re.compile(r"^(echo|call|set|where|if|goto|chcp|cd) |[%{}\n]|^[a-z]+$|^[\w.]+$")
names = {"Anthropic API", "ChatGPT (Codex CLI)", "GitHub Copilot", "Claude Code-credentials", "Claude Code", "AI Token Bar"}
missing = sorted(u for u in map(unescape, found) if u not in known and u not in names and (not code.search(u) or re.search(r"\{\d\}", u) and "\n" not in u))
print(json.dumps(missing, ensure_ascii=False, indent=1))
print(len(missing), "without a translation")
