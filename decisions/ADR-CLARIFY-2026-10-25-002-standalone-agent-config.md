---
id: ADR-CLARIFY-2026-10-25-002
status: superseded
date: 2026-10-25
decision-makers: [owner]
scope: ["AGENTS.md", "CLAUDE.md", ".claude/**", ".agents/**", ".mcp.json"]
supersedes: []
superseded-by: ADR-CLARIFY-2026-10-28-001
refs: ["owner option-card answer 2026-10-25: the full agent config with the guard hook", "plan approved 2026-10-25: Clean Architecture Xcode project for clarify with the prototype's logic ported and an agent config", ADR-CLARIFY-2026-10-25-001, ADR-WS-2026-10-15-001]
---

# Clarify keeps its own agent config, with AGENTS.md as the policy and a guard hook

## Rule

Keep Clarify's agent policy in its own AGENTS.md; CLAUDE.md starts with @AGENTS.md and only maps it onto Claude Code. Shell and file tool calls pass .agents/hooks/guard.sh, whose rules test_guard.py pins. Never depend on lucasvu-labs' config; make ai-config-check must pass.

## Context

Clarify is a repository of its own at `~/WorkSpace/Personal/clarify`, beside the lucasvu-labs workspace and not inside it. Its first `CLAUDE.md` was written as if Clarify were a lucasvu-labs child repo: it named `../CLAUDE.md` as the workspace policy and cited `../decisions/ADR-WS-*`. Neither path exists from Clarify, so an agent opened here got no policy, guard, agents or skills from the workspace. That file also described targets and modules the code does not have (`ClarifyMenuBar`, `ClarifyHelper`, `ClarifyCore`, `ClarifyStorage`, `ClarifyPlatform`, `ClarifyUI`).

lucasvu-labs keeps one agent config in its root for the repositories cloned inside it (ADR-WS-2026-10-15-001). Switchboard, which also lives outside the workspace, keeps its own: `AGENTS.md` as the policy, a `CLAUDE.md` adapter, `.claude/`, `.agents/` and a guard hook.

The port (ADR-CLARIFY-2026-10-25-001) brings code that can run maintenance tools, move files to the Trash, ask for an administrator password and read the TCC database, and a prototype in `docs/reference/` that has to stay exactly as it is for `make parity` to mean anything. On 2026-10-25 the owner chose the full agent config with the guard hook, on switchboard's pattern and rewritten for Clarify.

## Decision

- `AGENTS.md` is the canonical policy: scope and the read-only prototype; the port rules (port map, seams, parity); safety; layout and layer rules; toolchain; coding rules (Swift 6, isolation, dependency injection, naming); verification tiers V0 to V3; Git, where nothing is committed or pushed without the owner's word; the subagent budget; reports in Vietnamese; and the skills. None of switchboard's own rules come along.
- `CLAUDE.md` starts with `@AGENTS.md` and only maps that policy onto Claude Code.
- `.claude/settings.json` turns commit and pull request attribution off, sets `CLAUDE_CODE_SUBAGENT_MODEL` to Sonnet 5.5, caps workflow concurrency at three and registers a `PreToolUse` hook for `Bash|Edit|Write|MultiEdit|NotebookEdit|Read|Grep` that runs `.agents/hooks/guard.sh`. The hook does not see MCP tools, so the settings also name each Xcode MCP tool: build, test, preview and listing tools are allowed; reading or searching files, running the app, changing build settings or entitlements and creating targets are asked; the tools that write, delete, move or create files, run code snippets or drive the debugger are denied.
- `.claude/agents/` holds two read-only agents with pinned models: `explorer` (Haiku 5.5, medium effort, code and web lookups) and `code-reviewer` (Opus 5.5, xhigh effort, the final review).
- `.agents/skills/` holds `planning-workflow`, `swift-feature`, `root-cause-debugging` and `release`, and `.claude/skills` is a relative symlink to it. `.agents/review/` holds the review contract and the security checklist.
- The guard is a Python hook, and `test_guard.py` pins every rule. In summary, it:
  - denies the writes, edits, moves and deletes in `docs/reference/` it can see, hard links to its files and symbolic links to it or a folder above it; recursive deletes aimed at `/`, the home folder, the repository root, `.git` or anything outside the repository other than `build/`, DerivedData, `.build` and the scratchpad; writes into `.git/`; edits to global AI config (`~/.claude/**`, except this project's memory and plans); reading Keychain items or credentials; `sudo`; destructive disk and system commands; and killing Claude;
  - asks before `purge`, `dscacheutil`, `killall`, `mdutil`, `mdimport -f`, `periodic`, `tmutil` and `osascript`; `sqlite3` on Mail or TCC data; `defaults write` or `defaults delete` on `com.lucasvu-labs.clarify`; `tccutil`; deletes outside the repository other than the scratchpad; writes to `.env*` files; and `git commit`, `push`, `tag`, `merge`, `rebase`, `reset --hard` and `clean -f`;
  - parses only the shell text it is given: scripts run from files, git commands that apply changes (`apply`, `am`, `cherry-pick`, `stash pop`) and commands it does not know pass unchecked, so it is a safety net under `AGENTS.md`, not a sandbox.
- `make ai-config-check` runs `test_guard.py` and checks that the JSON files parse, that every MCP server has rules and none is allowed whole, that the skills symlink is in place, that every skill has a name and a description, that the agents pin their models and that `CLAUDE.md` starts with `@AGENTS.md`. `make check` runs it.

## Rejected alternatives

- Keeping the first `CLAUDE.md`, which points at lucasvu-labs: its paths do not resolve from Clarify, so agents would keep running with no policy and no guard.
- A light config without the guard, such as `AGENTS.md` and `CLAUDE.md` alone: written rules do not stop a tool call, and here a wrong call can run a maintenance tool, change the prototype that parity compares against or read a credential.
- Copying switchboard's config as it is: its rules are about Switchboard (Claude's data, `swb`, its network engines) and would mislead agents here.
- The policy in `CLAUDE.md` alone, as lucasvu-labs keeps it: agents other than Claude Code, such as Codex, read `AGENTS.md`, and `@AGENTS.md` gives Claude Code the same text, as in switchboard.

## Consequences

- Agents get the same policy and guard in Clarify whether or not lucasvu-labs is checked out. Only the `ADR-WS` links in `DECISIONS.md` and in the records need lucasvu-labs beside Clarify (`../lucasvu-labs/`), since those records live there.
- Clarify's config is reviewed and changed in Clarify. Nothing keeps it in step with switchboard or lucasvu-labs, so a fix made in one of them reaches the others only by hand.
- Agents ask the owner before every commit, push and maintenance command, and the guard blocks the ways it knows to change `docs/reference/`. What it cannot see, such as a script run from a file, is bound by `AGENTS.md` alone. The owner's own Terminal is not affected, since the hook sees only the agents' tool calls.
- A new MCP server in `.mcp.json` needs its rules in `.claude/settings.json` in the same change, or `make ai-config-check` fails.

## Confirmation

`make ai-config-check`, part of `make check`, runs `test_guard.py` and the config checks above. Code review checks every change to `AGENTS.md`, `CLAUDE.md`, `.claude/`, `.agents/` and `.mcp.json`.

## Revisit when

Clarify moves into a workspace that shares its agent config, the owner changes which AI tools work on it, Claude Code changes how it loads project config or hooks, or the guard blocks routine work often enough that the owner wants it narrower.
