---
id: ADR-CLARIFY-2026-11-25-004
status: superseded
date: 2026-11-25
decision-makers: [owner]
scope: ["Clarify/**", "ClarifyKit/**", "AGENTS.md", "README.md", "docs/behavior.md", "docs/architecture.md", ".agents/review/security.md"]
supersedes: []
superseded-by: ADR-CLARIFY-2026-11-30-002
refs: ["owner option cards A1, A2, A3 2026-11-25: complete Purgr feature unification into Clarify across Apps, Upkeep and System", ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-10-29-004, ADR-CLARIFY-2026-10-30-001, ADR-CLARIFY-2026-10-31-001, ADR-CLARIFY-2026-11-25-002, ADR-CLARIFY-2026-11-25-003, ADR-WS-2026-10-23-001, SPEC-CLARIFY-2026-11-25-006]
---

# Complete Purgr Feature Unification Across Apps, Upkeep and System Integrations

## Rule

- **Apps unification (`AppProcessMatch`, App Reset, Expert Mode, Skipped Updates, Default Apps, Drag-and-Drop).**
  - Before uninstalling or resetting an app, `AppsScreen` queries `AppQuitting.runningApps(matching:)` using `AppProcessMatch` (matching primary bundle ID, nested helper executables inside `.app/`, and `/AppTranslocation/` binaries) and presents `QuitAppsPrompt`; quitting always uses polite `NSRunningApplication.terminate()`, never `forceTerminate()`.
  - `ApplicationsService.resetApplication` (`AppResetPolicy`) moves an app's non-shared user and system support, cache, container, state and optional preference files to the Trash (staging root-owned `/Library` entries via `ClarifyHelper` or `AdministratorShell` fallback) while keeping the `.app` bundle, CLI links, installer receipts and shared group containers untouched, and refuses `SF_RESTRICTED` apps.
  - Expert Mode (`NestedSelection` + `DirectoryMetrics.folderItems(in:)`) allows selective sub-folder deselection on an app's 14-kind breakdown without ever allowing partial deletion inside `.app` bundles.
  - The Updater persists skipped versions in `SettingsStore` (`clarify.updater.skippedVersions`) with `Skip This Version` / `Restore Skipped Update` and `Show Skipped`, automatically surfacing newer releases via `BundleVersionOrder`.
  - `Default Apps` (`DefaultAppRole` + `WorkspaceDefaultApps`) inspects and switches macOS default handlers for Web Browser, Email, PDF Documents, Archives and Plain Text, and dropping or opening an `.app` bundle inspects it directly in the Uninstaller.
- **Upkeep unification (`launchctl` state & toggle, 4-tier ownership, root startup staging, 5-kind Extensions).**
  - `MaintenanceService` reads `launchctl print-disabled` for `gui/<uid>` and `system`, resolves 4-tier `StartupItemOwnership` (`AssociatedBundleIdentifiers` -> `Program` inside `.app` -> `SMAuthorizedClients` -> label family -> `.orphan(missingProgram:)`), toggles `userAgent`/`systemAgent` jobs via `launchctl` and `systemDaemon` jobs via `ClarifyHelper` (with `AdministratorShell` fallback), stages `/Library/LaunchAgents` and `/Library/LaunchDaemons` removals to the Trash while still refusing paths outside the three launchd folders with `.forAllUsers`, and scans/removes 5 `PluginKind` families (`Preference Panes`, `Quick Look Plug-Ins`, `Spotlight Importers`, `Screen Savers`, `Audio Plug-Ins`) in the `Extensions` tab.
- **System integrations (`SingleCopy`, floating Trash leftover HUD, `clarify://` URL scheme, `AppIntents`).**
  - `ClarifyMain` runs `SingleCopyLaunch.handOverIfAnotherCopyRuns()` (`SingleCopy`, comparing kernel `KERN_PROC_PID` start times and breaking ties by lower PID, `ADR-WS-2026-10-23-001`) before opening windows, skipping test runners and `ClarifySecondCopy`.
  - `TrashFolderWatcher` (`FSEvents` behind `TrashWatching`) and `TrashEventDebouncer` watch Trash folders when `InterfacePreferenceKey.watchTrash` (`Settings › General`) is on, verify no second copy of the trashed app remains installed outside Trash, and present a non-activating floating `TrashPromptPanel` (`NSPanel`) HUD (`Move to Trash`, `Keep`, `Don't Ask Again`) — never `UNUserNotificationCenter`.
  - `ClarifyDeepLink` handles `clarify://` routes and `.app` opens, and `ClarifyIntents` exposes 5 read-only / navigation Shortcuts (`AppIntents`) that never delete files without UI confirmation.

## Context

Batches 1 and 2 (`ADR-CLARIFY-2026-11-25-002`, `ADR-CLARIFY-2026-11-25-003`) unified Purgr's core 14-kind service-file scanner, orphan leftover rules, Sparkle appcast parser and `ClarifyHelper` Stage-to-Trash daemon. Completing the product unification requires bringing over Purgr's remaining user-facing workflows across `Apps`, `Upkeep` and system-level integrations while keeping Clarify's 10-section shell, zero-`UNUserNotificationCenter` privacy posture, polite app termination and 100% Trash-first safety invariants intact.

## Decision

- Extend `ApplicationsManaging`, `PerformanceMaintaining`, `AppQuitting` and `SettingsRepository`, and add the 18th Domain port `TrashWatching` (`TrashFolderWatcher` in `ClarifyData`, `FakeTrashWatcher` in `ClarifyTestSupport`).
- Keep `Upkeep` bento's 3-card layout and `Apps` bento's 4-card layout unchanged while exposing `Default Apps` in `Applications Manager` and `Extensions` in `Performance Manager`.
- Implement `TrashPromptPanel` as a borderless `.nonactivatingPanel` AppKit HUD controlled by `InterfacePreferenceKey.watchTrash` in `Settings › General`, enforce `SingleCopy` in `ClarifyMain`, register `clarify://` and `.app` Viewer document types in `Clarify/Info.plist`, and ship 5 read-only/navigation `AppIntents` in `Clarify/ClarifyIntents.swift`.

## Rejected alternatives

- Using `UNUserNotificationCenter` for Trash leftover alerts, as Purgr did: adds a notification permission prompt and violates `ADR-CLARIFY-2026-10-30-001` / `ADR-CLARIFY-2026-11-25-003`.
- Force-killing open apps (`forceTerminate` / `SIGKILL`) or deleting files directly from background Shortcuts without UI review: risks data loss and breaks `ADR-CLARIFY-2026-10-29-001` and `ADR-CLARIFY-2026-10-31-001`.
- Adding top-level sidebar items beyond Clarify's 10 canonical `NavigationSection`s: breaks the shell's layout invariants and existing UI tests.

## Consequences

- Every capability of Purgr now lives natively inside Clarify behind one unified scanner, safety policy and Stage-to-Trash architecture, allowing the standalone Purgr card to be retired from the ecosystem showcase on `web/`.
- Fulfills `ADR-WS-2026-10-23-001` (`SingleCopy`) for Clarify while keeping all Swift Testing and snapshot runners unaffected.

## Confirmation

`AppProcessAndResetPolicyTests`, `ApplicationsMergeFeaturesTests`, `AppsPresentationMergeTests`, `PerformanceMergeTests`, `UpkeepPresentationMergeTests`, `SystemIntegrationsMergeTests`, `TrashFolderWatcherTests`, `TrashWatchAndSettingsMergeTests`, `PresentationBoundaryTests`, `MadeUpValuesTests`, `StringCatalogTests`, `make -C app check`, `make -C app release`, `make -C app snapshots` and `make -C app snapshots-vi`.
