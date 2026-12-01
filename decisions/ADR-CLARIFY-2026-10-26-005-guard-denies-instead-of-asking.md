---
id: ADR-CLARIFY-2026-10-26-005
status: accepted
date: 2026-10-26
decision-makers: [owner]
scope: [".agents/hooks/guard.py", ".agents/hooks/test_guard.py", "AGENTS.md", "CLAUDE.md", ".agents/review/security.md"]
supersedes: []
superseded-by:
refs: ["owner answer 2026-10-26: 'sửa làm sao ít hỏi nhất học ko hỏi tốt nhất là chỉ nên config deny toàn bộ các lệnh khác cứ approve' (ask as little as possible, ideally never: only deny, approve the rest)", "owner answers 2026-10-26 to six questions on the guard's ask rules, each the recommended option", "plan approved 2026-10-26: the guard denies instead of asking", ADR-CLARIFY-2026-10-25-002, ADR-CLARIFY-2026-10-26-003]
---

# The agent guard denies what agents must not run and lets the rest through

## Rule

A guard rule denies a call or lets it through; none asks. What agents must not run is denied, and the agent gives the owner the command to run instead. The guard asks only when it cannot run.

## Context

ADR-CLARIFY-2026-10-25-002 gave the guard two tiers: deny for what must never happen (writes to `docs/reference/`, credential reads, `sudo`, destructive disk commands) and ask for what the owner should confirm (Clarify's maintenance commands, `osascript`, permission and settings commands, deletes outside the repository, `.env*` writes, commits, pushes and the git commands that lose work). Each ask is a prompt, and the owner's own settings already allow Bash, so the guard's asks were the prompts left for shell commands. ADR-CLARIFY-2026-10-26-003 removed the Xcode MCP prompts; the owner asked the same for the rest: deny what must not run and approve everything else.

A hook's deny reason reaches the agent, so the agent can hand the owner the command; an ask reason reaches only the owner's prompt. A hook that prints nothing leaves the call to the session's permission mode and allow rules.

## Decision

- **Denied**, so that the owner runs them (the agent gives the command in a fenced `bash` block, as `AGENTS.md` asks):
  - the forms of the maintenance commands behind Upkeep that change the Mac: `purge`, `periodic`, `dscacheutil -flushcache`, `mdutil` with `-i`, `-d`, `-E`, `-p`, `-r` or `-X`, `tmutil` verbs other than its listing, comparing and sizing ones, `mdimport` imports (`-f`, `-i`, `-r`, or a path without `-t`), `killall` of anything but Clarify, and `pkill` of `mDNSResponder`;
  - any `osascript`, `sqlite3` on Mail's data or a TCC database, `defaults write`, `delete`, `rename` or `import` of `com.lucasvu-labs.clarify`, `tccutil`, and `xattr` changes in `/Applications`;
  - deletes outside the repository, except Claude's scratch under `/private/tmp/claude-*` and the project memory and plans in `~/.claude` that agents may already write;
  - `git push`, `git reset --hard`, `git clean -f`, `git branch -D`, `gh pr merge` and `gh release create`;
  - inline interpreter code that names `docs/reference`: the agent reads those files with the Read tool, `cat` or `rg`, or runs the code on a copy in `build/`.
- **Passes:** the status and listing forms of those commands (`tmutil listlocalsnapshots`, `mdutil -s`, `dscacheutil -q`, `mdimport -L` or `-t`), `killall Clarify`, `.env*` writes (Clarify keeps no secrets), and `git commit`, `tag`, `merge` and `rebase`, which wait on the owner's word in the conversation (`AGENTS.md`, Git). The guard prints nothing for them, so it never overrides the session's permission mode.
- **Asks only when it cannot run:** `guard.sh` without `python3`, or `guard.py` failing. That ask never appears in routine work, and it lets the owner approve the calls that repair the guard.
- **Checked:** `test_guard.py` pins each decision, and `test_no_rule_asks` fails when `ASK` appears in `guard.py` outside `main`.
- This replaces the ask tier of ADR-CLARIFY-2026-10-25-002; its deny tier and the rest of that record stand.

## Rejected alternatives

- Keeping the asks: each one is a prompt, and the owner asked for none.
- Printing `allow` for every call the guard does not deny: it would override the permission mode the owner picks for a session.
- Denying every call while the guard is broken: an agent could then not even read or repair the guard, and only the owner could, by hand.
- Denying commits too: the owner would run every commit by hand. A commit stays on this Mac and a wrong one can be undone, while a push or a command that loses work cannot.

## Consequences

- Agents no longer stop for a prompt. A denied command reaches the owner as a command to run in their own Terminal, which the hook never sees.
- A commit, tag, merge or rebase rests on `AGENTS.md`'s rule alone: the guard no longer stands between an agent and a commit made without the owner's word.
- The guard stays a safety net, not a sandbox: scripts run from files, `kill -HUP $(pgrep mDNSResponder)`, a `pkill` pattern that matches mDNSResponder without naming it in full, `pkill` of other apps and `gh pr create` pass as before, and the rules in `AGENTS.md` bind there.
