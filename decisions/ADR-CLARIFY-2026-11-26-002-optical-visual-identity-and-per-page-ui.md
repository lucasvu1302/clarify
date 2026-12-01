---
id: ADR-CLARIFY-2026-11-26-002
status: accepted
date: 2026-11-26
decision-makers: [owner]
scope: ["Clarify/**", "ClarifyKit/Sources/ClarifyPresentation/**", "ClarifyKit/Tests/ClarifyPresentationTests/**"]
supersedes: [ADR-CLARIFY-2026-10-26-002]
superseded-by:
refs: ["owner 2026-11-26, paraphrased: standardize and redesign the icon set so it no longer looks so much like a commercial cleaner, with UI effects that may change color", "owner 2026-11-26: 'no vẫn muốn giữ mỗi page mỗi màu'", SPEC-CLARIFY-2026-11-26-002, ADR-CLARIFY-2026-10-24-002, ADR-CLARIFY-2026-10-25-001, ADR-CLARIFY-2026-10-26-001, ADR-CLARIFY-2026-10-30-001]
---

# Original Optical Visual Identity, Per-Page Gem Color Spaces and In-Window Action Controls

## Rule

Clarify owns a distinct optical visual identity: SF Symbol and CoreGraphics icons via `IconCatalog` (optical lens + 4-point star `AppIcon` and `18x18` menu bar glyph), a unique 3-lobe Optical Gem color space per module page, `OpticalApertureHero`, an in-window `ActionCapsuleBar` (`⌘⏎`, zero protruding child windows), dark-frosted Stage-4 managers, and a 3-ring Core Animation health gauge.

## Context

The initial port (`ADR-CLARIFY-2026-10-25-001`, `ADR-CLARIFY-2026-10-26-001`, `ADR-CLARIFY-2026-10-26-002`) carried forward visual conventions modeled closely after a commercial cleaner: a `30pt` borderless child-window scan orb protruding below the window's bottom edge, porcelain-clay-on-dish 3D centerpieces, neon magenta/purple/lime theme hexes, harsh `#FFFFFF` / `#F5F5F7` Stage-4 detail managers inside an otherwise dark shell, an 8-strand twisted wave in `Live Monitor`, an iMac-with-sweep menu bar icon, and ~80 dead prototype asset-name lookups (`SettingsArtworkGlyphView`). On 2026-11-26 the owner asked to standardize Clarify's iconography and redesign its visual language so it is unmistakably Clarify's own while explicitly keeping a distinct multi-layer color space on every one of the 10 module pages (`"no vẫn muốn giữ mỗi page mỗi màu"`).

## Decision

- **Unified `IconCatalog`, `AppIcon` and menu bar template glyph (superseding `ADR-CLARIFY-2026-10-26-002` whole):** `DesignSystem/IconCatalog.swift` (`IconCatalog` + `IconTileBadge`) maps every module, Settings tab, Scanning tile, Ignore List category, Permissions policy, Bento card and About/Onboarding emblem directly to native macOS 26+ SF Symbols and CoreGraphics squircle badges. `Clarify/Assets.xcassets/AppIcon.appiconset` and `Clarify/Resources/AppIcon.icns` render Clarify's optical lens ring + 4-point star + orbital dot, `StatusBarMenuController.makeMenuBarTemplateIcon()` draws the matching `18x18` template glyph, the App Store-like hexagon `"A"` in the sidebar is removed, `SettingsArtworkGlyphView` and dead prototype image-name tables are retired, and all commercial-app comments and dead bundle lookups (a menu bar app bundle, `media_*`) are stripped.
- **Per-page Optical Gem color spaces (`ModuleTheme` + `LiveBackgroundView`):** Each of the 10 `NavigationSection` pages retains its own distinct `backgroundHex`, 3-lobe radial `gradientLayerHexes`, `primaryAccent`, `secondaryAccent` and `auroraGlowAccent` calibrated to Clarify's deeper Optical Gem Palette (sapphire, jade, ruby, amber, cyan, cobalt, violet, sky, indigo, slate), retiring neon magenta/purple/lime (`0xFF42B5`, `0xDF35E8`, `0x85C200`). No global single-color switcher or `@AppStorage` key is added, preserving `ADR-CLARIFY-2026-10-30-001`'s 5-switch Settings invariant. `Storage Map` joins the shared `LiveBackgroundView`, and `LiveBackgroundNSView` pauses its Core Animation rotation whenever the window is occluded (`NSWindow.didChangeOcclusionStateNotification`).
- **`OpticalApertureHero` (`HeroArtworkView` + `Hero3DTurntableNSView`):** Replaces the clay-on-dish renderer with a 4-layer Core Animation optical aperture (ambient halo, graduated bezel ring with degree ticks, refractive dark lens well and crisp vector glyph), keys `HeroBakedAssetsCache` by `"symbol|primaryHex|secondaryHex"` so modules sharing a symbol render in their own theme colors, aligns pointer-tilt centering with `sidebarWidth = 252.0`, and keeps idle/hidden timers paused.
- **In-window `ActionCapsuleBar` (`UbiquitousButton` + `NativeOrbNSView`):** Replaces `UbiquitousWindowCoordinator`'s `30pt` protruding borderless child `NSWindow` with an inline frosted-glass capsule pill hosted directly inside `UbiquitousAnchorNSView` (`(window.childWindows ?? []).isEmpty`), displaying action title, status/selected-size subtitle, `⌘⏎` keyboard shortcut (`performKeyEquivalent`) and a smooth perimeter progress stroke while scanning, while keeping `HostedView.scanButtons` and scan-beam idle rules intact.
- **Dark-frosted Stage-4 managers and 3-ring `ConcentricArcGauge`:** `ManagerChrome` (`ManagerSurface` + `.darkFrostedManagerSheet()`) and the Stage-4 detail managers of `Junk Sweep`, `Security`, `Upkeep`, `Apps` and `File Review` render in translucent dark-frosted glass harmonized with each page's ambient backdrop instead of `#FFFFFF` / `#F5F5F7` light mode. `LiveMonitorScreen` replaces `MacStatusWaveStrands` with a 3-ring Core Animation `ConcentricArcGauge` driven by measured `CPU`, `Memory` and `Startup Disk` fractions (staying at `0` before the first sample and pausing when `isScreenActive == false`, with zero `TimelineView`).

## Rejected alternatives

- Collapsing all 10 pages onto a single global accent color switcher: explicitly declined by the owner (`"no vẫn muốn giữ mỗi page mỗi màu"`), and would add an extra `@AppStorage` switch against `ADR-CLARIFY-2026-10-30-001`.
- Keeping the `30pt` protruding borderless child `NSWindow` orb or `#FFFFFF` Stage-4 manager sheets: preserves the commercial cleaner's most recognizable silhouette and creates jarring white flashes against dark module backdrops.
- Keeping `SettingsArtworkGlyphView` over dead prototype image names: retains dead lookup indirection for assets Clarify never ships.

## Consequences

- Supersedes `ADR-CLARIFY-2026-10-26-002` whole and updates the prototype-UI preservation clauses of `ADR-CLARIFY-2026-10-25-001` and `ADR-CLARIFY-2026-10-26-001` for iconography, color palette, hero artwork, primary action bar, Stage-4 managers and `Live Monitor`'s gauge, while keeping all 18 Domain ports, Trash-first safety policies, `ClarifyHelper` XPC rules and Core Animation `< 1%` idle CPU budgets intact.
- `make snapshots` and `make snapshots-vi` render the new optical visual identity across all 24 English and Vietnamese scenes.

## Confirmation

`IconCatalogTests`, `ModuleThemePaletteTests`, `OpticalHeroCapsuleAndManagerTests`, `ClarifyPresentationTests`, `make -C app check`, `make -C app snapshots`, `make -C app snapshots-vi`, and `make -C web check`.

## Revisit when

Apple introduces new macOS system materials or SF Symbol rendering modes in a future macOS release after macOS 26 Tahoe that warrant updating `IconCatalog` or `ManagerSurface`.
