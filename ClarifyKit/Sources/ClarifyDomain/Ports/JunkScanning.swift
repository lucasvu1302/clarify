import Foundation

/// Finds junk files for Junk Sweep and Checkup.
public protocol JunkScanning: Sendable {
    func scanAllJunk(onProgress: @Sendable @escaping (Double) -> Void) async -> JunkScanResult
    /// Moves each item to the Trash and says what happened to each, in order.
    func cleanItems(_ items: [JunkItem]) async -> [RemovalOutcome]
}
