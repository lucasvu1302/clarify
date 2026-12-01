# Clarify v1 Engineering Specification

> Note: Clarify is engineered under the Original Intellectual Property & Architecture Policy ([ADR-CLARIFY-2026-10-24-002](../../decisions/ADR-CLARIFY-2026-10-24-002-original-architecture-policy.md)). All architectures, data models, protocols, and algorithms documented herein are developed strictly from macOS public APIs, POSIX standards, and original technical requirements.

---

## 1. Executive Summary & Goals

**Clarify** is an all-in-one native macOS utility built in Swift 6 for macOS 26+ (Tahoe and later). Clarify is distributed outside the Mac App Store without the App Sandbox ([ADR-CLARIFY-2026-10-24-001](../../decisions/ADR-CLARIFY-2026-10-24-001-native-swift-app-outside-app-store.md)), enabling high-performance scanning, system-level cleanup and live hardware telemetry. Its target design adds root-level maintenance through a launchd helper, which is not built: today Clarify is one process, and Upkeep runs its maintenance commands as the user ([ADR-CLARIFY-2026-10-25-001](../../decisions/ADR-CLARIFY-2026-10-25-001-port-prototype-into-clean-architecture.md)).

---

## 2. Multi-Process Architecture & IPC Topology

> Target design ([ADR-CLARIFY-2026-10-24-003](../../decisions/ADR-CLARIFY-2026-10-24-003-full-featured-system-utility-architecture.md)), not built yet. Today Clarify is one process ([ADR-CLARIFY-2026-10-25-001](../../decisions/ADR-CLARIFY-2026-10-25-001-port-prototype-into-clean-architecture.md)): the menu bar panel lives in the app, Upkeep runs its maintenance commands as the user, and Clarify installs no helper.

The target design separates user interaction, background monitoring, and privileged execution into three isolated processes:

```mermaid
flowchart TD
    subgraph UserSpace ["User Session (Aqua Context)"]
        MainApp["Clarify.app (Main GUI: AppKit + SwiftUI)"]
        MenuBarApp["ClarifyMenuBar.app (Login Item: Status Item Agent)"]
    end

    subgraph DaemonSpace ["System Context (Root)"]
        RootHelper["ClarifyHelper (launchd Daemon via SMAppService)"]
    end

    MainApp <--> |NSXPCConnection (Bidirectional, Team ID checked)| RootHelper
    MenuBarApp <--> |NSXPCConnection (Telemetry & Actions)| MainApp
    MenuBarApp <--> |IOKit & Mach Host APIs (Local Sensors)| Sensors[Hardware Telemetry]
```

### 2.1 Process Responsibilities
1. **`Clarify.app` (`com.lucasvu-labs.clarify`)**:
   - The primary interactive application.
   - Hosts all scanner coordinators, view models, Storage Map visualizer, and UI state.
   - Performs direct user-level deletions and non-privileged inspections.
2. **`ClarifyMenuBar.app` (`com.lucasvu-labs.clarify.menu`)**:
   - Lightweight status bar application (`LSUIElement = true`).
   - Polls hardware sensors via Mach APIs and IOKit at throttled intervals (2s active, 10s idle).
   - Provides quick memory release and system status popover.
3. **`ClarifyHelper` (`com.lucasvu-labs.clarify.helper`)**:
   - Embedded root daemon in `Contents/MacOS/ClarifyHelper`.
   - Installed via `SMAppService.daemon(plistName: "com.lucasvu-labs.clarify.helper.plist")`.
   - Handles: DNS flush (`mDNSResponder`), Spotlight rebuild (`mdutil`), and deletion of root-owned system caches.

---

## 3. Core Functional Subsystems (The 10 Feature Modules)

### Module 1: Checkup Orchestrator
- **Mission**: One scan that shows what Clarify finds in five areas, and a Run that cleans the junk the user leaves ticked.
- **Workflow**:
  1. Runs five steps in turn: `JunkScanner` (Junk Sweep), `PersistenceScanner` (Security), `MaintenanceService` (Upkeep), `ApplicationsService` with its update check (Apps) and `FileReviewScanner` (File Review). A step turned off in Settings › Scanning looks at nothing, and its card says it was skipped.
  2. Gathers what each step found into a `CheckupReport`: the junk's size, the threats, the maintenance tasks, the apps with an update and the large files, with no estimate, and no number for a step turned off.
  3. Its "Run" action moves the junk left ticked, on Junk Sweep's card and in its review, to the Trash. It removes no threat, runs no task and installs no update; each of those reviews says where to act.

### Module 2: Junk Sweep Engine
- **Target Directories & Heuristics**:
  - **User Caches**: `~/Library/Caches/` (excludes active databases, Spotify offline caches, browser active profiles).
  - **System Logs**: `~/Library/Logs/`, `/Library/Logs/`, `/var/log/`.
  - **Xcode developer data**:
    - DerivedData: `~/Library/Developer/Xcode/DerivedData/`
    - CoreSimulator Caches: `~/Library/Developer/CoreSimulator/Caches/`
    - Xcode Archives: `~/Library/Developer/Xcode/Archives/`
  - **Incomplete Downloads**: `~/Downloads/` matching `.crdownload`, `.download`, `.part` with age > 24 hours.
  - **System Caches**: `/Library/Caches/` and coresymbolicationd's cache, measured by the daemon (`/System/Library/Caches/com.apple.coresymbolicationd`); Clean moves the cache to the Trash with the administrator's password.
  - **Universal Binaries**: the user's own apps in `/Applications/` and `~/Applications/` carrying code for another processor than the Mac's; Clean cuts it out of a copy whose signature it checks and that must hold no code for another processor, and puts the original app in the Trash; when the cut leaves any, the app stays as it was and the row says Clarify could not cut it. On a Mac whose `ditto` keeps that code in its copy of one of macOS's own programs, the scan lists none (ADR-CLARIFY-2026-12-01-002). Apple's apps, Clarify and apps installed for all users are left out, and so are apps' language folders, whose removal breaks a signature (ADR-CLARIFY-2026-10-30-004).

### Module 3: Upkeep Engine
- **Maintenance Tasks**, each run only when the user ticks it and presses Run:
  - **Flush DNS Cache**: runs `dscacheutil -flushcache` and `killall -HUP mDNSResponder`, as root after the administrator's password (ADR-CLARIFY-2026-10-30-007).
  - **Reindex Spotlight**: runs `mdutil -E /System/Volumes/Data`, as root after the same password, which erases the index of the startup disk's Data volume for Spotlight to build again. It counts as done only when that index's scan base time changed.
  - **Compact Mail Index**: runs `sqlite3` with `VACUUM;` on each `~/Library/Mail/V*/MailData/Envelope Index`, never while Mail runs: Run asks to quit Mail first, or skips the task, and it counts as done only once it compacted one (ADR-CLARIFY-2026-10-30-007).

### Module 4: Apps Manager (Uninstaller & Leftovers)
- **Scanning Engine**:
  - Indexes `/Applications` and `~/Applications`.
  - Reads each bundle's `CFBundleIdentifier` and versions.
- **Leftovers Heuristic** (ADR-CLARIFY-2026-10-30-008):
  - Scans the places of `~/Library` where apps keep items under their bundle id: `Containers`, `Application Support`, `Caches`, `Preferences` and `Preferences/ByHost`, `Saved Application State`, `HTTPStorages`, `WebKit`, `Cookies`, `Logs` and `Application Scripts`; only names shaped like a bundle id.
  - Matches each item against the bundle ids of the apps installed anywhere (Spotlight, the application folders, the bundles inside each app, the running apps and Clarify) and their vendors.
  - Identifies leftover files whose app is no longer installed, one leftover per app, at what they measure.
  - When Spotlight cannot list the apps on the Mac, lists no leftover and says it could not check.

### Module 5: Storage Map (Interactive Visual Disk Map)
- **Data Structure**: Hierarchical N-ary tree (`StorageMapNode`).
- **APFS Traversal**:
  - Reads `stat` attributes (`st_size`, `st_blocks`, `st_ino`).
  - Implements inode deduplication (`visitedInodes: Set<ino_t>`) to correctly account for hard-links and APFS clones without double-counting.
- **Visualization Layout**:
  - Treemap / Circular Bubble Packing algorithm mapping file sizes to relative circle areas: $r = \sqrt{\text{size} / \pi}$.
  - Supports non-blocking animated drill-down into directories.

### Module 6: File Review & Large Unopened Files
- **Large Unopened Scanner**:
  - Files of 50 MiB or more not opened for a year or more, or of 20 MB or more when no such file exists.
  - Size filters: Huge, Average, Small.
- **Duplicate File Finder**:
  - Two-stage detection:
    1. Size matching: Group files by exact byte size.
    2. Quick Hash: SHA-256 of the size and the first 64 KiB, with the middle and last 64 KiB for a file over 128 KiB.
    3. Full Hash: Compute full SHA-256 only when quick hashes collide.
- **Disk Images and Installers**:
  - Lists `.dmg`, `.iso` and `.pkg` files in the folders it scans.

### Module 7: Privacy & Trace Eraser
- **Browser History & Cookies**, counted and never cleared:
  - Safari: counts the visits in `~/Library/Safari/History.db`, read from a copy.
  - Chrome: counts the cookies, history and autofill under `~/Library/Application Support/Google/Chrome/Default/`, read from copies; nothing of Chrome's is moved.
- **System Activity**:
  - Clears the Recent Items lists (`com.apple.sharedfilelist`) the user ticks.
  - Lists the apps whose `Info.plist` says why they would use the camera or the microphone.

### Module 8: Security Scanner
- **Persistence Verification**:
  - Scans user and system `LaunchAgents` and `LaunchDaemons` for programs whose signature is broken or tampered, and for scripts running from `/tmp` or hidden folders (`~/.hidden`).
  - Checks the signatures of the running processes' programs.
  - Inspects Chrome extensions for broad permissions (script injection, broad origin access).
- **Code Signature Verification**:
  - Checks binaries with `SecStaticCodeCheckValidity`, a basic check with no requirement. A broken or tampered signature makes an item suspicious; a program with no signature is not flagged. A launch item is called signed only when its program passes this check.
- **Apps Still Open**: As the scan starts, it asks to quit Google Chrome if it is open, so Chrome's cookies and downloads history can be removed (Quit, Quit All, Ignore). Quit asks the app to quit as the Dock does; Ignore leaves it open, and Remove then leaves Chrome's files while Chrome is open (ADR-CLARIFY-2026-11-30-003).
- **Chrome's Privacy Items**: Counts Chrome's autofill, browsing history, cookies and downloads, and removes the two it ticks to start with, the cookies and the downloads history, while Chrome is closed: the cookies database goes to the Trash, and the downloads leave Chrome's history database once a copy of it is in the Trash (ADR-CLARIFY-2026-11-30-003).
- **Camera and Microphone**: Lists the apps macOS allows to use the camera or the microphone, read only from the user's TCC database with Full Disk Access; without it, the apps whose Info.plist says why they would ask. Changing a permission stays in System Settings.
- **Files Scanned**: The malware scan's count is the files it reads past, not the folders it walks into.

### Module 9: Menu Bar Companion & Real-Time Telemetry
- **Sensor Telemetry**:
  - **CPU**: `host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, ...)` computing user, system, idle percentages across all cores.
  - **RAM**: `host_statistics64(mach_host_self(), HOST_VM_INFO64, ...)` computing active, inactive, wired, and compressed memory.
  - **Battery**: IOPowerSources for the charge and charging state, and the AppleSmartBattery service for the cycle count, health and temperature.
  - **Storage**: the startup volume's capacity available for important usage, with `statvfs` as the fallback.
  - **Network**: `getifaddrs` sampling cumulative byte counters per interface (`en0`, `en1`) to calculate real-time KB/s upload and download speeds.

### Module 10: Safety Guard & Exclusion Whitelist
- **Immutability Policies**:
  - Absolute exclusion for macOS System paths (`/System`, `/bin`, `/sbin`, `/usr/bin`, `/usr/sbin`, `/Library/Apple`).
  - Critical user folders: `~/Documents`, `~/Desktop`, `~/Pictures`, `~/Music`, `~/Movies`, `~/Library/Mobile Documents` (iCloud Drive).
- **Safety Transaction Protocol**:
  1. Pre-flight check: `SafetyExclusionPolicy` checks the path against its lists.
  2. Action: `TrashMover` moves the item to the Trash; Clarify deletes nothing for good ([ADR-CLARIFY-2026-10-29-001](../../decisions/ADR-CLARIFY-2026-10-29-001-removals-move-only-what-is-ticked.md)).

---

## 4. Security & Privileged Helper Protocol

> Target design ([ADR-CLARIFY-2026-10-24-003](../../decisions/ADR-CLARIFY-2026-10-24-003-full-featured-system-utility-architecture.md)), not built: Clarify installs no helper today, and asks for no administrator password ([ADR-CLARIFY-2026-10-30-002](../../decisions/ADR-CLARIFY-2026-10-30-002-settings-asks-only-for-what-clarify-uses.md)).

### XPC Mutual Code Signature Validation
```swift
func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
    // 1. Enforce requirement that connecting client shares the exact Developer ID Team ID
    let requirement = "anchor apple generic and certificate leaf[subject.OU] = \"\(TeamIdentifier)\""
    var secRequirement: SecRequirement?
    SecRequirementCreateWithString(requirement as CFString, [], &secRequirement)
    
    // 2. Validate client process audit token
    return SecCodeCheckValidity(...) == errSecSuccess
}
```
