# Review contract: Clarify's additions

The kit's review contract owns the procedure (the Review Packet, the lookups, the gate, the delta rounds and the coverage ledger). This file adds what a Clarify review checks; `AGENTS.md` decides when the independent review runs and keeps its delta rounds at two:
- The main thread self-reviews every task that changed files, in proportion to its tier, before it reports.
- `code-reviewer` follows the kit's contract with these additions for a V3 change, a plan whose code reaches V3, or an explicit request. Antigravity has no reviewer role, so there the self-review stands in, and the report never claims an independent review ran.

## What to review against
- The request and, for planned work, the approved plan with one row per deliverable.
- `AGENTS.md`: safety, the layers, the toolchain, the coding rules and the verification tiers.
- `DECISIONS.md` and the records in `decisions/`: every decision in scope. A change that contradicts one without the owner's word is a finding.
- `docs/architecture.md`: the module table and the dependency rule, the composition root, the ports, the Presentation boundary and the actions that touch the Mac.
- `.agents/review/security.md` when the change touches file removal, privileged or maintenance commands, another process the app starts, asking another app to quit, permission probes, `SafetyExclusionPolicy`, settings keys, entitlements, `Package.swift`, the Xcode project, scripts, or the agent config and guard.
- The existing pattern the change should follow, named in the reuse decision.
- `CHANGELOG.md`: a change a user can see has its line under Unreleased, in the right group, worded for users. A missing line is a finding.
- `Clarify/Localizable.xcstrings` (ADR-CLARIFY-2026-10-26-004): new interface text has its Vietnamese, the English equals the key, text kept in a `String` shows its `translated` value, and no name of a file, folder, app, volume or process goes through the catalog. A string shown untranslated, or a name translated, is a finding.

## Two passes
1. **Fit.** For planned work, mark each deliverable `DONE`, `CHANGED` (a deviation the owner approved), `MISSING` or `UNVERIFIED` (no fresh evidence). Then check:
   - scope: nothing the request did not ask for, nothing dropped;
   - reuse: no new dependency, replaced type or parallel abstraction without the owner's approval, and no duplicate, speculative or dead code;
   - placement: models, ports, use cases and policies in Domain, on Foundation only; platform access in a Data adapter behind a port; views in Presentation, which imports Domain only and stays inside its boundary; wiring only in `ClarifyRuntime` and `ClarifyDependencies`; the app target thin;
   - names by layer role, with no stray `Clarify` prefix;
   - docs: `README.md`, `docs/behavior.md`, `docs/development.md`, `docs/architecture.md`, `DECISIONS.md` and new records where the change calls for them.
2. **Behavior.** Trace each changed path from its input to its effect. For a removal: the selection, the exclusion check, the Trash, what happens to a path outside its folder or behind a symlink, and the result the user sees. For a scan: the folder walked, how unreadable and missing stay apart from empty, the permission it needs and what it does without it. For a command: the fixed executable and arguments, what triggers it, its exit status and what the user sees. Then the ways it goes wrong:
   - a permission not granted (Full Disk Access, Automation, App Management), or lost after an ad hoc rebuild;
   - an unreadable, missing, huge or changing folder during a scan;
   - a second run, which must change nothing it should not;
   - cancellation, and a scan or command that overtakes another;
   - Swift 6 concurrency: `Sendable` values, main-actor state, `nonisolated` and `@concurrent` code running off the main actor, actor reentrancy, timers on the main run loop, `deinit`;
   - a test, preview or snapshot that would touch real data, raise a permission prompt or run a real command.

For every candidate finding, confirm the condition that reaches it, the code that controls it and the consequence. Group findings that share one root cause, and leave style preferences out.

## Tests as evidence
- Ask whether a test would fail if the change were wrong: the exclusion check removed, a path allowed out of its folder, the Presentation boundary crossed, an adapter missing from the wiring. A missing test is a finding when that behavior is in scope.
- Tests use the fakes in `ClarifyTestSupport` and temporary folders, never the owner's folders, and assert outcomes (the report, files on disk, what the view shows), not call order.
- The evidence comes from the final state of the code and matches the tier. A broader check skipped by the tier rules is not a finding; a required check that did not run is.

## Coverage
An independent review, and a self-review of V3 work on a host without a reviewer, ends with one line per group: `CHECKED` with the path, symbol or test that shows it, `N/A` with the reason, or `UNKNOWN` with the evidence that is missing. A group name alone proves nothing.
- Request, plan, decisions and reuse.
- Safety and security (`security.md`).
- Layers and the Presentation boundary.
- Concurrency and lifecycle.
- Docs and changelog.
- Verification: the tier fits, the tests prove the behavior, zero warnings, snapshots when the interface changed.

A self-review below V3 covers only the risks the change triggers, one line each in the report. A typo fix does not get seven `N/A` lines.

## Gate
- One gate first: `PASS`, `PASS_WITH_NOTES` (non-blocking P3 notes only) or `BLOCK`.
- At most 12 findings, P0 to P3, each with file and line, evidence, impact and the smallest safe fix.
- `BLOCK` for any safety, security, data-loss, port-fidelity, correctness or concurrency issue, unjustified scope, a `MISSING` deliverable, an `UNVERIFIED` one without a recorded outside blocker, or a required check that did not run. Missing evidence for one of these blocks the claim as well; call it a gap, not a proven bug.

## Follow-ups
- On `BLOCK`, the main thread fixes the accepted findings, reruns the checks and sends the same reviewer only the resolved findings and the delta. The reviewer blocks again only for what the fixes left open or introduced. After two delta rounds, the owner decides.
- A finding is resolved when the delta and fresh evidence show it, not when the author says so.
- After `PASS`, a later change that touches a V3 area goes to the same reviewer as a delta. Any other later change gets a self-review, and the report calls it self-verified after the gate.
