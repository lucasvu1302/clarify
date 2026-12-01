---
id: ADR-CLARIFY-2026-10-30-003
status: superseded
date: 2026-10-30
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyData/Scanners/JunkScanner.swift", "ClarifyKit/Sources/ClarifyDomain/Models/Cleanup/JunkItem.swift", "ClarifyKit/Sources/ClarifyPresentation/Features/JunkSweep/**", "ClarifyKit/Sources/ClarifyPresentation/Features/QuickTools/QuickToolsScreen.swift", "Clarify/Localizable.xcstrings"]
supersedes: []
superseded-by: ADR-CLARIFY-2026-10-30-004
refs: ["owner, 2026-10-30: option card, the recommended option", ADR-CLARIFY-2026-10-29-003, SPEC-CLARIFY-2026-10-29-018, SPEC-CLARIFY-2026-10-30-010]
---

# The junk scan lists nothing in /Applications

## Rule

ADR-CLARIFY-2026-10-29-003 applies to `/Applications`: the junk scan lists nothing there, as Clean never moves anything there.

- `JunkScanner` walks no folder in `/Applications`. It has no Universal Binaries or Unused Languages step, and `JunkItem` has no such category.
- Junk Sweep has no Universal Binaries or Language Files group, card, review or completion line, and Quick Tools has no Universal Binaries tile.
- `JunkScanner.cleanItems` still refuses every path under `/Applications/` (`.refused(.inApplications)`), so an item there that reaches the cleanup another way stays where it is.
- Apps are removed whole, in Apps' Uninstaller.

## Context

The junk scan's sixth step listed apps in `/Applications` in two ways:
- for an executable that holds code for both Intel and Apple silicon: Universal Binaries, which Junk Sweep's card called "Extra Binaries";
- for their `.lproj` folders of languages not in use: Unused Languages, which Junk Sweep showed as Language Files and ticked at first.

Clean and Checkup's Run could take both kinds of rows. But `cleanItems` refuses every path under `/Applications/` ("Apps are uninstalled from Applications"), so each Clean or Run reported them as not removed, and Junk Sweep's totals counted space it could never free. ADR-CLARIFY-2026-10-29-003 settled the same case for coresymbolicationd's cache in `/System` (SPEC-CLARIFY-2026-10-29-018).

On 2026-10-30 the owner chose the recommended option on an option card: the junk scan stops listing them.

## Decision

- Drop the step, the two categories, Junk Sweep's two groups with the Extra Binaries card, its review and the completion line, and Quick Tools' tile.
- Keep `cleanItems`' refusal.
- Junk Sweep's bento keeps four cards: Junk Files on the left, AI Files and Trash Folders above, and Xcode Data as wide as the two above it.

## Rejected alternatives

- Listing the rows without a checkbox, as the Trash's: Junk Sweep would still show, and add to its totals, space it can never free.
- Thinning the binaries and removing the language folders: Clarify would change files inside other apps' bundles, which can break their code signatures and which no feature of Clarify does.

## Consequences

- Junk Sweep's and Checkup's junk totals no longer count apps' extra architectures and languages, which they never freed.
- A scan lists nothing and walks no folder in `/Applications`; there it only checks whether a launch item's program still exists. The progress it reports is unchanged; 0.88 now comes after the broken login items.
