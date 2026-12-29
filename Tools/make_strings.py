#!/usr/bin/env python3
"""Writes the app's translations from Localization/Texte.csv and checks that nothing is missing.

Usage: Tools/make_strings.py          write MFExplorer/Localizable.xcstrings and MFExplorer/InfoPlist.xcstrings
       Tools/make_strings.py --check  only check (exit code 1 if something is wrong)

New language: add a column to the CSV, its code to LANGUAGES, and the code to knownRegions in the Xcode project.
"""
import csv, glob, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LANGUAGES = {"Deutsch": "de", "Englisch": "en", "Spanisch": "es"}
INFO_PLIST = {   # texts macOS reads itself
    "NSHumanReadableCopyright": "© 2026 PhilippKom · Alle Rechte vorbehalten",
    "NSLocalNetworkUsageDescription": "MFExplorer zeigt Computer und Netzlaufwerke in deinem lokalen Netzwerk, damit du ihre Dateien öffnen kannst.",
}

with open(f"{ROOT}/Localization/Texte.csv", encoding="utf-8", newline="") as f:
    rows = list(csv.DictReader(f))
problems = []
texts = {}
for row in rows:
    key = row["Deutsch"]
    if key in texts: problems.append(f"Doppelt in der Tabelle: {key}")
    texts[key] = row
    names = lambda s: sorted(re.findall(r"\{[^}]+\}", s))
    for column in LANGUAGES:
        if not row[column].strip(): problems.append(f"{column} fehlt: {key}")
        elif names(row[column]) != names(key): problems.append(f"{column}: Platzhalter {{…}} passen nicht: {key}")

# Every L("…") in the code needs a row, and every row should be used.
used = set(INFO_PLIST.values()) | {"„{Name}“"}   # the latter is used in Localization.swift
for path in sorted(glob.glob(f"{ROOT}/MFExplorer/*.swift")):
    name = os.path.basename(path)
    if name.startswith("Debug") or name == "Localization.swift": continue
    code = re.sub(r"#if DEBUG.*?#endif", "", open(path, encoding="utf-8").read(), flags=re.S)
    code = re.sub(r"(?m)(^|\s)//.*$", "", code)
    for match in re.finditer(r'\bL\("((?:[^"\\]|\\.)*)"', code):
        key = match.group(1).replace('\\"', '"')
        if key not in texts: problems.append(f"{name}: Text fehlt in der Tabelle: {key}")
        used.add(key)
    rest = re.sub(r'\bL\("((?:[^"\\]|\\.)*)"', "", code)
    for match in re.finditer(r'"((?:[^"\\\n]|\\.)*)"', rest):
        if match.group(1) in texts or re.search(r"[äöüßÄÖÜ„]", match.group(1)):
            problems.append(f"{name}: Text ohne Übersetzung: {match.group(1)}")
for key in texts:
    if key not in used: problems.append(f"Unbenutzt: {key}")


def catalog(entries):
    return {"sourceLanguage": "en", "version": "1.0", "strings": {
        name: {"extractionState": "manual", "localizations": {
            code: {"stringUnit": {"state": "translated", "value": texts[key][column]}} for column, code in LANGUAGES.items()}}
        for name, key in sorted(entries.items())}}


if problems:
    print("\n".join(problems))
if "--check" not in sys.argv:
    for file, entries in {"Localizable": {k: k for k in texts if k not in INFO_PLIST.values()}, "InfoPlist": INFO_PLIST}.items():
        with open(f"{ROOT}/MFExplorer/{file}.xcstrings", "w", encoding="utf-8") as f:
            json.dump(catalog(entries), f, ensure_ascii=False, indent=2)
            f.write("\n")
print(f"{len(texts)} Texte, {len(LANGUAGES)} Sprachen, {len(problems)} Probleme")
sys.exit(1 if problems else 0)
