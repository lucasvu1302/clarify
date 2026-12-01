---
id: ADR-CLARIFY-2026-10-30-002
status: superseded
date: 2026-10-30
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyPresentation/Settings/**", "ClarifyKit/Sources/ClarifyDomain/Ports/PermissionProbing.swift", "ClarifyKit/Sources/ClarifyData/Permissions/**", "ClarifyKit/Sources/ClarifyData/Settings/SettingsStore.swift", "Clarify/Info.plist", "Clarify/InfoPlist.xcstrings", "AGENTS.md", "docs/architecture.md", "Clarify/Localizable.xcstrings"]
supersedes: []
superseded-by: ADR-CLARIFY-2026-11-25-003
refs: ["owner, 2026-10-30: option cards", ADR-CLARIFY-2026-10-30-001, ADR-CLARIFY-2026-10-29-004]
---

# Settings asks only for the permissions Clarify uses and offers only the scan switches Checkup reads

## Rule

ADR-CLARIFY-2026-10-30-001 applies to the permissions Settings asks for, the Scanning tab and the Ignore List:

- **Settings › Permissions** lists and requests only the permissions a feature of Clarify uses: Full Disk Access, Automation (System Events) and App Management. It has no Accessibility, Notifications or Privileged Helper row, and Clarify neither asks for these permissions nor installs a helper.
- **Settings › Scanning** offers the five module switches Checkup reads: Junk Sweep, Security, Upkeep, Apps and File Review. It has no sub-items, which no scan read.
- **The Ignore List** keeps its categories. Its text says that Checkup leaves out a path in any category, and that the categories only group the list.
- Saved values stay in Clarify's preferences, read or not. Nothing deletes them.

## Context

The lane 2 follow-up of phase 5 (SPEC-CLARIFY-2026-10-30-001) made Settings' descriptions say only what Clarify does, and found three things a description alone could not settle:

- **Three permission rows no feature used.**
  - Accessibility was only checked and requested.
  - Clarify sent no notification; it only checked and requested the permission.
  - The Privileged Helper asked for an administrator password to write a root-owned script that only ran `exit 0`.
  - The rows said "Not used yet".
- **Scanning sub-items no scan read.** Checkup reads only the five module switches. A sub-item mattered only when it was the last one left on, since turning it off then turned its module off.
- **Ignore List categories that only group.** Checkup leaves out a path in any category, so a category groups the list and changes nothing else.

On 2026-10-30 the owner chose the recommended answer to each through option cards.

## Decision

- Settings › Permissions drops the Accessibility, Notifications and Privileged Helper rows. The permission monitor and the permission probe drop every check and request that existed only for them, and `Info.plist` drops the administrator prompt's text; the counts are out of three.
- Settings › Scanning drops the sub-items and keeps the five module switches. The default scanning set holds the five modules.
- The Ignore List keeps its categories and says what they do.

## Rejected alternatives

- Keeping the three rows, marked "Not used yet", until a feature uses them. Settings would go on asking for permissions, and an administrator password, that nothing uses.
- Making the scanners read the sub-items. That is new scanning work, not a fix of what Settings shows.
- For the Ignore List, one list without categories, or categories that each scan reads on its own. The categories group the list usefully, and the second would change what Checkup leaves out.

## Consequences

- Settings asks for three permissions. A permission granted before stays granted in System Settings, and a helper an earlier build installed stays where it is; Clarify neither reads nor removes it.
- `AGENTS.md` and `docs/architecture.md` no longer list the Privileged Helper among the actions that touch the Mac.
- A Scanning sub-item saved earlier stays in Clarify's preferences, unread.
