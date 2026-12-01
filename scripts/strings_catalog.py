#!/usr/bin/env python3
"""`make strings` and `make strings-in-sync`: keep Clarify/Localizable.xcstrings in step with the code while every
entry stays `manual` (ADR-CLARIFY-2026-10-26-004).

Xcode syncs the app's catalog after every build it runs itself, with the strings that build extracted. The project
leaves extraction off, so that sync would mark every extracted key stale and drop those without a translation; it
never touches a manual key. So every key is manual, and this script does the syncing instead: it gives a copy of the
catalog whose keys are all automatic, with the strings the strings build extracted (build/strings), to
`xcstringstool sync`, and reads what the copy became.
- A key the copy gained is a string the code gained: it joins the catalog as a manual key, still to be translated.
- A key the copy kept is still extracted, and stays manual.
- A key the copy marked stale or dropped is not extracted. It stays manual while the code holds it as a string literal
  (text shown through `translated`), and is marked stale otherwise, with its translations, until someone deletes it.

`update CATALOG STRINGSDATA...` writes the result into the catalog; `check CATALOG STRINGSDATA...` fails when the
result differs from the catalog.
"""

import copy
import glob
import json
import os
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(path):
    with open(path, encoding="utf-8") as handle:
        return json.load(handle)


def layout(path):
    """The separator after a key and the file's ending, as the catalog at `path` has them: Xcode's " : " and no newline,
    unless the file uses ": " (as Clarify's catalog does), whose newline at the end is kept too."""
    try:
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
    except FileNotFoundError:
        return " : ", ""
    if '"sourceLanguage": ' in text:
        return ": ", "\n" if text.endswith("\n") else ""
    return " : ", ""


def write(path, catalog, keep_layout=False):
    # Sorted keys and a two-space indent, as xcstringstool and Xcode write. With keep_layout the file keeps its own
    # separator and ending, so an update rewrites only the entries it changes; otherwise Xcode's " : " and no newline.
    separator, ending = layout(path) if keep_layout else (" : ", "")
    text = json.dumps(catalog, indent=2, separators=(",", separator), ensure_ascii=False, sort_keys=True)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write(text + ending)


def sources():
    text = ""
    for folder in ("ClarifyKit/Sources", "Clarify"):
        for path in sorted(glob.glob(os.path.join(ROOT, folder, "**", "*.swift"), recursive=True)):
            with open(path, encoding="utf-8") as handle:
                text += handle.read()
    return text


def in_code(key, code):
    """A one-line string literal, or a multi-line one whose lines sit in the code one by one, as StringCatalogTests
    reads it."""
    literal = '"' + key.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\t", "\\t") + '"'
    multi_line = "\n" in key and all(line in code for line in key.split("\n"))
    return literal in code or multi_line


def synced(catalog, stringsdata):
    """The catalog as the code has it now, every key manual or stale."""
    automatic = copy.deepcopy(catalog)
    for entry in automatic["strings"].values():
        entry.pop("extractionState", None)
    with tempfile.TemporaryDirectory() as folder:
        # The file's name is its table's name, so the copy keeps it.
        path = os.path.join(folder, "Localizable.xcstrings")
        write(path, automatic)
        subprocess.run(["xcrun", "xcstringstool", "sync", path, "--stringsdata", *stringsdata], check=True)
        result = read(path)["strings"]
    code = sources()
    strings = {}
    for key, entry in catalog["strings"].items():
        if key in result and result[key].get("extractionState") != "stale":
            entry = dict(result[key], extractionState="manual")
        else:
            entry = dict(entry, extractionState="manual" if in_code(key, code) else "stale")
        strings[key] = entry
    for key, entry in result.items():
        if key not in strings:
            strings[key] = dict(entry, extractionState="manual")
    return dict(catalog, strings=strings)


def main():
    if len(sys.argv) < 4 or sys.argv[1] not in ("update", "check"):
        sys.exit("usage: strings_catalog.py update|check CATALOG STRINGSDATA...")
    command, path, stringsdata = sys.argv[1], sys.argv[2], sys.argv[3:]
    if not shutil.which("xcrun"):
        sys.exit("xcrun is missing")
    catalog = read(path)
    result = synced(catalog, stringsdata)
    if command == "update":
        if result != catalog:
            write(path, result, keep_layout=True)
        return
    if result == catalog:
        print("The String Catalog matches the code.")
        return
    gained = sorted(set(result["strings"]) - set(catalog["strings"]))
    stale = sorted(key for key, entry in result["strings"].items()
                   if entry.get("extractionState") == "stale" and catalog["strings"].get(key, {}).get("extractionState") != "stale")
    changed = sorted(key for key in set(result["strings"]) & set(catalog["strings"])
                     if result["strings"][key] != catalog["strings"][key] and key not in stale)
    print("The String Catalog does not match the code: run make strings, then translate the new keys and delete the "
          "stale ones.")
    for title, keys in (("New in the code", gained), ("No longer in the code", stale), ("Changed", changed)):
        if keys:
            print(f"{title}: {len(keys)}")
            for key in keys:
                print(f"  {key!r}")
    sys.exit(1)


if __name__ == "__main__":
    main()
