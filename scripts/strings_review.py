#!/usr/bin/env python3
"""`make strings-review`: every interface string with its Vietnamese, grouped by the Swift file that shows it, for
reading the translations, including the screens the snapshots never reach (ADR-CLARIFY-2026-10-26-004).

Extracted strings take their file and line from the strings build in build/strings; strings added by hand (shown
through `translated`) take the first file whose code holds them as a literal. Writes build/strings/review.md.
"""

import glob
import json
import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "Clarify", "Localizable.xcstrings")
STRINGSDATA = os.path.join(ROOT, "build", "strings", "DerivedData", "Build", "Intermediates.noindex")
REPORT = os.path.join(ROOT, "build", "strings", "review.md")


def swift_literal(key):
    return '"' + key.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t") + '"'


def sources():
    found = {}
    for folder in ("ClarifyKit/Sources", "Clarify"):
        for path in sorted(glob.glob(os.path.join(ROOT, folder, "**", "*.swift"), recursive=True)):
            with open(path, encoding="utf-8") as handle:
                found[os.path.relpath(path, ROOT)] = handle.read()
    return found


def extracted_locations():
    locations = {}
    for path in glob.glob(os.path.join(STRINGSDATA, "**", "*.stringsdata"), recursive=True):
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
        source = os.path.relpath(data.get("source", path), ROOT)
        for entries in data.get("tables", {}).values():
            for entry in entries:
                line = entry.get("location", {}).get("startingLine", 0)
                locations.setdefault(entry["key"], (source, line))
    return locations


def cell(text):
    return text.replace("|", "\\|").replace("\n", "<br>")


def main():
    with open(CATALOG, encoding="utf-8") as handle:
        strings = json.load(handle)["strings"]
    locations = extracted_locations()
    code = sources()
    groups = {}
    for key in sorted(strings):
        entry = strings[key]
        if key == "":
            continue
        if key in locations:
            file, line = locations[key]
        else:
            literal = swift_literal(key)
            file = next((path for path, text in code.items() if literal in text), "Added by hand, multi-line literal")
            line = 0
            if file in code:
                line = code[file][: code[file].index(literal)].count("\n") + 1
        if entry.get("shouldTranslate") is False:
            vietnamese = "(kept as is)"
        else:
            unit = entry.get("localizations", {}).get("vi", {}).get("stringUnit", {})
            vietnamese = unit.get("value", "MISSING")
        groups.setdefault(file, []).append((line, key, vietnamese))

    lines = ["# Interface strings in Vietnamese", "",
             f"{len(strings) - 1} strings from `Clarify/Localizable.xcstrings`, by the file that shows them.", ""]
    for file in sorted(groups):
        lines += [f"## {file}", "", "| Line | English | Tiếng Việt |", "| ---: | :--- | :--- |"]
        for line, key, vietnamese in sorted(groups[file]):
            lines.append(f"| {line or ''} | {cell(key)} | {cell(vietnamese)} |")
        lines.append("")
    os.makedirs(os.path.dirname(REPORT), exist_ok=True)
    with open(REPORT, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines))
    print(f"{len(strings) - 1} strings in {len(groups)} files: {os.path.relpath(REPORT, ROOT)}")


if __name__ == "__main__":
    main()
