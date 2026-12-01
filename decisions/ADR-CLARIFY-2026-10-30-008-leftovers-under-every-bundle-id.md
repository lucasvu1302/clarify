---
id: ADR-CLARIFY-2026-10-30-008
status: accepted
date: 2026-10-30
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyData/Scanners/ApplicationsService.swift", "ClarifyKit/Sources/ClarifyData/Scanners/LeftoverFinder.swift", "ClarifyKit/Sources/ClarifyDomain/Models/Applications/LeftoverGroup.swift", "ClarifyKit/Sources/ClarifyDomain/Ports/ApplicationsManaging.swift", "ClarifyKit/Sources/ClarifyPresentation/Features/Apps/**", "Clarify/Localizable.xcstrings"]
supersedes: []
superseded-by:
refs: ["owner, 2026-10-30: screenshots of a commercial cleaner's Applications beside Clarify's on the same Mac, and 'e check lại kết quả ... a ko biết đang fake data hay là quét thật' (check the results again; I cannot tell whether it is made-up data or a real scan)", "owner, 2026-10-30: option cards for the folders, the matching and the 50 MB limit, the recommended option for each", "owner, 2026-10-30: option card after the review, when Spotlight cannot list the apps: list no leftover and say so", ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-10-29-003, ADR-CLARIFY-2026-10-29-004, SPEC-CLARIFY-2026-10-30-013]
---

# Apps looks for leftovers under every bundle id an app keeps in the user's Library, against the apps installed anywhere

## Rule

- **Where.** Leftovers come from the eleven places of the user's Library where apps keep items under their bundle id: Containers, Application Support, Caches, Preferences and Preferences/ByHost, Saved Application State, HTTPStorages, WebKit, Cookies, Logs and Application Scripts. Group Containers, LaunchAgents, the system's Library and folders named after an app are not looked at.
- **What.** Only a name shaped like a bundle id counts: labels joined by dots, the first a country's two letters or a common generic top-level domain. Names holding "apple", hidden names, links and what `SafetyExclusionPolicy` protects are never listed. The items of an id, and of the ids that start with it and a dot, make one leftover.
- **Whose.** An item belongs to an installed app, and is not listed, when its id is an installed app's or starts with one followed by a dot or a dash, or is the vendor (the first two labels) of an installed app or starts with one followed by a dot. The installed apps are those the app scan found, those in `/Applications` and `~/Applications` and in their folders three levels down, those at the top of `/System/Applications` and of either Application Support, every app Spotlight knows outside a Trash, the bundles inside each of these, the apps that run and Clarify. No word and no part of an id makes an item an installed app's. This replaces ADR-CLARIFY-2026-10-29-003's rule that the 50 MB limit on a container and the words that mark an installed app's files stay.
- **How much.** A leftover is listed at what its files measure, with no upper limit, and at 0 bytes too.
- **When Spotlight cannot answer.** When mdfind cannot start, ends with an error or lists no app, as when Spotlight is off or kept out of the disk, Clarify lists no leftover: the leftovers card says App Leftovers Not Checked, and the Leftovers list says why and shows Not Checked where its size would be. An unknown list of apps never reads as "no other app installed".

## Context

On 2026-10-30 the owner compared Apps with a commercial cleaner on the same Mac. Both found 51 apps, 9 updates, 10.4 MB of App Leftovers and 1.1 GB of installation files. The other cleaner's leftover check took a while and Clarify's ended at once, and the owner asked whether Clarify's numbers were made up.

They were measured, but the leftover check was still the prototype's (ADR-CLARIFY-2026-10-25-001):
- It read only `~/Library/Containers` and `~/Library/Preferences`, though the product spec names Application Support and Caches too.
- Five words (termius, proton, adguard, cleanshot, hyperconnect) made any item holding them an installed app's, and so did a name held in an installed id or holding one. These rules fit one Mac.
- A container of 50 MB or more never showed.
- Only the apps at the top of five folders counted as installed. The files of an app anywhere else could be listed, such as those of the Debug build `make watch` runs from the build folder, and as a scan ticks every leftover, the card's Remove would move them to the Trash.

ADR-CLARIFY-2026-10-29-003 kept the limit and the words because they only left items out. The owner chose, through option cards, to look in every place an app keeps items under its bundle id, to match the apps installed anywhere by bundle id, and to drop the limit. The independent review then found that a Spotlight that could not answer made every app outside the top of the application folders look removed; the owner chose to list nothing then and say so.

## Decision

- `LeftoverFinder` reads the eleven places and makes the leftovers; `ApplicationsService.scanOrphanLeftovers` gathers the installed apps, Spotlight's through `mdfind` and the running ones through `NSWorkspace`, and matches each item through `matchesInstalled`.
- Each place is a subcategory of its own: Container, Application Support, Caches, Preferences, Saved State, Web Data (HTTPStorages and WebKit), Cookies, Logs and Application Scripts, each translated in the String Catalog.

## Rejected alternatives

- Adding the folders named after an app, such as Application Support/Slack, unticked: Clarify has no list of app names as the other cleaner has, so the folders of macOS and of command-line tools would show as leftovers, MobileSync's iPhone backups among them.
- Dropping the vendor rule as well: the items a vendor's apps share, such as `com.google.Keystone` or `com.microsoft.autoupdate2`, would show while the vendor's other apps still use them.
- Listing the leftovers of 50 MB or more unticked, or keeping the limit: the largest leftovers, the ones most worth removing, would stay out or need ticking one by one.
- Keeping the two places and the old matcher.
- When Spotlight cannot answer, walking the applications folders instead and listing as usual, ticked or unticked: an app on another disk or in Downloads that is not running would still look removed.

## Consequences

- Clarify finds more leftovers than before, and its total no longer has to match the other cleaner's: it is what Clarify's own rules find on this Mac.
- A scan also asks Spotlight for the apps on the Mac, and reads each one's Info.plist and those of the bundles inside it.
- An item a command-line tool keeps under an id, such as SwiftPM's cache `org.swift.swiftpm`, can show as a leftover, as no app owns it.
- A leftover of a removed app whose vendor still has an app installed stays out.
