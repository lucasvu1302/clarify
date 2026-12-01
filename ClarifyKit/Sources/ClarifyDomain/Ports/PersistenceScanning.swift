import Foundation

/// Reads launch agents and daemons for the Protection screen and Checkup.
public protocol PersistenceScanning: Sendable {
    func scanBackgroundPersistence(onProgress: @Sendable @escaping (Double) -> Void) async -> [PersistenceItem]
    func scanAllPersistenceItems(onProgress: @Sendable @escaping (Double) -> Void) async -> [PersistenceItem]
    func scanProtectionAuditSnapshot() async -> ProtectionAuditSnapshot
    func scanDeepMalwareFiles(
        onFileInspected: @Sendable @escaping (String, Int) -> Void
    ) async -> (scannedFilesCount: Int, threats: [PersistenceItem])
    /// Clears the Recent Items lists given and returns, for each list it emptied, how many items it held before; a list
    /// it cannot read, before or after, or that still holds items afterwards is left out.
    func clearRecentItems(_ lists: [RecentItemsList]) async -> [RecentItemsList: Int]
    /// Removes Chrome's traces given, only while Chrome is closed, and returns, for each it removed, how many items it
    /// held before; one it could not remove, or that Chrome kept because it was open, is left out. Nothing is deleted
    /// for good: the Trash holds what was there (ADR-CLARIFY-2026-11-30-003).
    func removeChromeTraces(_ traces: [ChromeTrace]) async -> [ChromeTrace: Int]
    /// Moves each threat's file to the Trash, unless Clarify must leave it alone, and says what happened to each, in
    /// order.
    func removeThreats(_ threats: [PersistenceItem]) async -> [ThreatRemovalOutcome]
}

/// A scanner that does not audit counts nothing, and one with no deep scan reads no file and finds nothing.
extension PersistenceScanning {
    public func scanProtectionAuditSnapshot() async -> ProtectionAuditSnapshot {
        ProtectionAuditSnapshot()
    }
    public func scanDeepMalwareFiles(
        onFileInspected: @Sendable @escaping (String, Int) -> Void
    ) async -> (scannedFilesCount: Int, threats: [PersistenceItem]) {
        (0, [])
    }
}
