---
id: ADR-CLARIFY-2026-10-26-001
status: accepted
date: 2026-10-26
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyPresentation/**", "Clarify/**", "scripts/parity/seams.json"]
supersedes: []
superseded-by:
refs: ["owner message 2026-10-26 while scrolling Quick Tools still stuttered: 'hoặc là viết lại cũng được miễn là UI UX giữ nguyên cho anh' (a rewrite is fine as long as the UI and UX stay the same)", "owner messages 2026-10-25 and 2026-10-26 about the tools page lagging: 'nâng fps lên được ko cái màn đó lag quá', 'đỡ hơn nhưng vẫn lag có các nào fix triệt để không', 'vẫn giật như mượt vuốt cứ khựng'", ADR-CLARIFY-2026-10-25-001]
---

# Performance changes may restructure ported UI code when the UI and UX stay the same

## Rule

To fix a measured performance problem, ported Presentation and app code may be restructured beyond a line-for-line seam, when what the owner sees and does stays the same. Each such change is still a seam in `scripts/parity/seams.json`, with Instruments evidence before and after, tests for what must not change, `make snapshots` and the independent review.

## Context

ADR-CLARIFY-2026-10-25-001 ports the prototype word for word, and the performance seams before this record (P1 to P22, L1 to L10) only changed how things are drawn or measured. Scrolling Quick Tools still stuttered: Instruments recordings of the owner's scroll showed frames of 40 to 110 ms, spent in SwiftUI laying out the shell, whose ten screens are mounted in one SwiftUI graph, whenever something changed inside Quick Tools (a hover, a lazy grid's new rows, the scroll). On 2026-10-26 the owner allowed a rewrite as long as the UI and UX stay the same.

## Decision

- **Allowed:** changes to how views are composed, hosted, laid out or measured, made for a measured performance problem, when every screen looks and behaves the same: the same views and modifiers inside, the same strings, colors, fonts, sizes, animations and timers, the same state kept across screen switches, and the same clicks, hovers, menus, sheets and keyboard focus.
- **Not covered:** changes to what the app shows or does (layout, wording, behavior, sample data), bug fixes and dead-code removal still need the owner's word one by one under ADR-CLARIFY-2026-10-25-001.
- **Evidence for each change:** a recording before and after with the same method; tests for what must not change, such as state, events and the drawn picture; `make snapshots` with every scene above the threshold explained; the independent review.
- **What fixed it:** bounding the frame around the shell's screens on both sides and having it state its own alignment guides (seam W1); in 45 s of the owner scrolling Quick Tools, frames over 30 ms fell from 57 to 3 and the median frame from 5.7 to 3.8 ms, with the window pixel-identical before and after.
- **Tried and withdrawn:** hosting Quick Tools in an `NSHostingView` of its own made scrolling slower, because the shell still laid out on every frame, and its own safe-area insets could have pushed Quick Tools' content down by the title bar's height; it is not used.

## Consequences

- `make parity` still holds every difference as a seam with a reason.
- `make snapshots` draws each screen directly, not through the shell, so a change to how the shell hosts a screen needs its own test of the picture and the behavior.
- A screen in its own SwiftUI graph does not inherit the shell's environment; what the shell passes (`isScreenActive`) has to be handed over explicitly, and its own safe-area insets and event handling have to match the shell's.
