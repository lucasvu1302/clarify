#!/usr/bin/env python3
"""Fails when a change puts a new declaration between a doc comment and the declaration that doc comment describes.

A new function, test or property inserted right under an existing `///` line takes that doc comment for itself and
leaves the declaration below it with none, a mistake the review of SPEC-CLARIFY-2026-11-30-001 found twice; a
repeated mistake gets a control. The check reads the Swift lines a diff adds: an insertion that removes nothing,
sits directly under a `///` line and adds a declaration is reported with its place.

Usage:
  check_doc_comments.py              the uncommitted changes, staged or not, against HEAD; on a tree with no
                                     uncommitted Swift change, the last commit against its first parent
  check_doc_comments.py BASE         the working tree against BASE
  check_doc_comments.py BASE HEAD    the commit HEAD against BASE
  check_doc_comments.py --self-test  the check's own cases
"""

import re
import subprocess
import sys

DECLARATION = re.compile(
    r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:(?:public|private|fileprivate|internal|package|open|static|class|final|override|nonisolated|mutating|"
    r"lazy|weak|unowned|required|convenience|dynamic|indirect)\s+)*"
    r"(?:func|var|let|init|deinit|struct|enum|class|actor|extension|protocol|subscript|typealias|case)\b"
)
HUNK = re.compile(r"^@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))? @@")


def hunks(diff):
    """Each hunk of a `git diff -U0` as (path, first new line, added lines, removed count)."""
    path = None
    lines = diff.split("\n")
    index = 0
    while index < len(lines):
        line = lines[index]
        index += 1
        if line.startswith("+++ "):
            path = line[6:] if line.startswith("+++ b/") else None
        elif line.startswith("@@") and path:
            match = HUNK.match(line)
            if not match:
                continue
            removed = int(match.group(1)) if match.group(1) is not None else 1
            added = []
            while index < len(lines) and not lines[index].startswith(("@@", "diff --git")):
                if lines[index].startswith("+"):
                    added.append(lines[index][1:])
                index += 1
            yield path, int(match.group(2)), added, removed


def problem(new_lines, start, added, removed):
    """Whether a hunk inserts a declaration directly under an existing doc comment line."""
    if removed or not added or start < 2:
        return False
    if not new_lines[start - 2].lstrip().startswith("///"):
        return False
    return any(DECLARATION.match(line) for line in added if not line.lstrip().startswith("//"))


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True, text=True).stdout


def check(base, head):
    diff = git("diff", "-U0", "--no-color", "--no-ext-diff", base, *([head] if head else []), "--", "*.swift")
    found = []
    texts = {}
    for path, start, added, removed in hunks(diff):
        if path not in texts:
            if head:
                texts[path] = git("show", f"{head}:{path}")
            else:
                with open(path, encoding="utf-8") as file:
                    texts[path] = file.read()
        if problem(texts[path].split("\n"), start, added, removed):
            found.append(
                f"{path}:{start}: a declaration was inserted under the doc comment of the declaration that follows it; "
                "move it, with its own doc comment, above that doc comment"
            )
    return found


def self_test():
    old_doc = ["    /// Does the old thing.", "    @Test func old() {}"]
    inserted = ["    /// Does the new thing.", "    @Test func new() {}", ""]
    split = old_doc[:1] + inserted + old_doc[1:]
    above = inserted + old_doc
    assert problem(split, 2, inserted, 0), "an insertion under a doc comment is reported"
    assert not problem(above, 1, inserted, 0), "an insertion above a doc comment passes"
    assert not problem(split, 2, inserted, 1), "a change that also removes lines passes"
    assert not problem(["    /// Doc.", "    @MainActor", "    func old() {}"], 2, ["    @MainActor"], 0), (
        "an attribute added under a doc comment passes"
    )
    assert not problem(["    /// Doc.", "    /// More doc.", "    func old() {}"], 2, ["    /// More doc."], 0), (
        "a doc line added to a doc comment passes"
    )
    diff = "\n".join([
        "diff --git a/A.swift b/A.swift",
        "+++ b/A.swift",
        "@@ -1,0 +2,2 @@",
        "+    /// Does the new thing.",
        "+    @Test func new() {}",
    ])
    assert list(hunks(diff)) == [("A.swift", 2, ["    /// Does the new thing.", "    @Test func new() {}"], 0)]
    print("check_doc_comments self-test: 6 cases pass")


def default_range():
    """The uncommitted changes against HEAD; on a tree with none to Swift files, the last commit against its first
    parent, so a check of a committed tree, as in a full verification or CI, still reads what that commit changed."""
    dirty = subprocess.run(["git", "diff", "--quiet", "HEAD", "--", "*.swift"]).returncode != 0
    if dirty:
        return "HEAD", None
    parent = subprocess.run(["git", "rev-parse", "--verify", "--quiet", "HEAD~1"], capture_output=True, text=True)
    return ("HEAD~1", "HEAD") if parent.returncode == 0 else ("HEAD", None)


def main(argv):
    if argv[1:] == ["--self-test"]:
        self_test()
        return 0
    if len(argv) > 3:
        print(__doc__, file=sys.stderr)
        return 2
    base, head = (argv[1], argv[2] if len(argv) > 2 else None) if len(argv) > 1 else default_range()
    found = check(base, head)
    for line in found:
        print(line, file=sys.stderr)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
