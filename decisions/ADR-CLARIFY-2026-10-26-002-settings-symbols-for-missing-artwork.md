---
id: ADR-CLARIFY-2026-10-26-002
status: superseded
date: 2026-10-26
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyPresentation/Settings/**", "scripts/parity/seams.json"]
supersedes: []
superseded-by: ADR-CLARIFY-2026-11-26-002
refs: ["owner message 2026-10-26 with screenshots of Settings › Scanning: 'mất sạch icon trong setting' (all the icons in Settings are gone)", "owner answer 2026-10-26: 'SF Symbol trắng' (white SF Symbols)", ADR-CLARIFY-2026-10-24-002, ADR-CLARIFY-2026-10-25-001]
---

# Settings draws white SF Symbols where the prototype's artwork is missing

## Rule

Where Settings asks for an image of the prototype that the repository does not have and draws an empty colored tile or dot in its place, it draws a white SF Symbol over that tile or dot; a module takes the symbol the main sidebar uses for it.

## Context

The prototype names about eighty images and other artwork that were never part of the repository (ADR-CLARIFY-2026-10-25-001 lists the missing artwork). In Settings, its module tiles, the dots of its scan targets and ignore list categories, and the large icons of the Menu and Protection tabs fall back to plain colored shapes, in the prototype as in the port. The owner read them as icons gone missing, and chose Apple's symbols for them. ADR-CLARIFY-2026-10-24-002 already asks for icons made with SF Symbols and no artwork taken from other apps.

## Decision

- **Where:** the five fallbacks of `SettingsScreen` (seams `S1` to `S5`): the module tiles of the Scanning tab, its scan targets' dots, the large Menu icon, the large Clarify Guard icon and the ignore list categories' dots. Settings' other fallbacks (the tab bar, the Permissions rows, the warning) already draw symbols and stay as they are.
- **What:** `SettingsArtworkGlyphView` maps each image name to a symbol, drawn in white at half the shape's size: for the modules, the main sidebar's symbols (`display`, `opticaldisc.fill`, `hand.raised.fill`, `bolt.fill`, `square.grid.2x2.fill`, `folder.fill`); for the scan targets and categories, a symbol for what each holds. The Clarify Guard tile is white, so its symbol takes Security's pink instead.
- **Unchanged:** the shapes, colors, sizes and layout, and every screen when the artwork is present.

## Consequences

- `make snapshots` shows the symbols in the Scanning, Menu, Protection and Ignore List tabs of the port and not in the prototype; those differences are this decision.
- A future set of original Clarify artwork replaces the symbols by adding the images under their names; nothing else needs to change.
