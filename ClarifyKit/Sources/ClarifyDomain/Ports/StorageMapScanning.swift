import Foundation

/// Measures the startup volume and builds the folder tree for the Storage Map screen.
public protocol StorageMapScanning: Sendable {
    /// The startup volume's name and capacity, or nil when they cannot be read.
    func queryVolumeMetrics() -> VolumeMetrics?
    func buildDiskTree(
        rootURL: URL,
        maxDepth: Int,
        onProgress: @Sendable @escaping (String, Double, Int) -> Void
    ) async -> StorageMapNode
    func loadChildren(for node: StorageMapNode) async -> [StorageMapNode]
    /// Moves each picked item to the Trash as it is, a link included, and says what happened to each, in order.
    func removeItems(at urls: [URL]) async -> [RemovalOutcome]
}
