---
id: ADR-CLARIFY-2026-11-30-003
status: accepted
date: 2026-11-30
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyDomain/Ports/AppQuitting.swift", "ClarifyKit/Sources/ClarifyDomain/Models/RunningApps/**", "ClarifyKit/Sources/ClarifyDomain/Models/Protection/**", "ClarifyKit/Sources/ClarifyDomain/Ports/PersistenceScanning.swift", "ClarifyKit/Sources/ClarifyData/RunningApps/**", "ClarifyKit/Sources/ClarifyData/Scanners/ChromeTraceRemover.swift", "ClarifyKit/Sources/ClarifyData/Scanners/PersistenceScanner.swift", "ClarifyKit/Sources/ClarifyData/Scanners/PrivacyAuditReader.swift", "ClarifyKit/Sources/ClarifyData/Scanners/DeepFileAuditor.swift", "ClarifyKit/Sources/ClarifyPresentation/Components/QuitAppsPrompt.swift", "ClarifyKit/Sources/ClarifyPresentation/Features/Security/**", "ClarifyKit/Sources/ClarifyPresentation/Features/Apps/**", "ClarifyKit/Sources/ClarifyPresentation/Features/Upkeep/UpkeepScreen.swift", "AGENTS.md", ".agents/review/security.md", ".agents/hooks/guard.py", "CLAUDE.md", "Clarify/Localizable.xcstrings"]
supersedes: [ADR-CLARIFY-2026-10-31-001]
superseded-by:
refs: ["owner, 2026-11-30: approval of the plan of SPEC-CLARIFY-2026-11-30-001 (D11, Q3): Cancel in Apps and Upkeep", ADR-CLARIFY-2026-10-31-001, ADR-CLARIFY-2026-10-30-006, ADR-CLARIFY-2026-10-30-007, ADR-CLARIFY-2026-10-26-005, ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-10-29-004, ADR-CLARIFY-2026-10-29-005, ADR-CLARIFY-2026-10-26-002, SPEC-CLARIFY-2026-10-29-012, SPEC-CLARIFY-2026-10-29-021, SPEC-CLARIFY-2026-10-30-015, SPEC-CLARIFY-2026-11-30-001, SPEC-CLARIFY-2026-11-30-004]
---

# The quit prompt has Cancel in Apps and Upkeep; Security asks to quit Chrome while it scans, removes Chrome's cookies and downloads history, and lists the apps macOS allows the camera and microphone

## Rule

- **Apps that keep open the files Clarify cleans.** A step that cleans such files lists the apps among them that are open, and asks the user to quit them, through `AppQuitting` and `QuitAppsPrompt`. The prompt shows each app with Quit, then Ignore (or the step's own label for it: Skip in Upkeep, Continue in Apps), Cancel where the step offers it, and Quit All.
  - Quit and Quit All ask the app to quit, as Quit in the Dock does. Clarify never forces an app to quit, and the app can refuse or ask its user first.
  - Ignore asks nothing.
  - Cancel drops the step: nothing runs and every tick stays as it was. Apps' Uninstall and Reset and Upkeep's Run offer it. Security does not, as it asks while its scan goes on and has no step waiting.
  - While the app is still open, the step leaves the app's files where they are, says so, and does not ask again. In Apps the app's row says "This app is open. Quit it, then clean it again.", and a Reset of an app still open moves nothing.
  - The prompt lists each open copy of a ticked app, as two copies share a bundle id but never a path. It never lists Clarify, an app Clarify protects or an app on an Ignore List, and never asks Clarify to quit. A background helper inside an app does not count as the app being open.
  - While the prompt shows, the list behind it does not change.
  - Security is the first such step. Upkeep's Compact Mail Index and Apps' Uninstall and Reset reuse the same port and prompt rather than building their own.
- **Ticks follow the user.** A `clarify://` link, Open With or a drop that names an app in Apps brings that app forward in the list and changes no tick.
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

ADR-CLARIFY-2026-10-31-001 gave the quit prompt Quit, Ignore and Quit All, and Apps' Uninstall and Reset reused it. The review of 2026-11-27 (SPEC-CLARIFY-2026-11-30-001) found that the prompt left no way back:
- once Uninstall or Reset showed it, every way out went on with the step, and the list behind it could still be changed, which the step then ignored;
- Continue moved the bundle and files of an app that was still open, against the rule that the step leaves them where they are;
- the prompt took another copy of the app, a translocated app of another vendor or Clarify itself for the app the user ticked;
- a `clarify://` link, Open With or a drop replaced the ticks with the app it named, so one press of Uninstall moved that app.

Upkeep's Run had the same single way out once it asked to quit Mail.

## Decision

The owner approved the plan of SPEC-CLARIFY-2026-11-30-001 on 2026-11-30, its D11 and Q3 among it: Apps and Upkeep get Cancel, Security keeps Ignore and Quit All, and Continue keeps the meaning ADR-CLARIFY-2026-10-31-001 gave it.

This record supersedes ADR-CLARIFY-2026-10-31-001 and restates it. Its Chrome card, its camera and microphone rule and what its cards show stay as they were; the quit step gains Cancel, says what stays when an app is still open, and lists only the copies the user ticked.

## Rejected alternatives

- **Keep the prompt without Cancel.** Backing out of Uninstall, Reset or Run would still mean going on with them.
- **Cancel in Security too.** Security asks while its scan runs, with no step waiting to drop.
- **Continue moves the files of an app still open.** The app could write them again, or lose what it holds open (ADR-CLARIFY-2026-10-29-001).
- **Keep the record of 2026-10-31 and add a second one for Cancel.** Two accepted records would describe the same prompt.
- **Revoke a permission from Clarify (`tccutil reset`), as rejected before.** That changes the Mac's privacy settings.

## Consequences

- AGENTS.md's Safety list names each action that touches the Mac:
  - the quit prompt's Quit and Quit All, which can cost an app's unsaved work;
  - Remove of Chrome's cookies, which signs the user out of websites;
  - Remove of Chrome's downloads history, which empties Chrome's Downloads page while the downloaded files stay.
- Cancel touches nothing, so it adds nothing to that list.
- Each Remove of the downloads puts a copy of the history database in the Trash. To undo it, the user quits Chrome and puts `History` from that folder back into Chrome's profile. With Chrome Sync on, Chrome may bring data back.
- `.agents/review/security.md` lists the write into Chrome's database and the read-only read of the TCC database. Without Full Disk Access, the camera card says "Can Ask".
- Clarify's guard denies `sqlite3` on Chrome's profile, as on Mail's data and the TCC databases, so an agent gives the owner such a command (ADR-CLARIFY-2026-10-26-005). `CLAUDE.md` lists the rule, and `test_guard.py` pins it.

## Confirmation

`QuitAppsPromptTests`, `AppsQuitFlowTests`, `UpkeepQuitMailTests`, `SecurityQuitPromptTests`, `AppsDeepLinkFlowTests`, `make -C app check`, `make -C app snapshots` and `make -C app snapshots-vi`.
