#!/usr/bin/env python3
"""make release-scripts-check: Clarify's release scripts and user guide, checked without a real build or GitHub
(ADR-CLARIFY-2026-11-30-005).

  notes     scripts/release_notes.py on a CHANGELOG of its own and on the repository's, cut as a release cuts it (or,
            on a release commit whose [Unreleased] is empty, its newest version): a new release's notes, an unknown
            version, a wrong argument, and the Download section put on top of notes without one or in place of an old
            one, byte for byte;
  publish   scripts/publish-release.sh with a stand-in for gh that notes each call: a new release (Latest only for the
            highest tag), a published one, a draft left by a failed run, a wrong tag, a missing, extra or changed file,
            a CHANGELOG without the version, and GitHub failing to read the release;
  app       scripts/check-dist-app.sh on small app bundles it builds and signs ad hoc: a good one passes, and one with a
            single architecture, get-task-allow, another entitlement, no Hardened Runtime, no helper, no LaunchDaemon
            plist or another version fails, naming the problem (a team signature needs a certificate, so the check's
            team test is covered by make dist and the code);
  workflow  .github/workflows/release.yml and ci.yml: read-only permissions but for the release job, the tag checked
            first and passed to the shell only through the environment, actions pinned by SHA, no checkout that keeps
            credentials, no ${{ }} inside a run block, and every run block valid bash;
  readme    README.md: the user guide's sections in order, the Install section's file names those of
            scripts/package-release.sh, no sentence that calls a build notarized; docs/development.md and
            docs/behavior.md keep the text that moved there; every relative link and picture in the three files and
            in CONTRIBUTING.md and SECURITY.md points at a file that exists, and the README shows every picture in
            docs/images.

Each check prints "ok" or "not ok" with its name, and the run ends with the counts. It exits 1 when a check failed and
2 on an unknown case. Names pick cases, all five by default:
  python3 -I scripts/check_release_scripts.py [notes] [publish] [app] [workflow] [readme]
"""

from __future__ import annotations

import hashlib
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from collections.abc import Callable
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NOTES = ROOT / "scripts" / "release_notes.py"
PUBLISH = ROOT / "scripts" / "publish-release.sh"
PACKAGE = ROOT / "scripts" / "package-release.sh"
CHECK_APP = ROOT / "scripts" / "check-dist-app.sh"
RELEASE_WORKFLOW = ROOT / ".github" / "workflows" / "release.yml"
CI_WORKFLOW = ROOT / ".github" / "workflows" / "ci.yml"
README = ROOT / "README.md"
DEVELOPMENT = ROOT / "docs" / "development.md"
BEHAVIOR = ROOT / "docs" / "behavior.md"
LINKED = (ROOT / "CONTRIBUTING.md", ROOT / "SECURITY.md")
CHANGELOG = ROOT / "CHANGELOG.md"
HELPER_PLIST = ROOT / "Clarify" / "LaunchDaemons" / "com.lucasvu-labs.clarify.helper.plist"
START = "<!-- clarify-download:start -->"
END = "<!-- clarify-download:end -->"
REPO = "owner/name"
HELPER = "com.lucasvu-labs.clarify.helper"
TRIED = "tried only on Apple silicon Macs with macOS 27"
APP_ENTITLEMENTS = {
    "com.apple.security.app-sandbox": False,
    "com.apple.security.automation.apple-events": True,
    "com.apple.security.files.user-selected.read-write": True,
    "com.apple.security.network.client": True,
}

SECTION_110 = "Summary for 1.1.0.\n\n### Added\n\n- A thing.\n"
SECTION_100 = "Summary for 1.0.0.\n\n### Fixed\n\n- Another thing.\n"
FIXTURE_CHANGELOG = (
    "# Changelog\n\nIntro.\n\n## [Unreleased]\n\n## [1.1.0] - 2026-12-01\n\n"
    + SECTION_110
    + "\n## [1.0.0] - 2026-11-30\n\n"
    + SECTION_100
    + "\n"
)

# The stand-in for gh: it notes each call as one line, its arguments joined by the unit separator, and answers from
# the FAKE_* environment: the tags, and a release that is missing, published, a draft, or unreadable.
STAND_IN = r"""#!/bin/bash
set -u
(IFS=$'\x1f'; printf '%s\n' "$*") >>"$FAKE_DIR/calls"
if [[ "${1:-}" == api ]]; then
  for tag in $FAKE_TAGS; do echo "$tag"; done
  exit 0
fi
if [[ "${1:-}" == release ]]; then
  case "${2:-}" in
    view)
      case "$FAKE_RELEASE" in
        none) echo "release not found" >&2; exit 1 ;;
        error) echo "HTTP 502: Bad Gateway" >&2; exit 1 ;;
        *) exec python3 -I -c '
import json, sys
body = open(sys.argv[2], encoding="utf-8", newline="").read()
print(json.dumps({"isDraft": sys.argv[1] == "draft", "body": body}))
' "$FAKE_RELEASE" "$FAKE_BODY" ;;
      esac ;;
    create | edit)
      previous=""
      for argument in "$@"; do
        if [[ "$previous" == --notes-file ]]; then cp "$argument" "$FAKE_DIR/$2-notes.md"; fi
        previous="$argument"
      done
      exit 0 ;;
    upload) exit 0 ;;
  esac
fi
echo "stand-in gh: unexpected call" >&2
exit 1
"""

results: list[bool] = []


def check(name: str, passed: bool, detail: str = "") -> None:
    results.append(passed)
    suffix = f": {detail}" if detail and not passed else ""
    print(f"{'ok' if passed else 'not ok'} {len(results)} - {name}{suffix}")


def run(args: list[str], env: dict[str, str] | None = None) -> subprocess.CompletedProcess[bytes]:
    return subprocess.run(args, capture_output=True, env=env, check=False)


def notes(*args: str) -> subprocess.CompletedProcess[bytes]:
    return run([sys.executable, "-I", str(NOTES), *args])


def tail(output: bytes) -> str:
    return output.decode(errors="replace")[-300:]


def case_notes(tmp: Path) -> None:
    changelog = tmp / "CHANGELOG.md"
    changelog.write_text(FIXTURE_CHANGELOG, encoding="utf-8")

    new = notes("new", "--version", "1.1.0", "--repo", REPO, "--changelog", str(changelog))
    out = new.stdout.decode("utf-8", "surrogateescape")
    block, _, rest = out.partition(END + "\n")
    check(
        "notes: a new release's notes start with the Download section",
        new.returncode == 0 and out.startswith(START + "\n") and bool(rest),
        f"exit {new.returncode}: {tail(new.stderr)}",
    )
    check(
        "notes: the CHANGELOG section follows it as it is, without its heading",
        rest == "\n" + SECTION_110,
        repr(rest[:120]),
    )
    links = [
        f"https://github.com/{REPO}/releases/download/v1.1.0/Clarify_1.1.0_universal.{kind}" for kind in ("dmg", "zip")
    ]
    check("notes: the section links the disk image and the zip of the tag", all(f"]({link})" in block for link in links))
    check(
        "notes: the section names macOS 26 or later and the Macs Clarify was tried on",
        "needs macOS 26 or later" in block and TRIED in block,
    )
    check(
        "notes: the section explains the first open, the password prompts, the checksums and where to read more",
        "Open Anyway" in block
        and "xattr -dr com.apple.quarantine /Applications/Clarify.app" in block
        and "administrator's password" in block
        and "shasum -a 256 -c SHA256SUMS.txt" in block
        and f"https://github.com/{REPO}#install" in block,
    )
    check(
        "notes: no sentence calls the build notarized",
        not [m for m in re.finditer(r"notari[sz]ed", block, re.I) if block[max(0, m.start() - 4) : m.start()] != "not "],
    )

    older = notes("new", "--version", "1.0.0", "--repo", REPO, "--changelog", str(changelog))
    _, _, older_rest = older.stdout.decode().partition(END + "\n")
    check(
        "notes: the last section of a CHANGELOG ends the notes",
        older.returncode == 0 and older_rest == "\n" + SECTION_100,
        repr(older_rest[:120]),
    )

    missing = notes("new", "--version", "9.9.9", "--repo", REPO, "--changelog", str(changelog))
    check(
        "notes: a version the CHANGELOG lacks exits 1 and prints nothing",
        missing.returncode == 1 and missing.stdout == b"",
        f"exit {missing.returncode}",
    )
    empty = tmp / "empty.md"
    empty.write_text("# Changelog\n\n## [1.2.0] - 2026-12-02\n\n## [1.1.0] - 2026-12-01\n\n- A thing.\n", encoding="utf-8")
    hollow = notes("new", "--version", "1.2.0", "--repo", REPO, "--changelog", str(empty))
    check(
        "notes: a version whose section is empty exits 1 and prints nothing",
        hollow.returncode == 1 and hollow.stdout == b"",
        f"exit {hollow.returncode}",
    )
    wrong = [
        notes("new", "--version", "1.1", "--repo", REPO, "--changelog", str(changelog)),
        notes("new", "--version", "1.1.0", "--repo", "owner", "--changelog", str(changelog)),
    ]
    check(
        "notes: a wrong version or repository exits 2 with its usage",
        all(w.returncode == 2 and w.stdout == b"" and b"usage:" in w.stderr for w in wrong),
        str([w.returncode for w in wrong]),
    )

    section = (block + END + "\n").encode()
    plain = b"Summary line.\r\n\r\n### Fixed\r\n\r\n- A fix."
    (tmp / "plain.md").write_bytes(plain)
    merged = notes("merge", "--version", "1.1.0", "--repo", REPO, "--body", str(tmp / "plain.md"))
    check(
        "notes: merge puts the section on top of notes without one and keeps every byte after it",
        merged.returncode == 0 and merged.stdout == section + b"\n" + plain,
        repr(merged.stdout[-80:]),
    )
    before = b"Intro kept.\r\n"
    after = b"\r\nSummary line.\r\n\r\n- Item."
    stale = before + START.encode() + b"\r\n## Download\r\n\r\nOld text.\r\n" + END.encode() + b"\r\n" + after
    (tmp / "stale.md").write_bytes(stale)
    replaced = notes("merge", "--version", "1.1.0", "--repo", REPO, "--body", str(tmp / "stale.md"))
    check(
        "notes: merge replaces an old section and keeps every byte around it",
        replaced.returncode == 0 and replaced.stdout == before + section + after,
        repr(replaced.stdout[:80]),
    )
    (tmp / "twice.md").write_bytes(stale + b"\n" + START.encode() + b"\n")
    broken = notes("merge", "--version", "1.1.0", "--repo", REPO, "--body", str(tmp / "twice.md"))
    check(
        "notes: notes with a second start marker exit 1 and print nothing",
        broken.returncode == 1 and broken.stdout == b"",
        f"exit {broken.returncode}",
    )

    cut_check(tmp, CHANGELOG.read_text(encoding="utf-8"), "the repository's CHANGELOG")
    # The CHANGELOG of a release commit: the release skill has just renamed [Unreleased] and left a new, empty one.
    release_commit = "# Changelog\n\nIntro.\n\n## [Unreleased]\n\n## [1.0.0] - 2026-12-01\n\n" + SECTION_100
    cut_check(tmp, release_commit, "a release commit's CHANGELOG, whose [Unreleased] is empty")


def cut_check(tmp: Path, text: str, label: str) -> None:
    """The notes the Release workflow writes from a real CHANGELOG. While [Unreleased] holds lines, it is cut as the
    release skill cuts a version, [Unreleased] becoming [9.0.0] under a new, empty one, and the notes carry those lines;
    on a release commit, whose [Unreleased] is empty, they carry the newest version's section. Either way the section
    runs from its first line to before the next one."""
    unreleased = re.search(r"^## \[Unreleased\][^\n]*\n(.*?)(?=^## \[|\Z)", text, re.S | re.M)
    if unreleased and unreleased.group(1).strip():
        version, body, what = "9.0.0", unreleased.group(1), "its [Unreleased] lines, cut as 9.0.0"
        text = text.replace("## [Unreleased]", "## [Unreleased]\n\n## [9.0.0] - 2026-12-31", 1)
    else:
        newest = re.search(r"^## \[(\d+\.\d+\.\d+)\][^\n]*\n(.*?)(?=^## \[|\Z)", text, re.S | re.M)
        if newest is None:
            check(f"notes: {label} holds lines under [Unreleased] or a released version", False)
            return
        version, body, what = newest.group(1), newest.group(2), f"its newest version's section, {newest.group(1)}"
    cut = tmp / "cut.md"
    cut.write_text(text, encoding="utf-8")
    real = notes("new", "--version", version, "--repo", REPO, "--changelog", str(cut))
    _, _, real_rest = real.stdout.decode().partition(END + "\n")
    check(
        f"notes: the notes of {label} carry {what}",
        real.returncode == 0 and real_rest == "\n" + body.strip("\n") + "\n",
        f"exit {real.returncode}: {tail(real.stderr)}",
    )


def kind(call: list[str]) -> str:
    return "api" if call[:1] == ["api"] else " ".join(call[:2])


def value(call: list[str], flag: str) -> str | None:
    return call[call.index(flag) + 1] if flag in call[:-1] else None


def files(version: str) -> list[str]:
    return sorted([f"Clarify_{version}_universal.dmg", f"Clarify_{version}_universal.zip", "SHA256SUMS.txt"])


def make_dist(folder: Path, version: str) -> None:
    folder.mkdir()
    sums = []
    for suffix in ("dmg", "zip"):
        name = f"Clarify_{version}_universal.{suffix}"
        data = f"{name} stand-in\n".encode()
        (folder / name).write_bytes(data)
        sums.append(f"{hashlib.sha256(data).hexdigest()}  {name}\n")
    (folder / "SHA256SUMS.txt").write_text("".join(sums), encoding="utf-8")


def publish(
    tmp: Path,
    name: str,
    tag: str,
    release: str,
    tags: str,
    dist_version: str | None = None,
    body: bytes = b"Old notes.\n",
    mutate: Callable[[Path], None] | None = None,
) -> tuple[subprocess.CompletedProcess[bytes], list[list[str]], Path]:
    work = tmp / name
    work.mkdir()
    gh = work / "gh"
    gh.write_text(STAND_IN, encoding="utf-8")
    gh.chmod(0o755)
    dist = work / "dist"
    make_dist(dist, dist_version or tag.removeprefix("v"))
    if mutate:
        mutate(dist)
    (work / "CHANGELOG.md").write_text(FIXTURE_CHANGELOG, encoding="utf-8")
    (work / "body.md").write_bytes(body)
    env = dict(
        os.environ,
        GH=str(gh),
        FAKE_DIR=str(work),
        FAKE_RELEASE=release,
        FAKE_TAGS=tags,
        FAKE_BODY=str(work / "body.md"),
    )
    command = [str(PUBLISH), "--tag", tag, "--dir", str(dist), "--changelog", str(work / "CHANGELOG.md")]
    proc = run([*command, "--repo", REPO], env=env)
    calls_file = work / "calls"
    lines = calls_file.read_text(encoding="utf-8").splitlines() if calls_file.exists() else []
    return proc, [line.split("\x1f") for line in lines], work


def uploaded(call: list[str], work: Path) -> list[str]:
    folder = str(work / "dist") + "/"
    return sorted(Path(argument).name for argument in call if argument.startswith(folder))


def case_publish(tmp: Path) -> None:
    if not os.access(PUBLISH, os.X_OK):
        check("publish: scripts/publish-release.sh exists and is executable", False)
        return

    proc, calls, work = publish(tmp, "new-highest", "v1.1.0", "none", "v1.0.0 v1.1.0 v1.1.0-beta nightly")
    kinds = [kind(call) for call in calls]
    check(
        "publish: a new release is made as a draft, gets its files, then is published",
        proc.returncode == 0 and kinds == ["api", "release view", "release create", "release upload", "release edit"],
        f"exit {proc.returncode} {kinds}: {tail(proc.stderr)}",
    )
    create = calls[2] if len(calls) > 2 else []
    check(
        "publish: the draft is named Clarify 1.1.0 and needs the tag to exist",
        "--draft" in create and "--verify-tag" in create and value(create, "--title") == "Clarify 1.1.0",
    )
    expected = notes("new", "--version", "1.1.0", "--repo", REPO, "--changelog", str(work / "CHANGELOG.md")).stdout
    written = work / "create-notes.md"
    check(
        "publish: the new release's notes are those of release_notes.py",
        written.exists() and written.read_bytes() == expected,
    )
    upload = calls[3] if len(calls) > 3 else []
    check(
        "publish: the upload carries the three files and replaces nothing",
        uploaded(upload, work) == files("1.1.0") and "--clobber" not in upload,
    )
    edit = calls[4] if len(calls) > 4 else []
    check("publish: the highest tag is published as Latest", "--draft=false" in edit and "--latest=true" in edit)

    proc, calls, work = publish(tmp, "new-older", "v1.0.0", "none", "v1.0.0 v1.1.0")
    edit = calls[-1] if calls else []
    check(
        "publish: an older tag's new release is published but never Latest",
        proc.returncode == 0 and kind(edit) == "release edit" and "--draft=false" in edit and "--latest=false" in edit,
        f"exit {proc.returncode} {[kind(call) for call in calls]}",
    )

    old_body = b"Old summary.\r\n\r\n### Fixed\r\n\r\n- Kept."
    proc, calls, work = publish(tmp, "published", "v1.0.0", "published", "v1.0.0", body=old_body)
    kinds = [kind(call) for call in calls]
    check(
        "publish: a published release gets its files and its notes the section",
        proc.returncode == 0 and kinds == ["api", "release view", "release upload", "release edit"],
        f"exit {proc.returncode} {kinds}: {tail(proc.stderr)}",
    )
    upload = calls[2] if len(calls) > 2 else []
    check(
        "publish: the files replace those of the same name",
        "--clobber" in upload and uploaded(upload, work) == files("1.0.0"),
    )
    edited = (work / "edit-notes.md").read_bytes() if (work / "edit-notes.md").exists() else b""
    check(
        "publish: the old notes stay whole under the section",
        edited.endswith(b"\n" + old_body) and edited.count(START.encode()) == 1,
    )
    check(
        "publish: a published release keeps its Latest flag and stays published",
        bool(calls) and all(not any(a.startswith(("--latest", "--draft")) for a in call) for call in calls),
    )

    proc, calls, work = publish(tmp, "draft", "v1.0.0", "draft", "v1.0.0")
    kinds = [kind(call) for call in calls]
    check(
        "publish: a draft left by a failed run gets its files and section, then is published as Latest",
        proc.returncode == 0
        and kinds == ["api", "release view", "release upload", "release edit", "release edit"]
        and "--draft=false" in calls[-1]
        and "--latest=true" in calls[-1],
        f"exit {proc.returncode} {kinds}",
    )

    for index, tag in enumerate(("v1.0.0;rm -rf ~", "1.0.0", "v1.0")):
        proc, calls, work = publish(tmp, f"bad-tag-{index}", tag, "none", "v1.0.0", dist_version="1.0.0")
        check(
            f"publish: the tag {tag!r} exits 2 before any call",
            proc.returncode == 2 and calls == [],
            f"exit {proc.returncode}, {len(calls)} calls",
        )

    def drop(folder: Path) -> None:
        (folder / "Clarify_1.1.0_universal.zip").unlink()

    def extra(folder: Path) -> None:
        (folder / "notes.txt").write_text("extra", encoding="utf-8")

    def change(folder: Path) -> None:
        (folder / "Clarify_1.1.0_universal.dmg").write_bytes(b"changed")

    for label, mutate in (("a missing file", drop), ("an extra file", extra), ("a changed file", change)):
        proc, calls, work = publish(tmp, "dist-" + label.split()[1], "v1.1.0", "none", "v1.1.0", mutate=mutate)
        check(
            f"publish: {label} in the folder stops it before any call",
            proc.returncode != 0 and calls == [],
            f"exit {proc.returncode}, {len(calls)} calls",
        )

    proc, calls, work = publish(tmp, "view-error", "v1.1.0", "error", "v1.1.0")
    kinds = [kind(call) for call in calls]
    check(
        "publish: an error reading the release stops it before any write",
        proc.returncode != 0 and kinds == ["api", "release view"],
        f"exit {proc.returncode} {kinds}",
    )

    proc, calls, work = publish(tmp, "no-section", "v1.2.0", "none", "v1.2.0")
    kinds = [kind(call) for call in calls]
    check(
        "publish: a CHANGELOG without the version stops it before any write",
        proc.returncode != 0 and kinds == ["api", "release view"],
        f"exit {proc.returncode} {kinds}",
    )


def binary(folder: Path, archs: tuple[str, ...]) -> Path:
    """A small executable for the given architectures, built once per set."""
    out = folder / ("bin-" + "-".join(archs))
    if not out.exists():
        source = folder / "main.c"
        source.write_text("int main(void) { return 0; }\n", encoding="utf-8")
        flags = [flag for arch in archs for flag in ("-arch", arch)]
        built = run(["xcrun", "clang", *flags, "-mmacosx-version-min=26.0", "-o", str(out), str(source)])
        if built.returncode != 0:
            raise RuntimeError(f"clang: {tail(built.stderr)}")
    return out


def fake_app(
    folder: Path,
    name: str,
    *,
    archs: tuple[str, ...] = ("arm64", "x86_64"),
    version: str = "1.0.0",
    entitlements: dict[str, bool] | None = None,
    runtime: bool = True,
    helper: bool = True,
    plist: bool = True,
) -> Path:
    """A Clarify.app-shaped bundle with an embedded helper and its LaunchDaemon plist, signed ad hoc."""
    app = folder / name / "Clarify.app"
    (app / "Contents" / "MacOS").mkdir(parents=True)
    info = {
        "CFBundleExecutable": "Clarify",
        "CFBundleIdentifier": "com.lucasvu-labs.clarify",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": version,
        "CFBundleVersion": "10000",
        "LSMinimumSystemVersion": "26.0",
    }
    (app / "Contents" / "Info.plist").write_bytes(plistlib.dumps(info))
    shutil.copy(binary(folder, archs), app / "Contents" / "MacOS" / "Clarify")
    if plist:
        daemons = app / "Contents" / "Library" / "LaunchDaemons"
        daemons.mkdir(parents=True)
        shutil.copy(HELPER_PLIST, daemons / f"{HELPER}.plist")
    options = ["--options", "runtime"] if runtime else []
    if helper:
        embedded = app / "Contents" / "MacOS" / HELPER
        shutil.copy(binary(folder, archs), embedded)
        signed = run(["codesign", "--force", "--sign", "-", *options, "--identifier", HELPER, str(embedded)])
        if signed.returncode != 0:
            raise RuntimeError(f"codesign helper: {tail(signed.stderr)}")
    grants = folder / name / "app.entitlements"
    grants.write_bytes(plistlib.dumps(APP_ENTITLEMENTS if entitlements is None else entitlements))
    signed = run(["codesign", "--force", "--sign", "-", *options, "--entitlements", str(grants), str(app)])
    if signed.returncode != 0:
        raise RuntimeError(f"codesign app: {tail(signed.stderr)}")
    return app


def case_app(tmp: Path) -> None:
    if not os.access(CHECK_APP, os.X_OK):
        check("app: scripts/check-dist-app.sh exists and is executable", False)
        return

    good = run([str(CHECK_APP), str(fake_app(tmp, "good")), "1.0.0"])
    check(
        "app: an ad hoc universal app with its helper, its plist and its four entitlements passes",
        good.returncode == 0 and b"arm64 x86_64" in good.stdout,
        f"exit {good.returncode}: {tail(good.stderr)}",
    )

    faults = [
        ("one architecture", {"archs": ("arm64",)}, "1.0.0", "x86_64"),
        ("get-task-allow", {"entitlements": {**APP_ENTITLEMENTS, "com.apple.security.get-task-allow": True}}, "1.0.0",
         "get-task-allow"),
        ("another entitlement", {"entitlements": {**APP_ENTITLEMENTS, "com.apple.security.cs.disable-library-validation": True}},
         "1.0.0", "disable-library-validation"),
        ("no Hardened Runtime", {"runtime": False}, "1.0.0", "Hardened Runtime"),
        ("no helper", {"helper": False}, "1.0.0", HELPER),
        ("no LaunchDaemon plist", {"plist": False}, "1.0.0", "LaunchDaemon"),
        ("another version", {}, "1.0.1", "1.0.1"),
    ]
    for label, options, version, named in faults:
        bundle = fake_app(tmp, label.replace(" ", "-"), **options)
        proc = run([str(CHECK_APP), str(bundle), version])
        check(
            f"app: an app with {label} fails and names it",
            proc.returncode == 1 and named.encode() in proc.stderr and proc.stdout == b"",
            f"exit {proc.returncode}: {tail(proc.stderr)}",
        )

    wrong = run([str(CHECK_APP), str(tmp / "good" / "Clarify.app"), "1.0"])
    check("app: a wrong version argument exits 2", wrong.returncode == 2, f"exit {wrong.returncode}")


def run_block_lines(lines: list[str]) -> list[list[str]]:
    """The lines of every run: key, one list per block or one-line command."""
    found = []
    index = 0
    while index < len(lines):
        match = re.match(r"^(\s*)(- )?run:\s*(.*)$", lines[index])
        if not match:
            index += 1
            continue
        column = len(match.group(1)) + (2 if match.group(2) else 0)
        if match.group(3) in ("|", ">", "|-", ">-"):
            index += 1
            block = []
            while index < len(lines):
                line = lines[index]
                if line.strip() and len(line) - len(line.lstrip()) <= column:
                    break
                block.append(line)
                index += 1
            found.append(block)
            continue
        found.append([match.group(3)])
        index += 1
    return found


def common_workflow_checks(name: str, text: str) -> None:
    top = re.search(r"^permissions:\n((?:[ \t]+.*\n)+)", text, re.M)
    check(f"{name}: the default permissions are contents: read", bool(top) and top.group(1).strip() == "contents: read")
    uses = re.findall(r"^\s*(?:- )?uses:\s*(\S+)", text, re.M)
    check(
        f"{name}: every action is pinned to a commit SHA",
        bool(uses) and all(re.fullmatch(r"[\w.-]+/[\w.-]+@[0-9a-f]{40}", u) for u in uses),
        str(uses),
    )
    checkouts = sum(1 for u in uses if u.startswith("actions/checkout@"))
    check(f"{name}: no checkout keeps credentials", checkouts > 0 and text.count("persist-credentials: false") == checkouts)
    check(f"{name}: it runs on the xcode-27 runner", re.search(r"^    runs-on: xcode-27$", text, re.M) is not None)
    blocks = run_block_lines(text.splitlines())
    offenders = [line.strip() for block in blocks for line in block if "${{" in line]
    check(f"{name}: no run block holds a ${{{{ }}}} expression", bool(blocks) and not offenders, str(offenders[:3]))
    invalid = []
    for block in blocks:
        script = "\n".join(line.strip() if len(block) == 1 else line for line in block) + "\n"
        parsed = subprocess.run(["bash", "-n"], input=script.encode(), capture_output=True, check=False)
        if parsed.returncode != 0:
            invalid.append(tail(parsed.stderr))
    check(f"{name}: every run block is valid bash", bool(blocks) and not invalid, str(invalid[:2]))
    check(
        f"{name}: Xcode comes from .xcode-version",
        'version="$(cat ' in text and "/Applications/Xcode_$version.app/Contents/Developer" in text,
    )


def case_workflow(tmp: Path) -> None:
    for path in (RELEASE_WORKFLOW, CI_WORKFLOW):
        if not path.exists():
            check(f"workflow: {path.relative_to(ROOT)} exists", False)
            return

    text = RELEASE_WORKFLOW.read_text(encoding="utf-8")
    common_workflow_checks("release.yml", text)
    job = re.search(r"^  release:\n((?:    .*\n|\n)+)", text, re.M)
    check(
        "release.yml: only the release job may write the repository's contents",
        text.count("contents: write") == 1 and bool(job) and "    permissions:\n      contents: write\n" in job.group(1),
    )
    check(
        "release.yml: it runs for pushed vX.Y.Z tags and for a tag given by hand",
        re.search(r"^  push:\n    tags: \[.v\*\.\*\.\*.\]\n", text, re.M) is not None
        and re.search(r"^  workflow_dispatch:\n    inputs:\n      tag:\n", text, re.M) is not None,
    )
    steps = re.search(r"^    steps:\n(.*)", text, re.M | re.S)
    first = re.split(r"^      - ", steps.group(1), flags=re.M)[1] if steps else ""
    check(
        "release.yml: the first step checks the tag before anything else",
        'if [[ ! "$TAG" =~ ^v[0-9]+\\.[0-9]+\\.[0-9]+$ ]]; then' in first and "exit 1" in first and "uses:" not in first,
    )
    blocks = "\n".join(line for block in run_block_lines(text.splitlines()) for line in block)
    check(
        "release.yml: the tag reaches the shell only as $TAG",
        "TAG: ${{ inputs.tag || github.ref_name }}" in text and "inputs.tag" not in blocks,
    )
    check(
        "release.yml: it packs with package-release.sh and publishes with publish-release.sh",
        "scripts/package-release.sh --source source --out dist --version" in blocks
        and "scripts/publish-release.sh --tag" in blocks,
    )

    ci = CI_WORKFLOW.read_text(encoding="utf-8")
    common_workflow_checks("ci.yml", ci)
    check("ci.yml: no job may write", re.search(r":\s*write\b", ci) is None)
    check(
        "ci.yml: it runs for pushes and pull requests to develop and main",
        re.search(r"^  push:\n    branches: \[develop, main\]\n", ci, re.M) is not None
        and re.search(r"^  pull_request:\n    branches: \[develop, main\]\n", ci, re.M) is not None,
    )
    check("ci.yml: the checkout has the whole history for lint's base", "fetch-depth: 0" in ci)
    check(
        "ci.yml: each push to a branch has a run group of its own; only a pull request's newer run replaces an older one",
        "group: ci-${{ github.event_name == 'pull_request' && github.ref || format('{0}-{1}', github.ref, github.sha) }}"
        in ci
        and "cancel-in-progress: ${{ github.event_name == 'pull_request' }}" in ci
        and "cancel-in-progress: true" not in ci,
    )
    ci_blocks = "\n".join(line for block in run_block_lines(ci.splitlines()) for line in block)
    check(
        "ci.yml: it runs make xcode-check, then make check with a lint base from the event",
        "make xcode-check" in ci_blocks
        and 'make check LINT_BASE="$base"' in ci_blocks
        and 'base="origin/$BASE_REF"' in ci_blocks
        and "BEFORE: ${{ github.event.before }}" in ci,
    )


def case_readme(tmp: Path) -> None:
    text = README.read_text(encoding="utf-8")
    package = PACKAGE.read_text(encoding="utf-8") if PACKAGE.exists() else ""
    check(
        "readme: scripts/package-release.sh names its files Clarify_<version>_universal",
        'Clarify_${version}_universal' in package,
    )
    install = re.search(r"^## Install\n(.*?)(?=^## )", text, re.M | re.S)
    check(
        "readme: the Install section names the disk image and zip the release holds",
        bool(install)
        and "`Clarify_<version>_universal.dmg`" in install.group(1)
        and "`Clarify_<version>_universal.zip`" in install.group(1)
        and "SHA256SUMS.txt" in install.group(1),
    )
    claims = [
        match.start()
        for match in re.finditer(r"notari[sz]ed", text, re.I)
        if text[max(0, match.start() - 4) : match.start()].lower() != "not "
    ]
    check("readme: no sentence calls a build notarized", not claims, str([text[max(0, i - 40) : i + 12] for i in claims[:2]]))
    check("readme: it says which Macs Clarify was tried on", TRIED in text)
    user_guide = [
        "## Features",
        "## Install",
        "## Quick start",
        "## Update",
        "## Uninstall",
        "## Troubleshooting",
        "## For developers",
        "## License",
    ]
    in_order(text, user_guide, "readme: README.md is the user guide, its sections in order")
    license_section = re.search(r"^## License\n(.*)", text, re.M | re.S)
    check(
        "readme: the License section names MIT and what it leaves out",
        bool(license_section)
        and "[MIT License](LICENSE)" in license_section.group(1)
        and "all rights reserved" in license_section.group(1),
    )
    development = DEVELOPMENT.read_text(encoding="utf-8") if DEVELOPMENT.exists() else ""
    in_order(
        development,
        ["## Languages", "## Signing local builds", "## Commands", "## Releasing"],
        "readme: docs/development.md keeps the development sections in order",
    )
    check(
        "readme: docs/development.md keeps the make commands",
        "| `make check` | Runs `lint`, `test`, `strings-check`, `release-scripts-check` and `ai-config-check` |" in development,
    )
    behavior = BEHAVIOR.read_text(encoding="utf-8") if BEHAVIOR.exists() else ""
    check(
        "readme: docs/behavior.md keeps the description of what Clarify does",
        "**Checkup**: One scan across Junk Sweep, Security, Upkeep, Apps and File Review" in behavior,
    )
    pages = (README, DEVELOPMENT, BEHAVIOR, *LINKED)
    broken = [f"{path.name}: {target}" for path in pages for target in broken_links(path)]
    check("readme: every relative link and picture points at a file that exists", not broken, str(broken[:5]))
    pictures = sorted(path.name for path in (ROOT / "docs" / "images").glob("*") if path.is_file())
    unshown = [name for name in pictures if f"docs/images/{name}" not in text]
    check("readme: the README shows every picture in docs/images", bool(pictures) and not unshown, str(unshown))


def in_order(text: str, headings: list[str], name: str) -> None:
    places = [re.search(rf"^{re.escape(heading)}$", text, re.M) for heading in headings]
    missing = [heading for heading, place in zip(headings, places) if place is None]
    ordered = not missing and all(a.start() < b.start() for a, b in zip(places, places[1:]))
    check(name, ordered, f"missing or out of order: {missing}")


def broken_links(path: Path) -> list[str]:
    """The relative targets of Markdown links, images and HTML src, srcset and href in path that name no file."""
    if not path.exists():
        return ["(the file itself)"]
    text = path.read_text(encoding="utf-8")
    targets = re.findall(r"\]\(([^)\s]+)\)", text) + re.findall(r'(?:src|srcset|href)="([^"]+)"', text)
    broken = []
    for target in targets:
        if re.match(r"(https?:|mailto:|#)", target):
            continue
        if not (path.parent / target.split("#", 1)[0]).exists():
            broken.append(target)
    return broken


CASES: dict[str, Callable[[Path], None]] = {
    "notes": case_notes,
    "publish": case_publish,
    "app": case_app,
    "workflow": case_workflow,
    "readme": case_readme,
}


def main(argv: list[str]) -> int:
    names = argv or list(CASES)
    unknown = [name for name in names if name not in CASES]
    if unknown:
        print(f"release-scripts-check: unknown case {' '.join(unknown)}; pick from {' '.join(CASES)}", file=sys.stderr)
        return 2
    with tempfile.TemporaryDirectory(prefix="clarify-release-check.") as tmp:
        for name in names:
            folder = Path(tmp) / name
            folder.mkdir()
            try:
                CASES[name](folder)
            except Exception as error:  # a case that breaks counts as failed, with what broke it
                check(f"{name}: runs to its end", False, repr(error))
    failed = results.count(False)
    print(f"release-scripts-check: {len(results) - failed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
