import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

@Suite("CloudDriveScanner")
struct CloudDriveScannerTests {
    /// What the fakes saw: the evictions, and on which thread the scanner read a file and evicted one.
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var evicted: [String] = []
        private var mainThreadCalls = 0

        var evictions: [String] { lock.withLock { evicted } }
        var callsOnMainThread: Int { lock.withLock { mainThreadCalls } }

        func evict(_ url: URL, failing: Set<String>) throws {
            lock.withLock {
                evicted.append(url.lastPathComponent)
                if Thread.isMainThread { mainThreadCalls += 1 }
            }
            if failing.contains(url.lastPathComponent) {
                throw CocoaError(.fileWriteUnknown)
            }
        }

        func read(_ url: URL, states: [String: CloudDriveScanner.LocalState]) -> CloudDriveScanner.LocalState? {
            lock.withLock {
                if Thread.isMainThread { mainThreadCalls += 1 }
            }
            return states[url.lastPathComponent] ?? CloudDriveScanner.LocalState(isLocal: true, bytesOnDisk: 1)
        }
    }

    /// A scanner over `drive` and `storage`, through the log's eviction (failing for the names in `failing`) and the
    /// local states it is given by file name, every other file local.
    private static func scanner(
        drive: URL, storage: URL, log: Log, failing: Set<String> = [],
        states: [String: CloudDriveScanner.LocalState] = [:]
    ) -> CloudDriveScanner {
        CloudDriveScanner(
            iCloudDrive: drive, cloudStorageRoot: storage, evict: { try log.evict($0, failing: failing) },
            localState: { log.read($0, states: states) })
    }

    @Test func listsFilesOverFiftyKilobytesLargestFirst() throws {
        let folder = try TemporaryFolder()
        try folder.file("Documents/large.zip", bytes: 120_000)
        try folder.file("Documents/medium.key", bytes: 60_000)
        try folder.file("small.txt", bytes: 10_000)

        let entries = CloudDriveScanner().collectCloudEntries(at: folder.url.path)

        #expect(entries.map(\.name) == ["large.zip", "medium.key"])
        #expect(entries.allSatisfy { $0.provider == "iCloud Drive" && $0.isSelected })
    }

    @Test func emptyDriveReturnsEmptyListWithoutFakeSamples() throws {
        let folder = try TemporaryFolder()
        let entries = CloudDriveScanner().collectCloudEntries(at: folder.url.path)
        #expect(entries.isEmpty)
    }

    /// From iCloud Drive's own folder, the CloudStorage providers are listed too: Google Drive, OneDrive and Dropbox
    /// by what their folders' names hold, case aside, and the others by their folders' names. Hidden providers are
    /// left out, and any other folder leaves CloudStorage alone.
    @Test func iCloudDrivesFolderBringsTheCloudStorageProviders() async throws {
        let folder = try TemporaryFolder()
        let drive = "Mobile Documents/com~apple~CloudDocs"
        try folder.file("\(drive)/report.pdf", bytes: 70_000)
        try folder.file("CloudStorage/GoogleDrive-owner/My Drive/a.zip", bytes: 90_000)
        try folder.file("CloudStorage/onedrive-Personal/b.mov", bytes: 80_000)
        try folder.file("CloudStorage/Dropbox/c.key", bytes: 60_000)
        try folder.file("CloudStorage/Box-Box/d.psd", bytes: 100_000)
        try folder.file("CloudStorage/.hidden/e.bin", bytes: 110_000)
        let scanner = Self.scanner(
            drive: folder.url.appendingPathComponent(drive), storage: folder.url.appendingPathComponent("CloudStorage"),
            log: Log())

        let entries = await scanner.collectCloudEntries()
        let elsewhere = scanner.collectCloudEntries(at: folder.url.appendingPathComponent("Mobile Documents").path)

        #expect(
            entries.map { "\($0.provider)|\($0.name)" } == [
                "Box-Box|d.psd", "Google Drive|a.zip", "OneDrive|b.mov", "iCloud Drive|report.pdf", "Dropbox|c.key",
            ])
        #expect(elsewhere.map(\.name) == ["report.pdf"])
    }

    /// The app's scanner reads the home's iCloud Drive, which the screen used to name, and looks for the providers in
    /// the home's Library/CloudStorage, as it did.
    @Test func theScannerReadsTheHomesCloudFolders() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let scanner = CloudDriveScanner()
        #expect(scanner.iCloudDrive == home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs"))
        #expect(scanner.iCloudDrive.path.hasSuffix("Mobile Documents/com~apple~CloudDocs"))
        #expect(scanner.cloudStorageRoot == home.appendingPathComponent("Library/CloudStorage"))
    }

    /// A drive lists at most 50 files, largest first, of more than 50,000 bytes each, links left out.
    @Test func aDriveListsFiftyFilesAtMost() throws {
        let folder = try TemporaryFolder()
        for index in 0..<60 {
            try folder.sparseFile(String(format: "drive/f%02d.bin", index), bytes: Int64(60_000 + index * 1_000))
        }
        try folder.sparseFile("drive/exact.bin", bytes: 50_000)
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("drive/link.bin"),
            withDestinationURL: folder.url.appendingPathComponent("drive/f59.bin"))

        let entries = CloudDriveScanner().collectCloudEntries(at: folder.url.appendingPathComponent("drive").path)

        #expect(entries.count == 50)
        #expect(entries.map(\.sizeBytes) == entries.map(\.sizeBytes).sorted(by: >))
        #expect(entries.last?.sizeBytes == 70_000, "the 50 largest")
        #expect(!entries.contains { $0.name == "exact.bin" || $0.name == "link.bin" })
    }

    /// The list is the 50 largest files across every provider, the largest first: one Dropbox file larger than all of
    /// iCloud Drive's 60 heads it, and iCloud Drive's 11 smallest are left out.
    @Test func theFiftyLargestFilesAcrossProvidersAreListed() async throws {
        let folder = try TemporaryFolder()
        let drive = "Mobile Documents/com~apple~CloudDocs"
        for index in 0..<60 {
            try folder.sparseFile(String(format: "\(drive)/f%02d.bin", index), bytes: Int64(60_000 + index * 1_000))
        }
        try folder.sparseFile("CloudStorage/Dropbox/big.mov", bytes: 500_000)

        let entries = await Self.scanner(
            drive: folder.url.appendingPathComponent(drive), storage: folder.url.appendingPathComponent("CloudStorage"),
            log: Log()
        ).collectCloudEntries()

        #expect(entries.count == 50)
        #expect(entries.first.map { "\($0.provider)|\($0.name)" } == "Dropbox|big.mov")
        #expect(entries.last?.sizeBytes == 71_000)
    }

    /// A file whose content is only in the cloud is not listed: there is nothing on this Mac to unsync.
    @Test func aFileOnlyInTheCloudIsNotListed() async throws {
        let folder = try TemporaryFolder()
        try folder.sparseFile("drive/here.bin", bytes: 80_000)
        try folder.sparseFile("drive/cloud.bin", bytes: 90_000)

        let entries = await Self.scanner(
            drive: folder.url.appendingPathComponent("drive"), storage: folder.url.appendingPathComponent("none"),
            log: Log(), states: ["cloud.bin": CloudDriveScanner.LocalState(isLocal: false, bytesOnDisk: 0)]
        ).collectCloudEntries()

        #expect(entries.map(\.name) == ["here.bin"])
    }

    /// Unsync only evicts: a file that cannot be evicted stays where it is and is reported failed, and an evicted file
    /// reports the bytes it took on the disk, not its size.
    @Test func unsyncOnlyEvictsAndReportsTheBytesOnDisk() async throws {
        let folder = try TemporaryFolder()
        let kept = try folder.file("drive/kept.key", bytes: 10)
        let gone = try folder.file("drive/gone.zip", bytes: 10)
        let entries = [gone, kept].map {
            CloudFileEntry(name: $0.lastPathComponent, path: $0.path, provider: "iCloud Drive", sizeBytes: 90_000_000)
        }
        let log = Log()

        let outcomes = await Self.scanner(
            drive: folder.url.appendingPathComponent("drive"), storage: folder.url, log: log, failing: ["kept.key"],
            states: ["gone.zip": CloudDriveScanner.LocalState(isLocal: true, bytesOnDisk: 40_000_000)]
        ).unsyncEntries(entries)

        #expect(outcomes.map(\.status) == [.evicted(bytes: 40_000_000), .failed(.notEvicted)])
        #expect(log.evictions == ["gone.zip", "kept.key"])
        #expect(FileManager.default.fileExists(atPath: kept.path))
    }

    /// The scan and Unsync run off the main thread, though called from it.
    @Test @MainActor func theScanAndUnsyncRunOffTheMainThread() async throws {
        let folder = try TemporaryFolder()
        try folder.file("drive/a.bin", bytes: 60_000)
        let log = Log()
        let scanner = Self.scanner(
            drive: folder.url.appendingPathComponent("drive"), storage: folder.url.appendingPathComponent("none"),
            log: log)

        let entries = await scanner.collectCloudEntries()
        _ = await scanner.unsyncEntries(entries)

        #expect(entries.map(\.name) == ["a.bin"])
        #expect(log.evictions == ["a.bin"])
        #expect(log.callsOnMainThread == 0)
    }
}
