import Foundation

/// Clarify's saved scanning preferences and ignore list, and the disk facts Settings shows.
public protocol SettingsRepository: Sendable {
    var defaultScanningNodes: Set<String> { get }
    func enabledScanningNodes() -> Set<String>
    func saveEnabledScanningNodes(_ nodes: Set<String>)
    func loadIgnoredPaths() -> [String: [String]]
    func saveIgnoredPaths(_ map: [String: [String]])
    /// Whether `path` is ignored, by the rule `IgnoreList` holds. A caller that checks many paths reads
    /// `loadIgnoredPaths()` once into an `IgnoreList` instead of reading the list for each path.
    func isPathIgnored(_ path: String, categoryRawValue: String?) -> Bool
    func hasFullDiskAccess() -> Bool
    /// The disk space the Trash takes, nil when the Trash cannot be read, as macOS keeps it from an app without Full
    /// Disk Access, or when the task walking it is cancelled before the walk ends.
    func currentTrashSizeBytes() -> Int64?
    /// The free and total space of the startup volume, nil when it cannot be read.
    func currentDiskSpace() -> (freeBytes: Int64, totalBytes: Int64)?
    /// Versions the user chose to skip in the Updater, keyed by lowercased bundle identifier.
    func loadSkippedAppUpdates() -> [String: String]
    func skipAppUpdate(bundleID: String, version: String)
    func unskipAppUpdate(bundleID: String)
    /// Bundle identifiers silenced with "Don't Ask Again" in the Trash leftover prompt, lowercased.
    func loadIgnoredTrashPromptBundleIDs() -> Set<String>
    func ignoreInTrashPrompt(bundleID: String)
    /// Lets the Trash leftover prompt ask about `bundleID` again: Settings › General's Ask Again.
    func askAgainInTrashPrompt(bundleID: String)
}

extension SettingsRepository {
    /// Whether `path` is in any category of the ignore list.
    public func isPathIgnored(_ path: String) -> Bool {
        isPathIgnored(path, categoryRawValue: nil)
    }
}
