---
id: ADR-CLARIFY-2026-11-30-002
status: accepted
date: 2026-11-30
decision-makers: [owner]
scope: ["Clarify/**", "ClarifyKit/**", "AGENTS.md", "README.md", "docs/behavior.md", "docs/architecture.md", ".agents/review/security.md"]
supersedes: [ADR-CLARIFY-2026-11-25-004]
superseded-by:
refs: ["owner, 2026-11-30: option card of SPEC-CLARIFY-2026-11-30-001 for the Trash prompt, 'Chỉ file trong home, có danh sách'", "owner option cards A1, A2, A3 2026-11-25: complete Purgr feature unification into Clarify across Apps, Upkeep and System", SPEC-CLARIFY-2026-11-30-001, SPEC-CLARIFY-2026-11-30-004, SPEC-CLARIFY-2026-11-30-005, SPEC-CLARIFY-2026-11-30-006, ADR-CLARIFY-2026-11-25-004, ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-10-29-004, ADR-CLARIFY-2026-10-30-001, ADR-CLARIFY-2026-10-30-008, ADR-CLARIFY-2026-11-25-002, ADR-CLARIFY-2026-11-30-001, ADR-CLARIFY-2026-11-30-003, ADR-WS-2026-10-23-001, SPEC-CLARIFY-2026-11-25-006]
---

# The Trash prompt offers only the user's own leftovers, with ticks, and Purgr's features act only on what the user ticked

## Rule

- **Apps (`AppProcessMatch`, Reset, Expert Mode, Skipped Updates, Default Apps, opening an app).**
  - Before Uninstall or Reset, `AppsScreen` asks `AppQuitting.runningApps(matching:)` which ticked copies are open and shows `QuitAppsPrompt` (ADR-CLARIFY-2026-11-30-003). `AppProcessMatch` matches a process to the ticked copy's own path, the executables inside it and a translocated copy of that bundle; another copy under the same bundle id, a translocated app of another vendor with the same file name and a background helper inside the app do not count. Quitting asks politely (`NSRunningApplication.terminate()`), never `forceTerminate()`, and never asks Clarify, a protected app or an app on an Ignore List.
  - Reset (`AppResetPolicy`) moves only the app's own data: caches, preferences, saved state, web data, logs, its container and support files found by name or id, as ticked in Expert Mode, staging root-owned `/Library` entries through `ClarifyHelper` or the password (ADR-CLARIFY-2026-11-30-001). It keeps the `.app` bundle, its launch agents, daemons and helper tools (no service is stopped), what its installer put in place, its receipts, CLI links and shared group containers; with Keep application preferences a sandboxed app keeps its container. A protected or `SF_RESTRICTED` app offers no Reset.
  - Expert Mode (`NestedSelection`, `DirectoryMetrics.folderItems(in:)`) lets the user untick sub-folders of an app's fourteen kinds, never part of an `.app` bundle. A file left unticked stays out of Uninstall after Expert Mode is turned off and through a Reset; a folder two apps list keeps its ticks under either.
  - The Updater keeps skipped versions in `SettingsStore` (`clarify.updater.skippedVersions`) with Skip This Version, Restore Skipped Update and Show Skipped, and lists newer releases through `BundleVersionOrder`. It reads Sparkle feeds only over https from a named host, up to 5 MB and 20 seconds, refuses a DOCTYPE, lists the updates an app's own updater skipped and never checks an app on Settings › Ignore List › Updater.
  - Default Apps (`DefaultAppRole`, `WorkspaceDefaultApps`) reads and changes the handlers for Web Browser, Email, PDF Documents, Archives and Plain Text off the main thread, one change at a time, and reads the roles again after each change.
  - A `clarify://uninstall` or `clarify://reset` link, Open With or a drop shows and marks the app without changing a tick; an app inside another bundle is never inspected, uninstalled or reset on its own.
  - Uninstall, Remove, Select All, the count and the size take only the ticked rows the search and the vendor filter show; a ticked row they hide stays where it is.
  - Leftovers are never another app's: the longest installed bundle id wins, two copies under one id list their shared files unticked, a helper embedded from outside the app's id family is unticked unless its job runs from inside the app, macOS's own folders are never listed, a blank app name lists no folder, and an installer receipt's files are the app's only when the package installed at the app's path, pkgutil names it the owner, or its id is in the app's family (then shared and unticked). `pkgutil` stops after 20 seconds or when the scan is cancelled.
- **Upkeep (`launchctl` state and switches, ownership, staging, Extensions).**
  - `MaintenanceService` reads `launchctl print-disabled` for `gui/<uid>` and `system`, resolves each job's owner (`AssociatedBundleIdentifiers`, a `Program` inside an `.app`, `SMAuthorizedClients`, the label's family, and `.orphan(missingProgram:)` only when the program is known to be missing), and lists five `PluginKind` families in Extensions: Preference Panes, Quick Look Plug-Ins, Spotlight Importers, Screen Savers and Audio Plug-Ins.
  - Switches and Remove act on the ticked rows that show, turn third-party jobs on and off with the rules of ADR-CLARIFY-2026-11-30-001, ask before an item that runs for every user, and leave security, device management and VPN tools' jobs as they are. Removal stages `/Library/LaunchAgents` and `/Library/LaunchDaemons` items into the Trash and refuses paths outside the three launchd folders with `.forAllUsers`.
- **The Trash prompt (`TrashFolderWatcher`, `TrashEventDebouncer`, `TrashPromptPanel`).** While Settings › General's switch is on (`InterfacePreferenceKey.watchTrash`, "Prompt to clean app leftovers when apps move to the Trash while Clarify is open"), the watcher follows `~/.Trash` and this user's `.Trashes/<uid>` on every local, writable volume but the startup one (watched before it exists) with FSEvents. An `.app` that arrives is gathered by `TrashEventDebouncer` (1.2 s quiet, at most 3.5 s, remembered 300 s) and inspected off the main actor.
  - No prompt shows for a bundle Clarify moved there in the last 10 minutes (`TrashLedger`, written by `TrashMover.live`, AppThinner's swap and Security's removals), a bundle id under three parts, an Apple id, an id silenced with Don't Ask Again, a protected app, an app on the Uninstaller's Ignore List by its installed place, an app still installed (Spotlight outside a Trash, running apps, `/Applications` and `~/Applications` three levels down, `/System/Applications` and both Application Support folders one level down, the bundles each embeds, Launch Services' copies), an app that runs, or when Spotlight cannot answer.
  - It offers only what `ServiceFileSearch` finds in `~/Library`: selected by default, not shared, not a link, not the app, a receipt, a command-line tool, a launch item or under PrivilegedHelperTools, inside the home folder through no symbolic link, not protected, not on an Ignore List, and not named after another installed app or its vendor (`ApplicationsService.matchesInstalled`). User launch agents stay with Apps › Leftovers, as removing one needs a bootout. A blank `CFBundleDisplayName` or `CFBundleName` is no name: the bundle's file name stands in.
  - The prompt is a non-activating floating panel (`NSPanel`, never `UNUserNotificationCenter`) that lists each leftover with a tick, all ticked at first, its name, folder and size, with Move to Trash, Keep and Don't Ask Again; Settings › General lists the silenced ids with Ask Again.
  - Move to Trash moves only the ticked leftovers it offered, as the user, through `TrashMover` alone (no helper, no password, no bootout), after checking again: a running app, a bundle gone from the Trash or installed again, or Spotlight unable to answer refuses the app; a leftover gone, a link, protected or outside the home folder is refused. The prompt then shows what moved and each item that stayed with its reason.
  - The prompt closes after 25 seconds (counted again when apps join it and after a move's result), never while a move runs, drops each app whose bundle left the Trash, and closes when none is left. An app that arrives while it lists apps joins the list; one that arrives during a move waits for the result. Turning the switch off closes it.
- **One copy, links and Shortcuts (`SingleCopy`, `clarify://`, App Intents).**
  - `ClarifyMain` runs `SingleCopyLaunch.handOverIfAnotherCopyRuns()` (ADR-WS-2026-10-23-001: kernel start times, the lower PID on a tie) before any window, skipping test runners and `ClarifySecondCopy`. A copy that hands over sets up nothing of its own (no Settings, status item, Trash watcher or shell) and passes the links and apps it was launched to open to the running copy, which comes forward.
  - `DeepLink` handles `clarify://` routes and `.app` opens; each link reaches one shell, whose window comes forward or opens, and a link that waits more than 10 seconds is dropped. `clarify://scan` starts Checkup's scan only from its intro.
  - `ClarifyIntents` exposes five read-only or navigation Shortcuts, which never delete a file and never check for updates over the network.
- **Showcase hooks.** The showcase stage, `ShowcaseLaunchMode` and the pose and trigger hooks the showcase export drives live in `ClarifyPresentation`, as they drive the real screens; they stay inert unless `ShowcaseLaunchMode` parsed the snapshot tool's launch arguments (`ShowcaseInertTests`). The exporter itself lives in `ClarifySnapshots`, which never ships.

## Context

ADR-CLARIFY-2026-11-25-004 brought Purgr's Applications, Performance and system features into Clarify. The review of 2026-11-27 (SPEC-CLARIFY-2026-11-30-001) found that several of them acted on items the user had not chosen:
- the Trash prompt cleaned leftovers anywhere on the Mac, through the root helper and with bootouts, without listing them, and also for bundles Clarify had just trashed itself;
- a link, Open With or a drop replaced the Uninstaller's ticks;
- Select All and Remove reached rows a search hid, and an Expert Mode untick did not survive turning it off;
- leftover matching ticked the files of an app's beta or Canary edition, of another copy, of a vendor or of macOS;
- a second copy of Clarify dropped the link it was opened for.

## Decision

The owner chose, on 2026-11-30, a Trash prompt that offers only the leftovers in the home folder, each with a tick, closes after 25 seconds or when the app leaves the Trash, and never shows for a bundle Clarify trashed (D3 of SPEC-CLARIFY-2026-11-30-001), and approved the plan whose lanes made the other features act only on what the user ticked and sees.

This record supersedes ADR-CLARIFY-2026-11-25-004 and restates it: its Apps, Upkeep and system integrations stand as above, with the Trash prompt, the matching, the links and the hand-over changed. The place of the showcase hooks is recorded here as the review found it (SN13) for the owner to keep or move.

## Rejected alternatives

- **A Trash prompt that only opens Apps › Leftovers.** The owner chose a list with ticks in the prompt.
- **Cleaning system leftovers from the Trash prompt through the helper.** A root step from a prompt the user did not open adds a root surface; system leftovers stay with the Uninstaller.
- **`UNUserNotificationCenter` for the Trash prompt, as Purgr did.** It adds a notification permission (ADR-CLARIFY-2026-10-30-001).
- **Force-quitting open apps, or Shortcuts that delete files.** They risk data loss (ADR-CLARIFY-2026-10-29-001).
- **More sidebar items than the ten `NavigationSection`s.** They break the shell's layout.

## Consequences

- An app dragged to the Trash from Finder may leave its system-wide files; Apps › Leftovers still lists them.
- The prompt works only while Clarify runs: closing the last window quits Clarify unless Keep in Dock is on.
- Every leftover the prompt offers is the user's own and moves without a password.
- Shortcuts count and look for leftovers without reaching the network.

## Confirmation

`TrashFolderWatcherTests`, `TrashLedgerTests`, `TrashWatchAndSettingsMergeTests`, `SingleCopyLaunchTests`, `AppTargetWiringTests`, `AppsDeepLinkFlowTests`, `AppsQuitFlowTests`, `AppsExpertModeTests`, `AppProcessAndResetPolicyTests`, `InstallerReceiptsTests`, `ApplicationsLeftoverMatchTests`, `MaintenanceServiceTests`, `ShowcaseInertTests`, `make -C app check`, `make -C app snapshots` and `make -C app snapshots-vi`.
