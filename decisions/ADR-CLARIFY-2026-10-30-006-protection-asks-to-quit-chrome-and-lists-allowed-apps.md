---
id: ADR-CLARIFY-2026-10-30-006
status: superseded
date: 2026-10-30
decision-makers: [owner]
scope: ["ClarifyKit/Sources/ClarifyDomain/Ports/AppQuitting.swift", "ClarifyKit/Sources/ClarifyDomain/Models/RunningApps/**", "ClarifyKit/Sources/ClarifyData/RunningApps/**", "ClarifyKit/Sources/ClarifyData/Scanners/PrivacyAuditReader.swift", "ClarifyKit/Sources/ClarifyData/Scanners/DeepFileAuditor.swift", "ClarifyKit/Sources/ClarifyPresentation/Components/QuitAppsPrompt.swift", "ClarifyKit/Sources/ClarifyPresentation/Features/Security/**", "AGENTS.md", ".agents/review/security.md", "Clarify/Localizable.xcstrings"]
supersedes: []
superseded-by: ADR-CLARIFY-2026-10-31-001
refs: ["owner, 2026-10-30: option cards after comparing Security with a commercial cleaner side by side", ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-10-29-004, ADR-CLARIFY-2026-10-29-005, ADR-CLARIFY-2026-10-26-002, SPEC-CLARIFY-2026-10-29-012, SPEC-CLARIFY-2026-10-29-021, SPEC-CLARIFY-2026-10-30-015]
---

# Security asks to quit Chrome while it scans, cleans Chrome's temporary files, and lists the apps macOS allows the camera and microphone

## Rule

- **Apps that keep open the files Clarify cleans.** A step that cleans such files lists the apps among them that are open, and asks the user to quit them, through `AppQuitting` and `QuitAppsPrompt`. The prompt shows each app with Quit, then Ignore and Quit All.
  - Quit and Quit All ask the app to quit, as Quit in the Dock does. Clarify never forces an app to quit, and the app can refuse or ask its user first.
  - Ignore asks nothing.
  - While the app is still open, the step leaves the app's files where they are, says so, and does not ask again.
  - Security is the first such step. Upkeep's Compact Mail Index and Apps' Uninstall reuse the same port and prompt rather than building their own.
- **Security and Google Chrome.** Security asks as its scan starts, and the scan goes on while the prompt shows.
  - Its Google Chrome card counts Chrome's temporary files.
  - Remove moves them to the Trash (ADR-CLARIFY-2026-10-29-001) without asking again, and moves none while Chrome is open.
  - Chrome's cookies, history and autofill stay. Their rows keep saying where to clear them.
- **Camera and microphone.** Security lists the apps macOS allows to use the camera or the microphone, which it reads from the user's privacy database (TCC). It opens the database read only and takes the rows that allow (`auth_value` 2).
  - The card says "N Apps Access Your Mic and Camera".
  - When Clarify cannot read the database, as without Full Disk Access, it lists the apps that can ask, under their own title, as before.
  - Clarify changes no permission: the list still opens Privacy & Security.
- **What the cards show.**
  - "files scanned" counts files, not the folders the deep scan walks into.
  - Where the prototype's artwork is missing, the malware, camera and Recent Items cards draw a white SF Symbol, as Settings does (ADR-CLARIFY-2026-10-26-002).

## Context

On 2026-10-30 the owner compared Security with a commercial cleaner side by side and asked two things: whether Clarify has that cleaner's step for apps still running, and whether Security's logic is right and complete. The comparison found five differences:

- **The running-app sheet.** While the other cleaner scanned, it showed a sheet asking to quit Google Chrome, with Quit, Ignore and Quit All. Its maker's documentation says a browser has to be quit for every one of its items to be found. Clarify had no such step. It needed none, as it cleaned nothing of Chrome's:
  - the owner chose "Báo đúng, bỏ cache" on 2026-10-29 (SPEC-CLARIFY-2026-10-29-012);
  - Chrome's rows became report-only (P6, SPEC-CLARIFY-2026-10-29-021).
- **Mic and camera.** The other cleaner counted 5 apps with access to the microphone and camera, and Clarify "15 Apps Can Ask for Your Mic and Camera". Clarify counted every app in `/Applications` whose Info.plist says why it would ask (P4), because no public API tells which apps macOS allowed. The other cleaner's count matches the apps macOS allows, which its privacy database records.
- **Chrome's count.** The other cleaner counted 2041 Google Chrome temporary files and Clarify 25,879, the sum of Chrome's visits, cookies and autofill entries in its Default profile. That card's title named temporary files that Clarify did not count (spec 021, Non-goals).
- **Files scanned.** The other cleaner showed 351.5K and Clarify 344.9K. Each walks its own places, and Clarify also counted the folders it walked into.
- **Missing pictures.** Three of Clarify's cards left an empty space where the prototype's artwork is missing.

Clarify already reads the TCC database read only for its own permissions (`SystemPermissionProbe`). Its review contract asks for the owner's word before any new read of that database.

## Decision

The owner chose, through option cards:

- **Chrome.** Ask to quit Chrome while the scan runs. Remove after the scan asks nothing more. With Ignore, the card stays and Remove skips Chrome's files while Chrome is open. Remove no cookies.
- **Mic and camera.** "App đã được cấp": the apps macOS allows, with "Can Ask" when that cannot be read.
- **Smaller changes.** Count files only, and draw the three cards' icons.

The quit step is shared: the coordination of 2026-10-30 gives it to Security, and the other modules reuse it.

## Rejected alternatives

- **Keep Chrome report-only (P6), with no prompt.** Security would keep showing a card Clarify does nothing for, unlike the other cleaner.
- **Ask only when Remove is pressed.** The owner chose to ask while the scan runs.
- **Remove Chrome's cookies.** The owner keeps them.
- **Keep "Can Ask" as the only list (P4).** The card's own sentence is about apps that access the devices.
- **Revoke a permission from Clarify (`tccutil reset`).** That changes the Mac's privacy settings, so Open Privacy & Security stays.

## Consequences

- Two new actions touch the Mac, and AGENTS.md's Safety list names them:
  - the prompt's Quit and Quit All, which can cost an app's unsaved work;
  - Remove of Chrome's temporary files.
- A new read-only read of the TCC database, listed in `.agents/review/security.md`. Without Full Disk Access, the camera card says "Can Ask".
- "files scanned" is lower than before.
- The Chrome card has Remove again, now for files it counts and moves. Its rows for cookies, history and autofill stay report-only.
