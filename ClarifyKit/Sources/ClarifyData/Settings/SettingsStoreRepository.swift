import ClarifyDomain
import Foundation

/// `SettingsStore` behind the Domain port, for the Checkup use case and the Settings screens.
public struct SettingsStoreRepository: SettingsRepository {
    public init() {}

    public var defaultScanningNodes: Set<String> { SettingsStore.defaultScanningNodes }

    public func enabledScanningNodes() -> Set<String> { SettingsStore.enabledScanningNodes() }

    public func saveEnabledScanningNodes(_ nodes: Set<String>) { SettingsStore.saveEnabledScanningNodes(nodes) }

    public func loadIgnoredPaths() -> [String: [String]] { SettingsStore.loadIgnoredPaths() }

    public func saveIgnoredPaths(_ map: [String: [String]]) { SettingsStore.saveIgnoredPaths(map) }

    public func isPathIgnored(_ path: String, categoryRawValue: String?) -> Bool {
        SettingsStore.isPathIgnored(path, categoryRawValue: categoryRawValue)
    }

    public func hasFullDiskAccess() -> Bool { SettingsStore.hasFullDiskAccess() }

    public func currentTrashSizeBytes() -> Int64? { SettingsStore.currentTrashSizeBytes() }

    public func currentDiskSpace() -> (freeBytes: Int64, totalBytes: Int64)? { SettingsStore.currentDiskSpace() }

    public func loadSkippedAppUpdates() -> [String: String] { SettingsStore.loadSkippedAppUpdates() }

    public func skipAppUpdate(bundleID: String, version: String) {
        SettingsStore.skipAppUpdate(bundleID: bundleID, version: version)
    }

    public func unskipAppUpdate(bundleID: String) {
        SettingsStore.unskipAppUpdate(bundleID: bundleID)
    }

    public func loadIgnoredTrashPromptBundleIDs() -> Set<String> {
        SettingsStore.loadIgnoredTrashPromptBundleIDs()
    }

    public func ignoreInTrashPrompt(bundleID: String) {
        SettingsStore.ignoreInTrashPrompt(bundleID: bundleID)
    }

    public func askAgainInTrashPrompt(bundleID: String) {
        SettingsStore.askAgainInTrashPrompt(bundleID: bundleID)
    }
}
