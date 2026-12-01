---
id: ADR-CLARIFY-2026-11-26-001
status: superseded
date: 2026-11-26
decision-makers: [owner]
scope: ["Clarify/**", "ClarifyHelper/**", "Clarify.xcodeproj/**", "Config/**", "Makefile", "ClarifyKit/**", "AGENTS.md", "README.md", "docs/development.md", "docs/architecture.md", ".agents/review/security.md"]
supersedes: [ADR-CLARIFY-2026-11-25-003]
superseded-by: ADR-CLARIFY-2026-11-30-001
refs: ["owner 2026-11-26: 'xem dự án switchboard bên đó có developer id của a e dùng chung được'", SPEC-CLARIFY-2026-11-26-001, ADR-CLARIFY-2026-10-24-003, ADR-CLARIFY-2026-10-25-001, ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-10-29-002, ADR-CLARIFY-2026-10-31-002, ADR-CLARIFY-2026-11-25-002, ADR-WS-2026-10-22-001]
---

# Unified Apple Development Signing and Privileged Helper (`ClarifyHelper`) Pinning

## Rule

- **Unified signing across Debug and Release.** `Clarify` and `ClarifyHelper` both take `Config/Signing.xcconfig` in Debug and in Release: signed with the Apple Development (or Developer ID Application) identity and `DEVELOPMENT_TEAM` named in the uncommitted `Config/Local.xcconfig`, else ad hoc (`-`). Release keeps `ENABLE_HARDENED_RUNTIME = YES` and universal `arm64 x86_64` binaries; Debug turns Hardened Runtime off. Never put the owner's Team ID or email in git, logs or chat.
- **Privileged Helper (`ClarifyHelper`) and dynamic XPC pinning.** `Clarify.app` embeds `com.lucasvu-labs.clarify.helper` (`SMAppService.daemon(plistName: "com.lucasvu-labs.clarify.helper.plist")`) sharing `ClarifyHelperInterface`. Both sides enforce mutual XPC code-signing verification pinned to Clarify's own Apple Team ID (`anchor apple generic`, bundle identifier and `certificate leaf[subject.OU]`), automatically adding Developer ID OIDs (`1.2.840.113635.100.6.2.6` and `1.2.840.113635.100.6.1.13`) whenever the running binary carries a Developer ID Application certificate (`SigningIdentity.currentHasDeveloperID()`) and failing closed when unsigned or ad-hoc.
- **Stage-to-Trash (100% Trash-first preserved).** `ClarifyHelper` never permanently unlinks user or app files and never writes into user-writable folders. For paths allowed by `PrivilegedPathPolicy` (`/Library` third-party entries, `/Users/Shared/Library`, `/private/var/db/receipts` non-Apple `.bom`/`.plist` receipts, `/usr/local/bin` app CLI symlinks, non-restricted `/Applications/*.app` bundles, and `coresymbolicationd`'s cache), `StageMover` opens the parent directory with `O_NOFOLLOW_ANY`, rejects `SF_RESTRICTED` and external hard links, atomically moves the entry into a freshly created `0700` directory in `/private/var/tmp`, and transfers ownership in strict post-order via `fchownat(..., AT_SYMLINK_NOFOLLOW)` / `fchown` to the kernel-reported XPC caller (`effectiveUserIdentifier`/`effectiveGroupIdentifier`) so `ClarifyData` moves it into the user's Trash via `TrashMover` (`ADR-CLARIFY-2026-10-29-001`).
- **Automatic `AdministratorShell` fallback.** When `ClarifyHelper` is not enabled in Login Items & Extensions or the build is unsigned/ad-hoc, `PrivilegedCommandRunner`, `JunkScanner`, `MaintenanceService` and `ApplicationsService` automatically fall back to a single batched `AdministratorShell` (`osascript` `with administrator privileges`) prompt per action; declining the password leaves those items untouched and reports `.administratorDeclined` / `.passwordNotGiven`.
- **Settings, Scanning and Ignore List (restating `ADR-CLARIFY-2026-10-30-002`).** `Settings › Permissions` lists and requests the four permissions Clarify uses: Full Disk Access, Automation (System Events), App Management and Background Helper (`SMAppService.daemon`, passive status checks on open/poll, registration and Login Items shortcut on Grant). Accessibility and Notifications stay out. `Settings › Scanning` keeps the five module switches Checkup reads with no sub-items, and the Ignore List keeps its grouping categories and unread legacy keys intact.
- **Symbol cache, Universal Binaries and Language Files (restating `ADR-CLARIFY-2026-10-30-004`).** Junk Sweep lists `coresymbolicationd`'s cache from command 6 (`>= 64 KiB`, 3 s timeout; only `SymbolCacheProbe` uses C XPC to `com.apple.coresymbolicationd`, while `PrivilegedHelperClient` uses `NSXPCConnection` to `com.lucasvu-labs.clarify.helper`), cleans it via `ClarifyHelper` or `AdministratorShell` fallback into the Trash, cuts only the user's own Universal Binaries via `ditto --arch` after strict `SecStaticCodeCheckValidityWithErrors`, never cuts root-owned apps, and keeps Language Files out.
- **Upkeep tasks and Mail (restating `ADR-CLARIFY-2026-10-30-007` with `ADR-CLARIFY-2026-10-31-002`).** Flush DNS Cache (`dscacheutil -flushcache` and `killall -HUP mDNSResponder`) and Reindex Spotlight (`mdutil -E /System/Volumes/Data`, verified by `Scan base time` changing on `/System/Volumes/Data`) run as root through `ClarifyHelper` via fixed `ClarifyHelperTaskKey` identifiers (never arbitrary command strings) or fall back to one `AdministratorShell` script. Compact Mail Index prompts to quit Mail first, checks again before vacuuming, finishes only when an index was vacuumed, and Upkeep's bento keeps its regular headline and orange SF Symbol tiles.

## Context

`ADR-CLARIFY-2026-10-25-001` kept Release builds signed ad hoc while `Config/Signing.xcconfig` applied only to Debug, and `ADR-CLARIFY-2026-11-25-003` gated `ClarifyHelperService.requiresDeveloperID` on `#if DEBUG`. On 2026-11-26 the owner asked to share the personal-team Apple Development signing setup already used in `switchboard` and `nookbar` (`Config/Local.xcconfig`). With target-level `CODE_SIGN_IDENTITY = "-"` and `DEVELOPMENT_TEAM = ""` in `Clarify.xcodeproj` and `#if DEBUG` in `ClarifyHelperService`, Release builds ignored `Config/Local.xcconfig` and any Apple Development Release build would reject its own XPC connection because Apple Development certificates carry Apple CA and `subject.OU` Team ID without Developer ID OIDs (`1.2.840.113635.100.6.2.6` / `1.2.840.113635.100.6.1.13`). This record supersedes `ADR-CLARIFY-2026-11-25-003` whole, restating every helper, Stage-to-Trash, Settings, Junk Sweep and Upkeep rule while aligning signing and XPC verification across Debug and Release.

## Decision

- Attach `Config/Signing.xcconfig` as `baseConfigurationReference` on all four target configurations (`Clarify` Debug/Release and `ClarifyHelper` Debug/Release) in `Clarify.xcodeproj`, removing target-level `CODE_SIGN_IDENTITY` and `DEVELOPMENT_TEAM` overrides while keeping `ENABLE_HARDENED_RUNTIME = YES` on both Release target configurations.
- Sync the uncommitted `Config/Local.xcconfig` (`CODE_SIGN_IDENTITY = Apple Development` and `DEVELOPMENT_TEAM = <team ID>`, gitignored) on the owner's Mac without exposing the Team ID or email in tracked files, logs or chat.
- Remove any stale embedded `Contents/MacOS/com.lucasvu-labs.clarify.helper` at the start of `make release` so Xcode always re-copies and seals the helper with the current identity, and add `make sign-check` (`CONFIG=Debug` or `CONFIG=Release`) to verify matching signatures, Hardened Runtime, universal `arm64 x86_64` slices and team presence without printing PII.
- Replace `#if DEBUG` in `ClarifyHelperService.requiresDeveloperID` with `SigningIdentity.currentHasDeveloperID()` (`SecStaticCodeCheckValidity` against the two Developer ID OIDs with `kSecCSDoNotValidateResources`), so Apple Development builds pin by Apple CA + identifier + `subject.OU` Team ID in both Debug and Release, Developer ID Application builds automatically require both Developer ID OIDs, and unsigned/ad-hoc builds continue to fail closed.

## Rejected alternatives

- Committing `DEVELOPMENT_TEAM` in `Clarify.xcodeproj` or `Config/Signing.xcconfig`: exposes the owner's Team ID in git and breaks ad-hoc builds on machines without the certificate.
- Keeping Release ad hoc or keeping `#if DEBUG` on `ClarifyHelperService.requiresDeveloperID`: Release builds lose TCC and `SMAppService` grants on rebuild, cannot share Debug's designated requirement, and reject Apple Development XPC connections in Release.
- Querying Keychain from `Makefile` (`security find-identity`): reads Keychain, which agents must never run, and hides signing settings from Xcode.

## Consequences

- On the owner's Mac, Debug and Release builds of `Clarify.app` and `com.lucasvu-labs.clarify.helper` carry the same Apple Development team signature and designated requirement, preserving Full Disk Access, Automation, App Management and `SMAppService` helper registration across rebuilds.
- Clones or CI runners without `Config/Local.xcconfig` continue to build ad hoc and fall back automatically to `AdministratorShell`; `make sign-check CONFIG=Release` fails explicitly when a Release build lacks a team signature.
- Supersedes `ADR-CLARIFY-2026-11-25-003` whole and replaces the ad-hoc Release signing clause of `ADR-CLARIFY-2026-10-25-001`.

## Confirmation

`ClarifyHelperInterfaceTests`, `PrivilegedHelperClientTests`, `make -C app check`, `make -C app build && make -C app sign-check`, and `make -C app release && make -C app sign-check CONFIG=Release`.

## Revisit when

The owner provisions a paid Developer ID Application certificate and notarization pipeline for public distribution outside this Mac (`SigningIdentity.currentHasDeveloperID()` already activates Developer ID OID pinning automatically once signed with that certificate).
