---
id: ADR-CLARIFY-2026-12-01-002
status: accepted
date: 2026-12-01
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyData/FileSystem/AppThinner.swift", "ClarifyKit/Sources/ClarifyData/Scanners/JunkScanner.swift", "docs/architecture.md", "docs/specs/clarify-v1.md", ".agents/review/security.md"]
supersedes: []
superseded-by:
refs: ["owner option card 2026-12-01: 'Thử ditto trước (khuyên dùng)'", ADR-CLARIFY-2026-11-30-001, ADR-CLARIFY-2026-10-29-003, ADR-CLARIFY-2026-10-30-008, SPEC-CLARIFY-2026-12-01-006, SPEC-CLARIFY-2026-12-01-008]
---

# Extra Binaries lists nothing on a Mac whose ditto cannot cut

## Rule

- Before the junk scan lists the user's apps under Universal Binaries (Extra Binaries in Junk Sweep, and in Checkup), it asks this Mac's copy step once whether it cuts.
  - It copies `/usr/bin/update_dyld_shared_cache`, else `/usr/bin/true`, whichever first carries both this Mac's code and another processor's, into an app of its own in a temporary folder.
  - It makes that app's copy with `ditto --arch` and checks it as Clean makes and checks an app's copy, then removes the folder and the copy.
  - It asks only after it read the apps, only when it found one to list, and not once the scan was stopped.
- When that copy keeps another processor's code, or the copy step fails, as when its folder cannot be made or ditto cannot start, the scan lists no app, as Clean's copy step would fail as well. The card shows 0 KB with no note, as Apps lists no leftover when Spotlight cannot list the apps (ADR-CLARIFY-2026-10-30-008).
- When no such program carries both processors' code, or the probe's app cannot be made, the scan lists the apps as before. Each Clean still keeps only a copy that holds this Mac's code alone (SPEC-CLARIFY-2026-12-01-006).
- Clarify keeps `ditto --arch` for the cut. Everything else in ADR-CLARIFY-2026-11-30-001 stands, its Universal Binaries scan included on a Mac whose ditto cuts.

## Context

- On GitHub's `xcode-27-arm64` runner (macOS 27.0.1, a VM), `ditto --arch arm64 --arch arm64e` exits 0, says nothing and keeps every slice. It did so for `/usr/bin/true`, for a program of an x86_64 and an arm64e slice, and for `/usr/bin/update_dyld_shared_cache`, which has an x86_64 and a plain arm64 slice. CI run 46630612123 logged `exit 0, said "", copy holds cpu 16777223 subtype 3: 22752 bytes, cpu 16777228 subtype 0: 35040 bytes`.
- The owner's Mac (macOS 27.2.1) cuts the same program.
- Since SPEC-CLARIFY-2026-12-01-006, Clean refuses a copy that still holds another processor's code. On a Mac like the runner, every Extra Binaries row therefore ended "Clarify could not cut this app, so it stays as it was.", while the scan still counted that code as space to free.
- No public report says whether real Macs on macOS 27.0.x behave like the runner. Apple's macOS 27.2 notes and the Xcode 27 and 27.1 notes say nothing of ditto. `man ditto` says `--arch` thins universal binaries, and that ditto returns 0 when everything is copied.

## Decision

On 2026-12-01 the owner chose "Thử ditto trước (khuyên dùng)" (ask ditto first) on an option card. The scan asks this Mac's ditto once, on a copy of a system program, and lists no Extra Binaries when it cannot cut; with no program to ask with, it lists as before.

This record applies ADR-CLARIFY-2026-10-29-003, under which a scan lists only what Clarify can act on, to the Universal Binaries scan of ADR-CLARIFY-2026-11-30-001.

## Rejected alternatives

- **Clarify cuts the Mach-O slices itself, in place of `ditto --arch`.** It would work on every Mac, but Clarify's own code would write the user's apps' code in place of a tool macOS ships.
- **Leave it as it was.** The scan would keep listing space that no Clean can free.

## Consequences

- On a Mac whose ditto cuts, a scan lists what it listed before, after one ditto run on a program of 84 KB, which took under 10 ms on the owner's Mac.
- On a Mac whose ditto does not cut, Extra Binaries stays empty, and nothing says why.
- On a macOS whose programs carry no other processor's code, the scan cannot ask and lists as before. Clean's copy check then still refuses each copy that keeps the other code.
- `.agents/review/security.md` lists the scan's ditto run and the temporary folder it removes.

## Confirmation

`AdministratorShellTests` (the probe, on stand-ins for ditto and on this Mac's own ditto), `JunkScannerTests`, `JunkCleanupTests`, `make -C app check`.
