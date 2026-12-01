---
id: ADR-CLARIFY-2026-10-29-003
status: accepted
date: 2026-10-29
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyData/Scanners/**", "ClarifyKit/Sources/ClarifyData/FileSystem/DirectoryMetrics.swift", "ClarifyKit/Sources/ClarifyDomain/UseCases/CheckupUseCase.swift", "ClarifyKit/Sources/ClarifyDomain/Models/Applications/LeftoverGroup.swift"]
supersedes: []
superseded-by:
refs: ["owner, 2026-10-29: option cards for D11, the recommended answer to all six", SPEC-CLARIFY-2026-10-29-018, SPEC-CLARIFY-2026-10-29-019]
---

# Scans list what Clarify can act on, measure what they list, and skip what is turned off

## Rule

A scan lists only what Clarify can act on, at the size it measured, and runs only for the modules turned on:

- The junk scan asks no system daemon, and so lists nothing in `/System`, which Clarify never cleans. It measures a partial download that is a folder, as Safari's `.download` is.
- Security reads a Downloads file for a known payload's hash only up to 50 MB.
- Checkup runs no scan for a module turned off in Settings; that module's step still reports its progress and keeps its time.
- Apps measures an app past the links inside it and with no cap on its files. Leftovers show what their files measure, with no floor and no case for one app; the 50 MB limit on a container and the words that mark an installed app's files stay, as they only leave items out.
- Storage Map treats a Logic project (`.logicx`) as a package, and counts a hard link once per volume and inode.

## Context

The 2026-10-27 refactor found these rules in the scanners (D11: JC-8, JC-10, JC-13, SA-11, SA-13, SA-14, SY-7, and the Downloads payload hashing):

- The junk scan sent an undocumented synchronous XPC command (6) to coresymbolicationd, with no timeout, and listed its cache, ticked, under `/System`. Clarify never removes from `/System`, so every Clean and Run reported it as not removed.
- Its iCloud Drive Trash block could never return an item, as the safety policy protects everything in Mobile Documents.
- A Safari `.download` folder counted 0 bytes, as only a file's own size was read.
- Security hashed every `.bin` and `.run` file in Downloads in full on each scan, however large.
- Checkup scanned modules turned off and dropped their results; with Upkeep off it still ran `osascript` to System Events, which can raise the Automation prompt, and with Apps off it still checked for updates over the network.
- Apps stopped a folder's walk at a link, losing the files after it, and stopped at 25,000 files, so a large app like Xcode measured short. The same walk measures what an Uninstall moved.
- Leftovers showed a container smaller than 32 KB at 32 KB, a preference smaller than 4 KB at 4 KB, fixed sizes for one app (AutoClicker), and split a group's total evenly across its subcategories, so their sum could pass the total.
- Storage Map's package list held "LogicX", which never matched a lowercased extension, and it counted hard links by inode alone, while a scan of `/` crosses the system and data volumes.

On 2026-10-29 the owner chose the recommended option for each through option cards.

## Decision

- The junk scan drops the coresymbolicationd probe and its item, and the dead iCloud Drive Trash block; it measures a `.download` folder's files.
- Security inspects a Downloads payload by hash only up to 50 MB.
- Checkup skips the scan of a module turned off; the step reports its start and end and waits its least time, as before.
- Apps walks past links (skipping only the link) with no file cap, for scans and for what an Uninstall moved.
- Leftovers measure each subcategory from its files, with no floor and no special case.
- Storage Map matches `logicx` and keys hard links by device and inode.

## Rejected alternatives

- Keeping the coresymbolicationd item, unticked, with a timeout: it would still list what Clarify cannot clean.
- Showing iCloud Drive's Trash: it would need an exemption from the safety policy, and Clarify would move iCloud items.
- Fixing only the symlink walk and keeping the 25,000-file cap: large apps would still measure short.
- Dropping only the AutoClicker case: the floors and the even split would still show sizes nobody measured.

## Consequences

- A scan of Apps with very large apps takes longer, and an Uninstall reports the full size it moved.
- Checkup with modules turned off finishes no faster, as each step keeps its time, but runs nothing for them.
- Leftover and installer sizes can be smaller than before, and a leftover can show 0 bytes.
- ADR-CLARIFY-2026-10-30-004 replaces this record's rule for coresymbolicationd: the junk scan asks the daemon for its cache's size, and Clean moves the cache with the administrator's password.
