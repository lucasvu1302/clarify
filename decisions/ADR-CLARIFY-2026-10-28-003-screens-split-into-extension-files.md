---
id: ADR-CLARIFY-2026-10-28-003
status: accepted
date: 2026-10-28
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyPresentation/Features/**", "ClarifyKit/Sources/ClarifyPresentation/Settings/**", "ClarifyKit/Sources/ClarifyPresentation/MenuBar/**"]
supersedes: []
superseded-by:
refs: ["owner option card 2026-10-28: extension files, and the small shared helpers left out with a note", "owner option card 2026-10-28, later: the menu bar panel's model and actions as planned, and rows 46–49 in full", "refactor plan rows 40–49 (stages as views over root state)", ADR-CLARIFY-2026-10-26-001]
---

# A large screen splits into extension files over its own state, not into views with bindings

## Rule

Split a screen that has grown too long into `<Screen>+<Part>.swift` files that extend it, one per stage or part. Keep its state, its initializers, its switch of stages and its actions in `<Screen>.swift`, and leave the view tree as it is. Members the parts share are internal, not private.

## Context

Phase 4 of the 2026-10-27 refactor plan split each large screen (Security 2,504 lines, Apps 1,983, then File Review, Storage Map, Live Monitor, the menu bar panel and Settings) into views that take bindings and closures, all state kept in the root. The first split, Security's, was done as extension files instead: the stages moved verbatim, every capture stayed byte for byte the same, and the members lost `private` so the files could reach them. The reviewer asked for the owner's word, since the shape would carry over to every later screen. On 2026-10-28 the owner chose the extension files, and chose to leave out the plan's small shared helpers (sidebar pills, Select menus, popovers and the like), each shared by a few sites that differ in a few values, with a note for each.

Later that day, with the menu bar panel split into extension files, a second option card asked about the plan items that go beyond splitting files. For the menu bar panel the owner chose the plan's MB-8 and MB-11: its telemetry moves into an observable model, so a refresh redraws only the parts whose numbers changed, and its window and process actions are injected, so tests can record them. For the rows after it, the owner chose to do every item as the plan wrote it: Settings' scanning and policy tables and its one modal presenter (row 46), Persistence's auditor types (row 48), and the rest of rows 46–49.

## Decision

- A screen's parts move into `extension <Screen>` files beside it, named `<Screen>+<Part>.swift`. The root file keeps the stored state, the initializers, `body`'s switch of stages and the actions.
- Members the parts use lose `private`. They stay internal to `ClarifyPresentation`; nothing becomes public.
- A part moves verbatim. Within the same change a part may switch to the shared views (`Components/ManagerChrome.swift`, `Components/BentoChrome.swift`) where a capture proves the drawing unchanged.
- The small helpers the plan lists, each shared by a few sites with a few differing values, are left out, with a line in the plan's notes for each.
- A plan row that moves state into a child view for performance, such as reading hover where it is used, is not a split for readability; this record does not stop it. The menu bar panel is one: its parts are views nested in it that read its telemetry model and take its actions as closures, and its own state is private again.
- Rows 46–49 of the plan are done in full, small helpers included; a screen's parts there still split into extension files.

## Rejected alternatives

- Views with bindings and closures for each stage, as the plan wrote: better encapsulation, but each screen threads twenty or more bindings and changes where SwiftUI draws boundaries, which takes hours a screen and risks changing behavior the captures cannot see, such as animations and focus.
- Keeping the large files: the shared views alone leave files of a thousand lines or more.

## Consequences

- A screen's state and builders are visible to the rest of `ClarifyPresentation`; code outside the screen must not use them.
- The view tree, and so the drawing, the animations and the hit testing, stay as they were; a split is proven by a moved-code diff and byte-equal captures.
- The duplication the small helpers would have removed stays.

## Confirmation

The refactor's review of each batch: the moved-code diff, the captures before and after, and `make check`.

## Revisit when

A screen needs its parts tested on their own, or the module grows another feature that could reach a screen's internals by mistake; then that screen's parts become views with explicit inputs.
