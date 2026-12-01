---
id: ADR-CLARIFY-2026-10-30-007
status: superseded
date: 2026-10-30
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyData/Maintenance/**", "ClarifyKit/Sources/ClarifyDomain/Models/Performance/**", "ClarifyKit/Sources/ClarifyDomain/Ports/PerformanceMaintaining.swift", "ClarifyKit/Sources/ClarifyDomain/Ports/PrivilegedCommandRunning.swift", "ClarifyKit/Sources/ClarifyPresentation/Features/Upkeep/**", "Clarify/Localizable.xcstrings"]
supersedes: []
superseded-by: ADR-CLARIFY-2026-11-25-003
refs: ["owner, 2026-10-30: option cards Q1–Q5", ADR-CLARIFY-2026-10-29-004, ADR-CLARIFY-2026-10-30-004, ADR-CLARIFY-2026-10-24-002, SPEC-CLARIFY-2026-10-30-005, SPEC-CLARIFY-2026-10-30-014]
---

# Upkeep runs its administrator tasks as root and leaves Mail's index alone while Mail runs

## Rule

- **Root tasks.** Flush DNS Cache and Reindex Spotlight run as root through the shared `AdministratorShell` (ADR-CLARIFY-2026-10-30-004): one script, after one administrator password prompt per Run.
  - Flush DNS Cache runs `dscacheutil -flushcache` and `killall -HUP mDNSResponder`.
  - Reindex Spotlight runs `mdutil -E /`, which erases the startup disk's index for Spotlight to build again.
- **Mail.** Compact Mail Index never vacuums Mail's index while Mail runs.
  - Before a Run that includes it, with Mail open, Clarify asks to quit Mail or to skip the task, through the quit-or-skip step it shares with Security and Apps.
  - The engine checks again before it vacuums, and leaves the index alone while Mail runs.
- **Done means done.** Compact Mail Index finishes only once it has vacuumed an index. A missing Mail folder, one with no index, or one Clarify cannot read (as without Full Disk Access) leaves it not done, and Run's completion says why.
- **Bento.** Upkeep's bento draws white SF Symbols on Upkeep's orange tiles where the prototype's artwork is missing, and its headline is regular.

## Context

On 2026-10-30 the owner compared Upkeep with a commercial cleaner on macOS 26.6.2. Read from the man pages, the binaries' strings and `ps`, with no task run, Clarify's three tasks did not do what they said:

- Flush DNS Cache ran `killall -HUP mDNSResponder` as the user. `mDNSResponder` runs as `_mdnsresponder`, and `killall` signals only the caller's own processes unless it runs as root, so the task always failed and the DNS cache stayed.
- Reindex Spotlight ran `mdimport -f /`. The man page calls `-f` obsolete, yet today's mdimport still takes an argument after it (`f:` in its option string). So `-f` swallowed `/`, and mdimport stopped with "general import … require one or more paths". An import into the existing index is also no rebuild, which `mdutil -E /` does as root.
- Compact Mail Index vacuumed Mail's index while Mail ran. It also counted as done when Mail's folder was missing or unreadable, or held no index.
- The bento's maintenance and Background Items cards asked `AssetLoader` for the prototype's artwork. Clarify does not ship that artwork (ADR-CLARIFY-2026-10-24-002), so both cards drew nothing there.

The owner chose through option cards:
- Q1: the administrator's password through `AdministratorShell`;
- Q2: ask to quit Mail;
- Q3: SF Symbols and a regular headline;
- Q4: Clarify keeps counting every launch plist; the other cleaner hides its own;
- Q5: no new task for now.

## Decision

- `PrivilegedCommandRunner` sends the root tasks of a Run to `AdministratorShell` in one script, and Run's completion says when the password was not given.
- `MaintenanceService` checks whether Mail runs, throws `MaintenanceTaskFailure` when it cannot compact, and Run's completion adds a line for each reason.
- `UpkeepScreen` asks to quit Mail through the shared step before a Run that includes Compact Mail Index.
- `UpkeepBentoIcon` draws the cards' symbols.

## Rejected alternatives

- Removing Flush DNS Cache and Reindex Spotlight, as ADR-CLARIFY-2026-10-29-004 allows for a control Clarify cannot back: Upkeep would keep one task.
- A privileged helper that the owner approves once in System Settings, as the other cleaner has: it needs a new target, XPC and a stable signature, so it waits for a record of its own.
- Skipping Compact Mail Index silently while Mail runs, or removing the task.
- Marking tasks "Recommended" by their last run: Clarify records no runs.

## Consequences

- Run asks for the administrator's password when Flush DNS Cache or Reindex Spotlight is ticked; without it, neither runs and both are reported not done.
- Spotlight finds less while it builds its index again.
- Compact Mail Index waits for Mail to quit, or is skipped and reported not done.
- Upkeep's Run uses the shared quit step's Quit and Quit All, which AGENTS.md's Safety list names among the actions that touch the Mac.
