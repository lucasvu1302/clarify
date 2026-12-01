import ClarifyDomain
import Foundation

/// The deep scan's walk for `PersistenceScanner`: the top-level apps' signatures, then the scripts of nine folders,
/// checked against the stealer heuristics.
struct DeepFileAuditor: Sendable {
    let roots: PersistenceScanner.Roots
    let verifySignature: @Sendable (String) -> (isTampered: Bool, isValid: Bool, teamID: String?)

    /// The folders the walk goes through, in order.
    var scanRoots: [URL] {
        let home = roots.home
        // The user's and this Mac's persistence, apps, application support and the Downloads folder
        return [
            roots.library.appendingPathComponent("PrivilegedHelperTools"),
            roots.library.appendingPathComponent("LaunchAgents"),
            roots.library.appendingPathComponent("LaunchDaemons"),
            home.appendingPathComponent("Library/LaunchAgents"),
            roots.applications,
            home.appendingPathComponent("Applications"),
            roots.library.appendingPathComponent("Application Support"),
            home.appendingPathComponent("Library/Application Support"),
            home.appendingPathComponent("Downloads"),
        ]
    }

    /// The top-level apps whose main executable has a broken or tampered signature.
    func tamperedApplications() -> [PersistenceItem] {
        let fm = FileManager.default
        let home = roots.home
        var detectedThreats: [PersistenceItem] = []

        // Step 1: Verify top-level .app main executable code signatures via Security.framework
        for appRoot in [roots.applications, home.appendingPathComponent("Applications")]
        where fm.fileExists(atPath: appRoot.path) {
            let bundles =
                (try? fm.contentsOfDirectory(
                    at: appRoot,
                    includingPropertiesForKeys: nil,
                    options: [.skipsHiddenFiles]
                )) ?? []
            for bundleURL in bundles where bundleURL.pathExtension == "app" {
                if let bundle = Bundle(url: bundleURL), let execURL = bundle.executableURL {
                    let sig = verifySignature(execURL.path)
                    if sig.isTampered {
                        detectedThreats.append(
                            PersistenceItem(
                                name: bundleURL.lastPathComponent,
                                location: .loginItem,
                                executablePath: execURL.path,
                                isSuspicious: true,
                                reason: String(localized: "Corrupted or tampered application binary signature")
                            ))
                    }
                }
            }
        }
        return detectedThreats
    }

    struct DeepScanCheckpoint: Sendable {
        let label: String
        let fileCount: Int
    }

    func collectAndAuditDirectoryBatches(
        at root: URL,
        startingFileCount: Int
    ) -> (finalCount: Int, checkpoints: [DeepScanCheckpoint], threats: [PersistenceItem]) {
        let fm = FileManager.default
        var currentCount = startingFileCount
        var checkpoints: [DeepScanCheckpoint] = []
        var threats: [PersistenceItem] = []

        let scriptExts: Set<String> = ["sh", "command", "py", "scpt", "osascript"]

        guard
            let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
        else {
            return (currentCount, checkpoints, threats)
        }

        var filesSinceLastCheckpoint = 0
        var latestLabel = root.lastPathComponent

        for case let fileURL as URL in enumerator {
            if Task.isCancelled { break }
            let p = fileURL.path
            // Skip browser HTTP/GPU/IndexedDB cache trees (the persistence scan audits Chrome's extensions)
            if p.contains("/Caches/")
                || p.contains("/CacheStorage/")
                || p.contains("/Code Cache/")
                || p.contains("/GPUCache/")
                || p.contains("/Service Worker/")
                || p.contains("/IndexedDB/")
                || p.contains("/ZaloData/")
                || p.contains("/Switchboard/")
                || p.contains("/Google/Chrome/")
            {
                enumerator.skipDescendants()
                continue
            }
            // "files scanned" counts files: the walk goes into folders and packages and counts what they hold, not the
            // folders themselves (spec 30-015, R5).
            if (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
                currentCount += 1
                filesSinceLastCheckpoint += 1
            }

            // A script's first 8 KiB, read for the stealer heuristics; its path labels the next report.
            if scriptExts.contains(fileURL.pathExtension.lowercased()),
                let headerData = readPrefixData(of: fileURL, maxBytes: 8_192), !headerData.isEmpty
            {
                latestLabel = Self.label(forPath: p)
                if let text = String(data: headerData, encoding: .utf8)?.lowercased(),
                    PersistenceScanner.looksLikeKeychainStealer(text)
                {
                    threats.append(
                        PersistenceItem(
                            name: fileURL.lastPathComponent,
                            location: .loginItem,
                            executablePath: p,
                            isSuspicious: true,
                            reason: String(localized: "Script that looks like a Keychain password stealer")
                        ))
                }
            }

            if filesSinceLastCheckpoint >= 1_400 {
                checkpoints.append(
                    DeepScanCheckpoint(
                        label: latestLabel,
                        fileCount: currentCount
                    ))
                filesSinceLastCheckpoint = 0
            }
        }

        if filesSinceLastCheckpoint > 0 {
            checkpoints.append(
                DeepScanCheckpoint(
                    label: latestLabel,
                    fileCount: currentCount
                ))
        }

        return (currentCount, checkpoints, threats)
    }

    /// A path as the deep scan's card shows it: its last 34 characters after "..." when it is longer than 36.
    static func label(forPath path: String) -> String {
        path.count > 36 ? "...\(path.suffix(34))" : path
    }

    private func readPrefixData(of url: URL, maxBytes: Int) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        return try? handle.read(upToCount: maxBytes)
    }
}
