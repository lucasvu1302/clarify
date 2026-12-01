---
id: ADR-CLARIFY-2026-10-31-002
status: accepted
date: 2026-10-31
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyData/Maintenance/PrivilegedCommandRunner.swift", "AGENTS.md", ".agents/review/security.md", "docs/architecture.md"]
supersedes: []
superseded-by:
refs: ["owner, 2026-10-31: \"Sửa ở đây\"", ADR-CLARIFY-2026-10-30-007, ADR-CLARIFY-2026-10-29-004, SPEC-CLARIFY-2026-10-31-001]
---

# Reindex Spotlight erases the Data volume's index and finishes only when that index changed

## Rule

- Reindex Spotlight runs `mdutil -E /System/Volumes/Data` as root, in the administrator's script of ADR-CLARIFY-2026-10-30-007. That volume is the startup disk's Data volume, where macOS keeps the Spotlight index of the user's files.
- Its step reads that volume's "Scan base time" with `mdutil -s -v`, piped through `grep` and `cut`, before and after the erase.
  - While the time is unchanged, it reads again up to five times, a second apart, so an index macOS empties a moment after the erase returns still counts.
  - It fails when the time it read before is still there after the last read. If there was no time before, there is nothing to compare, and the step passes when the erase did.
- Everything else in ADR-CLARIFY-2026-10-30-007 stands.

## Context

On 2026-10-31 the owner ran Upkeep's Run with Reindex Spotlight on macOS 26.6.2, and Clarify said the task had completed successfully. Yet `mdutil -s -v / /System/Volumes/Data` showed:

- no scan base time for `/`, the sealed system volume, which keeps no index of its own;
- the Data volume's scan base time unchanged, at 2026-10-30 05:15:35 UTC;
- `mds_stores` near 1% CPU, so nothing was being rebuilt.

`mdutil -E /` had erased nothing and still exited 0, so the step counted as done. When the owner ran `sudo mdutil -E /System/Volumes/Data` by hand, the Data volume's scan base time disappeared at once.

## Consequences

- A Run whose erase reaches no index says Reindex Spotlight did not finish, rather than that it went well (ADR-CLARIFY-2026-10-29-004).
- External volumes keep their indexes: the task never runs `mdutil -E -a`.
- The check reads only the line "Scan base time". If a later macOS prints its status differently, the step finds no time before, and falls back to counting the erase's own result.

## Correction (2026-10-31)

The Context says `/` keeps no index of its own. That was inferred from `/` showing no scan base time, and it does not hold. After the fixed Run restarted `mds_stores` at 08:23:43 UTC, `/` showed a scan base time of its own. The Rule is unchanged: what the evidence shows is that erasing `/`'s index left untouched the Data volume's, where macOS indexes the user's files.
