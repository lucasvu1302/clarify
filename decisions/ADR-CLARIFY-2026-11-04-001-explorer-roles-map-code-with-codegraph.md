---
id: ADR-CLARIFY-2026-11-04-001
status: accepted
date: 2026-11-04
decision-makers: [owner]
scope: [".agent-kit/project.json", ".claude/agents/**", ".claude/settings.json", ".agents/mcp_config.json", ".agents/hooks/test_guard.py", ".gitignore", "CLAUDE.md"]
supersedes: []
superseded-by:
refs: ["owner option card 2026-11-04: CodeGraph for clarify, nookbar and switchboard", "owner option card 2026-11-04: 'Ghi ADR thay rule'", ADR-CLARIFY-2026-10-28-002]
---

# Clarify's explorer roles map code with CodeGraph

## Rule

Set `search.codegraph`; render `explorer` and `explorer-deep` with `agk render-roles`, never by hand; allow only `mcp__codegraph__codegraph_explore`; give Antigravity the server in `.agents/mcp_config.json`; keep the index in the ignored `.codegraph/`.

## Context

On 2026-11-04 the owner turned CodeGraph on for the Swift apps being worked on, Clarify among them, and off for the projects on hold. ADR-CLARIFY-2026-10-28-002 keeps only Clarify's identity in the repository and no copy of the kit's roles, so the files that connect CodeGraph need a rule of their own. CodeGraph 1.6.2 indexes Swift, follows `.gitignore` and `.git/info/exclude`, and skips git worktrees, so `.claude/worktrees/` adds nothing to the index; a session in a worktree walks up to the main checkout's index.

## Decision

- `.agent-kit/project.json` sets `search.codegraph` to true, so the card says `codegraph yes` on every runtime.
- `explorer` and `explorer-deep` in `.claude/agents/` are rendered by `agk render-roles` with CodeGraph's MCP server (`codegraph serve --mcp --path .`). `agk check .` fails when one is edited by hand and warns when the kit renders it differently; the other roles stay the kit's.
- `.claude/settings.json` allows only `mcp__codegraph__codegraph_explore`, the read-only tool those roles use. `HookWiringTests` in `.agents/hooks/test_guard.py` counts the servers project agents start from their front matter as well as `.mcp.json`'s, so this rule passes and a rule for a server nothing starts still fails.
- `.agents/mcp_config.json` gives Antigravity the same server, with absolute paths so it does not depend on the folder or `PATH` Antigravity starts it with. Codex runs `codegraph explore` in the shell.
- The index lives in `.codegraph/` at the root, which `.gitignore` ignores. `codegraph init -y` builds it, CodeGraph's file watcher keeps it fresh, and `codegraph sync` refreshes it by hand.
- This replaces ADR-CLARIFY-2026-10-28-002's rule that Clarify keeps only its identity and no copy of the kit's roles, for the files above only. Everything else in that record stands.

## Rejected alternatives

- Hand-written copies of the roles: `agk check .` reports a copied role as a fork, and a copy drifts from the kit.
- A CodeGraph server in `.mcp.json` for the main thread: the kit runs CodeGraph only inside the search role, and `scripts/check_ai_config.py` would need rules for a whole new server.

## Consequences

- Mapping unfamiliar code takes one CodeGraph call instead of many reads.
- The index is local to this Mac; a fresh clone runs `codegraph init -y` once.
- A kit update can leave the rendered roles stale; `agk check .` warns and `agk render-roles` renders them again.

## Confirmation

`make ai-config-check` (`agk check .` and `scripts/check_ai_config.py`), `codegraph status`, and review of every change to the paths in scope.

## Revisit when

Clarify goes on hold or is finished (turn CodeGraph off then), CodeGraph changes its MCP tools or index layout, or the kit renders project roles another way.
