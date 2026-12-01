---
id: ADR-CLARIFY-2026-10-29-004
status: accepted
date: 2026-10-29
decision-makers: [owner]
scope: ["ClarifyKit/Sources/**", "Clarify/Localizable.xcstrings"]
supersedes: []
superseded-by:
refs: ["owner, 2026-10-29: option cards for D15, the recommended answer to all four", ADR-CLARIFY-2026-10-29-001]
---

# Screens show what Clarify measured and did

## Rule

A screen shows only what Clarify measured and what it did:

- **Numbers.** A number on a screen is one Clarify measured, or counted from what it found or did.
  - While a value is still being measured, it shows "—".
  - A value Clarify cannot measure on this Mac, or whose read failed, is left out. This covers no public API and an unreadable source. A row, card or line that exists only to show that value is left out with it.
  - A screen never shows a stand-in, a floor, a seeded value, an estimate, or a value taken from another quantity.
- **Controls.** A control does what its label says.
  - A control that only opens another place says so: Open Login Items Settings, Open Privacy & Security, Open Trash.
  - A control Clarify cannot back is removed.
  - A row Clarify cannot act on has no checkbox. Its note says where the user can act on it.
- **Completion screens.** Their title and subtitle say what happened: everything done, part done, or nothing done.
  - Part done gives how many items or tasks failed, with the notes that already list why.
  - Nothing done never uses a success title.
- **The Trash.** The Trash is shown with its size and opened in Finder with Open Trash. Clarify never ticks it and never empties it (ADR-CLARIFY-2026-10-29-001).

## Context

The 2026-10-27 refactor found screens showing numbers nobody measured and controls that do nothing (D15).

Numbers nobody measured:
- Security's cookie count fell back to 1996, Recent Items to 10, 10 and 1, and the scanned-file count had a floor of 120 and a default of 343,800.
- The menu bar seeded free space, memory, battery and temperatures, and wrote some values into its views.
- The speed test had floors of 120 and 480 KB/s, and the CPU Top Consumers showed a memory share.
- Live Monitor's statistics were written into its cards.
- Apps' Unused and Suspicious filters picked apps by their place in the list, and its rows split an app's size 80/5/15.
- Checkup made up its update count.

Controls that do nothing:
- Both menu bar Free Up buttons changed the numbers shown and played a sound.
- TouchLock and Install for Chrome closed their sheet or carousel.
- Login Items' Remove was always refused.
- Revoke only pointed to System Settings.
- Security's Chrome, Safari and Wi-Fi rows stayed ticked with a note that named Chrome for all three.

Completion screens and the Trash:
- Completion screens said "Cleanup complete!", "Removal Complete!", "Revoke Complete!" and praised the Mac's condition over nothing done.
- The Trash rows were ticked, while Clarify never empties the Trash, so every Clean and Run reported them as not cleaned.

On 2026-10-29 the owner chose, through option cards:
- only measured numbers;
- labels that say what a control does, and removing what Clarify cannot do;
- the Trash shown and never ticked;
- completion titles that say what happened.

## Decision

- Each screen replaces a made-up number with the measured one, or leaves it out.
- Each control that does nothing is relabelled to the place it opens, or removed.
- Each completion screen picks its title from what was done.
- The junk scan no longer selects Trash items, and Junk Sweep's Trash card opens the Trash in Finder.

## Rejected alternatives

- Labelling the made-up numbers as sample data: they would still fill screens with values nobody measured.
- Keeping the screens as they were.

## Consequences

- Some rows, cards and filters are gone, and screens show fewer numbers, most of all the menu bar and Live Monitor.
- A screen can show "—" for a moment while a value is measured.
- Completion screens can show that nothing was done.
- Checkup's Run no longer reports Trash items as not cleaned, as they are not ticked.
