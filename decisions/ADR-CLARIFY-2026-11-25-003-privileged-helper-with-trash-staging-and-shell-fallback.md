---
id: ADR-CLARIFY-2026-11-25-003
status: superseded
date: 2026-11-25
decision-makers: [owner]
scope: ["Clarify/**", "ClarifyHelper/**", "Clarify.xcodeproj/**", "ClarifyKit/**", "AGENTS.md", "README.md", "docs/behavior.md", "docs/architecture.md", ".agents/review/security.md"]
supersedes: [ADR-CLARIFY-2026-10-30-002, ADR-CLARIFY-2026-10-30-004, ADR-CLARIFY-2026-10-30-007]
superseded-by: ADR-CLARIFY-2026-11-26-001
refs: ["owner option cards A1 & A2 2026-11-25: adopt SMAppService ClarifyHelper with Stage-to-Trash and AdministratorShell fallback now that Apple Developer ID is active", ADR-CLARIFY-2026-10-24-003, ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-10-29-002, ADR-CLARIFY-2026-10-31-002, ADR-CLARIFY-2026-11-25-002, SPEC-CLARIFY-2026-11-25-005]
---

# Privileged Background Helper (`ClarifyHelper`) with Stage-to-Trash and `AdministratorShell` Fallback

## Rule

- **Privileged Helper (`ClarifyHelper`).** `Clarify.app` embeds an on-demand launchd daemon (`com.lucasvu-labs.clarify.helper`, registered via `SMAppService.daemon(plistName: "com.lucasvu-labs.clarify.helper.plist")`) sharing `ClarifyHelperInterface`. Both sides enforce mutual XPC code-signing verification pinned to Clarify's own Apple Team ID (requiring Developer ID OIDs `1.2.840.113635.100.6.2.6` and `1.2.840.113635.100.6.1.13` in Release, accepting team-signed certificates in Debug, and failing closed when unsigned or ad-hoc).
- **Stage-to-Trash (100% Trash-first preserved).** `ClarifyHelper` never permanently unlinks user or app files and never writes into user-writable folders. For paths allowed by `PrivilegedPathPolicy` (`/Library` third-party entries, `/Users/Shared/Library`, `/private/var/db/receipts` non-Apple `.bom`/`.plist` receipts, `/usr/local/bin` app CLI symlinks, non-restricted `/Applications/*.app` bundles, and `coresymbolicationd`'s cache), `StageMover` opens the parent directory with `O_NOFOLLOW_ANY`, rejects `SF_RESTRICTED` flags, atomically moves the entry into a freshly created directory in `/private/var/tmp`, and transfers ownership via `lchown` (never following symbolic links) to the kernel-reported XPC caller (`effectiveUserIdentifier`/`effectiveGroupIdentifier`) so `ClarifyData` moves it into the user's Trash via `TrashMover` (`ADR-CLARIFY-2026-10-29-001`).
- **Automatic `AdministratorShell` fallback.** When `ClarifyHelper` is not enabled in Login Items & Extensions or the build is unsigned/ad-hoc, `PrivilegedCommandRunner`, `JunkScanner` and `ApplicationsService` automatically fall back to a single batched `AdministratorShell` (`osascript` `with administrator privileges`) prompt per action; declining the password leaves those items untouched and reports `.administratorDeclined` / `.passwordNotGiven`.
- **Settings, Scanning and Ignore List (restating `ADR-CLARIFY-2026-10-30-002`).** `Settings › Permissions` lists and requests the four permissions Clarify uses: Full Disk Access, Automation (System Events), App Management and Background Helper (`SMAppService.daemon`, passive status checks on open/poll, registration and Login Items shortcut on Grant). Accessibility and Notifications stay out. `Settings › Scanning` keeps the five module switches Checkup reads with no sub-items, and the Ignore List keeps its grouping categories and unread legacy keys intact.
- **Symbol cache, Universal Binaries and Language Files (restating `ADR-CLARIFY-2026-10-30-004`).** Junk Sweep lists `coresymbolicationd`'s cache from command 6 (`>= 64 KiB`, 3 s timeout; only `SymbolCacheProbe` uses C XPC to `com.apple.coresymbolicationd`, while `PrivilegedHelperClient` uses `NSXPCConnection` to `com.lucasvu-labs.clarify.helper`), cleans it via `ClarifyHelper` or `AdministratorShell` fallback into the Trash, cuts only the user's own Universal Binaries via `ditto --arch` after strict `SecStaticCodeCheckValidityWithErrors`, never cuts root-owned apps, and keeps Language Files out.
- **Upkeep tasks and Mail (restating `ADR-CLARIFY-2026-10-30-007` with `ADR-CLARIFY-2026-10-31-002`).** Flush DNS Cache (`dscacheutil -flushcache` and `killall -HUP mDNSResponder`) and Reindex Spotlight (`mdutil -E /System/Volumes/Data`, verified by `Scan base time` changing on `/System/Volumes/Data`) run as root through `ClarifyHelper` via fixed `ClarifyHelperTaskKey` identifiers (never arbitrary command strings) or fall back to one `AdministratorShell` script. Compact Mail Index prompts to quit Mail first, checks again before vacuuming, finishes only when an index was vacuumed, and Upkeep's bento keeps its regular headline and orange SF Symbol tiles.

## Context

`ADR-CLARIFY-2026-10-24-003` designed Clarify with an isolated `SMAppService` daemon (`ClarifyHelper`), while `ADR-CLARIFY-2026-10-30-002`, `ADR-CLARIFY-2026-10-30-004`, `ADR-CLARIFY-2026-10-30-007` and `ADR-CLARIFY-2026-11-25-002` temporarily deferred the helper because Clarify lacked an Apple Developer ID certificate. Now that the owner has an active Apple Developer ID and Clarify discovers 14 `ServiceFileKind` locations including root-owned `/Library` daemons, helpers, support folders and `/private/var/db/receipts` files (`ADR-CLARIFY-2026-11-25-002`), prompting via `osascript` on every Junk Sweep, Uninstall and Upkeep Run creates repeated password friction. Merging Purgr's battle-tested XPC signature verification while upgrading Purgr's permanent `unlinkat` deletion into Stage-to-Trash delivers one-time Login Items approval without sacrificing undoability.

## Decision

- Add `ClarifyHelperInterface` to `ClarifyKit` and `ClarifyHelper` (`com.lucasvu-labs.clarify.helper`) plus `Clarify/LaunchDaemons/com.lucasvu-labs.clarify.helper.plist` to `Clarify.xcodeproj`.
- Enforce `PrivilegedPathPolicy` on both sides of XPC, stage root-owned items with `StageMover` (`O_NOFOLLOW_ANY`, `SF_RESTRICTED` rejection, `lchown` tree walk) into `/private/var/tmp`, and complete every removal through `TrashMover` as the user.
- Route `PrivilegedCommandRunner`, `JunkScanner` (`coresymbolicationd`) and `ApplicationsService` (`removeApplicationsAndFiles`, including `/Library/LaunchDaemons` `launchctl bootout system`) through `PrivilegedHelperClient` first, with automatic single-prompt fallback to `AdministratorShell` whenever `ClarifyHelper` returns `.unavailable`.
- Add `4. Background Helper` to `Settings › Permissions` (`PermissionProbing`, `SystemPermissionProbe`, `PermissionMonitor`).

## Rejected alternatives

- Permanent root deletion (`unlinkat` / `removefileat`) inside the helper, as Purgr did: breaks `ADR-CLARIFY-2026-10-29-001` by making root-owned app files unrecoverable from the Trash.
- Dropping `AdministratorShell` completely: blocks users who have not toggled Login Items yet and breaks ad-hoc local builds that have no Apple Team ID.
- Passing arbitrary shell commands or user-supplied UIDs over XPC: creates privilege-escalation surface; fixed `ClarifyHelperTaskKey` values and `NSXPCConnection.effectiveUserIdentifier` eliminate both risks.

## Consequences

- Once the user enables Clarify once in `System Settings › General › Login Items & Extensions`, root-owned app uninstalls, `coresymbolicationd` cleanup, DNS flushes and Spotlight reindexing run with zero password popups while still landing in the Trash.
- Ad-hoc local builds, CI test runs and `ClarifySnapshots` passively observe `.notFound` without touching `launchd` and retain full functionality via `AdministratorShell`.
- Supersedes `ADR-CLARIFY-2026-10-30-002`, `ADR-CLARIFY-2026-10-30-004` and `ADR-CLARIFY-2026-10-30-007` whole, and replaces the single-process no-helper boundary cited in `ADR-CLARIFY-2026-11-25-002` while all of `11-25-002`'s scanner rules stand.

## Confirmation

`PrivilegedPathPolicyTests`, `ClarifyHelperInterfaceTests`, `PrivilegedHelperClientTests`, `SettingsPermissionRowTests`, `PermissionMonitorRefreshTests`, `PresentationBoundaryTests`, `MadeUpValuesTests`, `make -C app check`, `make -C app build` and `make -C app release`.
