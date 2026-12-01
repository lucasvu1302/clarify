---
id: ADR-CLARIFY-2026-11-30-005
status: accepted
date: 2026-11-30
decision-makers: [owner]
scope: [".github/**", ".xcode-version", "Makefile", "scripts/package-release.sh", "scripts/check-dist-app.sh", "scripts/publish-release.sh", "scripts/release_notes.py", "scripts/check_release_scripts.py", "scripts/dmg_adhoc_sign.sh", ".agents/skills/release/SKILL.md", "README.md", "docs/development.md", "SECURITY.md"]
supersedes: []
superseded-by:
refs: ["owner option card 2026-11-30: 'CI + Release từ tag như nookbar (Recommended)'", "owner option card 2026-11-30: 'Đổi tên ở task riêng (Recommended)'", SPEC-CLARIFY-2026-11-30-007, ADR-CLARIFY-2026-10-24-001, ADR-CLARIFY-2026-10-25-001, ADR-CLARIFY-2026-11-30-001, ADR-FURL-2026-11-30-001]
---

# GitHub builds Clarify's release files from each tag, signed ad hoc and not notarized until a Developer ID exists

## Rule

Release Clarify from a pushed `vX.Y.Z` tag through the Release workflow: one universal app signed ad hoc with the Hardened Runtime and no team, packed as `Clarify_X.Y.Z_universal.dmg` and `.zip` with `SHA256SUMS.txt` on the tag's GitHub release, built with the Xcode that `.xcode-version` names, the same that CI uses for `make check` on every push and pull request to `develop` and `main`. No certificate, team ID or identity reaches GitHub. No tag is pushed before Clarify's names are its own (ADR-CLARIFY-2026-10-25-001).

## Context

ADR-CLARIFY-2026-10-24-001 ships Clarify signed with Developer ID and notarized. The owner has no Developer ID, and ADR-CLARIFY-2026-11-30-001 already ships the disk image of `make dmg` ad hoc. On 2026-11-30 the owner chose, for the open-source release, CI and a Release workflow from tags as nookbar has them (ADR-FURL-2026-11-30-001). GitHub's macOS runners cost nothing for a public repository, and GitHub's `xcode-27` image holds the Xcode the owner builds with.

Clarify's Release configuration is universal by rule, so one build serves Apple silicon and Intel Macs where nookbar builds three. An ad hoc app has no team, so `ClarifyHelper` fails closed for it and Clarify asks for an administrator's password for each step that needs root (ADR-CLARIFY-2026-11-30-001).

## Decision

- `.github/workflows/ci.yml` runs `make xcode-check`, then `make check` on GitHub's `xcode-27` runner for every push and pull request to `develop` and `main`, read-only and without persisted credentials. Lint checks the doc comments of every commit the event brings: a pull request's against its base, a push's against the commit before it.
- `.xcode-version` names the Xcode version; `make xcode-check` stops `make lint` and `make test` on any other one, so CI and the owner's Mac check with the same swift-format, compiler and SDK. Changing Xcode is a change to that file and the runner label together.
- `.github/workflows/release.yml` runs for a pushed tag, or by hand for an earlier one. It checks the tag, selects the Xcode, and runs `scripts/package-release.sh`, which stops before the build when the app target names another version, builds the universal Release app with `CODE_SIGN_IDENTITY=-` and `DEVELOPMENT_TEAM=` through `scripts/run_redacted.sh`, re-signs a copy with `scripts/dmg_adhoc_sign.sh`, checks it with `scripts/check-dist-app.sh`, packs and re-checks the disk image and zip, and writes `SHA256SUMS.txt`. `scripts/publish-release.sh` then checks the files against the checksums before it asks GitHub anything, and makes the release from the tag's CHANGELOG section with a Download section on top (`scripts/release_notes.py`), or replaces the files and that section of a release that exists. Only that job may write the repository's contents.
- `make dist` builds the same files on a Mac; `make release-scripts-check`, part of `make check`, checks the scripts with a stand-in for `gh`, the app check on small signed bundles, the workflows and the README's install section and links.
- `.github/dependabot.yml` keeps the SHA-pinned actions current, weekly and after a three-day cooldown.
- The README's Install section and the release notes say the builds are signed ad hoc and not notarized, how to open one the first time, how to check a download against `SHA256SUMS.txt`, and that root steps ask for an administrator's password.

## Rejected alternatives

- Three archives per tag, arm64, x86_64 and universal, as nookbar builds: Clarify's Release is universal by rule, and three builds take three times as long for files that differ only in size.
- Release files built and uploaded by hand with `make dmg`: the owner chose a workflow (option card), and a build from a clean runner shows what the tag holds.
- Notarized builds: they need a Developer ID, which the owner does not have; ADR-CLARIFY-2026-10-24-001 still asks for one before Clarify is distributed with a team.
- A team-signed build on GitHub: a certificate or team ID would have to reach GitHub's secrets, which ADR-CLARIFY-2026-11-30-001 and this record keep out.

## Consequences

- ADR-CLARIFY-2026-10-24-001's Developer ID and notarization clause no longer holds for the files on GitHub Releases until a Developer ID exists; its other rules stay.
- macOS blocks a downloaded build the first time it opens, and asks for Full Disk Access and other grants again after every update, since each ad hoc build has a new signature. The README explains both.
- CI and releases depend on GitHub's `xcode-27` image holding the version `.xcode-version` names.

## Confirmation

`make release-scripts-check` passes, `make dist VERSION=<version>` builds and checks the files on a Mac, and `make dist` with another version stops before the build. Once public, a pushed tag's release holds exactly the disk image, the zip and `SHA256SUMS.txt`, and `shasum -a 256 -c SHA256SUMS.txt` passes.

## Revisit when

The owner has a Developer ID, the repository needs builds per architecture, or GitHub's runners no longer hold the Xcode Clarify builds with.
