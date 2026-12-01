# Developing Clarify

Clarify is structured around Clean Architecture in `ClarifyKit` ([ADR-CLARIFY-2026-10-25-001](../decisions/ADR-CLARIFY-2026-10-25-001-port-prototype-into-clean-architecture.md), [ADR-CLARIFY-2026-10-26-006](../decisions/ADR-CLARIFY-2026-10-26-006-retire-prototype-and-parity-gate.md)). Inside the `clarify` multi-repo workspace, this repository (`app/`) holds the native macOS app (`Clarify` and `ClarifyHelper`) alongside the independent `web/` landing page repository ([ADR-CLARIFY-2026-11-25-001](../decisions/ADR-CLARIFY-2026-11-25-001-multi-repo-workspace-with-landing-page.md)).

You need Xcode 27.1 on macOS 26; the app runs on macOS 26.0 and later. Open `Clarify.xcodeproj` and run the **Clarify** scheme, or run `make run`. An ad hoc build gets a new signature each time, so macOS asks again for permissions such as Full Disk Access after every rebuild, unless you sign your builds as "Signing local builds" below explains.

To try changes while you make them, run `make watch` in Terminal instead of running the scheme. Each time you save a file the app is built from, it builds the app again and reopens it. If the build fails, the last build keeps running. The terminal shows the errors macOS and SwiftUI report for the app, and the path of the crash report if it crashes. Ctrl-C stops the app and the watch. Xcode's previews (`Clarify/Debug/Previews.swift`) redraw a screen without running the app.

## Languages

Clarify speaks English and Vietnamese ([ADR-CLARIFY-2026-10-26-004](../decisions/ADR-CLARIFY-2026-10-26-004-english-and-vietnamese-from-the-app-catalog.md)). It follows the language macOS gives it, or the one picked in Settings › General › Language, which takes effect when Clarify opens again. `Clarify/Localizable.xcstrings` holds every interface string with its Vietnamese, and `Clarify/InfoPlist.xcstrings` the permission prompts. Numbers follow the region set in macOS.

When you add or change interface text, run `make strings` to add the new strings to the catalog, then give each one its Vietnamese; `make strings-check` (part of `make check`) fails until every string has one, and until you delete the keys `make strings` marks stale because the code no longer has them. Every key in the catalog is manual, so building in Xcode, which syncs the catalog with the strings it extracts, leaves the file as it is. `APP_LANGUAGE=vi make run` opens the app in Vietnamese for that launch only, `make snapshots-vi` draws the screens in Vietnamese, and `make strings-review` lists every string with its Vietnamese by file, to read the translations.

## Signing local builds

`Config/Signing.xcconfig` signs both `Clarify` and `ClarifyHelper` in Debug (`make build`, `make run`, `make watch`, `make test` and ⌘R) and in Release (`make release`): ad hoc unless the uncommitted `Config/Local.xcconfig` names an Apple signing identity and team ID of this Mac ([ADR-CLARIFY-2026-11-30-001](../decisions/ADR-CLARIFY-2026-11-30-001-helper-serves-trusted-administrators.md)):

```
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = <the team ID>
```

Keep your personal Team ID and email inside `Config/Local.xcconfig` only — never commit them to git. Signed with the same Apple Development team across Debug and Release, both `Clarify.app` and `com.lucasvu-labs.clarify.helper` keep a stable designated requirement, so Full Disk Access, Automation, App Management and `SMAppService` Background Helper approvals survive rebuilds and are shared between Debug and Release, while XPC mutual team verification works out of the box (and automatically upgrades to Developer ID OID pinning when signed with a `Developer ID Application` certificate). Debug builds turn the Hardened Runtime off, as `switchboard` and `nookbar` do, while Release builds keep Hardened Runtime enabled and build universal `arm64 x86_64` binaries; clones without `Config/Local.xcconfig` build ad hoc and fall back to `AdministratorShell`. Run `make sign-check` or `make sign-check CONFIG=Release` to verify both signatures without printing personal identity details.

## Commands

`Clarify.xcodeproj` builds a thin app target, `Clarify/` (entry point, app delegate, Info.plist, entitlements and icon), on the local package `ClarifyKit/`, which has one module per Clean Architecture layer: `ClarifyDomain` for the models, the ports and the Checkup use case, `ClarifyData` for the macOS adapters behind the ports, `ClarifyPresentation` for the SwiftUI and AppKit screens and `ClarifyComposition` for the wiring between them, next to the `ClarifySnapshots` tool and the tests in `ClarifyKit/Tests/`. [architecture.md](architecture.md) explains the layers and module boundaries.

| Command | What it does |
| :--- | :--- |
| `make build` | Builds the app (Debug) through the `Clarify` scheme |
| `make release` | Builds the universal Release app |
| `make sign-check` | Verifies `Clarify.app` and `com.lucasvu-labs.clarify.helper` signatures without printing PII (`CONFIG=Release` also checks Hardened Runtime, no `get-task-allow`, universal `arm64 x86_64` slices and team signing) |
| `make run` | Builds the app and opens it; `APP_LANGUAGE=vi make run` opens it in Vietnamese |
| `make watch` | Builds and reopens the app each time you save, with its errors and crashes in the terminal, until Ctrl-C |
| `make dmg` | Packs an ad hoc re-signed copy of the Release app into a disk image to drag to Applications (`scripts/dmg_adhoc_sign.sh`); in that copy the helper is unavailable, so root steps ask for an administrator's password |
| `make dist` | Builds the files of a GitHub release as the Release workflow does, in a new folder of `build/dist`: the universal Release app signed ad hoc, checked by `scripts/check-dist-app.sh`, packed as `Clarify_<version>_universal.dmg` and `.zip` with `SHA256SUMS.txt`; `VERSION=X.Y.Z` stops it when the app carries another version |
| `make xcode-check` | Checks that Xcode is the version `.xcode-version` names, the one CI runs; `make lint` and `make test` run it first |
| `make test` | Runs the tests through the `Clarify` scheme |
| `make package-test` | Runs the `ClarifyKit` tests with SwiftPM alone |
| `make lint` | `swift-format lint --strict` across all Swift sources in `Clarify/`, `ClarifyHelper/` and `ClarifyKit/`, and `scripts/check_doc_comments.py`: no change puts a declaration between a doc comment and the declaration it describes (the uncommitted changes, or the last commit on a clean tree; `LINT_BASE=develop` checks a whole branch) |
| `make format` | Formats all Swift sources in `Clarify/`, `ClarifyHelper/` and `ClarifyKit/` in place |
| `make snapshots` | Builds the Debug app if anything changed, then renders the 24 UI scenes into `build/snapshots/en/`; windows and a status item open briefly |
| `make snapshots-vi` | Builds the Debug app if anything changed, then renders the 24 UI scenes in Vietnamese into `build/snapshots/vi/` |
| `make showcase-videos` | Builds `ClarifySnapshots.app`, renders 22 Retina `1600x900` 30 FPS `.mp4` clips plus 22 PNG posters (`en` and `vi`) offscreen, checks each clip with AVFoundation, and copies them into `../web/public/videos/` (or a folder given as its argument or `OUTPUT_DIR`) only once every clip passes; it needs nothing beyond Xcode and macOS |
| `make strings` | Adds the interface strings the code gained to `Clarify/Localizable.xcstrings` and marks stale those it lost; translate the new ones and delete the stale ones after |
| `make strings-check` | Checks that the catalogs match the code and have Vietnamese for every string |
| `make strings-review` | Lists every interface string with its Vietnamese, by file, in `build/strings/review.md` |
| `make release-scripts-check` | Checks the release scripts with a stand-in for `gh`, the app check on small signed bundles, the workflows, and the README's sections and links, without a build |
| `make ai-config-check` | Checks the agent config and runs the guard's tests |
| `make check` | Runs `lint`, `test`, `strings-check`, `release-scripts-check` and `ai-config-check` |
| `make clean` | Removes the build output |

The tests that host views (`HostedViewTests` in `ClarifyPresentationTests` and the suites that extend it) see Reduce motion off unless a test turns it on (`.reduceMotion(true)`), and draw at 2 pixels a point. GitHub's macOS runners turn Reduce motion on and have a 1x display, so a test that left either to the Mac read other pixels and motions on CI than on a Retina Mac. A test that reads Reduce motion belongs in that suite, which runs its tests one at a time.

## Releasing

Releases follow [ADR-CLARIFY-2026-11-30-005](../decisions/ADR-CLARIFY-2026-11-30-005-github-releases-ship-ad-hoc-builds-from-tags.md) and the steps of `.agents/skills/release/SKILL.md`:

1. Set the app target's `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, and rename `## [Unreleased]` in `CHANGELOG.md` to the version and date, in a commit of its own on `develop`, then merge it into `main`.
2. Run `make dist VERSION=X.Y.Z` to build and check the files on your Mac as GitHub will.
3. Tag the commit `vX.Y.Z` and push the tag. The Release workflow (`.github/workflows/release.yml`) builds the universal app with the Xcode `.xcode-version` names, signs it ad hoc, checks it, and attaches `Clarify_X.Y.Z_universal.dmg`, `Clarify_X.Y.Z_universal.zip` and `SHA256SUMS.txt` to the tag's release, made from the tag's CHANGELOG section with a Download section on top. Run workflow builds an earlier tag the same way.

The files are signed ad hoc and not notarized until a Developer ID exists, so no certificate, team ID or identity ever reaches GitHub. CI (`.github/workflows/ci.yml`) runs `make check` on every push and pull request to `develop` and `main`, and Dependabot keeps the workflows' pinned actions current.

## Contributing

[CONTRIBUTING.md](../CONTRIBUTING.md) explains how to report a bug, suggest a feature or send a pull request; everyone who takes part follows the [Code of Conduct](../CODE_OF_CONDUCT.md), and security problems go to the private report form in [SECURITY.md](../SECURITY.md).
