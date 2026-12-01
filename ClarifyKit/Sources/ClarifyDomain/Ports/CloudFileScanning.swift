import Foundation

/// Lists large files in iCloud Drive and the CloudStorage providers for the Cloud Files screen, and takes their
/// copies off this Mac.
public protocol CloudFileScanning: Sendable {
    /// The large files of the user's iCloud Drive and CloudStorage providers.
    func collectCloudEntries() async -> [CloudFileEntry]
    /// Takes each entry's copy off this Mac and says what happened to each, in order.
    func unsyncEntries(_ entries: [CloudFileEntry]) async -> [CloudUnsyncOutcome]
}
