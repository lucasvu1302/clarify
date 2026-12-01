---
id: ADR-CLARIFY-2026-11-25-002
status: accepted
date: 2026-11-25
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyDomain/Models/Applications/**", "ClarifyKit/Sources/ClarifyDomain/Policies/SafetyExclusionPolicy.swift", "ClarifyKit/Sources/ClarifyData/FileSystem/DirectoryMetrics.swift", "ClarifyKit/Sources/ClarifyData/Scanners/**"]
supersedes: []
superseded-by:
refs: ["owner option cards & go 2026-11-25: merge Purgr into Clarify cluster-by-cluster, single process, Trash-only", ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-10-29-002, ADR-CLARIFY-2026-10-30-002, ADR-CLARIFY-2026-10-30-008]
---

# Unify Purgr's application, leftover, size and Sparkle update scanners into Clarify's single-process Trash-only architecture

## Rule

Discover an installed app's service files across all fourteen `ServiceFileKind` locations from its bundle fingerprint and installer receipts (`AppBundleInspector`, `InstallerReceipts`, `ServiceFileSearch`), leaving shared items (`isShared`) and user-created `Archives` unchecked by default. Keep Clarify's single-process, Trash-only model (`ADR-CLARIFY-2026-10-29-001`, `ADR-CLARIFY-2026-10-30-002`): allow direct third-party `.bom`/`.plist` receipts in `/private/var/db/receipts` and protect SIP-restricted (`SF_RESTRICTED`) and endpoint-security apps in `SafetyExclusionPolicy`, exclude shared frameworks and `is.workflow.` from `LeftoverFinder` while keeping immediate detection of newly trashed apps, deduplicate hard-linked inodes in `DirectoryMetrics.measureTree`, and parse Sparkle feeds with `Appcast` (`XMLParser`, external entities and DTD disabled) and `BundleVersionOrder`.

## Context

Clarify and its sibling project Purgr implemented overlapping macOS application scanners, leftover matchers, directory sizers, safety policies and Sparkle update parsers. Clarify's `ApplicationsService` checked only four `~/Library` paths per app, parsed Sparkle feeds with regular expressions without filtering OS/CPU requirements or pre-release builds, double-counted hard-linked files when sizing app trees, and listed shared SDK caches (`org.sparkle-project.*`, `io.sentry`, `is.workflow.*`) or deep nested helpers as orphan leftovers. Purgr shipped a richer domain scanner (`ServiceFileSearch`, `BundleMetadataReader`, `InstallerReceipts`, `Appcast`, `BundleVersionOrder`), alongside an `SMAppService` root daemon and permanent file deletion that conflict with Clarify's single-process, Trash-only rules.

## Decision

- Merge Purgr's scanning, sizing, safety and update-parsing rules directly into `ClarifyDomain` and `ClarifyData` without introducing duplicate services, a background root helper daemon, permanent deletion or removal history files.
- `DirectoryMetrics` keeps `measure(_:maxFiles:size:)` unchanged for `JunkScanner` and adds `measureTree(_:)` (deduplicating hard links by `(st_dev, st_ino)` and counting files and subfolders) and `folderItems(in:)` alongside `NestedSelection`.
- `SafetyExclusionPolicy` permits direct non-Apple, non-Clarify `.bom` and `.plist` receipt files inside `/private/var/db/receipts` while keeping `/private/var/db` itself and all databases (`TCC.db` included) protected, and adds `isAppProtected` for `SF_RESTRICTED` bundles, endpoint security tools and `IgnoreList`.
- `ApplicationsService` discovers fourteen `ServiceFileKind` categories across `~/Library`, `/Library`, `/Users/Shared/Library`, per-user Darwin cache and temporary folders, CLI symbolic links into the bundle, package receipts and verified crash reports; only non-shared items with `selectedByDefault == true` enter `serviceFiles` and `totalSizeBytes`, while `detailedServiceFiles` retains every item found.
- `LeftoverFinder` keeps Clarify's eleven `~/Library` places, Spotlight `mdfind` guard and immediate detection of apps in the Trash (`ADR-CLARIFY-2026-10-30-008`), adding exclusions for shared embedded frameworks (`sharedFrameworkPrefixes`), `is.workflow.`, deep nested bundle/Mach-O identifiers (`AppBundleInspector.embeddedParts`) and declared `appGroups`.
- `ApplicationsService` parses Sparkle feeds through `Appcast` (rejecting `<!DOCTYPE` and external entities) and `BundleVersionOrder`, filtering by macOS version and Apple silicon requirements.

## Rejected alternatives

- Installing Purgr's `SMAppService` root helper daemon or keeping permanent file overwrite passes: rejected by the owner in favor of Clarify's single-process, Trash-first safety boundary.
- Applying Purgr's 7-day idle cutoff to `LeftoverFinder`: hides leftovers of an app the user just moved to the Trash for a week and breaks `SPEC-CLARIFY-2026-10-30-013`.
- Keeping two separate directory sizers or Sparkle parsers side by side: duplicates file-tree walks and version rules.

## Consequences

- `AppsScreen` and `CheckupUseCase` gain deep 14-kind app file discovery, zero false-positive shared-SDK leftovers and accurate Sparkle update checks with no breaking port changes.
- Subsequent clusters (App Reset, Expert Mode UI, Default Apps, Startup `launchctl` toggling, Extensions, Trash Watcher, URL scheme, Shortcuts and `web/` showcase updates) build directly on these unified types.

## Confirmation

`ScanMergeVerificationTests`, `ApplicationsServiceTests`, `AppcastAndVersionOrderTests`, `SafetyExclusionPolicyTests`, `DirectoryMetricsTests`, `make -C app check`, `make -C app build` and `make -C app release`.
