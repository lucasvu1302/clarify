---
id: ADR-CLARIFY-2026-10-31-001
status: superseded
date: 2026-10-31
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyDomain/Ports/AppQuitting.swift", "ClarifyKit/Sources/ClarifyDomain/Models/RunningApps/**", "ClarifyKit/Sources/ClarifyDomain/Models/Protection/**", "ClarifyKit/Sources/ClarifyDomain/Ports/PersistenceScanning.swift", "ClarifyKit/Sources/ClarifyData/RunningApps/**", "ClarifyKit/Sources/ClarifyData/Scanners/ChromeTraceRemover.swift", "ClarifyKit/Sources/ClarifyData/Scanners/PersistenceScanner.swift", "ClarifyKit/Sources/ClarifyData/Scanners/PrivacyAuditReader.swift", "ClarifyKit/Sources/ClarifyData/Scanners/DeepFileAuditor.swift", "ClarifyKit/Sources/ClarifyPresentation/Components/QuitAppsPrompt.swift", "ClarifyKit/Sources/ClarifyPresentation/Features/Security/**", "AGENTS.md", ".agents/review/security.md", ".agents/hooks/guard.py", "CLAUDE.md", "Clarify/Localizable.xcstrings"]
supersedes: [ADR-CLARIFY-2026-10-30-006]
superseded-by: ADR-CLARIFY-2026-11-30-003
refs: ["owner, 2026-10-30: option cards after comparing Security with a commercial cleaner side by side", "owner, 2026-10-31: option cards after a screenshot of the other cleaner's Chrome review", "owner, 2026-10-31: option card after the code review", ADR-CLARIFY-2026-10-30-006, ADR-CLARIFY-2026-10-26-005, ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-10-29-004, ADR-CLARIFY-2026-10-29-005, ADR-CLARIFY-2026-10-26-002, SPEC-CLARIFY-2026-10-29-012, SPEC-CLARIFY-2026-10-29-021, SPEC-CLARIFY-2026-10-30-015]
---

# Security asks to quit Chrome while it scans, removes Chrome's cookies and downloads history, and lists the apps macOS allows the camera and microphone

## Rule

- **Apps that keep open the files Clarify cleans.** A step that cleans such files lists the apps among them that are open, and asks the user to quit them, through `AppQuitting` and `QuitAppsPrompt`. The prompt shows each app with Quit, then Ignore (or the step's own label for it, such as Skip) and Quit All.
  - Quit and Quit All ask the app to quit, as Quit in the Dock does. Clarify never forces an app to quit, and the app can refuse or ask its user first.
  - Ignore asks nothing.
  - While the app is still open, the step leaves the app's files where they are, says so, and does not ask again.
  - Security is the first such step. Upkeep's Compact Mail Index and Apps' Uninstall reuse the same port and prompt rather than building their own.
- **Security and Google Chrome.** Security asks as its scan starts, and the scan goes on while the prompt shows.
  - Its Google Chrome card counts and removes two privacy items, both ticked to start with: Chrome's cookies and its downloads history. Its title is "N Google Chrome Privacy Items Found", N being the items ticked. It has Review and Remove.
  - Chrome's autofill, browsing history and its other rows only report their count. They have no checkbox and say where to clear them.
  - Remove asks nothing more, and removes only while Chrome is closed. Presentation checks that through `AppQuitting`, and `PersistenceScanner` checks it again through the running apps. While Chrome is open, each row stays ticked, with "Google Chrome is open. Quit it, then remove this again."
- **Chrome's cookies.** Chrome's cookies database goes to the Trash: `Network/Cookies`, or `Cookies` in older versions, with the files SQLite keeps beside it. Chrome makes an empty one, so the user is signed out of websites.
- **Chrome's downloads history.** A copy of Chrome's history database goes to the Trash first, in a folder named "Google Chrome History (before Clarify cleared downloads)".
  - Then the downloads, their URL chains and their slices leave the history database in one transaction. The browsing history stays.
  - Without that copy in the Trash, nothing is deleted.
  - Clarify writes to Chrome's history database only after the copy is in the Trash, and only while Chrome is closed. This is the one place Clarify deletes rows from another app's database; Upkeep's Compact Mail Index only compacts Mail's with `VACUUM;`.
  - Removing browser traces for the user stays within ADR-CLARIFY-2026-10-29-005.
- **Camera and microphone.** Security lists the apps macOS allows to use the camera or the microphone, which it reads from the user's privacy database (TCC). It opens the database read only and takes the rows that allow (`auth_value` 2).
  - The card says "N Apps Access Your Mic and Camera".
  - When Clarify cannot read the database, as without Full Disk Access, it lists the apps that can ask, under their own title, as before.
  - Clarify changes no permission: the list still opens Privacy & Security.
- **What the cards show.**
  - "files scanned" counts files, not the folders the deep scan walks into.
  - Where the prototype's artwork is missing, the malware, camera and Recent Items cards draw a white SF Symbol, as Settings does (ADR-CLARIFY-2026-10-26-002).

## Context

On 2026-10-30 the owner compared Security with a commercial cleaner side by side and made the choices recorded in ADR-CLARIFY-2026-10-30-006:
- the quit step;
- Remove of Chrome's temporary files, with its cookies, history and autofill kept;
- the apps macOS allows the camera and microphone;
- the files count and the cards' icons.

The quit step landed on develop with that record. Upkeep and Apps reuse it.

On 2026-10-31 the owner sent the other cleaner's review of its Chrome card:
- seven rows, of which Cookies (2,035) and Downloads History (357) are ticked, adding up to the card's 2,392;
- the other five rows have an info button and no checkbox.

Clarify counts each row the same way: about 23K visits, about 2K cookies and 1 autofill entry. But its card added up three rows it does not remove, under the title "Temporary Files Found".

The owner had chosen to keep the cookies believing the other cleaner cleared them elsewhere. The screen showed otherwise.

## Decision

The owner chose, through option cards:
- on 2026-10-30, all of ADR-CLARIFY-2026-10-30-006 but its Chrome card;
- on 2026-10-31:
  - Cookies and Downloads, as the other cleaner ticks them (paraphrased);
  - "Sao lưu rồi xoá dòng" for the downloads;
  - "'Privacy Items Found'" for the title;
  - after the code review, "Thêm luật vào guard" for Clarify's guard.

This record supersedes ADR-CLARIFY-2026-10-30-006 and restates it. Its quit step, its camera and microphone rule and what its cards show stay as they were; its Chrome card changes as above.

## Rejected alternatives

- **Keep the record of 2026-10-30, with Chrome's cookies kept.** The card would count and remove less than the other cleaner's.
- **Downloads History alone, or Cookies offered but not ticked.** The card would not match the selection the owner chose.
- **Delete the downloads without a copy in the Trash.** Nothing could be put back (ADR-CLARIFY-2026-10-29-001).
- **Move the whole history database to the Trash.** The browsing history would go with it.
- **Keep "Temporary Files Found".** The card counts cookies and downloads, not files (ADR-CLARIFY-2026-10-29-004).
- **Ask only when Remove is pressed.** The owner chose to ask while the scan runs.
- **Revoke a permission from Clarify (`tccutil reset`).** That changes the Mac's privacy settings.

## Consequences

- AGENTS.md's Safety list names each action that touches the Mac:
  - the quit prompt's Quit and Quit All, which can cost an app's unsaved work;
  - Remove of Chrome's cookies, which signs the user out of websites;
  - Remove of Chrome's downloads history, which empties Chrome's Downloads page while the downloaded files stay.
- Each Remove of the downloads puts a copy of the history database in the Trash. To undo it, the user quits Chrome and puts `History` from that folder back into Chrome's profile. With Chrome Sync on, Chrome may bring data back.
- `.agents/review/security.md` lists the write into Chrome's database and the read-only read of the TCC database. Without Full Disk Access, the camera card says "Can Ask".
- Clarify's guard denies `sqlite3` on Chrome's profile, as on Mail's data and the TCC databases, so an agent gives the owner such a command (ADR-CLARIFY-2026-10-26-005). `CLAUDE.md` lists the rule, and `test_guard.py` pins it.
- "files scanned" is lower than before.
