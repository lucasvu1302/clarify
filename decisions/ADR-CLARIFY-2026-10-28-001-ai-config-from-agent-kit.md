---
id: ADR-CLARIFY-2026-10-28-001
status: superseded
date: 2026-10-28
decision-makers: [owner]
scope: ["AGENTS.md", "CLAUDE.md", ".agent-kit/**", ".claude/**", ".agents/**", ".mcp.json", "scripts/check_ai_config.py"]
supersedes: [ADR-CLARIFY-2026-10-25-002]
superseded-by: ADR-CLARIFY-2026-10-28-002
refs: ["plan v1 approved 2026-10-27: agent-kit for the whole machine, phase P5", SPEC-KIT-2026-10-28-003, "owner option-card answer 2026-10-28: keep Clarify's own record format", ADR-CLARIFY-2026-10-26-003, ADR-CLARIFY-2026-10-26-005]
---

# Clarify's shared AI config comes from the agent kit; Clarify keeps its identity and its own guard

## Rule

Keep only Clarify's identity here: AGENTS.md, CLAUDE.md starting with @AGENTS.md, .agent-kit/, swift-feature, release, the review additions and the guard hook. Shared policy, skills and roles come from the agent kit; never copy them in or add Codex, Copilot, Kiro or Gemini CLI files.

## Context

ADR-CLARIFY-2026-10-25-002 gave Clarify a full agent config of its own: the policy, a Claude Code adapter, two agents with pinned models, four skills, a review contract and a guard hook. On 2026-10-27 the owner installed an agent kit for the whole machine (plan v1). It supplies the shared policy, the planning, debugging and report skills, the `explorer` and `code-reviewer` roles, a guard for Claude Code and Antigravity, and an identity card from a project manifest. Clarify's copies of `planning-workflow`, `root-cause-debugging`, `explorer` and `code-reviewer` now shadow or duplicate the kit's and drift from it. The kit's manifest cannot yet deny reads of sign-in data, so the kit lets projects with read protection keep their own guard until its next wave.

## Decision

- `AGENTS.md` is Clarify's identity: scope, the architecture and layers, safety, toolchain, coding rules, make targets, the verification tiers, Git, the review additions, the subagent budget, reports in chat and the skills. It stays within 12,000 bytes so Antigravity reads it whole. `CLAUDE.md` starts with `@AGENTS.md` and only maps it onto Claude Code.
- `.agent-kit/project.json` declares Clarify to the kit (commands, search exclusions, branch, references) and `.agent-kit/references/` holds Clarify's notes for the kit's `planning-workflow`, `root-cause-debugging` and `task-report`. The kit's shared policy, skills and roles apply; Clarify keeps no copy of them.
- `.agents/skills/` keeps `swift-feature` and `release`, with `.claude/skills` a relative symlink to it. `.agents/review/contract.md` holds Clarify's additions to the kit's review contract and `.agents/review/security.md` its security checklist.
- The guard hook stays as ADR-CLARIFY-2026-10-26-005 describes it, beside the kit guard, because it holds rules the kit lacks (credential and Keychain reads, the maintenance commands, killing Claude). `.claude/settings.json` registers it, keeps attribution off and keeps the Xcode MCP rules of ADR-CLARIFY-2026-10-26-003; the subagent model and concurrency come from the owner's user settings.
- Records keep Clarify's own format, and `DECISIONS.md` stays an index kept by hand; the kit's decision-log is off for Clarify (owner, 2026-10-28).
- `make ai-config-check` runs the kit's project check (`agk check .`), `test_guard.py` and `scripts/check_ai_config.py`, which no longer requires project agents but still requires any project agent to pin its model.

## Rejected alternatives

- Keeping Clarify's own copies of the kit's skills and agents: Claude Code prefers the user-level skill of the same name, so the copies are dead text that drifts.
- Dropping Clarify's guard for the kit guard alone: the kit guard does not deny credential reads or Clarify's maintenance commands yet, so protection would weaken.
- Moving the records to the kit's template now: it rewrites the text of ten accepted records; the owner chose to keep Clarify's format.

## Consequences

- A fix to the shared policy, skills or roles reaches Clarify through a kit release, not by hand.
- Two guards run in Claude Code and a deny from either wins. In Antigravity only the kit guard runs, as before this change.
- Cloud and remote sessions have no kit; `AGENTS.md` tells them to follow it alone.

## Confirmation

`make ai-config-check`, part of `make check`: `agk check .` passes (no forked kit skill or role, no retired runtime file, identity within budget), `test_guard.py` passes and `scripts/check_ai_config.py` passes. Code review checks every change to the paths in scope.

## Revisit when

The kit's manifest can deny reads of sign-in data (then the guard's read rules move into the kit), Clarify's records move to the kit's template, or Clarify moves into a workspace with its own identity.
