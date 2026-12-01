---
id: ADR-CLARIFY-2026-10-26-003
status: accepted
date: 2026-10-26
decision-makers: [owner]
scope: [".claude/settings.json", ".agents/hooks/test_guard.py", "scripts/check_ai_config.py", "CLAUDE.md", ".agents/review/security.md"]
supersedes: []
superseded-by:
refs: ["owner answer 2026-10-26 after the review: 'Chặn luôn các công cụ đó' (deny those tools too)", "owner change 2026-10-26 to .claude/settings.json (one ask rule for the whole Xcode server), confirmed with 'a đổi đó e sửa tên cho đúng đi'", "owner answer 2026-10-26: 'sửa làm sao ít hỏi nhất học ko hỏi tốt nhất là chỉ nên config deny toàn bộ các lệnh khác cứ approve' (ask as little as possible, ideally never: only deny, approve the rest)", ADR-CLARIFY-2026-10-25-002]
---

# Agents run Xcode's MCP tools without asking, except those that change files or the project, or run code

## Rule

`.claude/settings.json` allows the whole Xcode MCP server and denies by name its tools that write, move or delete files, change the project, its settings, entitlements, Info.plist or string catalogs, synthesize input or run code. No Xcode tool asks.

## Context

ADR-CLARIFY-2026-10-25-002 named every Xcode tool on its own: building, testing and previews allowed, about twenty others asked, the file and code tools denied. The owner found the prompts in the way, replaced the rules with one ask for the whole server, then asked for as few prompts as possible: deny what must not run and approve the rest. The `PreToolUse` hook never sees an MCP call, so a deny rule is the only thing that keeps those tools away from `docs/reference/` and the owner's files.

## Decision

- **Allowed:** building, testing, previews, documentation and listings; reading and searching files (`XcodeRead`, `XcodeGrep`); reading build settings, compiler flags and string catalogs; running and stopping the app; switching schemes, destinations and test plans; opening and closing workspaces; starting, installing on and ending device sessions; the crash and performance reports; the localization planner.
- **Denied:** writing, moving or deleting files (`XcodeWrite`, `XcodeUpdate`, `XcodeRM`, `XcodeMV`, `XcodeMakeDir`); changing the project, its build settings, compiler flags, entitlements, Info.plist or string catalogs, or creating projects and targets (`UpdateTargetBuildSetting`, `UpdateFileCompilerFlags`, `AddEntitlement`, `AddInfoPlist`, `StringCatalogEdit`, `XcodeNewProject`, `XcodeNewTarget`); synthesizing input on a device (`DeviceInteractionSynthesize`), which could press Clarify's own buttons; running code (`RunCodeSnippet`, `InvokeDebuggerCommand`). Deny rules win over the server-wide allow, and a denied tool never asks either. Such changes go through the ordinary file tools, which the guard sees, with the owner's word where `AGENTS.md` asks for it (owner, 2026-10-26: 'Chặn luôn các công cụ đó').
- **Checked:** `make ai-config-check` fails when a server has no rule, or is allowed whole without denying its known file and code tools (`scripts/check_ai_config.py`, `HookWiringTests` in `.agents/hooks/test_guard.py`).
- This replaces the MCP part of ADR-CLARIFY-2026-10-25-002; the rest of that record stands.

## Consequences

- Agents build, test, preview and run the app through Xcode without prompts.
- The guard cannot see what `XcodeRead` and `XcodeGrep` open, so `AGENTS.md`'s rule against reading credentials binds there alone.
- A tool Xcode adds later is allowed with the server until a rule names it; one that changes files or the project, synthesizes input or runs code needs its deny rule and its place in `WRITE_OR_RUN_TOOLS` as soon as it appears.
- The fifteen names are those of Xcode 27.1's MCP bridge on 2026-10-26: the same names ADR-CLARIFY-2026-10-25-002's per-tool rules used, and the deny rules removed exactly those fifteen tools from an agent's tool list as soon as they took effect. The checks compare the settings with the same list, not with the bridge, so a renamed or misspelled tool would fall under the server-wide allow: check the names again after each Xcode update.
- The guard's own asks for shell commands (maintenance commands, commits and pushes, writes to `.env*`) are not part of this record.
