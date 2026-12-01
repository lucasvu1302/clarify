---
name: swift-feature
description: Implement or fix Clarify behavior in ClarifyKit (Domain, Data, Presentation, Composition, the snapshot tool, the tests) or the Clarify app target, keeping the layer rules, the parity seams, the tests and the docs in step. Use for any change in ClarifyKit/ or Clarify/, ported code included.
---

# Swift feature

`AGENTS.md` owns the safety rules, the port rules, the verification tiers and the review gate. This skill is the working order for a code change.

## Steps
1. Read the records in `DECISIONS.md` that apply, then `docs/architecture.md` for the owning module, port and wiring. A plan-first request, or a broad or unclear change, goes through `planning-workflow`; a bug starts with `root-cause-debugging`.
2. Find where the code lives:
   - Ported code: `scripts/parity/port-map.json` says which files the port map owns and where each prototype type went. Those files change only through a seam (step 5).
   - Hand-written code: the ports (`ClarifyDomain/Ports/`), the adapters (`ClarifyData`), `ClarifyDependencies` (`ClarifyPresentation/Shell/`), `ClarifyRuntime` (`ClarifyComposition`), the previews, the tests and the tools. Some hand-written files carry prototype code as embeds (`CloudDriveScanner`, `SystemPermissionProbe`, `MacStatusWaveStrands`): keep those blocks word for word.
3. Start from the closest existing piece and name it in your reuse decision: a port and its adapter for platform access, `CheckupUseCase` for orchestration, `SafetyExclusionPolicy` for what must never be cleaned, `SettingsStore` behind `SettingsRepository` for settings, `DesignSystem/` and `Components/` for the look, and the fakes in `ClarifyTestSupport` for tests.
4. Before writing code, check the change against `AGENTS.md` "Safety": anything that deletes or moves the owner's files, runs a privileged or maintenance command, probes or changes a permission, or would make a test touch real folders goes to the owner first.
5. Put each piece in its layer:
   - Domain: models, ports, use cases and policies; Foundation only, `Sendable` values.
   - Data: the macOS adapter behind a port. File reads and walks, processes, AppleScript, TCC, sqlite, xattr and Mach calls live only here.
   - Presentation: views and state objects, on the main actor by default. They take engines as `any <Port>` from `ClarifyDependencies`, and never create an adapter or call the APIs Data owns.
   - Composition: a new adapter gets its live instance in `ClarifyRuntime.live()` and a `ClarifyDependencies` factory that returns a new instance per call.
   - The app target stays thin.
   For a file the port map owns, write the change as a seam in `scripts/parity/seams.json` (`python3 scripts/parity/parity.py stage` shows the text a seam applies to), run `python3 scripts/parity/parity.py sync`, then `make parity`. A seam that changes behavior needs the owner's word and says why. Never edit `docs/reference/`.
   Interface text: write it in English, the prototype's text in ported code, and never pass `bundle: .module`. Text kept in a `String` shows its `translated` value; a sentence composed in code comes from `String(localized:)`; names of files, folders, apps, volumes and processes go through neither. Run `make strings`, then give every new key its Vietnamese in `Clarify/Localizable.xcstrings` and delete the keys it marks stale; keep every key `manual` (ADR-CLARIFY-2026-10-26-004).
6. Concurrency: keep code on the actor it ran on, with only the annotations `docs/architecture.md` allows (`nonisolated`, `@concurrent`, `nonisolated(unsafe)` for what `deinit` reads, `@preconcurrency import`, `MainActor.assumeIsolated` in timers on the main run loop). A warning is a build error: fix the cause, never hide it behind a broader annotation.
7. Write Swift Testing tests in `ClarifyDomainTests`, `ClarifyDataTests` or `ClarifyPresentationTests`, with the fakes in `ClarifyTestSupport` and temporary folders: never the owner's real folders, a privileged command, `osascript` or a permission probe. Write them so they catch a wrong change:
   - Write the test first when the behavior can be tested, and see it fail because the behavior is missing, not because of a compile error or a missing fixture.
   - Test through the smallest public piece (the use case, the adapter, the screen built with fakes) and assert outcomes: the report, the files in the temporary folder, what the view shows. Leave private helpers and call order alone.
   - Write expected values as literals or fixtures; never compute them with the code under test.
   - For each safety check the change touches (the exclusion policy, a path that must stay inside its folder, the Presentation boundary scan), ask whether a test would fail if the check were removed or its boundary flipped. If none would, add one.
   - Wait for a condition with a bounded poll, not a fixed sleep. No branching inside a test, and no test without an assertion. Remove every UserDefaults key a test writes.
   - Never weaken an assertion, delete a test or change an expected value to make a test pass.
8. Verify by tier:
   - `swift test --package-path ClarifyKit --filter <Suite>` while iterating, then `make format` and a final `make check` (lint, the scheme's tests, parity, the String Catalog and the agent config).
   - `make snapshots-vi` when interface text changed: read the Vietnamese screens for text cut off or wrapped where the English was not; shorten the translation, and ask the owner before any layout change.
   - `make build` with zero warnings when several files or the app changed, `make release` for V3, and `make snapshots` when the interface changed: read the comparison and explain or fix every scene above the threshold.
   - `make run` opens the app for a look; never press an action that touches the Mac.
9. Update `README.md`, `docs/behavior.md` and `docs/architecture.md` where behavior or structure changed, add a line under `## [Unreleased]` in `CHANGELOG.md` for every change a user can see, and record a new owner decision as a record in `decisions/` indexed in `DECISIONS.md`.
10. Review with the kit's review contract and Clarify's additions in `.agents/review/contract.md`: a self-review in proportion to the tier, adding `.agents/review/security.md` when the additions call for it. For V3, also send the Review Packet to `code-reviewer` once; fix what it raises, then send only the delta back to the same reviewer.
11. Report in chat, in Vietnamese: what changed, the commands and their results, the review result, what was skipped and the remaining risk. Commit, push or release only on the owner's word.
