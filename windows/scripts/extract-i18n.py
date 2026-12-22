#!/usr/bin/env python3
"""Collects the Mac app's translations into windows/src/i18n/mac.json.

The Swift sources write every string as L("türkçe", "english", es: "…", fr: "…", de: "…", zh: "…").
This script turns those calls into a table keyed by the English text, so the Windows app shows the same
wording in the same languages. Swift interpolations (\\(name)) become numbered slots: {0}, {1}…
(numbered by their order in the English text; other languages may use them in a different order).

Run it from anywhere after the Mac app's strings change:  python3 windows/scripts/extract-i18n.py
"""
import json
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parents[2]
STRING = r'"((?:[^"\\]|\\.)*)"'
CALL = re.compile(r'\bL\(\s*' + STRING + r',\s*' + STRING + r',\s*es:\s*' + STRING + r',\s*fr:\s*' + STRING + r',\s*de:\s*' + STRING + r',\s*zh:\s*' + STRING + r'\s*\)', re.S)
SLOT = re.compile(r'\\\(((?:[^()]|\((?:[^()]|\([^()]*\))*\))*)\)')


def unescape(text):
    return text.replace('\\"', '"').replace('\\n', '\n').replace('\\\\', '\\')


def main():
    table = {}
    for path in sorted((ROOT / "Sources").rglob("*.swift")):
        for match in CALL.finditer(path.read_text(encoding="utf-8")):
            tr, en, es, fr, de, zh = match.groups()
            names = [m.group(1) for m in SLOT.finditer(en)]

            def slots(text):
                def number(m):
                    name = m.group(1)
                    return "{%d}" % names.index(name) if name in names else "{?}"
                return unescape(SLOT.sub(number, text))

            key = slots(en)
            row = {"tr": slots(tr), "es": slots(es), "fr": slots(fr), "de": slots(de), "zh": slots(zh)}
            if any("{?}" in v for v in row.values()):
                continue  # a translation uses a value the English text does not: cannot be shared
            table.setdefault(key, row)
    out = ROOT / "windows" / "src" / "i18n" / "mac.json"
    out.write_text(json.dumps(table, ensure_ascii=False, indent=0, sort_keys=True) + "\n", encoding="utf-8")
    print(f"{len(table)} strings → {out.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
