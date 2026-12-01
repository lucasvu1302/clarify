import AppKit
import ClarifyDomain
import Foundation

// The scanner hands its work to helpers in files of their own: LaunchItemAuditor, DeepFileAuditor, PrivacyAuditReader,
// CodeSignatureVerifier, ThreatRemover, ChromeTraceRemover and RecentItemsLists.

/// Security's scans, all of them Clarify's own checks (ADR-CLARIFY-2026-10-29-005): the persistence scan's layers
/// (running apps, malware's drop paths, launch agents and daemons, crontabs, Chrome's extensions and Downloads), the
/// deep scan's walk of nine folders, the privacy audit, Remove, the clearing of Recent Items and the removal of
/// Chrome's cookies and downloads history.
public actor PersistenceScanner {
    /// The folders and files a scan reads: the user's home, this Mac's library and applications folders, the crontabs
    /// and the paths known malware drops.
    struct Roots: Sendable {
        let home: URL
        let library: URL
        let applications: URL
        let cronPaths: [String]
        let malwareDropPaths: [(path: String, threatName: String)]

        /// This Mac's, read as a scanner is made.
        static var live: Roots {
            Roots(
                home: FileManager.default.homeDirectoryForCurrentUser, library: URL(fileURLWithPath: "/Library"),
                applications: URL(fileURLWithPath: "/Applications"), cronPaths: ["/etc/crontab", "/usr/lib/cron/tabs"],
                malwareDropPaths: PersistenceScanner.knownMalwareDropPaths)
        }
    }

    /// Counts and clears the Recent Items lists.
    struct RecentItems: Sendable {
        /// How many items each list holds; a list that cannot be read is left out, every one of them when the lists'
        /// functions cannot be found.
        let count: @Sendable () -> [RecentItemsList: Int]
        let clear: @Sendable ([RecentItemsList]) -> Void

        /// This Mac's lists, through CoreServices.
        static let live = RecentItems(count: { RecentItemsLists.count() }, clear: { RecentItemsLists.clear($0) })
    }

    let roots: Roots
    /// The running apps' names, executables and bundle ids.
    let runningProcesses: @Sendable () async -> [(name: String, path: String, bundleID: String?)]
    /// Whether a binary's signature is broken, whether it passed the check, and its team.
    let verifySignature: @Sendable (String) -> (isTampered: Bool, isValid: Bool, teamID: String?)
    /// The scan's layers, the deep scan's own walk, the privacy audit and the cleanup, over the folders and fakes this
    /// scanner was given.
    let launchItems: LaunchItemAuditor
    let deepFiles: DeepFileAuditor
    let privacy: PrivacyAuditReader
    let remover: ThreatRemover
    /// Chrome's cookies and downloads history, which Security's Chrome card removes.
    let chrome: ChromeTraceRemover
    /// The Recent Items lists, which a clearing clears and counts again.
    let recentItems: RecentItems

    public init() {
        self.init(
            roots: .live, runningProcesses: { await PersistenceScanner.liveRunningProcesses() },
            trash: { try TrashMover.live.move($0) }, recentItems: .live,
            verifySignature: { CodeSignatureVerifier.verifyBinarySignature(at: $0) },
            locateApp: PrivacyAuditReader.liveLocateApp)
    }

    /// A scanner that reads `roots` and goes through the given processes, Trash, Recent Items, signature check and
    /// app locator, for the tests: none of them defaults to the live one.
    init(
        roots: Roots,
        runningProcesses: @escaping @Sendable () async -> [(name: String, path: String, bundleID: String?)],
        trash: @escaping @Sendable (URL) throws -> Void, recentItems: RecentItems,
        verifySignature: @escaping @Sendable (String) -> (isTampered: Bool, isValid: Bool, teamID: String?),
        locateApp: @escaping @Sendable (String) -> String?
    ) {
        self.roots = roots
        self.runningProcesses = runningProcesses
        self.verifySignature = verifySignature
        launchItems = LaunchItemAuditor(roots: roots)
        deepFiles = DeepFileAuditor(roots: roots, verifySignature: verifySignature)
        privacy = PrivacyAuditReader(roots: roots, recentItems: recentItems, locateApp: locateApp)
        chrome = ChromeTraceRemover(profile: privacy.chromeProfile, trash: TrashMover(trash))
        self.recentItems = recentItems
        remover = ThreatRemover(
            trash: TrashMover(trash),
            policy: ThreatRemovalPolicy(
                applicationFolders: ThreatRemover.withRealPaths([
                    roots.applications, roots.home.appendingPathComponent("Applications"),
                ]),
                handEditedPaths: ThreatRemover.withRealPaths(roots.cronPaths.map { URL(fileURLWithPath: $0) })))
    }

    // Paths known macOS malware drops, each with the threat's name
    static let knownMalwareDropPaths: [(path: String, threatName: String)] = [
        ("/tmp/.amos", "Trojan.MacOS.AMOS.Stealer"),
        ("/private/tmp/.amos", "Trojan.MacOS.AMOS.Stealer"),
        ("/tmp/osalogging", "Trojan.MacOS.MacStealer"),
        ("/Library/Application Support/MacMechanic", "Adware.MacOS.MacMechanic"),
        ("/Library/Application Support/AdvancedMacCleaner", "Adware.MacOS.AdvancedMacCleaner"),
        ("/Library/LaunchAgents/com.pcv.hlpramc.plist", "Adware.MacOS.Bundlore"),
        ("/Users/Shared/.cloudchat", "Trojan.MacOS.CloudChat"),
        ("/private/var/tmp/.cuckoo", "Spyware.MacOS.Cuckoo"),
    ]

    public func scanBackgroundPersistence(
        onProgress: @Sendable @escaping (Double) -> Void
    ) async -> [PersistenceItem] {
        let all = await scanAllPersistenceItems(onProgress: onProgress)
        return all.filter(\.isSuspicious)
    }

    public func scanAllPersistenceItems(
        onProgress: @Sendable @escaping (Double) -> Void
    ) async -> [PersistenceItem] {
        // Layer 0: the running apps
        let runningExecPaths = await runningProcesses()
        // A binary several layers name is checked once a scan.
        let signatures = CodeSignatureVerifier(verify: verifySignature)
        return launchItems.audit(runningExecPaths: runningExecPaths, signatures: signatures, onProgress: onProgress)
    }

    public func scanDeepMalwareFiles(
        onFileInspected: @Sendable @escaping (String, Int) -> Void
    ) async -> (scannedFilesCount: Int, threats: [PersistenceItem]) {
        // A cancelled scan stops at its next check; the screen that cancelled it drops what it returns.
        guard !Task.isCancelled else { return (0, []) }

        let fm = FileManager.default
        var detectedThreats: [PersistenceItem] = []
        var totalFiles = 0

        // Step 1: Verify top-level .app main executable code signatures via Security.framework
        detectedThreats.append(contentsOf: deepFiles.tamperedApplications())

        // Step 2: Walk the nine folders, reading each script for the stealer heuristics
        for root in deepFiles.scanRoots where fm.fileExists(atPath: root.path) {
            if Task.isCancelled { break }
            let batches = deepFiles.collectAndAuditDirectoryBatches(
                at: root,
                startingFileCount: totalFiles
            )
            totalFiles = batches.finalCount
            detectedThreats.append(contentsOf: batches.threats)

            for checkpoint in batches.checkpoints {
                onFileInspected(checkpoint.label, checkpoint.fileCount)
                try? await Task.sleep(nanoseconds: 18_000_000)
            }
        }

        return (totalFiles, detectedThreats)
    }

    public func scanProtectionAuditSnapshot() async -> ProtectionAuditSnapshot {
        privacy.snapshot()
    }

    /// Clears the Recent Items lists given, and no other, and returns, for each list it emptied, how many items it
    /// held before, read before the clear. A list it cannot read, before or after, never counts as emptied, nor does
    /// one still holding items. Nothing goes to the Trash.
    public func clearRecentItems(_ lists: [RecentItemsList]) async -> [RecentItemsList: Int] {
        let before = recentItems.count()
        recentItems.clear(lists)
        let after = recentItems.count()
        var cleared: [RecentItemsList: Int] = [:]
        for list in lists {
            if let held = before[list], after[list] == 0 {
                cleared[list] = held
            }
        }
        return cleared
    }

    public func removeThreats(_ threats: [PersistenceItem]) async -> [ThreatRemovalOutcome] {
        remover.remove(threats)
    }

    /// Removes Chrome's traces given through `ChromeTraceRemover`, and none while Chrome runs: its files are never
    /// moved or changed while Chrome is open (spec 30-015, INV1).
    public func removeChromeTraces(_ traces: [ChromeTrace]) async -> [ChromeTrace: Int] {
        guard await !runningProcesses().contains(where: { $0.bundleID == ChromeTraceRemover.bundleID }) else {
            return [:]
        }
        return chrome.remove(traces)
    }

    /// The running apps' names, executables and bundle ids, read on the main actor.
    private static func liveRunningProcesses() async -> [(name: String, path: String, bundleID: String?)] {
        await MainActor.run {
            NSWorkspace.shared.runningApplications.compactMap {
                app -> (name: String, path: String, bundleID: String?)? in
                guard let url = app.executableURL else { return nil }
                return (app.localizedName ?? url.lastPathComponent, url.path, app.bundleIdentifier)
            }
        }
    }

    /// Whether a path is in a temporary folder or a hidden one, where malware runs from.
    static func isTemporaryOrHiddenPath(_ path: String) -> Bool {
        path.hasPrefix("/tmp/") || path.hasPrefix("/private/tmp/") || path.hasPrefix("/var/tmp/")
            || path.contains("/.hidden/")
    }

    /// Whether a script's lowercased text reads the Keychain and sends it away.
    static func looksLikeKeychainStealer(_ text: String) -> Bool {
        text.contains("security find-generic-password")
            && (text.contains("api.telegram.org/bot") || text.contains("curl -f"))
    }

    /// The size of the file at `url`; 0 for a link, or for a file that cannot be read.
    static func fileSize(at url: URL) -> Int64 {
        guard let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]),
            vals.isSymbolicLink != true,
            let sz = vals.fileSize
        else { return 0 }
        return Int64(sz)
    }
}
