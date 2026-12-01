---
id: ADR-CLARIFY-2026-10-30-004
status: superseded
date: 2026-10-30
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyData/Scanners/JunkScanner.swift", "ClarifyKit/Sources/ClarifyData/Scanners/SymbolCacheProbe.swift", "ClarifyKit/Sources/ClarifyData/Scanners/UniversalBinaries.swift", "ClarifyKit/Sources/ClarifyData/FileSystem/AppThinner.swift", "ClarifyKit/Sources/ClarifyData/Maintenance/AdministratorShell.swift", "ClarifyKit/Sources/ClarifyDomain/Models/Cleanup/JunkItem.swift", "ClarifyKit/Sources/ClarifyDomain/Models/Removal/RemovalOutcome.swift", "ClarifyKit/Sources/ClarifyPresentation/Features/JunkSweep/**", "ClarifyKit/Sources/ClarifyPresentation/Components/RemovalNotes.swift", "AGENTS.md", "docs/architecture.md", "Clarify/Localizable.xcstrings"]
supersedes: [ADR-CLARIFY-2026-10-30-003]
superseded-by: ADR-CLARIFY-2026-11-25-003
refs: ["owner, 2026-10-30: screenshots of a commercial cleaner's Cleanup and reviews beside Clarify's on the same Mac", "owner, 2026-10-30, paraphrased: that cleaner removes these, so Clarify can too", "owner, 2026-10-30: option card for Universal Binaries, 'Cắt, hỏng thì trả lại' (cut them, put them back if they break)", "owner, 2026-10-30: 'cái nào tốt và tiện hơn' (whichever is better and handier) on the administrator password or a helper", "owner, 2026-10-30: option card after the independent review, 'Không cắt app root' (do not cut root's apps)", ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-10-29-003, ADR-CLARIFY-2026-10-30-002, SPEC-CLARIFY-2026-10-30-012]
---

# Junk Sweep cleans coresymbolicationd's cache and apps' code for other processors, with the administrator's password

## Rule

- **The symbol cache.** The junk scan lists coresymbolicationd's cache under System Cache Files, ticked, at the bytes and entries the daemon gives for its command 6 within 3 seconds; with no answer, or less than 64 KiB, it lists nothing. Only `SymbolCacheProbe` sends an XPC message, and only to `com.apple.coresymbolicationd`. This replaces ADR-CLARIFY-2026-10-29-003's rule that the junk scan asks no system daemon and lists nothing in `/System`.
- **Universal Binaries.** The junk scan lists each app of the user right inside `/Applications` or `~/Applications`, each folder read once, whose universal Mach-O files carry at least 64 KiB of code for other processors than this Mac's, at the bytes of that code, unticked; never Apple's apps, Clarify, an app of another user or of the system (one installed for all users), and never through a link. Junk Sweep shows them on a fifth card, Extra Binaries, and in Junk Files's Universal Binaries group.
- **Cutting an app's code.** Clean makes a copy of the app with `ditto --arch`, keeping this Mac's code only, and checks the copy's signature with `SecStaticCodeCheckValidityWithErrors` (all architectures, nested code, strict). Only then does the app go to the Trash and the copy take its place, as the user; when the copy cannot take the place, the app goes back. A copy whose signature does not hold is thrown away and the app stays as it was; an app that is open, or holds an open app, is not changed, checked again just before the swap. Clean never cuts an app of another user or of the system.
- **What only root may change.** A Clean moves coresymbolicationd's cache through one administrator script, run by `osascript`'s `do shell script … with administrator privileges`, so macOS asks for the password once per Clean. Root moves the cache's entries into a folder `mktemp -d` makes in `/private/var/tmp`, gives it to the user and restarts the daemon; Clarify, as the user, then puts that folder in the Trash. Root writes into no folder the user can change, and nothing is deleted for good (ADR-CLARIFY-2026-10-29-001). Without the password nothing changes, and the row says so.
- **No helper.** Clarify installs no helper and no Settings row asks for the password (ADR-CLARIFY-2026-10-30-002 stands).
- **Language Files stay out.** The scan lists no language folder inside an app: removing one breaks the seal of the app's resources.

## Context

On 2026-10-30 the owner tested the Debug build beside a commercial cleaner on the same Mac. Junk Sweep found 50.3 GB and the other cleaner 75.8 GB. Trash Folders and Xcode Data matched, so the measuring and the units were right; the gaps were in what Clarify scanned:
- AI Files, 32.1 against 47.8 GB. The junk scan's file caps stopped Claude Code's temporary folder, 311,726 files, at 250,000 files: 31.32 of its 48.13 GB. That is fixed in the same change under ADR-CLARIFY-2026-10-29-004, with no new rule.
- Junk Files, 8.2 against 17.3 GB: coresymbolicationd's cache, 9.04 GB by the daemon's count, left out by ADR-CLARIFY-2026-10-29-003, and Language Files, 36.7 MB, left out by ADR-CLARIFY-2026-10-30-003.
- No Extra Binaries card, where the other cleaner showed 767 MB; ADR-CLARIFY-2026-10-30-003 left it out.

Both records left these out because Clarify could not clean them: the cache's folder belongs to root (`drwx------`), and Clarify had no way to change an app safely. The other cleaner cleans them through a privileged helper it installs. The owner asked that Clarify clean them too, cutting apps' code and putting it back when it breaks, and left the way to get root to the agent, who chose the password per Clean over a helper.

## Decision

- Probe the daemon with a timeout and list its cache. A Clean moves the cache's entries into a folder `mktemp` makes, through the administrator's script, gives that folder to the user, restarts the daemon (`killall coresymbolicationd`), and puts the folder in the Trash as the user.
- Measure the user's apps' universal files and cut them through a checked copy, swapped as the user. Apps root owns are left as they are.
- Ask for the password once per Clean, through `osascript`, with the script and the dialog's words passed as arguments.

## Rejected alternatives

- A privileged helper (SMAppService), as the other cleaner has. It asks for the password once, but Clarify is signed ad hoc, so the helper could not tell Clarify from another program calling it, and each build would need its approval again; ADR-CLARIFY-2026-10-30-002 also rules it out. To weigh again once Clarify has a Developer ID.
- Listing the cache and the apps without checkboxes: Junk Sweep would show space it could free and does not.
- Removing Language Files, as the other cleaner does: it breaks the app's signature, for 36.7 MB on the owner's Mac.
- Deleting the cache for good: ADR-CLARIFY-2026-10-29-001 keeps every removal in the Trash.
- Cutting the apps root owns through the administrator's script, as the first version did: root installed a copy the user could change after its signature check, and `chown -R` changed the ownership of the original in the Trash. The independent review blocked it, and the owner chose to leave those apps.

## Consequences

- Junk Sweep and Checkup count about 9 GB more on the owner's Mac, and Checkup's Run asks for the password while the cache is ticked.
- Universal Binaries count every universal file of the user's apps, so their figure can differ from the other cleaner's, which leaves some files and apps out and counts apps installed for all users.
- A cut app sits whole in the Trash until the user empties it; the space is freed then.
- Agents never press these Cleans (AGENTS.md › Safety). The guard denies `osascript` to agents, so the administrator's script is checked by tests with `/bin/sh`, as the user, on temporary folders; it runs as root only when the owner cleans.
