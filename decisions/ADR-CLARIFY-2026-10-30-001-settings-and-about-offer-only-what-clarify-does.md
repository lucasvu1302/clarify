---
id: ADR-CLARIFY-2026-10-30-001
status: accepted
date: 2026-10-30
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyPresentation/Settings/**", "ClarifyKit/Sources/ClarifyPresentation/MenuBar/**", "ClarifyKit/Sources/ClarifySnapshots/**", "Clarify/Localizable.xcstrings"]
supersedes: []
superseded-by:
refs: ["owner, 2026-10-30: option cards for Settings, the speed test and the license, the recommended answer to all three", ADR-CLARIFY-2026-10-29-004]
---

# Settings, the menu bar and the About windows offer only what Clarify does

## Rule

ADR-CLARIFY-2026-10-29-004 applies to Settings, the menu bar and the windows about the app:

- **Settings** shows only the options some code reads. A tab left with none is removed. Its descriptions say only what Clarify does.
- **The menu bar** has no speed test. Its upload and download speeds update with every sample, every 2 seconds.
- **No license, activation or update check.** There is no license key, edition, activation, "Up to date" or Check for Updates window. The version shown is the app's own.
- **About, What's New and the legal text** describe only what Clarify does. They mention no real-time protection, malware engine or malware definitions.

## Context

Phase 5 of the bug fixes found these while making screens follow ADR-CLARIFY-2026-10-29-004:

- Settings had about 25 options that no code read. These include the malware monitor and background threat checks, the whole Notifications tab, Reduce Motion, analytics, automatic updates, Finder integration, Smart Insights, custom themes, menu recommendations, external-drive options and Security's scan options.
- A "Monitor Active" status reflected one of those options, and Settings › Permissions promised work Clarify does not do.
- The menu bar's Test Speed waited 0.9 seconds and read the same live speeds the panel already shows. It never measured the connection.
- The license window accepted any key of 8 or more characters and named an edition ("Clarify Pro (All Modules Unlocked)") from it. Settings showed "v1.0.0 (Up to date)", and Check for Updates always reported the newest version.
- About, What's New and the legal text mentioned real-time protection and Clarify Guard. Clarify has neither.

On 2026-10-30 the owner chose the recommended answer to each through option cards.

## Decision

- Settings drops the options no code reads, the tabs they leave empty, the "Monitor Active" status and every description of work Clarify does not do.
- The menu bar's network card drops Test Speed.
- Clarify drops the license and activation windows, the license state and Check for Updates. Settings shows the bundle's version alone.
- About, What's New and the legal text keep only true statements.

## Rejected alternatives

- Keeping the options locked and marked "Not available yet". Settings would still be full of options that do nothing.
- Renaming Test Speed to Refresh. The speeds already refresh with every sample.
- Leaving the license and update windows for a later change. They would keep showing a license and an update check that do not exist.

## Consequences

- Settings has fewer options and fewer tabs.
- The values of the removed options stay in Clarify's saved preferences, unread. Nothing deletes them.
- There is no license or update window. Updating Clarify means installing a newer build.
