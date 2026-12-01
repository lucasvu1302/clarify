---
id: ADR-CLARIFY-2026-10-26-004
status: accepted
date: 2026-10-26
decision-makers: [owner]
scope: ["Clarify/", "Clarify.xcodeproj", "ClarifyKit/Sources/**", "ClarifyKit/Tests/**", "scripts/parity/seams.json", "scripts/parity/snapshots.sh", "Makefile"]
supersedes: []
superseded-by:
refs: ["owner option-card answers 2026-10-26: the language picked in Settings › General; one String Catalog in the app bundle; descriptive module names translated, product names kept; Vietnamese number and date style; shorter translations, the owner decides when none fits; review through Vietnamese screenshots; the prototype's bilingual English kept; a Language row right below General", "owner answer 2026-10-26 after the locale trial: numbers follow the macOS region", "owner approval 2026-10-26 after review of two deviations from the plan: `String.translated` in Domain, with Checkup's fixed review text translated in Domain, and no `splitFormattedBytes` seam", "owner review 2026-10-26 of the Vietnamese screens: nothing to change", "plan approved 2026-10-26: Clarify đa ngôn ngữ (English + Tiếng Việt)", ADR-WS-2026-10-22-004, ADR-CLARIFY-2026-10-25-001, ADR-CLARIFY-2026-10-24-002]
---

# Clarify ships English and Vietnamese from one String Catalog in the app bundle, with the prototype's English unchanged

## Rule

Every string Clarify shows comes from `Clarify/Localizable.xcstrings` or `Clarify/InfoPlist.xcstrings` with a Vietnamese translation, and its English is the prototype's text, the key. Ported code reaches the catalog through `Bundle.main`, as it already does; where the prototype shows a `String`, a seam of the `U` family sends it through the catalog. `make strings-check` must pass.

## Context

ADR-WS-2026-10-22-004 asks the native apps for English and Vietnamese, picked in Settings › General and applied when the app starts again, with each UI module looking its strings up in a catalog of its own through `bundle: .module`. ADR-CLARIFY-2026-10-25-001 left the String Catalog for after the port, and its port rules keep the prototype's interface strings.

The prototype's SwiftUI code already looks its literal strings up. `Text("…")`, `Button("…")`, `Toggle("…")` and `.help("…")` take a `LocalizedStringKey` whose bundle defaults to the main bundle, and the `StringProtocol` overload of `Text` is disfavored, so literals, ternaries of two literals and literals with interpolations all resolve through `Bundle.main`. A build with `SWIFT_EMIT_LOC_STRINGS=YES` extracts 340 such keys from about 470 calls, 14 of them from the app target. The rest of the interface is text the prototype keeps in `String` values, which `Text` shows verbatim: enum raw values such as the module and tab names, the parameters of helpers such as `settingsToggle(_ title: String…)`, titles in sample data, `Text(verbatim:)` sentences, status messages, window titles, a tooltip, and a few strings that Domain and Data compose. Some of those raw values are also identifiers or asset names (`NavigationSection.id`, `ModuleTheme`'s `<name>_Intro.heif`), and `@AppStorage` stores English values ("System", "Weekly", "Deep Scan").

A trial on 2026-10-26 showed that macOS formats numbers by the region, not by the app's language. With Vietnamese chosen and the region set to the United States, `Locale.current` is `vi_US` and `ByteCountFormatter` gives "12.8 GB"; with the region set to Vietnam it gives "12,8 GB", in English too. In every pair tried (English or Vietnamese with the regions of the United States, Vietnam, Germany, France, Switzerland and India), it separates the number from its unit with an ordinary space (U+0020), never a no-break space, so `ThemeStyle.splitFormattedBytes`, which splits at that space, needs no seam. Month names follow the language, so the prototype's fixed pattern "MMM d, yyyy 'at' HH:mm" reads "thg 10 24, 2026 at 09:15" in Vietnamese.

A build of the app in Xcode (⌘B) the same day, with extraction off in the project, extracted no strings and still synced the catalog: it marked all 370 extracted keys stale and dropped the 34 that had no translation, left the 515 manual keys alone, and added `CFBundleName` to `InfoPlist.xcstrings`. A build with `xcodebuild` does not sync catalogs. Once every key was manual and `CFBundleName` marked as not translated, another ⌘B left both catalogs byte for byte as they were.

## Decision

- **One catalog in the app bundle.** `Clarify/Localizable.xcstrings` holds the interface strings of the app target and the package, and `Clarify/InfoPlist.xcstrings` the texts of the permission prompts. The project lists `vi` in `knownRegions`. Every module looks its strings up in `Bundle.main`, ported and new code alike; no package target has resources, and nothing uses `bundle: .module`. For Clarify this replaces the catalog per module of ADR-WS-2026-10-22-004; the rest of that record applies.
- **The English stays the prototype's.** The English of every entry equals its key, the prototype's text, so the English interface does not change, including the eight strings of Settings › Permissions where the prototype adds Vietnamese in brackets. The English snapshots still compare with the prototype.
- **Vietnamese in the same change.** Every key gets natural Vietnamese in the change that adds it, marked `translated` once the agent has checked it in context; the owner reviews the Vietnamese screens (`make snapshots-vi` and the running app) before any release. Descriptive module names are translated (Dọn dẹp, Bảo vệ, Hiệu năng, Ứng dụng, Công cụ…), while product names stay as they are (Checkup, Storage Map, Clarify Guard), and so do the names of files, folders, apps, volumes and processes, paths, commands, hashes and versions. A translation that does not fit a fixed frame is shortened; where no natural shorter wording fits, the owner decides each case. No translation is taken from another app (ADR-CLARIFY-2026-10-24-002).
- **The language is picked in Settings › General**, as ADR-WS-2026-10-22-004 sets it out: a "Language" row right below the General section offers Same as macOS, English and Tiếng Việt, saves the choice as `AppleLanguages` in the app's own domain and offers to restart. Domain declares the ports `InterfaceLanguageStoring` and `AppRelaunching`, Data implements them in `AppLanguageStore` and `AppRelauncher`, and Presentation shows them through `LanguageCoordinator` and `LanguageSettingView`.
- **Seams of the `U` family** may only: send a `String` that holds interface text through the catalog (its `translated` value, which `Text` still draws verbatim, so the English shows no Markdown and no format arguments); wrap a `Text(verbatim:)` sentence, a status message, a window title or a tooltip in `String(localized:)`; compose a Domain or Data string with `String(localized:)`; translate a value interpolated into a sentence; format numbers with `Locale.current` and take date patterns with words from the catalog; insert the Language row and its wiring. They never change the English text, layout, sizes, colors, fonts, order, raw values, `UserDefaults` keys, stored values or asset names. A layout change for a long translation needs the owner's word each time.
- **Numbers follow the macOS region, words the language.** `String(format:)` formats numbers with `Locale.current`, as `ByteCountFormatter` already does, so every number on a screen uses the region's separators: "12.8 GB" on the owner's Mac in both languages, "12,8 GB" with the region set to Vietnam. Date patterns with words come from the catalog, so the Vietnamese reads "24 thg 10, 2026 lúc 09:15" while the English keeps the prototype's pattern; patterns made only of numbers stay.
- **Every key is manual, and the make targets sync the catalog.** Xcode syncs the app's catalog after each build it runs itself, and with extraction off in the project it would mark every extracted key stale; it leaves manual keys alone. `make strings` extracts the strings in a build of its own (`SWIFT_EMIT_LOC_STRINGS=YES` on the command line reaches the package's targets too), and `scripts/strings_catalog.py` adds the strings the code gained as manual keys and marks stale those it lost, unless the code still holds one as a literal.
- **Checks.** `make strings-in-sync` fails when the catalog and the code differ. `StringCatalogTests` fails on a missing or unchecked Vietnamese translation, a stale or automatic key, placeholders that differ from the English, an English value that differs from its key, or a key without placeholders that no longer appears in the code as a literal. `make strings-check` runs both and is part of `make check`.

## Rejected alternatives

- A catalog per module with `bundle: .module`, as ADR-WS-2026-10-22-004 writes it: about 470 literal calls in the ported files would need a `bundle:` argument, and `Button`, `Toggle` and `.help` take none, so those calls would have to be rewritten.
- One `Text(_ content: String)` overload for the whole module that looks every `String` up: no seam at all, but it would translate file and folder names that happen to match a key, read them as Markdown, and change ported behavior where no seam shows it.
- Following only the language macOS gives the app, without a picker: the owner wants the choice inside Settings.
- Automatic keys, as the compiler extracts them: each ⌘B in Xcode would mark them stale. Turning extraction on in the project was not tried: the project's build settings do not reach the package's targets inside Xcode, and those hold all but 14 of the keys.
- Vietnamese number style whenever the interface is Vietnamese: it needs a forced locale at every number and a replacement for `ByteCountFormatter`, and it differs from how macOS treats the region.

## Consequences

- The English interface, and with it the English snapshots compared with the prototype, stays the same apart from the Language row in Settings › General.
- The ported files gain a `U` seam wherever the prototype shows a `String` that holds interface text: 190 of them (U1–U190) in 31 files; `make parity` keeps each one reviewed.
- If a later macOS puts a no-break space between a number and its unit, `ThemeStyle.splitFormattedBytes` returns the whole text as the figure and no unit; the large figures of the results screens would show it.
- Every interface change adds a catalog entry with its Vietnamese, or `make strings-check` fails.
- The snapshots never reach the screens shown after a scan, so the owner checks those in the running app; a string kept in a `String` there can stay English until someone sees it.
- The feature names and texts that ADR-CLARIFY-2026-10-24-002 asks to redo before a public build will need new translations then.
- The prototype build shares the bundle ID and so the saved language; it has no Vietnamese and stays English.

## Confirmation

`make strings-check` as part of `make check`, `make parity`, `make snapshots` with no new English difference but the Language row, `make snapshots-vi` reviewed by the owner, the tests of the language setting and of the relaunch, and code review of every `U` seam and catalog change.

## Revisit when

A third language is added, the owner wants the language to change without a restart, the port rules end (ADR-CLARIFY-2026-10-25-001), or the feature names are redone.
