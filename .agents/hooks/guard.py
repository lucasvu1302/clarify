#!/usr/bin/env python3
"""Claude Code PreToolUse guard for Clarify, run by guard.sh from .claude/settings.json.

Reads the hook payload on stdin and prints a deny decision as JSON, or an ask decision when the guard itself fails;
prints nothing to let the call through. The tiers follow AGENTS.md ("The reference", "Safety", "Git") and CLAUDE.md
("What the guard decides"); test_guard.py pins every rule.

- deny: a recursive delete of /,
  home, the repo root or one of its top-level entries (build output excepted at any depth: build/, DerivedData/,
  .build/, .tmp/, dist/, .astro/, node_modules/ and coverage/), .git, a nested repository, a path outside the repo
  (Claude's scratch under /private/tmp/claude-* excepted) or a target that cannot be resolved. When the workspace
  hook sets CLARIFY_GUARD_ROOT to a folder holding this repository, that folder is the root and the top-level entries
  of every repository directly under it (app/ and web/) stay protected; writes into .git; edits of ~/.claude other
  than project memory and plans, and of ~/.claude.json; reading the Keychain, SSH private keys, ~/.aws/credentials, ~/.claude/.credentials.json or
  ~/.claude.json; sudo and the other ways to run as root; disk erasure, raw-device writes, csrutil, nvram,
  turning Gatekeeper off, shutdown and reboot; killing Claude.
- deny too, so that the agent gives the owner the command to run (ADR-CLARIFY-2026-10-26-005): the forms of
  Clarify's maintenance commands that change this Mac (purge, periodic, dscacheutil -flushcache, mdutil and tmutil
  beyond their status and listing forms, mdimport imports, killall of anything but Clarify, pkill of mDNSResponder),
  osascript, sqlite3 on Mail's data, a TCC database or Google Chrome's profile, defaults write, delete, rename or
  import of the app's domain, tccutil, xattr changes in /Applications (the App Management probe), a delete outside
  the repo (Claude's scratch, project memory and plans excepted), launchctl's verbs that change a service (enable,
  disable, bootout, bootstrap, load, unload, kickstart, kill, remove, submit, start, stop: Performance's switches and
  the helper's actions), git push, reset --hard, clean -f and branch -D, gh pr merge and gh release create.
- None: everything else, git commit, tag, merge and rebase included, which wait on the owner's word (AGENTS.md,
  Git). No rule asks: main asks only when the guard fails, as guard.sh does when it cannot run.

Shell text is parsed, never executed. cd, variables the command sets, for loops, $(...) and backticks, sh -c
scripts, here-strings, heredocs fed to a shell, eval, xargs and find -exec are followed. The guard knows the common
commands that write (write_targets); one it does not know passes, code passed to python, perl, ruby or node is not
parsed, scripts run from files and git commands that apply changes (apply, am, cherry-pick, stash pop) are not
followed, and a write whose target cannot be resolved passes. rm, rmdir, unlink and trash are judged by the symbolic
link they take away, not what it points to; every other write goes through the link. It is a safety net under
AGENTS.md, not a sandbox.
"""

from __future__ import annotations

import fnmatch
import glob
import json
import os
from pathlib import PurePosixPath
import re
import shlex
import sys

sys.dont_write_bytecode = True

# Every rule denies a call or lets it through; only main asks, when the guard itself fails.
DENY, ASK = "deny", "ask"
MAX_DEPTH = 8

# --- Places -------------------------------------------------------------------------------------------------------

# The guard's own repository (app/ in the Clarify workspace).
GUARD_REPO = os.path.realpath(os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", ".."))


def _guard_root() -> str:
    """CLARIFY_GUARD_ROOT when the workspace hook names a folder that holds the guard's repository (the Clarify
    workspace, ADR-CLARIFY-2026-11-25-001), else that repository; any other value is ignored."""
    named = os.environ.get("CLARIFY_GUARD_ROOT")
    if named:
        named = os.path.realpath(named)
        if GUARD_REPO == named or GUARD_REPO.startswith(named.rstrip(os.sep) + os.sep):
            return named
    return GUARD_REPO


def _repo_roots(root: str):
    """The guard's repository, ROOT when it is one, and every repository directly under ROOT (app/ and web/)."""
    try:
        children = [os.path.join(root, name) for name in os.listdir(root)]
    except OSError:
        children = []
    found = {GUARD_REPO}
    found.update(path for path in [root] + children if os.path.exists(os.path.join(path, ".git")))
    return tuple(sorted(found))


ROOT = _guard_root()
# Repositories whose top-level entries a recursive delete may not take, whichever folder ROOT is.
REPO_ROOTS = _repo_roots(ROOT)
HOME = os.path.realpath(os.path.expanduser("~"))
CLAUDE_HOME = os.path.join(HOME, ".claude")
CLAUDE_STATE = os.path.join(HOME, ".claude.json")
SSH_DIR = os.path.join(HOME, ".ssh")
CREDENTIAL_FILES = (os.path.join(CLAUDE_HOME, ".credentials.json"), CLAUDE_STATE,
                    os.path.join(HOME, ".aws", "credentials"))
# Files in ~/.ssh that hold no private key.
SSH_PUBLIC = frozenset({"config", "known_hosts", "known_hosts.old", "authorized_keys"})
MAIL = os.path.join(HOME, "Library", "Mail")
# Google Chrome's profiles, whose cookies and history Protection's Remove changes (ADR-CLARIFY-2026-11-30-003).
CHROME = os.path.join(HOME, "Library", "Application Support", "Google", "Chrome")
APPLICATIONS = "/Applications"
# Build output (app/ and web/ .gitignore, make clean), which a recursive delete may remove at any depth.
BUILD_OUTPUT = frozenset({"build", "deriveddata", ".build", ".tmp", "dist", ".astro", "node_modules", "coverage"})
APP_DOMAIN = "com.lucasvu-labs.clarify"
SAFE_DEVICES = frozenset({"/dev/null", "/dev/zero", "/dev/random", "/dev/urandom", "/dev/tty"})

# --- Reasons ------------------------------------------------------------------------------------------------------

OUTSIDE_DELETE_REASON = ("This deletes outside the repository, where the files may be the owner's (Claude's scratch "
                         "under /private/tmp/claude-* and project memory and plans in ~/.claude excepted); give the "
                         "owner the command to run.")
GIT_DIR_REASON = "Writes inside .git are blocked; use git commands."
RAW_DEVICE_REASON = "Writing to a raw device is blocked because it can erase a disk."
CLAUDE_CONFIG_REASON = ("Global Claude Code configuration must not change for this project; only project memory "
                        "(~/.claude/projects/*/memory) and plans (~/.claude/plans) are writable.")
DELETE_REASON = ("A recursive delete of /, home, the repo root or a top-level entry of app/ or web/ (build output "
                 "such as build/, DerivedData/, .build/, .tmp/, dist/, .astro/, node_modules/ and coverage/ excepted), "
                 ".git, a nested repository or a path outside the workspace (Claude's scratch under "
                 "/private/tmp/claude-* excepted) is blocked.")
UNKNOWN_DELETE_REASON = ("A recursive delete whose target cannot be resolved (a variable, $(...) or a cd to an unknown "
                         "place) is blocked; delete a literal path.")
XARGS_DELETE_REASON = "A recursive delete through xargs takes its targets from input and is blocked; delete literal paths."
CREDENTIAL_REASON = ("Reading credentials is blocked: SSH private keys, ~/.aws/credentials, ~/.claude/.credentials.json "
                     "and ~/.claude.json stay closed to agents.")
TREE_REASON = ("This recursive read or copy would include credentials (~/.ssh, ~/.aws/credentials, "
               "~/.claude/.credentials.json or ~/.claude.json). Point it at a narrower folder.")
KEYCHAIN_REASON = "Reading, exporting or deleting Keychain items is blocked."
ESCALATION_REASON = ("sudo and the other ways to run as root (su, doas, pkexec, AppleScript's administrator "
                     "privileges) are blocked; give the owner the command to run.")
DISK_REASON = "Formatting, partitioning or erasing a disk is blocked."
SYSTEM_REASON = "Changing System Integrity Protection, NVRAM or Gatekeeper is blocked."
POWER_REASON = "Shutting down or restarting the Mac is blocked."
KILL_CLAUDE_REASON = "Killing Claude is blocked: a session running inside the desktop app would end too."
MAINTENANCE_REASON = ("`{}` is one of the system maintenance commands behind Clarify's Performance actions and changes "
                      "this Mac's state; give the owner the command to run.")
LAUNCHCTL_REASON = ("launchctl's verbs that change a service (enable, disable, bootout, bootstrap, load, unload, "
                    "kickstart, kill, remove, submit, start, stop) are what Clarify's Performance switches and helper "
                    "run; give the owner the command to run. print, print-disabled, list and help pass.")
KILLALL_REASON = ("killall signals every process of a name, the owner's apps and mDNSResponder (Performance's DNS "
                  "flush) included, so agents use it only on Clarify; give the owner the command to run.")
DNS_FLUSH_REASON = ("Signalling mDNSResponder is the DNS flush behind Clarify's Performance actions; give the owner "
                    "the command to run.")
OSASCRIPT_REASON = ("AppleScript can drive other apps, run shell commands the guard cannot see and raise permission "
                    "prompts; give the owner the command to run.")
SQLITE_REASON = ("Mail's data, the TCC permission databases and Google Chrome's profile hold the owner's mail, privacy "
                 "grants, cookies and history; give the owner the command to run.")
DEFAULTS_REASON = (f"This changes Clarify's saved settings (the {APP_DOMAIN} defaults domain); give the owner the "
                   "command to run. To try a setting for one run, pass it as a launch argument (open Clarify.app "
                   "--args -<key> <value>), which writes nothing.")
TCCUTIL_REASON = "tccutil resets privacy permissions, which only the owner grants; give the owner the command to run."
APP_MANAGEMENT_REASON = ("Changing extended attributes of an app in /Applications is Clarify's App Management probe; "
                         "give the owner the command to run.")
GIT_REASON = ("`git {}` can lose or publish work, so the owner runs it (AGENTS.md, Git); give the owner the command "
              "to run.")
GH_REASON = "`gh {}` merges or publishes on GitHub, so the owner runs it; give the owner the command to run."
TOO_COMPLEX = (DENY, "The command nests too deeply to check; split it into simpler commands.")

# --- Shell text ---------------------------------------------------------------------------------------------------

CONNECTORS = frozenset({"&&", "||", ";", "&", "|", "|&", "(", ")", "{", "}", "<(", ">("})
RESERVED = frozenset({"if", "then", "elif", "else", "fi", "while", "until", "do", "done", "for", "in", "case", "esac",
                      "!"})
OPERATORS = ("<<<", "&>>", "&&", "||", "|&", "<(", ">(", "<<", ">>", ">|", "&>", "<>", ">&", "<&")
PUNCTUATION = frozenset(";&|<>()")
REDIRECTS = frozenset({">", ">>", ">|", "&>", "&>>", ">&", "<>", "<", "<<", "<<<", "<&"})
WRITE_REDIRECTS = frozenset({">", ">>", ">|", "&>", "&>>", ">&", "<>"})
READ_REDIRECTS = frozenset({"<", "<>"})
ESCAPED_SEMICOLON = "__CLARIFY_ESCAPED_SEMICOLON__"
LITERAL_PARENS = {"(": "__CLARIFY_LPAREN__", ")": "__CLARIFY_RPAREN__"}
SUBSTITUTION = "__CLARIFY_SUBSTITUTION_{}__"
PLACEHOLDER = re.compile(r"__CLARIFY_SUBSTITUTION_(\d+)__")
HEREDOC_RE = re.compile(r"<<-?[ \t]*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1(?=[\s;&|<>)]|$)")
ASSIGNMENT = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=.*", re.DOTALL)
NAME = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
VARIABLE = re.compile(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}|\$([A-Za-z_][A-Za-z0-9_]*)")
# What is left after known variables: positional and special parameters, ${...} forms, $(...).
OTHER_EXPANSION = re.compile(r"\$[{(0-9@*#?!$_A-Za-z-]")
GLOB_CHARS = re.compile(r"[*?\[]")
CLAUDE_WORD = re.compile(r"claude", re.IGNORECASE)
# Words that hold "claude" without naming Claude: Claude Code's scratch, CLAUDE.md and CLAUDE_* variables. Paths in
# ~/.claude still count, since Claude Code can run from ~/.claude/local.
CLAUDE_NOT_APP = re.compile(r"(?:/private)?/tmp/claude-[^\s'\"]*|\bclaude(?:\.md\b|_\w+)", re.IGNORECASE)
CLAUDE_SERVICE = re.compile(r"claude|anthropic", re.IGNORECASE)
# launchctl's subcommands that change a service's state; print, print-disabled, list and help only read.
LAUNCHCTL_STATE_VERBS = frozenset({"enable", "disable", "bootout", "bootstrap", "load", "unload", "kickstart", "kill",
                                   "remove", "submit", "start", "stop"})
ADMIN_PRIVILEGES = re.compile(r"administrator\s+privileges", re.IGNORECASE)

SHELLS = frozenset({"sh", "bash", "zsh", "dash", "ksh", "fish"})
ESCALATION = frozenset({"sudo", "su", "doas", "pkexec"})
WRAPPERS = frozenset({"arch", "builtin", "caffeinate", "command", "env", "exec", "nice", "nohup", "time", "timeout",
                      "xcrun"})
# Wrapper options that take the next word; any other option is a flag.
WRAPPER_VALUE_OPTIONS = {
    "arch": {"-arch", "-e"},
    "caffeinate": {"-t", "-w"},
    "env": {"-u", "--unset", "-C", "--chdir", "-P"},
    "exec": {"-a"},
    "nice": {"-n", "--adjustment"},
    "timeout": {"-s", "--signal", "-k", "--kill-after"},
    "xcrun": {"--sdk", "-sdk", "--toolchain", "-toolchain"},
}
DECLARATIONS = frozenset({"export", "local", "declare", "readonly", "typeset"})
GIT_VALUE_OPTIONS = frozenset({"-C", "-c", "--git-dir", "--work-tree", "--namespace", "--config-env"})
XARGS_VALUE_OPTIONS = frozenset({"-I", "-L", "-n", "-P", "-s", "-E", "-e", "-d", "-J", "-R", "-S", "-a",
                                 "--arg-file", "--delimiter", "--max-args", "--max-procs", "--replace"})
KILLALL_VALUE_OPTIONS = frozenset({"-u", "-t", "-c"})
FIND_NAME_TESTS = frozenset({"-name", "-iname", "-path", "-ipath", "-wholename", "-iwholename", "-regex", "-iregex"})
FIND_LEADING_OPTIONS = frozenset({"-H", "-L", "-P", "-E", "-X", "-d", "-s", "-x"})
FIND_RUNNERS = frozenset({"-exec", "-execdir", "-ok", "-okdir"})
FIND_RUN_ENDS = frozenset({";", "+", "\\;", ESCAPED_SEMICOLON})

# Commands that show names, sizes or metadata but no file contents.
NAME_ONLY = frozenset({"ls", "du", "stat", "find", "echo", "printf", "basename", "dirname", "realpath", "readlink",
                       "mdls", "test", "["})
# Commands that list the folder they run in when they name no path; a filter with no operand reads its input.
LISTERS = frozenset({"ls", "find", "fd", "du", "tree", "git", "rg", "ag", "ack"})
GREP_LIKE = frozenset({"grep", "egrep", "fgrep", "zgrep", "rg", "ag", "ack"})
GREP_VALUE_OPTIONS = frozenset({"-e", "--regexp", "-f", "--file", "-g", "--glob", "--iglob", "-t", "--type", "-T",
                                "--type-not", "-m", "--max-count", "-A", "-B", "-C", "--context", "--include",
                                "--exclude", "--exclude-dir", "--max-depth"})
ALWAYS_RECURSIVE = frozenset({"rg", "ag", "ack", "rsync", "ditto", "tar", "bsdtar", "gtar"})
COPY_LIKE = frozenset({"cp", "scp", "zip"})
# Commands that remove each operand, and those that create or write each operand.
REMOVERS = frozenset({"rm", "rmdir", "unlink", "shred", "srm", "trash"})
# Removers that take a symbolic link away rather than what it points to; shred and srm write through it first.
UNLINKERS = frozenset({"rm", "rmdir", "unlink", "trash"})
CREATORS = frozenset({"touch", "tee", "mkdir", "truncate"})
# Commands that write their last operand: a file, or the folder the sources land in.
COPIERS = frozenset({"cp", "ln", "install", "ditto", "rsync", "scp"})
# Commands that change the mode, owner or flags of every operand after the first.
METADATA = frozenset({"chmod", "chown", "chgrp", "chflags"})
OPERAND_VALUE_OPTIONS = {
    "touch": {"-t", "-d", "-r", "-A"},
    "mkdir": {"-m", "--mode"},
    "truncate": {"-s", "--size", "-r", "--reference"},
    "install": {"-m", "-o", "-g", "-f", "-B", "-M", "-D", "-T", "-l", "-h", "-N"},
    "ditto": {"--arch", "--bom"},
    "rsync": {"--exclude", "--include", "--filter", "-f", "-e", "--rsh", "--exclude-from", "--include-from",
              "--files-from", "--password-file", "-T", "--temp-dir", "--log-file", "--partial-dir", "--backup-dir",
              "--compare-dest", "--link-dest", "--copy-dest", "--chown", "--chmod", "-B", "--block-size", "--timeout",
              "--port", "--bwlimit", "--max-size", "--min-size", "--suffix", "-M", "--remote-option"},
    "scp": {"-F", "-i", "-o", "-P", "-S", "-c", "-l", "-J", "-D", "-X"},
    "swift-format": {"--configuration", "--assume-filename", "-m", "--mode"},
}
REMOTE_OPERAND = re.compile(r"[^/\s]*[^/\s:]:")
# Commands that write the file their output option names.
OUTPUT_OPTIONS = {
    "swiftc": ("-o",), "clang": ("-o",), "clang++": ("-o",), "cc": ("-o",), "gcc": ("-o",), "ld": ("-o",),
    "sort": ("-o", "--output"), "base64": ("-o", "--output"), "iconutil": ("-o", "--output"), "hdiutil": ("-o",),
    "lipo": ("-output",), "curl": ("-o", "--output"), "wget": ("-O", "--output-document"), "mdimport": ("-o",),
}
PATCH_VALUE_OPTIONS = frozenset({"-i", "--input", "-o", "--output", "-d", "--directory", "-D", "--ifdef", "-F",
                                 "--fuzz", "-B", "--prefix", "-V", "--version-control", "-z", "--suffix", "-r",
                                 "--reject-file", "-p", "--strip"})
PLUTIL_WRITES = frozenset({"-convert", "-insert", "-replace", "-remove", "-extract", "-create"})
DEFAULTS_WRITES = frozenset({"write", "delete", "rename", "import"})
DEFAULTS_COMMANDS = DEFAULTS_WRITES | {"read", "read-type", "domains", "find", "help", "export"}
# tmutil verbs that only read: listing, comparing and sizing backups and snapshots.
TMUTIL_READS = frozenset({"listlocalsnapshots", "listlocalsnapshotdates", "listbackups", "latestbackup",
                          "machinedirectory", "destinationinfo", "isexcluded", "status", "version", "uniquesize",
                          "calculatedrift", "compare", "verifychecksums"})
DISK_ACTIONS = ("erase", "zerodisk", "randomdisk", "secureerase", "partitiondisk", "reformat")
# `git restore` options that leave the working tree alone: --staged with only these changes the index alone.
RESTORE_INDEX_OPTIONS = frozenset({"--staged", "--source", "--quiet", "--progress", "--no-progress"})
RESTORE_INDEX_LETTERS = frozenset("Sqs")
GIT_PATHSPEC_VALUE_OPTIONS = {
    "checkout": {"-b", "-B", "--orphan", "--conflict"},
    "restore": {"-s", "--source"},
    "clean": {"-e", "--exclude"},
    "stash": {"-m", "--message"},
}


def shell_char_is_escaped(text: str, index: int) -> bool:
    backslashes, cursor = 0, index - 1
    while cursor >= 0 and text[cursor] == "\\":
        backslashes, cursor = backslashes + 1, cursor - 1
    return backslashes % 2 == 1


def normalize(command: str):
    """Prepares shell text for shlex without running it: unquoted newlines become `;`, line continuations join and
    comments drop. Heredoc bodies are lifted out as (line, body, quoted), so their text is not read as commands."""
    out, heredocs, pending = [], [], []
    quote, arith, index, line_start, after_comment = "", 0, 0, 0, False
    while index < len(command):
        char = command[index]
        escaped = quote != "'" and not after_comment and shell_char_is_escaped(command, index)
        after_comment = False
        if not quote and not escaped:
            # `)` is excluded: in `$(date)#x` the `#` is inside a word, not a comment.
            if char == "#" and (not out or out[-1] in " \t;&|(<>"):
                newline = command.find("\n", index)
                index, after_comment = (len(command) if newline < 0 else newline), True
                continue
            if command.startswith("((", index):
                arith += 1
            elif arith and command.startswith("))", index):
                arith -= 1
            elif not arith and command.startswith("<<", index) and not command.startswith("<<<", index):
                match = HEREDOC_RE.match(command, index)
                if match:
                    pending.append((match.group(2), bool(match.group(1))))
        if char == "\n" and escaped:  # line continuation
            if out and out[-1] == "\\":
                out.pop()
            index += 1
            continue
        if char == "'" and quote != '"' and not escaped:
            quote = "" if quote == "'" else "'"
        elif char == '"' and quote != "'" and not escaped:
            quote = "" if quote == '"' else '"'
        if char == "\n" and not quote:
            line = "".join(out[line_start:])
            out.append(";")
            index += 1
            for delimiter, quoted in pending:
                body = []
                while index < len(command):
                    end = command.find("\n", index)
                    end = len(command) if end < 0 else end
                    text, index = command[index:end], end + 1
                    if text.strip() == delimiter:
                        break
                    body.append(text)
                heredocs.append((line, "\n".join(body), quoted))
            pending, line_start = [], len(out)
            continue
        out.append(char)
        index += 1
    heredocs.extend(("".join(out[line_start:]), "", quoted) for _, quoted in pending)
    return "".join(out), heredocs


def substitution_end(text: str, index: int):
    """(end, inner text) of the substitution that starts at `index` with `$(` or a backtick; an unterminated one runs
    to the end of the text."""
    if text[index] == "`":
        cursor = index + 1
        while cursor < len(text) and not (text[cursor] == "`" and not shell_char_is_escaped(text, cursor)):
            cursor += 1
        return cursor + 1, text[index + 1:cursor]
    start, depth, cursor, inner, heredocs = index + 2, 1, index + 2, "", []
    while cursor < len(text):
        char = text[cursor]
        if inner:
            if char == inner and (char == "'" or not shell_char_is_escaped(text, cursor)):
                inner = ""
        elif char == "\n" and heredocs:  # a heredoc body is data: its quotes and parentheses do not count
            cursor += 1
            for delimiter in heredocs:
                while cursor < len(text):
                    end = text.find("\n", cursor)
                    end = len(text) if end < 0 else end
                    line, cursor = text[cursor:end], end + 1
                    if line.strip() == delimiter:
                        break
            heredocs = []
            continue
        elif text.startswith("<<", cursor) and not text.startswith("<<<", cursor) and HEREDOC_RE.match(text, cursor):
            match = HEREDOC_RE.match(text, cursor)
            heredocs.append(match.group(2))
            cursor = match.end()
            continue
        elif char in "'\"" and not shell_char_is_escaped(text, cursor):
            inner = char
        elif char in "()" and not shell_char_is_escaped(text, cursor):
            depth += 1 if char == "(" else -1
            if depth == 0:
                return cursor + 1, text[start:cursor]
        cursor += 1
    return len(text), text[start:]


def lift_substitutions(text: str, quotes: bool = True):
    """Replaces each $(...) and backtick substitution outside single quotes with a placeholder word, and $((...))
    arithmetic with 0. Returns (text, inner texts); placeholder n stands for inner text n. quotes=False reads quote
    characters as plain text, as in an unquoted heredoc body."""
    out, inners, index, quote = [], [], 0, ""
    while index < len(text):
        char = text[index]
        escaped = shell_char_is_escaped(text, index)
        if quotes and char == "'" and quote != '"' and not (escaped and not quote):
            quote = "" if quote == "'" else "'"
        elif quotes and char == '"' and quote != "'" and not escaped:
            quote = "" if quote == '"' else '"'
        elif quote != "'" and not escaped and text.startswith("$((", index):
            depth, cursor = 2, index + 3
            while cursor < len(text) and depth:
                depth += {"(": 1, ")": -1}.get(text[cursor], 0)
                cursor += 1
            out.append("0")
            index = cursor
            continue
        elif quote != "'" and not escaped and (text.startswith("$(", index) or char == "`"):
            end, inner = substitution_end(text, index)
            out.append(SUBSTITUTION.format(len(inners)))
            inners.append(inner)
            index = end
            continue
        out.append(char)
        index += 1
    return "".join(out), inners


def split_segments(text: str):
    """(argv, connector) for each simple command in normalized shell text, redirections kept in argv. Raises
    ValueError for unbalanced quotes. Reserved words (then, do, !...) start a new segment, so they cannot hide a
    command."""
    text = re.sub(r"(?<!\\)(?:\\\\)*\\;", lambda m: m.group(0)[:-2] + ESCAPED_SEMICOLON, text)
    # Escaped or quoted parentheses are words (find's `\(` grouping), not subshells.
    text = re.sub(r"(?<!\\)(?:\\\\)*\\([()])", lambda m: m.group(0)[:-2] + LITERAL_PARENS[m.group(1)], text)
    text = re.sub(r"'([()])'|\"([()])\"", lambda m: LITERAL_PARENS[m.group(1) or m.group(2)], text)
    lexer = shlex.shlex(text, posix=True, punctuation_chars=";&|<>()")
    lexer.whitespace_split = True
    lexer.commenters = ""
    tokens = []
    for raw in lexer:
        if raw and set(raw) <= PUNCTUATION:
            cursor = 0
            while cursor < len(raw):
                operator = next((op for op in OPERATORS if raw.startswith(op, cursor)), raw[cursor])
                tokens.append(operator)
                cursor += len(operator)
        else:
            tokens.append(raw)
    segments, current, connector, index = [], [], None, 0
    while index < len(tokens):
        token = tokens[index]
        if token in CONNECTORS or (token in RESERVED and not current):
            if current:
                segments.append((current, connector))
                current = []
            connector = token
        elif token in REDIRECTS:
            # `< <(cmd)` reads a process substitution: the `<(` stays a connector, not a target.
            target = index + 1 < len(tokens) and tokens[index + 1] not in CONNECTORS
            current.extend(tokens[index:index + 2] if target else [token])
            index += 1 if target else 0
        else:
            current.append(token)
        index += 1
    if current:
        segments.append((current, connector))
    words = {value: key for key, value in LITERAL_PARENS.items()}
    return [([words.get(token, token) for token in argv], joint) for argv, joint in segments]


def safe_segments(text: str):
    try:
        return split_segments(text)
    except ValueError:
        # The shell rejects this text too; scan it again without quotes and escapes rather than skip it.
        return split_segments(text.replace("'", " ").replace('"', " ").replace("\\", " "))


def split_redirects(argv):
    """(words, write targets, read sources, here-strings) of one command."""
    words, writes, reads, herestrings, index = [], [], [], [], 0
    while index < len(argv):
        token = argv[index]
        if token.isdigit() and index + 1 < len(argv) and argv[index + 1] in REDIRECTS:
            index += 1  # the descriptor of `2>file`, which the lexer splits off
            continue
        if token in REDIRECTS and index + 1 < len(argv):
            target = argv[index + 1]
            if token in WRITE_REDIRECTS and not re.fullmatch(r"\d+-?|-", target):
                writes.append(target)
            if token in READ_REDIRECTS:
                reads.append(target)
            elif token == "<<<":
                herestrings.append(target)
            index += 2
            continue
        words.append(token)
        index += 1
    return words, writes, reads, herestrings


def command_name(token: str) -> str:
    return PurePosixPath(token).name.lower()


def unwrap(argv):
    """(escalates, words): drops variable assignments and wrappers such as env, nice, timeout or xcrun. `escalates`
    is True when sudo, su, doas or pkexec would run the rest."""
    tokens = list(argv)
    while tokens:
        while tokens and ASSIGNMENT.fullmatch(tokens[0]):
            tokens.pop(0)
        if not tokens:
            break
        head = command_name(tokens[0])
        if head in ESCALATION:
            return True, tokens
        if head not in WRAPPERS:
            break
        tokens.pop(0)
        values = WRAPPER_VALUE_OPTIONS.get(head, ())
        while tokens and tokens[0].startswith("-") and tokens[0] != "-":
            option = tokens.pop(0)
            if option == "--":
                break
            if head == "env" and option in ("-S", "--split-string") and tokens:
                try:
                    tokens = shlex.split(tokens.pop(0)) + tokens
                except ValueError:
                    pass
            elif option in values and tokens:
                tokens.pop(0)
        if head == "timeout" and tokens and re.fullmatch(r"[0-9.]+[smhd]?", tokens[0]):
            tokens.pop(0)
    return False, tokens


def command_names(text: str):
    """Command names in a line of shell text, or None when it cannot be parsed."""
    try:
        segments = split_segments(lift_substitutions(normalize(text)[0])[0])
    except ValueError:
        return None
    names = set()
    for argv, _ in segments:
        _, words = unwrap(split_redirects(argv)[0])
        if words:
            names.add(command_name(words[0]))
    return names


def brace_expand(word: str, limit: int = 64):
    """`a{b,c}` alternatives, so a target cannot hide behind brace expansion."""
    match = re.search(r"\{([^{}]*,[^{}]*)\}", word)
    if not match:
        return [word]
    words = []
    for option in match.group(1).split(","):
        words.extend(brace_expand(word[:match.start()] + option + word[match.end():], limit))
        if len(words) >= limit:
            break
    return words[:limit]


def operands(args, value_options=()):
    """Operands after the options; values of `value_options` are skipped and `--` ends the options."""
    found, index = [], 0
    while index < len(args):
        token = args[index]
        if token == "--":
            found.extend(args[index + 1:])
            break
        if token in value_options:
            index += 2
            continue
        if not (token.startswith("-") and token != "-"):
            found.append(token)
        index += 1
    return found


def skip_options(args, value_options):
    """Drops leading options (and their values) to reach a subcommand."""
    index = 0
    while index < len(args):
        token = args[index]
        if token in value_options and index + 1 < len(args):
            index += 2
        elif token.startswith("-"):
            index += 1
        else:
            break
    return list(args[index:])


def short_flag(token: str, letters: str) -> bool:
    return token.startswith("-") and not token.startswith("--") and any(letter in token[1:] for letter in letters)


def option_letters(token: str, value_letters: str = "") -> str:
    """The letters of a short option cluster (`-SW`) up to the first that takes a value: in `-sSTABLE`, STABLE is
    the value of -s, not more options."""
    if not token.startswith("-") or token.startswith("--"):
        return ""
    letters = ""
    for letter in token[1:]:
        letters += letter
        if letter in value_letters:
            break
    return letters


def recursive(args, letters: str = "rR") -> bool:
    for token in args:
        if token == "--":
            break
        if token == "--recursive" or short_flag(token, letters):
            return True
    return False


def stronger(current, candidate):
    if candidate is None or (current is not None and current[0] == DENY):
        return current
    if current is None or candidate[0] == DENY:
        return candidate
    return current


def is_deny(decision) -> bool:
    return decision is not None and decision[0] == DENY


# --- Paths --------------------------------------------------------------------------------------------------------

def canonical(path: str) -> str:
    """The real path of the part before the first glob component, so symlinks and `..` resolve; the glob stays. A
    `..` after a glob climbs out of it by name (`build/*/../..` is the repo root), and what it reaches resolves too."""
    pieces = PurePosixPath(path.replace("\0", "")).parts
    for index, piece in enumerate(pieces):
        if GLOB_CHARS.search(piece):
            head = os.path.realpath(os.path.join(*pieces[:index])) if index else "/"
            rest = os.path.normpath(os.path.join(*pieces[index:]))
            if rest.split("/", 1)[0] == ".." or not GLOB_CHARS.search(rest):
                return canonical(os.path.join(head, rest))
            return os.path.join(head, rest)
    return os.path.realpath(path.replace("\0", ""))


def canonical_entry(path: str) -> str:
    """A path whose last name is not followed, as rm, rmdir, unlink and trash take a symbolic link away rather than
    what it points to: the folder holding it resolves and the name stays. A trailing `/`, `.`, `..` or a glob
    resolve as in canonical."""
    clean = path.replace("\0", "")
    head, name = os.path.split(clean)
    if not name or name in (".", "..") or GLOB_CHARS.search(clean):
        return canonical(clean)
    return os.path.join(canonical(head), name)


def literal_path(value: str, cwd: str) -> str:
    """A path as a file tool names it: no variables, `~` expanded, relative to the session's folder."""
    value = os.path.expanduser(value)
    return canonical(value if os.path.isabs(value) else os.path.join(cwd, value))


def components(path: str):
    """Case-folded components, because macOS volumes usually ignore case."""
    return tuple(part.casefold() for part in PurePosixPath(path).parts)


def component_matches(pattern: str, name: str) -> bool:
    """A path component, maybe a glob, matches `name`; like the shell, a glob does not match a leading dot."""
    if pattern == name:
        return True
    if not GLOB_CHARS.search(pattern) or (name.startswith(".") and not pattern.startswith(".")):
        return False
    return fnmatch.fnmatchcase(name, pattern)


def prefix_matches(pattern_parts, target_parts) -> bool:
    return all(component_matches(pattern, name) for pattern, name in zip(pattern_parts, target_parts))


def names_or_inside(path: str, target: str) -> bool:
    """The path can name `target` or something inside it."""
    found, wanted = components(path), components(target)
    return len(found) >= len(wanted) and prefix_matches(found, wanted)


def names_or_covers(path: str, target: str) -> bool:
    """The path can name `target` or a folder above it."""
    found, wanted = components(path), components(target)
    return len(found) <= len(wanted) and prefix_matches(found, wanted)


def touches(path: str, target: str) -> bool:
    return names_or_inside(path, target) or names_or_covers(path, target)


def literally_inside(path: str, folder: str) -> bool:
    """Inside `folder` (or it) for every name the path can match: the folder's components are literal in it."""
    found, wanted = components(path), components(folder)
    return len(found) >= len(wanted) and found[:len(wanted)] == wanted


def claude_scratch(path: str) -> bool:
    """Claude Code's temporary folders: /private/tmp/claude-<user>/..."""
    found = components(path)
    return len(found) >= 4 and found[1:3] == ("private", "tmp") and found[3].startswith("claude-")


def claude_writable(path: str) -> bool:
    inner = components(path)[len(components(CLAUDE_HOME)):]
    return (len(inner) >= 2 and inner[0] == "plans") or (
        len(inner) >= 3 and inner[0] == "projects" and inner[2] == "memory")


def names_credential(path: str) -> bool:
    """The path can name a credential file: Claude Code's sign-in files, AWS credentials or an SSH private key."""
    found = components(path)
    for target in CREDENTIAL_FILES:
        wanted = components(target)
        if len(found) == len(wanted) and prefix_matches(found, wanted):
            return True
    ssh = components(SSH_DIR)
    if len(found) <= len(ssh) or not prefix_matches(found, ssh):
        return False
    rest = found[len(ssh):]
    if rest[-1].endswith(".pub"):
        return False
    return len(rest) > 1 or bool(GLOB_CHARS.search(rest[-1])) or rest[-1] not in SSH_PUBLIC


def covers_credentials(path: str) -> bool:
    """A recursive read rooted here reaches a credential file."""
    return (any(names_or_covers(path, target) for target in CREDENTIAL_FILES) or names_or_covers(path, SSH_DIR)
            or names_credential(path) or (names_or_inside(path, SSH_DIR) and os.path.isdir(path)))


def relative_credential_name(value: str) -> bool:
    """A relative name that is a credential wherever it sits, used when a cd left the folder unknown."""
    name = PurePosixPath(value).name.casefold()
    return name in {".credentials.json", ".claude.json", "credentials"} or (
        name.startswith("id_") and not name.endswith(".pub"))


def path_write_decision(path: str, below: bool = False):
    """Tier for writing, moving or removing `path` (a glob may stand for several); `below` when the command also
    reaches what is inside it."""
    found = components(path)
    if any(component_matches(part, ".git") for part in found[1:]):
        return (DENY, GIT_DIR_REASON)
    if path.startswith("/dev/") and path not in SAFE_DEVICES and not path.startswith(("/dev/fd/", "/dev/tty")):
        return (DENY, RAW_DEVICE_REASON)
    if names_or_inside(path, CLAUDE_STATE) or (names_or_inside(path, CLAUDE_HOME) and not claude_writable(path)) or (
            below and names_or_covers(path, CLAUDE_HOME)):
        return (DENY, CLAUDE_CONFIG_REASON)
    return None


def recursive_path_decision(path: str):
    """DENY when deleting `path` with everything inside it could wipe the disk, home, the repo or the
    history, or anything outside the repo but Claude's scratch."""
    if names_or_covers(path, HOME) or names_or_covers(path, ROOT):
        return (DENY, DELETE_REASON)
    if not literally_inside(path, ROOT):
        return None if claude_scratch(path) else (DENY, DELETE_REASON)
    inner = components(path)[len(components(ROOT)):]
    if any(component_matches(part, ".git") for part in inner):
        return (DENY, DELETE_REASON)
    if any(part in BUILD_OUTPUT for part in inner):
        return None
    if len(inner) == 1 or (not GLOB_CHARS.search(path) and os.path.isdir(os.path.join(path, ".git"))):
        return (DENY, DELETE_REASON)
    repo = nearest_repo_root(path)
    if repo is not None and len(components(path)) - len(components(repo)) == 1:
        return (DENY, DELETE_REASON)
    return None


def nearest_repo_root(path: str):
    """The innermost repository in REPO_ROOTS that holds `path`, so app/ClarifyKit counts as a top-level entry of
    app/ when ROOT is the workspace."""
    holders = [repo for repo in REPO_ROOTS if literally_inside(path, repo)]
    return max(holders, key=lambda repo: len(components(repo))) if holders else None


def enclosing_repository(cwd: str):
    """The folder `git rev-parse --show-toplevel` prints for `cwd`: the nearest folder at or above it, within ROOT,
    that holds .git; None when there is none (the workspace root holds none)."""
    folder = os.path.realpath(cwd)
    while literally_inside(folder, ROOT):
        if os.path.exists(os.path.join(folder, ".git")):
            return folder
        parent = os.path.dirname(folder)
        if parent == folder:
            break
        folder = parent
    return None


# --- Words in context ---------------------------------------------------------------------------------------------

def substitute(word: str, variables, cwd, limit: int = 64):
    """`word` with $NAME and ${NAME} replaced by what the command set (several values after a for loop), the
    folder for $PWD, or the environment; None when one is unknown or another expansion ($1, ${x:-y}) remains."""
    results, position = [""], 0
    for match in VARIABLE.finditer(word):
        name = match.group(1) or match.group(2)
        if name in variables:
            values = variables[name]
        elif name == "PWD":
            values = None if cwd is None else [cwd]
        else:
            values = [os.environ[name]] if name in os.environ else None
        if values is None:
            return None
        literal = word[position:match.start()]
        results = [done + literal + value for done in results for value in values][:limit]
        position = match.end()
    results = [done + word[position:] for done in results]
    return None if any(OTHER_EXPANSION.search(result) for result in results) else results


def child_variables(variables):
    """Variables a nested script inherits; values that hold this text's substitutions mean nothing there."""
    return {name: None if values is None or any(PLACEHOLDER.search(value) for value in values) else values
            for name, values in variables.items()}


class Scope:
    """One piece of shell text: its lifted substitutions, the variables it sets and the whole command line."""

    def __init__(self, inners, variables, depth, top):
        self.inners, self.variables, self.depth, self.top = inners, variables, depth, top

    def scan(self, text: str, cwd):
        return scan(text, cwd, self.depth + 1, child_variables(self.variables), self.top)

    def known_output(self, token: str, cwd) -> str:
        """The word with the substitutions whose output is known put in: $(pwd), and $(git rev-parse
        --show-toplevel) run inside a repository under ROOT. Outside one, git prints nothing, so the placeholder
        stays and a recursive delete of it counts as unresolvable."""
        def output(match):
            index = int(match.group(1))
            inner = " ".join(self.inners[index].split()) if index < len(self.inners) else ""
            if cwd is not None and re.fullmatch(r"pwd(?: -[LP])?", inner):
                return cwd
            if cwd is not None and inner == "git rev-parse --show-toplevel":
                repo = enclosing_repository(cwd)
                if repo is not None:
                    return repo
            return match.group(0)
        return PLACEHOLDER.sub(output, token)

    def expand(self, token: str, cwd):
        """The words a shell word becomes, or None when a variable in it is unknown. Words may still hold the
        placeholders of substitutions."""
        words = []
        for word in brace_expand(self.known_output(token, cwd)):
            values = substitute(word, self.variables, cwd)
            if values is None:
                return None
            words.extend(values)
        return words

    def paths(self, token: str, cwd, resolve: bool = True, entry: bool = False):
        """Absolute paths, globs kept, that a word can name; None when part of it cannot be known. resolve=False
        keeps symlinks as written (/Applications/Safari.app links into the system); entry=True leaves the last
        name unfollowed (canonical_entry)."""
        words = self.expand(token, cwd)
        if words is None or any(PLACEHOLDER.search(word) for word in words):
            return None
        found = []
        for word in words:
            if not word:
                continue
            if word.startswith("~"):
                word = os.path.expanduser(word)
            if not os.path.isabs(word):
                if cwd is None:
                    return None
                word = os.path.join(cwd, word)
            if not resolve:
                found.append(os.path.normpath(word))
            else:
                found.append(canonical_entry(word) if entry else canonical(word))
        return found


def write_decision(token: str, cwd, scope: Scope, below: bool = False, entry: bool = False):
    """Tier for a word the command writes, moves or removes; `entry` when it removes a symbolic link itself."""
    paths = scope.paths(token, cwd, entry=entry)
    if paths is None:
        return None
    result = None
    for path in paths:
        result = stronger(result, path_write_decision(path, below))
    return result


def recursive_delete_decision(token: str, cwd, scope: Scope):
    paths = scope.paths(token, cwd, entry=True)  # rm -r takes a symbolic link away, never what it points to
    if paths is None:
        return (DENY, UNKNOWN_DELETE_REASON)
    for path in paths:
        decision = recursive_path_decision(path)
        if decision:
            return decision
    return None


def outside_delete_decision(token: str, cwd, scope: Scope, entry: bool = False):
    """DENY when a delete reaches outside the repo, Claude's scratch and the project memory and plans it may write
    excepted; a target it cannot place passes."""
    paths = scope.paths(token, cwd, entry=entry) or []
    if any(not literally_inside(path, ROOT) and not claude_scratch(path)
           and not (literally_inside(path, CLAUDE_HOME) and claude_writable(path)) for path in paths):
        return (DENY, OUTSIDE_DELETE_REASON)
    return None


def read_decision(token: str, cwd, scope: Scope):
    """Tier for a word a command reads as a file."""
    if cwd is None and not token.startswith(("/", "~", "$")):
        return (DENY, CREDENTIAL_REASON) if relative_credential_name(token) else None
    if any(names_credential(path) for path in scope.paths(token, cwd) or []):
        return (DENY, CREDENTIAL_REASON)
    return None


# --- What commands write and read ---------------------------------------------------------------------------------

def sed_targets(args, gnu: bool):
    """Files sed edits in place. BSD sed takes `-i`'s backup extension from the next word (`-i ''`); GNU sed only
    from the same word."""
    in_place, script_given, found, index = False, False, [], 0
    while index < len(args):
        token = args[index]
        if token == "--":
            found.extend(args[index + 1:])
            break
        if token == "--in-place" or token.startswith("--in-place="):
            in_place = True
        elif token in ("--expression", "--file"):
            script_given, index = True, index + 1
        elif token.startswith(("--expression=", "--file=")):
            script_given = True
        elif token.startswith("-") and not token.startswith("--") and len(token) > 1:
            cluster = token[1:]
            for position, flag in enumerate(cluster):
                if flag in "iI":
                    in_place = True
                    if not gnu and position == len(cluster) - 1:
                        index += 1  # BSD: the extension is the next word
                    break  # the rest of the word is the extension
                if flag in "ef":
                    script_given = True
                    if position == len(cluster) - 1:
                        index += 1
                    break
        elif not token.startswith("--"):
            found.append(token)
        index += 1
    if not in_place:
        return []
    return found if script_given else found[1:]


def perl_targets(args):
    """Files `perl -i` edits in place."""
    in_place, found, index = False, [], 0
    while index < len(args):
        token = args[index]
        if token == "--":
            found.extend(args[index + 1:])
            break
        if token.startswith("-") and not token.startswith("--") and len(token) > 1:
            cluster = token[1:]
            for position, flag in enumerate(cluster):
                if flag == "i":
                    in_place = True
                    break  # the rest of the word is the backup extension
                if flag in "eE":
                    if position == len(cluster) - 1:
                        index += 1  # the next word is the program
                    break
        elif not token.startswith("--"):
            found.append(token)
        index += 1
    return found if in_place else []


def swift_format_targets(args):
    """Paths `swift-format -i` rewrites, with what is inside folders."""
    found = operands(args, OPERAND_VALUE_OPTIONS["swift-format"])
    if found[:1] and found[0] in ("lint", "dump-configuration"):
        return []
    if found[:1] == ["format"]:
        found = found[1:]
    in_place = any(token == "--in-place" or short_flag(token, "i") for token in args)
    return [(token, True) for token in found] if in_place else []


def option_values(args, names):
    found = []
    for index, token in enumerate(args):
        if token in names and index + 1 < len(args):
            found.append(args[index + 1])
        found.extend(token.split("=", 1)[1] for name in names if name.startswith("--") and token.startswith(name + "="))
    return found


def is_remote(token: str) -> bool:
    return "://" in token or bool(REMOTE_OPERAND.match(token))


def write_targets(name: str, args):
    """(word, below) for each path the command writes, moves or removes; `below` when it also reaches what is
    inside that path."""
    if name in REMOVERS:
        below = name in ("trash", "srm") or recursive(args)
        return [(token, below) for token in operands(args)]
    if name in CREATORS:
        return [(token, False) for token in operands(args, OPERAND_VALUE_OPTIONS.get(name, ()))]
    if name == "mv":  # the sources leave with what is inside them; the destination is written
        found = operands(args)
        return [(token, True) for token in found[:-1]] + [(token, False) for token in found[-1:]]
    if name in COPIERS:
        found = operands(args, OPERAND_VALUE_OPTIONS.get(name, ()))
        if name == "install" and "-d" in args:
            return [(token, False) for token in found]
        if len(found) < 2 or (name in ("rsync", "scp") and is_remote(found[-1])):
            return []
        deletes = name == "rsync" and any(token.startswith("--del") for token in args)
        targets = [(found[-1], deletes)]
        if name == "rsync" and "--remove-source-files" in args:
            targets += [(token, True) for token in found[:-1] if not is_remote(token)]
        return targets
    if name in METADATA:
        found = operands(args)
        start = 0 if any(token.startswith("--reference") for token in args) else 1
        return [(token, recursive(args, "R")) for token in found[start:]]
    if name in ("sed", "gsed"):
        found = sed_targets(args, gnu=True) + ([] if name == "gsed" else sed_targets(args, gnu=False))
        return [(token, False) for token in dict.fromkeys(found)]
    if name == "perl":
        return [(token, False) for token in perl_targets(args)]
    if name == "swift-format":
        return swift_format_targets(args)
    if name == "xattr" and any(short_flag(token, "wdc") for token in args):
        return [(token, recursive(args, "r")) for token in operands(args)]
    if name == "dd":
        return [(token.split("=", 1)[1], False) for token in args if token.startswith("of=")]
    if name in OUTPUT_OPTIONS:
        return [(token, False) for token in option_values(args, OUTPUT_OPTIONS[name]) if token != "-"]
    if name == "plutil" and PLUTIL_WRITES & set(args):
        if "-o" in args:
            return [(token, False) for token in option_values(args, ("-o",)) if token != "-"]
        return [(token, False) for token in operands(args)]
    if name in ("tar", "bsdtar", "gtar"):
        return tar_targets(args)
    if name == "unzip" and not any(short_flag(token, "lvtpZ") for token in args):
        return [(folder, False) for folder in option_values(args, ("-d",)) or ["."]]
    if name == "patch":  # the file named, else the folder the diff's files are in
        outputs = option_values(args, ("-o", "--output"))
        found = operands(args, PATCH_VALUE_OPTIONS)
        targets = outputs or found[:1] or option_values(args, ("-d", "--directory")) or ["."]
        return [(token, False) for token in targets]
    return []


def link_sources(name: str, args):
    """(word, below) for each path a command gives a second name with a hard link: ln without -s, link, cp -l and the
    folder rsync's --link-dest names, which counts from the destination too when it is relative."""
    if name == "ln" and not any(token == "--symbolic" or short_flag(token, "s") for token in args):
        found = operands(args)
        return [(token, False) for token in (found[:-1] if len(found) > 1 else found)]
    if name == "link":
        return [(token, False) for token in operands(args)[:1]]
    if name == "cp" and any(token == "--link" or short_flag(token, "l") for token in args):
        below = recursive(args) or any(short_flag(token, "a") for token in args)
        return [(token, below) for token in operands(args)[:-1]]
    if name == "rsync":
        found = operands(args, OPERAND_VALUE_OPTIONS["rsync"])
        folders = option_values(args, ("--link-dest",))
        return [(folder, True) for folder in folders] + [
            (os.path.join(found[-1], folder), True) for folder in folders
            if len(found) > 1 and not os.path.isabs(folder) and not is_remote(found[-1])]
    return []


def symlink_targets(name: str, args, cwd, scope: Scope):
    """Paths the links `ln -s` makes can point at. A relative target counts from the folder the link sits in: the
    folder holding the last operand, or the last operand itself when it is a folder; a lone target's link sits in
    the current folder."""
    if name != "ln" or not any(token == "--symbolic" or short_flag(token, "s") for token in args):
        return []
    found = operands(args)
    if len(found) == 1:
        folders, targets = [cwd], found
    else:
        last, targets = found[-1], found[:-1]
        folders = [os.path.dirname(path) for path in scope.paths(last, cwd, entry=True) or []]
        folders += [path for path in scope.paths(last, cwd) or [] if last.endswith("/") or os.path.isdir(path)]
    return [path for target in targets for folder in folders if folder is not None
            for path in scope.paths(target, folder) or []]


def tar_targets(args):
    """The folder tar extracts into (-C, or the current one) and the archive it creates or adds to."""
    letters, archives = set(), []
    for index, token in enumerate(args):
        if token in ("--extract", "--get"):
            letters.add("x")
        elif token in ("--create", "--append", "--update"):
            letters.add("c")
        elif not token.startswith("--") and (token.startswith("-") or index == 0):  # `-xzf` or the bundled `xzf`
            letters |= set(token.lstrip("-"))
            if token.endswith("f") and index + 1 < len(args):
                archives.append(args[index + 1])
    archives += option_values(args, ("--file",))
    targets = []
    if "x" in letters:
        targets += [(folder, False) for folder in option_values(args, ("-C", "--directory", "--cd")) or ["."]]
    if letters & set("cru"):
        targets += [(archive, False) for archive in archives if archive != "-"]
    return targets


def landing_paths(name: str, args, cwd, scope: Scope):
    """Where sources land when the destination is a folder: `mv x docs` writes docs/x."""
    if name not in COPIERS and name != "mv":
        return []
    found = operands(args, OPERAND_VALUE_OPTIONS.get(name, ()))
    if len(found) < 2:
        return []
    folders = scope.paths(found[-1], cwd) or []
    if len(folders) != 1 or not (found[-1].endswith("/") or os.path.isdir(folders[0])):
        return []
    return [os.path.join(folders[0], os.path.basename(path))
            for source in found[:-1] for path in scope.paths(source.rstrip("/") or source, cwd) or []]


def grep_paths(name: str, args):
    """The paths a grep-like command searches: its operands without the pattern."""
    found = operands(args, GREP_VALUE_OPTIONS)
    pattern_given = "--files" in args or any(
        token in ("-e", "--regexp", "-f", "--file") or token.startswith(("--regexp=", "--file=")) for token in args)
    return found if pattern_given else found[1:]


def read_operands(name: str, args):
    """The words a command may read as files; option values are seen through --option=value."""
    if name in GREP_LIKE:
        return grep_paths(name, args)
    return [token.split("=", 1)[1] if token.startswith("--") and "=" in token else token
            for token in args if not token.startswith("-") or (token.startswith("--") and "=" in token)]


def tree_roots(name: str, args):
    """Folders a recursive reader or copier would read; empty when the command does not recurse."""
    if name == "find":
        starts, expression = find_parts(args)
        readers = [command for command in find_commands(expression)
                   if unwrap(command)[1] and command_name(unwrap(command)[1][0]) not in NAME_ONLY]
        return starts if readers else []
    if name in GREP_LIKE:
        return (grep_paths(name, args) or ["."]) if name in ALWAYS_RECURSIVE or recursive(args) else []
    found = [token for token in args if not token.startswith("-")]
    archive = name == "cp" and any(short_flag(token, "a") for token in args)
    if name in ("cp", "scp", "rsync", "ditto") and (name in ALWAYS_RECURSIVE or recursive(args) or archive):
        return found[:-1]  # the sources; the destination is written
    if name == "zip" and recursive(args):
        return found[1:]  # the first operand is the archive
    if name in ALWAYS_RECURSIVE:
        return found or ["."]
    return []


def credential_decision(name: str, args, cwd, scope: Scope):
    """DENY when a command reads a credential file, or recurses into a folder holding one."""
    for token in [] if name in NAME_ONLY else read_operands(name, args):
        decision = read_decision(token, cwd, scope)
        if decision:
            return decision
    for root in tree_roots(name, args):  # find is name-only, but what its -exec runs reads
        if cwd is None and not root.startswith(("/", "~", "$")):
            continue
        if any(covers_credentials(path) for path in scope.paths(root, cwd or HOME) or []):
            return (DENY, TREE_REASON)
    return None


# --- Commands with rules of their own -----------------------------------------------------------------------------

def find_parts(args):
    """(start paths, expression) of a find command."""
    index, starts = 0, []
    while index < len(args):  # leading options such as -L come before the start paths; BSD -f names one
        if args[index] in FIND_LEADING_OPTIONS or re.fullmatch(r"-O\d", args[index]):
            index += 1
        elif args[index] in ("-f", "-D") and index + 1 < len(args):
            if args[index] == "-f":
                starts.append(args[index + 1])
            index += 2
        else:
            break
    while index < len(args) and not (args[index].startswith("-") or args[index] in ("(", ")", "!")):
        starts.append(args[index])
        index += 1
    return starts or ["."], args[index:]


def find_commands(expression):
    """The commands -exec, -execdir, -ok and -okdir run, without their terminator."""
    commands, index = [], 0
    while index < len(expression):
        if expression[index] in FIND_RUNNERS:
            end = index + 1
            while end < len(expression) and expression[end] not in FIND_RUN_ENDS:
                end += 1
            commands.append(expression[index + 1:end])
            index = end
        index += 1
    return commands


def find_name_patterns(expression):
    """Name and path patterns that a match must meet; `!` or -not negates only the test right after it."""
    positive, negate, index = [], False, 0
    while index < len(expression):
        token = expression[index]
        if token in ("!", "-not"):
            negate = True
        elif token in FIND_NAME_TESTS and index + 1 < len(expression):
            if not negate:
                positive.append(expression[index + 1])
            negate = False
            index += 1
        else:
            negate = False
        index += 1
    return positive


def find_narrowed(expression) -> bool:
    """Every -o alternative needs a name pattern that is not a bare wildcard; a negated group can match anything."""
    if any(token in ("!", "-not") and following == "(" for token, following in zip(expression, expression[1:])):
        return False
    alternatives, current = [], []
    for token in expression:
        if token in ("-o", "-or"):
            alternatives.append(current)
            current = []
        else:
            current.append(token)
    alternatives.append(current)
    return all(any(pattern not in ("*", "*.*", ".*") for pattern in find_name_patterns(alternative))
               for alternative in alternatives)


def find_decision(name, args, cwd, scope, pipeline):
    starts, expression = find_parts(args)
    result, deletes = None, "-delete" in expression
    for command in find_commands(expression):
        escalates, inner = unwrap(command)
        if escalates:
            return (DENY, ESCALATION_REASON)
        if not inner:
            continue
        inner_name = command_name(inner[0])
        deletes = deletes or inner_name in REMOVERS
        # The found paths ({}) are judged through the start paths below.
        result = stronger(result, command_decision([token for token in inner if token != "{}"], [], [], [], cwd,
                                                   scope, []))
        if is_deny(result):
            return result
    if deletes:
        if any(fnmatch.fnmatchcase(".git", pattern.rstrip("/").split("/")[-1]) or
               re.search(r"\.git(?![\w-])", pattern.replace("\\", "")) for pattern in find_name_patterns(expression)):
            return (DENY, DELETE_REASON)
        narrowed = find_narrowed(expression)
        for start in starts:
            if narrowed:  # a name pattern narrows the delete, so only where it searches matters
                paths = scope.paths(start, cwd)
                if paths is None or any(not literally_inside(path, ROOT) and not claude_scratch(path)
                                        for path in paths):
                    return (DENY, DELETE_REASON)
            else:
                decision = recursive_delete_decision(start, cwd, scope)
                if decision:
                    return decision
    return result


def xargs_decision(name, args, cwd, scope, pipeline):
    escalates, inner = unwrap(skip_options(args, XARGS_VALUE_OPTIONS))
    if escalates:
        return (DENY, ESCALATION_REASON)
    if not inner:
        return None
    inner_name, inner_args = command_name(inner[0]), inner[1:]
    if inner_name == "rm" and recursive(inner_args):
        return (DENY, XARGS_DELETE_REASON)
    for words, place in pipeline:
        _, producer = unwrap(words)
        if not producer:
            continue
        if inner_name not in NAME_ONLY:  # what the pipeline prints, the reader opens
            producer_name = command_name(producer[0])
            if producer_name == "find":
                roots = find_parts(producer[1:])[0]
                if any(covers_credentials(path) for root in roots for path in scope.paths(root, place) or []):
                    return (DENY, TREE_REASON)
            elif producer_name in NAME_ONLY:
                decision = credential_decision(inner_name, operands(producer[1:]), place, scope)
                if decision:
                    return decision
    return command_decision(inner, [], [], [], cwd, scope, [])


def git_decision(name, args, cwd, scope, pipeline, depth=0):
    if depth > MAX_DEPTH:
        return TOO_COMPLEX
    index, aliases = 0, {}
    while index < len(args) and args[index].startswith("-"):
        option = args[index]
        if option in GIT_VALUE_OPTIONS and index + 1 < len(args):
            value = args[index + 1]
            if option == "-C":
                moved = scope.paths(value, cwd)
                cwd = moved[0] if moved and len(moved) == 1 else None
            elif option == "-c" and value.lower().startswith("alias."):
                alias, _, body = value[6:].partition("=")
                aliases[alias.lower()] = body
            index += 2
        else:
            index += 1
    if index >= len(args):
        return None
    sub, rest = args[index].lower(), list(args[index + 1:])
    if sub in aliases:  # `git -c alias.x='push --force' x` runs the alias body
        body = aliases[sub]
        if body.startswith("!"):
            return scope.scan(" ".join([body[1:]] + [shlex.quote(arg) for arg in rest]), cwd)
        try:
            return git_decision(name, shlex.split(body) + rest, cwd, scope, pipeline, depth + 1)
        except ValueError:
            return None
    if sub == "clean" and any(token == "--force" or short_flag(token, "f") for token in rest) and not any(
            token == "--dry-run" or short_flag(token, "n") for token in rest):
        return (DENY, GIT_REASON.format("clean -f"))
    # commit, tag, merge and rebase pass: they wait on the owner's word (AGENTS.md, Git).
    if sub == "push":
        return (DENY, GIT_REASON.format("push"))
    if sub == "reset" and "--hard" in rest:
        return (DENY, GIT_REASON.format("reset --hard"))
    if sub == "branch" and (any(short_flag(token, "D") for token in rest) or (
            any(token == "--delete" or short_flag(token, "d") for token in rest)
            and any(token == "--force" or short_flag(token, "f") for token in rest))):
        return (DENY, GIT_REASON.format("branch -D"))
    return None


def gh_decision(name, args, cwd, scope, pipeline):
    words = operands(args, {"-R", "--repo", "--hostname"})
    if words[:2] in (["pr", "merge"], ["release", "create"]):
        return (DENY, GH_REASON.format(" ".join(words[:2])))
    return None


def security_decision(name, args, cwd, scope, pipeline):
    command = next(iter(operands(args, {"-p"})), "")
    if command.startswith(("find-", "dump-keychain", "export", "delete-")):
        return (DENY, KEYCHAIN_REASON)
    return None


def names_claude(text: str) -> bool:
    """The text names Claude, not only Claude Code's scratch, CLAUDE.md or a CLAUDE_* variable."""
    return bool(CLAUDE_WORD.search(CLAUDE_NOT_APP.sub(" ", text)))


def killall_targets(args):
    """The names killall signals: the value of -c and every word from the first name on, since killall reads options
    only before it; -u and -t take the next word."""
    targets, index = [], 0
    while index < len(args):
        token = args[index]
        if token == "--":
            return targets + args[index + 1:]
        if not token.startswith("-") or token == "-":
            return targets + args[index:]
        if token in KILLALL_VALUE_OPTIONS and index + 1 < len(args):
            if token == "-c":
                targets.append(args[index + 1])
            index += 2
            continue
        index += 1
    return targets


def killall_decision(name, args, cwd, scope, pipeline):
    if any(names_claude(token) for token in args):
        return (DENY, KILL_CLAUDE_REASON)
    if name == "pkill":
        return (DENY, DNS_FLUSH_REASON) if any("mdnsresponder" in token.casefold() for token in args) else None
    # killall signals every process of a name, or with -u or -t alone every process of a user or terminal; it may
    # stop Clarify, the app agents build and run, and nothing else.
    targets = killall_targets(args)
    if targets and all(target.casefold() == "clarify" for target in targets):
        return None
    return (DENY, KILLALL_REASON)


def kill_decision(name, args, cwd, scope, pipeline):
    return (DENY, KILL_CLAUDE_REASON) if names_claude(scope.top) else None


def launchctl_decision(name, args, cwd, scope, pipeline):
    words = operands(args)
    if words[:1] and words[0] in ("asuser", "bsexec") and len(words) > 2:
        # `launchctl asuser <uid> <command>` and `bsexec <pid> <command>` run another command: judge it as if run alone.
        verb = args.index(words[0])
        nested = args[args.index(words[1], verb + 1) + 1:]
        return command_decision(nested, [], [], [], cwd, scope, pipeline)
    if words[:1] and words[0] in ("kill", "bootout", "stop", "remove", "disable") and any(
            CLAUDE_SERVICE.search(token) for token in words[1:]):
        return (DENY, KILL_CLAUDE_REASON)
    if words[:1] and words[0] in LAUNCHCTL_STATE_VERBS:
        return (DENY, LAUNCHCTL_REASON)
    return None


def diskutil_decision(name, args, cwd, scope, pipeline):
    words = [token.lower() for token in operands(args)]
    if words[:1] and words[0].startswith(DISK_ACTIONS):
        return (DENY, DISK_REASON)
    if words[:1] == ["apfs"] and len(words) > 1 and words[1].startswith(("delete", "erase")):
        return (DENY, DISK_REASON)
    return None


def spctl_decision(name, args, cwd, scope, pipeline):
    return (DENY, SYSTEM_REASON) if {"--master-disable", "--global-disable"} & set(args) else None


def dscacheutil_decision(name, args, cwd, scope, pipeline):
    """-flushcache empties the cache; -q, -cachedump, -configuration and -statistics only read it."""
    return (DENY, MAINTENANCE_REASON.format("dscacheutil -flushcache")) if "-flushcache" in args else None


def mdutil_decision(name, args, cwd, scope, pipeline):
    """-i, -d, -E, -p, -r and -X change Spotlight's stores; -s, -t, -L and -P only show them."""
    letters = "".join(option_letters(token, "iVrLPX") for token in args)
    return (DENY, MAINTENANCE_REASON.format("mdutil")) if set(letters) & set("idEprX") else None


def mdimport_decision(name, args, cwd, scope, pipeline):
    """-f, -i, -r or a path alone imports into the Spotlight index; -t only tests a file, -L, -A and -X list. As getopt
    reads them, -d and -o take the next word unless their value is attached (-d2)."""
    letters, paths, index = "", [], 0
    while index < len(args):
        token = args[index]
        if token == "--":
            paths += args[index + 1:]
            break
        if token.startswith("-") and token != "-":
            found = option_letters(token, "do")
            letters += found
            if found[-1:] in ("d", "o") and len(token) == len(found) + 1:
                index += 1  # the level or the output file
        else:
            paths.append(token)
        index += 1
    if set(letters) & set("fir") or (paths and "t" not in letters):
        return (DENY, MAINTENANCE_REASON.format("mdimport"))
    return None


def tmutil_decision(name, args, cwd, scope, pipeline):
    verb = next(iter(operands(args)), "")
    if verb and verb.lower() not in TMUTIL_READS:
        return (DENY, MAINTENANCE_REASON.format(f"tmutil {verb}"))
    return None


def osascript_decision(name, args, cwd, scope, pipeline):
    if any(ADMIN_PRIVILEGES.search(token) for token in args):
        return (DENY, ESCALATION_REASON)
    return (DENY, OSASCRIPT_REASON)


def sqlite_decision(name, args, cwd, scope, pipeline):
    for token in operands(args):
        for path in scope.paths(token, cwd) or []:
            if names_or_inside(path, MAIL) or names_or_inside(path, CHROME) or components(path)[-1] == "tcc.db":
                return (DENY, SQLITE_REASON)
    return None


def defaults_decision(name, args, cwd, scope, pipeline):
    words = operands(args, {"-host"})
    command = next((index for index, token in enumerate(words) if token in DEFAULTS_COMMANDS), None)
    if command is None or words[command] not in DEFAULTS_WRITES:
        return None
    rest = [token for token in args[args.index(words[command]) + 1:] if token != "-currentHost"]
    by_app = rest[:1] == ["-app"]
    domain = (rest[1:2] if by_app else rest[:1]) or [""]
    domain = domain[0]
    if "/" in domain:  # a property list named by its path
        for path in scope.paths(domain, cwd) or []:
            decision = path_write_decision(path) or path_write_decision(path + ".plist")
            if decision:
                return decision
        domain = PurePosixPath(domain).name.removesuffix(".plist")
    folded = domain.casefold()
    if folded == APP_DOMAIN or folded.startswith(APP_DOMAIN + ".") or (by_app and "clarify" in folded):
        return (DENY, DEFAULTS_REASON)
    return None


def xattr_decision(name, args, cwd, scope, pipeline):
    if not any(short_flag(token, "wdc") for token in args):
        return None
    for token in operands(args):
        paths = (scope.paths(token, cwd) or []) + (scope.paths(token, cwd, resolve=False) or [])
        if any(names_or_inside(path, APPLICATIONS) for path in paths):
            return (DENY, APP_MANAGEMENT_REASON)
    return None


def fixed(decision):
    return lambda name, args, cwd, scope, pipeline: decision


HANDLERS = {
    "git": git_decision,
    "gh": gh_decision,
    "find": find_decision,
    "xargs": xargs_decision,
    "security": security_decision,
    "killall": killall_decision,
    "pkill": killall_decision,
    "kill": kill_decision,
    "launchctl": launchctl_decision,
    "diskutil": diskutil_decision,
    "csrutil": fixed((DENY, SYSTEM_REASON)),
    "nvram": fixed((DENY, SYSTEM_REASON)),
    "spctl": spctl_decision,
    "shutdown": fixed((DENY, POWER_REASON)),
    "reboot": fixed((DENY, POWER_REASON)),
    "halt": fixed((DENY, POWER_REASON)),
    "poweroff": fixed((DENY, POWER_REASON)),
    "purge": fixed((DENY, MAINTENANCE_REASON.format("purge"))),
    "dscacheutil": dscacheutil_decision,
    "mdutil": mdutil_decision,
    "periodic": fixed((DENY, MAINTENANCE_REASON.format("periodic"))),
    "tmutil": tmutil_decision,
    "mdimport": mdimport_decision,
    "osascript": osascript_decision,
    "tccutil": fixed((DENY, TCCUTIL_REASON)),
    "sqlite3": sqlite_decision,
    "defaults": defaults_decision,
    "xattr": xattr_decision,
}


def shell_script(args):
    """The script a shell runs from -c or --command, if any."""
    return next((args[index + 1] for index, token in enumerate(args[:-1])
                 if token == "--command" or short_flag(token, "c")), None)


def command_decision(words, writes, reads, herestrings, cwd, scope: Scope, pipeline):
    """Tier for one simple command (redirections already split off) run in `cwd`, None when unknown."""
    result = None
    for target in writes:
        result = stronger(result, write_decision(target, cwd, scope))
    for source in reads:
        result = stronger(result, read_decision(source, cwd, scope))
    escalates, words = unwrap(words)
    if escalates:
        return (DENY, ESCALATION_REASON)
    if not words or is_deny(result):
        return result
    name, args = command_name(words[0]), list(words[1:])
    if name == "swift" and args[:1] == ["format"]:  # the toolchain's swift-format
        name, args = "swift-format", args[1:]
    handler = (fixed((DENY, DISK_REASON)) if name.startswith(("mkfs", "newfs")) else HANDLERS.get(name))
    if handler:
        result = stronger(result, handler(name, args, cwd, scope, pipeline))
    if name in SHELLS:
        script = shell_script(args)
        for text in herestrings + ([script] if script is not None else []):
            result = stronger(result, scope.scan(text, cwd))
    elif name == "eval":
        result = stronger(result, scope.scan(" ".join(args), cwd))
    if is_deny(result):
        return result
    entry = name in UNLINKERS
    for token, below in write_targets(name, args):
        result = stronger(result, write_decision(token, cwd, scope, below, entry))
    for path in landing_paths(name, args, cwd, scope):
        result = stronger(result, path_write_decision(path))
    if name == "rm" and recursive(args):
        for token in operands(args):
            result = stronger(result, recursive_delete_decision(token, cwd, scope))
    if name in REMOVERS:
        for token in operands(args):
            result = stronger(result, outside_delete_decision(token, cwd, scope, entry))
    return stronger(result, credential_decision(name, args, cwd, scope))


def pipe_decision(producer, consumer, cwd, scope: Scope):
    """`echo ... | sh` runs the echoed text, so that text is checked like any other command."""
    _, consumer = unwrap(consumer)
    if not consumer or command_name(consumer[0]) not in SHELLS or shell_script(consumer[1:]) is not None:
        return None
    files = [token for token in consumer[1:] if not token.startswith(("-", "+"))]
    if files and files[0] != "-" and not any(short_flag(token, "s") for token in consumer[1:]):
        return None  # the shell runs a script file, and its input is only data
    _, producer = unwrap(producer)
    if producer and command_name(producer[0]) in ("echo", "printf"):
        return scope.scan(" ".join(token for token in producer[1:] if not re.fullmatch(r"-[neE]+", token)), cwd)
    return None


def heredoc_decision(line, body, quoted, cwd, scope: Scope):
    names = command_names(line)
    if names is None or names & SHELLS:
        return scope.scan(body, cwd)  # the shell runs the body as a script
    result = None
    if "osascript" in names and ADMIN_PRIVILEGES.search(body):
        return (DENY, ESCALATION_REASON)
    if not quoted:  # an unquoted body still runs its substitutions
        for inner in lift_substitutions(body, quotes=False)[1]:
            result = stronger(result, scope.scan(inner, cwd))
    return result


def record_assignments(words, variables, scope: Scope, cwd) -> bool:
    """Records the variables a segment sets (`NAME=value`, alone or after export, local, declare, readonly or
    typeset); True when that is all the segment does."""
    if words and command_name(words[0]) in DECLARATIONS:
        words = [word for word in words[1:] if not word.startswith("-")]
        if not all(ASSIGNMENT.fullmatch(word) or NAME.fullmatch(word) for word in words):
            return False
    elif not words or not all(ASSIGNMENT.fullmatch(word) for word in words):
        return False
    for word in words:
        if "=" in word:
            key, value = word.split("=", 1)
            variables[key] = scope.expand(value, cwd)
    return True


def follow_cd(words, chain, chained, places, start, scope: Scope):
    """(chain folder, chained, places seen) after a cd, pushd or popd; an unknown place is None."""
    name = command_name(words[0]) if words else ""
    if name not in ("cd", "pushd", "popd"):
        return chain, chained, places
    targets = [token for token in words[1:] if token == "-" or not token.startswith("-")]
    target = targets[0] if targets else "~"
    moved = None
    if name != "popd" and target != "-":
        paths = scope.paths(target, chain if chained else start) or []
        if len(paths) == 1 and GLOB_CHARS.search(paths[0]):
            paths = [match for match in glob.glob(paths[0]) if os.path.isdir(match)]
        if len(paths) == 1:
            if not os.path.isdir(paths[0]):
                return chain, False, places  # a failed cd leaves the shell where it was
            moved = os.path.realpath(paths[0])
    return (moved if chained else chain), chained, places + [moved]


def scan(text: str, cwd, depth: int = 0, variables=None, top=None):
    """Strongest tier across every command in shell text run from `cwd`, None when unknown. A cd moves the commands
    after it while the chain stays sequential (`&&`, `;`); after the chain breaks, every folder seen is checked."""
    if depth > MAX_DEPTH:
        return TOO_COMPLEX
    top = text if top is None else top
    variables = dict(variables or {})
    normalized, heredocs = normalize(text)
    lifted, inners = lift_substitutions(normalized)
    scope = Scope(inners, variables, depth, top)
    result = None
    for inner in inners:  # substitutions run too
        result = stronger(result, scope.scan(inner, cwd))
        if is_deny(result):
            return result
    places, chain, chained, pipeline, previous = [cwd], cwd, True, [], None
    for argv, connector in safe_segments(lifted):
        chained = chained and connector in (None, "&&", ";")
        piped = connector in ("|", "|&")
        if not piped:
            pipeline, previous = [], None
        words, writes, reads, herestrings = split_redirects(argv)
        if connector == "for" and len(words) >= 2 and words[1] == "in":
            values = [scope.expand(word, chain) for word in words[2:]]
            variables[words[0]] = None if None in values else [value for found in values for value in found]
            continue
        if not writes and record_assignments(words, variables, scope, chain):
            continue
        here = [chain] if chained else list(dict.fromkeys(places))
        for place in here:
            result = stronger(result, command_decision(words, writes, reads, herestrings, place, scope, pipeline))
            if previous is not None:
                result = stronger(result, pipe_decision(previous, words, place, scope))
            if is_deny(result):
                return result
        pipeline, previous = pipeline + [(words, here[0])], words
        if words:
            chain, chained, places = follow_cd(words, chain, chained, places, cwd, scope)
    for line, body, quoted in heredocs:
        result = stronger(result, heredoc_decision(line, body, quoted, cwd, scope))
        if is_deny(result):
            return result
    return result


# --- Hook ---------------------------------------------------------------------------------------------------------

def decide(payload: dict):
    tool = str(payload.get("tool_name") or "")
    data = payload.get("tool_input") or {}
    cwd = os.path.realpath(str(payload.get("cwd") or os.getcwd()))
    if tool == "Bash":
        return scan(str(data.get("command") or ""), cwd)
    if tool in {"Edit", "Write", "MultiEdit", "NotebookEdit"}:
        path = data.get("file_path") or data.get("notebook_path")
        return path_write_decision(literal_path(str(path), cwd)) if path else None
    if tool == "Read":
        path = data.get("file_path")
        return (DENY, CREDENTIAL_REASON) if path and names_credential(literal_path(str(path), cwd)) else None
    if tool == "Grep":
        if covers_credentials(literal_path(str(data.get("path") or cwd), cwd)):
            return (DENY, TREE_REASON)
        return None
    return None


def main() -> int:
    try:
        payload = json.loads(sys.stdin.buffer.read().decode("utf-8", errors="replace") or "{}")
    except ValueError:
        return 0  # not a hook payload: nothing to check
    try:
        decision = decide(payload if isinstance(payload, dict) else {})
    except Exception as error:  # a guard bug asks instead of silently allowing or blocking everything
        decision = (ASK, f"The Clarify guard failed ({type(error).__name__}: {error}); confirm this call yourself.")
    if decision:
        tier, reason = decision
        print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": tier,
                                                 "permissionDecisionReason": reason}}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
