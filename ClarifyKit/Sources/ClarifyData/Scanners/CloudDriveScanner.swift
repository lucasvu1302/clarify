import ClarifyDomain
import Foundation

/// Lists the large files of iCloud Drive and the CloudStorage providers that are on this Mac, for the Cloud Files
/// screen, and takes their copies off this Mac by eviction only: it holds no `TrashMover`, so nothing it does moves a
/// file to the Trash (ADR-CLARIFY-2026-10-29-001).
public struct CloudDriveScanner: CloudFileScanning {
    /// The user's iCloud Drive folder.
    let iCloudDrive: URL
    /// The CloudStorage providers' folder, scanned beside iCloud Drive.
    let cloudStorageRoot: URL
    /// Takes a file's copy off this Mac, throwing when it cannot.
    let evict: @Sendable (URL) throws -> Void
    /// Whether a file's content is on this Mac, and the bytes it takes on the disk; nil when it cannot be read.
    let localState: @Sendable (URL) -> LocalState?

    /// Whether a file's content is on this Mac, and the bytes it takes on the disk.
    struct LocalState: Sendable, Equatable {
        let isLocal: Bool
        let bytesOnDisk: Int64
    }

    public init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.init(
            iCloudDrive: home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs"),
            cloudStorageRoot: home.appendingPathComponent("Library/CloudStorage"),
            evict: { try FileManager.default.evictUbiquitousItem(at: $0) }, localState: Self.liveLocalState)
    }

    /// This Mac's answer: a file is on this Mac unless iCloud or a File Provider says it is not downloaded, and takes
    /// the bytes allocated to it.
    static let liveLocalState: @Sendable (URL) -> LocalState? = { url in
        let keys: Set<URLResourceKey> = [
            .ubiquitousItemDownloadingStatusKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        let status = values.ubiquitousItemDownloadingStatus
        return LocalState(
            isLocal: status == nil || status == .current || status == .downloaded,
            bytesOnDisk: Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0))
    }

    /// A scanner that reads `iCloudDrive`, finds the CloudStorage providers in `cloudStorageRoot`, evicts through
    /// `evict` and reads a file's local state through `localState`, for the tests.
    init(
        iCloudDrive: URL, cloudStorageRoot: URL, evict: @escaping @Sendable (URL) throws -> Void,
        localState: @escaping @Sendable (URL) -> LocalState?
    ) {
        self.iCloudDrive = iCloudDrive
        self.cloudStorageRoot = cloudStorageRoot
        self.evict = evict
        self.localState = localState
    }

    /// The 50 largest files on this Mac across iCloud Drive and the providers, largest first, walked off the caller's
    /// actor.
    @concurrent
    public func collectCloudEntries() async -> [CloudFileEntry] {
        collectCloudEntries(at: iCloudDrive.path)
    }

    func collectCloudEntries(at icloudRoot: String) -> [CloudFileEntry] {
        Self.collectCloudEntries(at: icloudRoot, cloudStorageRoot: cloudStorageRoot, localState: localState)
    }

    /// Takes each entry's copy off this Mac, off the caller's actor, and says what happened to each, in order: the
    /// bytes it took on the disk, or why it stayed. A file that cannot be evicted stays where it is.
    @concurrent
    public func unsyncEntries(_ entries: [CloudFileEntry]) async -> [CloudUnsyncOutcome] {
        entries.map { CloudUnsyncOutcome(entryID: $0.id, status: unsyncStatus(of: $0)) }
    }

    private func unsyncStatus(of entry: CloudFileEntry) -> CloudUnsyncOutcome.Status {
        let url = URL(fileURLWithPath: entry.path).standardized
        guard !RemovalGuard.isSystemOrRootProtected(url), !TrashMover.isSymbolicLink(url) else {
            return .failed(.protectedLocation)
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return .failed(.gone) }
        let bytes = localState(url)?.bytesOnDisk ?? 0
        do {
            try evict(url)
            return .evicted(bytes: bytes)
        } catch {
            return .failed(.notEvicted)
        }
    }

    private static func collectCloudEntries(
        at icloudRoot: String, cloudStorageRoot: URL, localState: (URL) -> LocalState?
    ) -> [CloudFileEntry] {
        var discovered: [CloudFileEntry] = []
        scanProviderRoot(
            URL(fileURLWithPath: icloudRoot), provider: "iCloud Drive", localState: localState, into: &discovered)

        if icloudRoot.hasSuffix("Mobile Documents/com~apple~CloudDocs") {
            if let providers = try? FileManager.default.contentsOfDirectory(
                at: cloudStorageRoot,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            ) {
                for providerURL in providers {
                    let name = providerURL.lastPathComponent
                    let providerLabel: String
                    if name.localizedCaseInsensitiveContains("GoogleDrive") {
                        providerLabel = "Google Drive"
                    } else if name.localizedCaseInsensitiveContains("OneDrive") {
                        providerLabel = "OneDrive"
                    } else if name.localizedCaseInsensitiveContains("Dropbox") {
                        providerLabel = "Dropbox"
                    } else {
                        providerLabel = name
                    }
                    scanProviderRoot(
                        providerURL, provider: providerLabel, localState: localState, into: &discovered)
                }
            }
        }

        discovered.sort { $0.sizeBytes > $1.sizeBytes }
        return Array(discovered.prefix(50))
    }

    /// Adds the files over 50,000 bytes that are on this Mac, of the first 4,000 entries under `rootURL`.
    private static func scanProviderRoot(
        _ rootURL: URL,
        provider: String,
        localState: (URL) -> LocalState?,
        into discovered: inout [CloudFileEntry]
    ) {
        guard
            let enumerator = FileManager.default.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )
        else { return }

        var count = 0
        while let url = enumerator.nextObject() as? URL {
            count += 1
            if count > 4_000 { break }
            if let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]),
                vals.isSymbolicLink != true,
                vals.isRegularFile == true,
                let sz = vals.fileSize, sz > 50_000,
                localState(url)?.isLocal != false
            {
                discovered.append(
                    CloudFileEntry(
                        name: url.lastPathComponent,
                        path: url.path,
                        provider: provider,
                        sizeBytes: Int64(sz)
                    )
                )
            }
        }
    }
}
