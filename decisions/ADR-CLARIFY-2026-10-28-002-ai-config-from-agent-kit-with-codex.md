---
id: ADR-CLARIFY-2026-10-28-002
status: accepted
date: 2026-10-28
decision-makers: [owner]
scope: ["AGENTS.md", "CLAUDE.md", ".agent-kit/**", ".claude/**", ".agents/**", ".codex/**", ".mcp.json", "scripts/check_ai_config.py"]
supersedes: [ADR-CLARIFY-2026-10-28-001]
superseded-by:
refs: ["owner request 2026-10-28: Codex as a third runtime", "owner option card 2026-10-28: Codex machine-wide, hlhv's text first, the other workspaces next", SPEC-KIT-2026-10-28-007, "agent kit 1.1.0: the kit's runtime record and its Codex host record", ADR-CLARIFY-2026-10-28-001, ADR-CLARIFY-2026-10-26-003, ADR-CLARIFY-2026-10-26-005]
---

# Clarify's shared AI config comes from the agent kit for Claude Code, Antigravity and Codex; Clarify keeps its identity and its own guard

## Rule

Keep only Clarify's identity here: AGENTS.md, CLAUDE.md starting with @AGENTS.md, .agent-kit/, swift-feature, release, the review additions and the guard hook. The kit serves Claude Code, Antigravity and Codex; never copy it in or add a project .codex/, Copilot, Kiro or Gemini CLI files.

## Context

ADR-CLARIFY-2026-10-28-001 moved Clarify's shared AI config to the owner's agent kit and named Claude Code and Antigravity as the runtimes. Later on 2026-10-28 the owner asked for Codex as well. Kit 1.1.0 adds Codex at the user level: `~/.codex/AGENTS.md` links to the kit's Codex core, the kit skills link into `~/.agents/skills`, and `~/.codex/hooks.json` runs the identity card and the kit guard. Codex reads this repository's `AGENTS.md` and `.agents/skills` on its own, so Clarify needs no Codex files. The kit's manifest still cannot deny reads of sign-in data, so Clarify keeps its own guard for Claude Code.

## Decision

- Claude Code, Antigravity and Codex get the shared policy, skills and guard from the agent kit the owner installs (`agk install`). No project `.codex/` (config, hooks, agents or rules): the kit covers Codex from the user level.
- `AGENTS.md` is Clarify's identity: scope, the architecture and layers, safety, toolchain, coding rules, make targets, the verification tiers, Git, the review additions, the subagent budget, reports in chat and the skills. It stays within 12,000 bytes so Antigravity reads it whole; Codex reads it as the project's `AGENTS.md`. `CLAUDE.md` starts with `@AGENTS.md` and only maps it onto Claude Code.
- `.agent-kit/project.json` declares Clarify to the kit (commands, search exclusions, branch, references) and `.agent-kit/references/` holds Clarify's notes for the kit's `planning-workflow`, `root-cause-debugging` and `task-report`. The kit's shared policy, skills and roles apply; Clarify keeps no copy of them.
- `.agents/skills/` keeps `swift-feature` and `release`, with `.claude/skills` a relative symlink to it. `.agents/review/contract.md` holds Clarify's additions to the kit's review contract and `.agents/review/security.md` its security checklist.
- The guard hook stays as ADR-CLARIFY-2026-10-26-005 describes it, beside the kit guard in Claude Code, because it holds rules the kit lacks (credential and Keychain reads, the maintenance commands, killing Claude). `.claude/settings.json` registers it, keeps attribution off and keeps the Xcode MCP rules of ADR-CLARIFY-2026-10-26-003; the subagent model and concurrency come from the owner's user settings.
- On Codex the kit guard's ask tier is a deny until the owner says yes in chat; the agent then reruns the shell command with `AGK_CONFIRMED=1` in front, which never opens the deny tier (the agent kit's Codex host record).
- Records keep Clarify's own format, and `DECISIONS.md` stays an index kept by hand; the kit's decision-log is off for Clarify (owner, 2026-10-28).
- `make ai-config-check` runs the kit's project check (`agk check .`), `test_guard.py` and `scripts/check_ai_config.py`, which does not require project agents but requires any project agent to pin its model.

## Rejected alternatives

- A project `.codex/hooks.json` that runs Clarify's guard in Codex too: the kit keeps runtime folders out of projects, and a project hook would be one more copy to keep in step. The guard's read rules move into the kit instead (see Revisit when).
- Keeping "Claude Code and Antigravity" while the kit serves Codex: a Codex session here would read an `AGENTS.md` that says it is not supported.
- Keeping Clarify's own copies of the kit's skills and agents: Claude Code prefers the user-level skill of the same name, so the copies are dead text that drifts.
- Dropping Clarify's guard for the kit guard alone: the kit guard does not deny credential reads or Clarify's maintenance commands yet, so protection would weaken.
- Moving the records to the kit's template now: it rewrites the text of the accepted records; the owner chose to keep Clarify's format.

## Consequences

- A fix to the shared policy, skills or roles reaches Clarify through a kit release, not by hand.
- Two guards run in Claude Code and a deny from either wins. Antigravity and Codex run only the kit guard, so Clarify's credential-read and maintenance-command rules do not apply there yet.
- A Codex session gets the kit core, the kit and Clarify skills, the identity card and the kit guard once the owner installs kit 1.1.0 and trusts the kit hooks in `/hooks`.
- Cloud and remote sessions have no kit; `AGENTS.md` tells them to follow it alone.

## Confirmation

`make ai-config-check`, part of `make check`: `agk check .` passes (no forked kit skill or role, no retired runtime file, identity within budget), `test_guard.py` passes and `scripts/check_ai_config.py` passes. Code review checks every change to the paths in scope.

## Revisit when

The kit's manifest can deny reads of sign-in data (then the guard's read rules move into the kit and reach every runtime), the owner drops a runtime or adopts another one, Clarify's records move to the kit's template, or Clarify moves into a workspace with its own identity.
