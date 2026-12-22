#!/usr/bin/env python3
"""Takes the texts of the web version from the app's Translations.swift, so there is one place for translations. Run after changing either.
With --check it changes nothing and fails when js/i18n-data.js is old or a text has no translation."""
import json, re, sys
from pathlib import Path

here = Path(__file__).parent
swift = (here / "../ios/StockVision/Localization/Translations.swift").read_text()
string = r'"((?:[^"\\]|\\.)*)"'
plain = lambda s: re.sub(r"\\(.)", lambda m: {"n": "\n"}.get(m[1], m[1]), s)
table = {}
for code, body in re.findall(r"private static let (\w\w)_: \[String: String\] = \[(.*?)\n    \]", swift, re.S):
    table[code] = {plain(k): plain(v) for k, v in re.findall(rf"^\s*{string}: {string},?$", body, re.M)}
used = set()
for file in here.glob("js/*.js"):
    if file.name != "i18n-data.js":
        for a, b in re.findall(r"""\btr\((?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")""", file.read_text()): used.add(plain(a or b))
# texts that come from the server: what the team did, and why something was not saved
used |= {k for k in table["sq"] if re.fullmatch(r"[a-z ]+: [a-z ]+|invalid [a-z ]+|password required", k)}
missing = sorted(k for k in used if any(k not in t for t in table.values()))
text = "// Made by build_i18n.py from the app's Translations.swift. Do not edit.\nexport default " + json.dumps({c: {k: t[k] for k in sorted(used) if k in t} for c, t in table.items()}, ensure_ascii=False, indent=0) + ";\n"
target = here / "js/i18n-data.js"
if missing: print("No translation:", *missing, sep="\n  ")
if "--check" in sys.argv:
    old = not target.exists() or target.read_text() != text
    if old: print("js/i18n-data.js is old: run web/build_i18n.py")
    sys.exit(bool(missing or old or len(table) != 1))
target.write_text(text); print(len(used), "texts,", len(table), "languages")
