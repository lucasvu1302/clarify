---
id: ADR-CLARIFY-2026-10-29-001
status: accepted
date: 2026-10-29
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyData/Scanners/**", "ClarifyKit/Sources/ClarifyDomain/**", "ClarifyKit/Sources/ClarifyPresentation/Features/**"]
supersedes: []
superseded-by:
refs: ["owner option cards 2026-10-29: D6 option A, D9 option A with D1 option B, D7 option A with the 50 largest files and D8", "owner option card 2026-10-29, later: Remove refuses ~/Applications as well", SPEC-CLARIFY-2026-10-29-001, SPEC-CLARIFY-2026-10-29-002, SPEC-CLARIFY-2026-10-29-003, ADR-CLARIFY-2026-10-25-001]
---

# Removals move only what the user ticked, to the Trash or out of local storage, and report each item

## Rule

A removal acts only on the items the user has ticked and can see ticked. It moves a file to the Trash, or evicts a cloud file's local copy; it never deletes a file for good. It reports what happened to each item, and an item it could not remove stays where the user sees it, with the reason.

## Context

The 2026-10-27 refactor kept every behavior, bugs included, and listed the bugs it found for a plan of their own. Three of them removed more than the user meant, or for good:

- Security's Remove deleted the program a threat points at with `removeItem`: for a launch agent, the program rather than its plist; nothing kept it out of `/Applications`; and the screen counted every threat removed (D6).
- Several screens moved more to the Trash than was ticked: a leftover group whose subcategories were unticked went whole, the Uninstaller opened with the Updater's ticks, the bento's Clean and Remove cleaned a whole scope when nothing was ticked, and Checkup's Run ignored its review (D9). Run itself moved nothing, because the shell rebuilt the use case that held the scan's list (D1).
- Cloud Files's Unsync moved a file to the Trash when it could not evict it, which for a CloudStorage provider can delete it in the cloud too, and reported the expected size whatever happened (D7).

On 2026-10-29 the owner chose the recommended fix for each, and that D1 be fixed with D9 by handing Run the ticked items. Asked again while Security's change was written, the owner chose that Remove refuse `~/Applications` as well as `/Applications`.

## Decision

- Security's Remove moves each threat's file to the Trash through `ThreatRemover`: a launch agent's or daemon's plist rather than its program, a Chrome extension's whole folder, otherwise the file itself. `ThreatRemovalPolicy` refuses a file in `/Applications` or `~/Applications`, a crontab, what `SafetyExclusionPolicy` protects or calls a root, a folder that holds an applications folder or a crontab, and a threat with no file; it looks at each path as written and with its links resolved. The port returns an outcome for each threat; a threat that was not removed stays in the list with its reason, and the completion counts only what was removed.
- Apps removes only the files of ticked leftover subcategories; the Updater and the Uninstaller keep their own ticks, and the Uninstaller starts with none. The bento's Remove and Clean act only on ticked items and are off when their scope has none. Checkup's review keeps its ticks, its junk rows start ticked only when safe to select on their own, and Run hands the ticked junk to the cleanup, so the use case keeps nothing between the scan and Run and a new one per shell build stays right (ADR-CLARIFY-2026-10-25-001).
- Cloud Files's Unsync only evicts, reports the bytes the evicted files took on disk and keeps the files it could not unsync; its scan lists the 50 largest files on this Mac across all providers, and the scan and Unsync run off the main thread.
- These land in three changes, one for each specification; the screens the rule does not reach yet, such as Junk Sweep's and File Review's reports of freed space, follow it when D5 is fixed.

## Rejected alternatives

- Keeping `removeItem` for Security and refusing binaries in app bundles and outside the user's folders: a mistaken match still loses the file for good.
- A confirmation that lists what will be trashed, keeping today's selection rules: the user confirms a list that still holds what they unticked.
- Keeping the Trash for iCloud files that cannot be evicted, with a confirmation: the file leaves iCloud Drive too.
- One `CheckupUseCase` per screen for its lifetime: it needs the factory rule changed, while handing Run its items keeps the rule and makes Run's work visible in the call.

## Consequences

- A file Clarify removes can be put back from the Trash; a cloud file stays in the cloud.
- A plist in `/Library` belongs to root, so Remove reports that macOS did not let it move it; Clarify asks for no administrator password.
- Checkup's Run now moves the scan's safe junk to the Trash, as its screen always said.
- Screens show fewer rows removed and smaller freed totals where the work did not happen.

## Confirmation

Each specification's tests on temporary folders, with a recording Trash and evictor, through the Data adapters, the Domain policies and the hosted screens, and the independent review of each change.

## Revisit when

Clarify gains a privileged helper that can move root-owned files, or a provider's own API for evicting its files.
