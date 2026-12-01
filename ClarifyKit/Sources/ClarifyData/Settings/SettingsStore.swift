import AppKit
import ClarifyDomain

public enum SettingsStore {
    /// The key of the saved choice of modules. A choice saved under an earlier key is not read, so it never half
    /// applies to the renamed pillars (ADR-CLARIFY-2026-12-01-001).
    public static let scanningNodesKey = "clarify.settings.checkupPillars"

    /// The modules Checkup scans until the user saves a choice: all five (ADR-CLARIFY-2026-10-30-002).
    public static let defaultScanningNodes: Set<String> = [
        "junkSweep", "security", "upkeep", "apps", "fileReview",
    ]

    public static func enabledScanningNodes() -> Set<String> {
        if let saved = UserDefaults.standard.stringArray(forKey: scanningNodesKey) {
            return Set(saved)
        }
        return defaultScanningNodes
    }

    public static func saveEnabledScanningNodes(_ nodes: Set<String>) {
        UserDefaults.standard.set(Array(nodes).sorted(), forKey: scanningNodesKey)
    }

    public static func loadIgnoredPaths() -> [String: [String]] {
        guard let data = UserDefaults.standard.data(forKey: "clarify.settings.ignoredPathsJSON"),
            let decoded = try? JSONDecoder().decode([String: [String]].self, from: data)
        else {
            return [:]
        }
        return decoded
    }

    public static func saveIgnoredPaths(_ map: [String: [String]]) {
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: "clarify.settings.ignoredPathsJSON")
        }
    }

    public static func isPathIgnored(_ path: String, categoryRawValue: String? = nil) -> Bool {
        IgnoreList(loadIgnoredPaths()).contains(path, category: categoryRawValue)
    }

    public static func loadSkippedAppUpdates() -> [String: String] {
        guard let data = UserDefaults.standard.data(forKey: "clarify.updater.skippedVersions"),
            let decoded = try? JSONDecoder().decode([String: String].self, from: data)
        else {
            return [:]
        }
        return decoded
    }

    public static func skipAppUpdate(bundleID: String, version: String) {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty, !version.isEmpty else { return }
        var map = loadSkippedAppUpdates()
        map[key] = version
        if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: "clarify.updater.skippedVersions")
        }
    }

    public static func unskipAppUpdate(bundleID: String) {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        var map = loadSkippedAppUpdates()
        map.removeValue(forKey: key)
        if map.isEmpty {
            UserDefaults.standard.removeObject(forKey: "clarify.updater.skippedVersions")
        } else if let data = try? JSONEncoder().encode(map) {
            UserDefaults.standard.set(data, forKey: "clarify.updater.skippedVersions")
        }
    }

    public static func loadIgnoredTrashPromptBundleIDs() -> Set<String> {
        let saved = UserDefaults.standard.stringArray(forKey: "clarify.trashPrompt.ignoredBundleIDs") ?? []
        return Set(saved.map { $0.lowercased() })
    }

    public static func ignoreInTrashPrompt(bundleID: String) {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        var current = loadIgnoredTrashPromptBundleIDs()
        current.insert(key)
        UserDefaults.standard.set(Array(current).sorted(), forKey: "clarify.trashPrompt.ignoredBundleIDs")
    }

    /// Takes `bundleID` off the Trash prompt's silenced list, and the saved key away once the list is empty.
    public static func askAgainInTrashPrompt(bundleID: String) {
        let key = bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return }
        var current = loadIgnoredTrashPromptBundleIDs()
        guard current.remove(key) != nil else { return }
        if current.isEmpty {
            UserDefaults.standard.removeObject(forKey: "clarify.trashPrompt.ignoredBundleIDs")
        } else {
            UserDefaults.standard.set(Array(current).sorted(), forKey: "clarify.trashPrompt.ignoredBundleIDs")
        }
    }

    public static func hasFullDiskAccess() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        // Reading system or user TCC.db is strictly gated by kTCCServiceSystemPolicyAllFiles (Full Disk Access).
        // Without Full Disk Access, open(..., O_RDONLY) fails with EPERM (Operation not permitted).
        if let fh = FileHandle(forReadingAtPath: "/Library/Application Support/com.apple.TCC/TCC.db") {
            try? fh.close()
            return true
        }
        if let fh = FileHandle(forReadingAtPath: "\(home)/Library/Application Support/com.apple.TCC/TCC.db") {
            try? fh.close()
            return true
        }
        return false
    }

    /// The disk space the Trash takes, nil when it cannot be read or the task walking it is cancelled before the walk
    /// ends.
    public static func currentTrashSizeBytes() -> Int64? {
        guard let trashURL = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first else {
            return nil
        }
        return trashSize(at: trashURL)
    }

    /// The disk space the files and folders in `folder` take, hidden ones and package contents included, or nil
    /// when `folder` cannot be listed, as macOS keeps the Trash from an app without Full Disk Access, or when the task
    /// walking it is cancelled before the walk ends: a cancelled walk never hands back part of a total, and a folder
    /// it cannot read never reads as empty.
    static func trashSize(at folder: URL) -> Int64? {
        guard (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) != nil else {
            return nil
        }
        var total: Int64 = 0
        if let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.fileSizeKey, .totalFileAllocatedSizeKey],
            options: []
        ) {
            for case let url as URL in enumerator {
                if Task.isCancelled { return nil }
                if let vals = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]) {
                    total += Int64(vals.totalFileAllocatedSize ?? vals.fileSize ?? 0)
                }
            }
        }
        return total
    }

    public static func currentDiskSpace() -> (freeBytes: Int64, totalBytes: Int64)? {
        diskSpace(of: URL(fileURLWithPath: "/"))
    }

    /// The free and total space of the volume `url` is on, nil when either cannot be read: never a size made up in
    /// their place.
    static func diskSpace(of url: URL) -> (freeBytes: Int64, totalBytes: Int64)? {
        guard
            let vals = try? url.resourceValues(forKeys: [
                .volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey,
            ]),
            let free = vals.volumeAvailableCapacityForImportantUsage, let total = vals.volumeTotalCapacity
        else { return nil }
        return (free, Int64(total))
    }
}
