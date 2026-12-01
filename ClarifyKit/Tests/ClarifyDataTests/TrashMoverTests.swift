import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

extension TrashMover {
    /// Moves nothing and throws for every file, for the tests that scan and must never reach the owner's Trash.
    static let refusing = TrashMover { _ in throw CocoaError(.featureUnsupported) }
}

/// Every removal loop moves files through a recording `TrashMover` here, so nothing reaches the owner's Trash; each
/// loop's guards, links rule, byte source and count are pinned. Sizes are what APFS allocates, in blocks of 4 KiB.
@Suite("Removal loops")
struct TrashMoverTests {
    /// Records each URL a loop asked to move, and fails the moves `failing` picks.
    private final class TrashLog: @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [URL] = []

        var paths: [String] { lock.withLock { asked.map(\.path) } }

        func mover(failing: @escaping @Sendable (URL) -> Bool = { _ in false }) -> TrashMover {
            TrashMover { url in
                self.lock.withLock { self.asked.append(url) }
                if failing(url) { throw CocoaError(.fileWriteUnknown) }
            }
        }

        /// An eviction that records each URL it is asked to evict and fails every one.
        func failingEviction() -> @Sendable (URL) throws -> Void {
            { url in
                self.lock.withLock { self.asked.append(url) }
                throw CocoaError(.fileWriteUnknown)
            }
        }
    }

    /// A file, a link to it, and a path of Clarify's own, under `folder`.
    private static func targets(_ folder: TemporaryFolder) throws -> (file: URL, link: URL, clarifys: URL) {
        let file = try folder.file("a.bin", bytes: 10_000)
        let link = folder.url.appendingPathComponent("link.bin")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let clarifys = try folder.file("com.lucasvu-labs.clarify/x", bytes: 10_000)
        return (file, link, clarifys)
    }

    /// A path under `folder` that leads, through the link `sys`, to `/usr/bin/true`, which `SafetyExclusionPolicy`
    /// protects. The recording movers never move it, whatever the loops decide.
    private static func throughLink(_ folder: TemporaryFolder) throws -> URL {
        let link = folder.url.appendingPathComponent("sys")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/usr/bin"))
        return link.appendingPathComponent("true")
    }

    /// The junk cleanup moves what it may and says why it left the rest; only the moved file counts. What the scan
    /// lists as Trash folders, a volume's Trash and iCloud Drive's included, is already in a Trash, so it stays there.
    @Test func theJunkCleanupMovesWhatItMayAndSaysWhyItLeftTheRest() async throws {
        let folder = try TemporaryFolder()
        let (file, link, clarifys) = try Self.targets(folder)
        let inTrash = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            ".Trash/clarify-nonexistent-\(UUID().uuidString)")
        let through = try Self.throughLink(folder)
        let items = [file, link, clarifys, inTrash, URL(fileURLWithPath: "/Applications/Nonexistent.app"), through].map
        {
            JunkItem(url: $0, sizeBytes: 7_000, category: .userCache, isSafeToAutoSelect: true)
        }
        let trashFolders = [
            try folder.file("Ext/.Trashes/\(getuid())/old.bin", bytes: 10_000),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                "Library/Mobile Documents/com~apple~CloudDocs/.Trash/clarify-nonexistent-\(UUID().uuidString)"),
        ].map { JunkItem(url: $0, sizeBytes: 7_000, category: .trashFolders, isSafeToAutoSelect: true) }
        let log = TrashLog()
        let failing = TrashLog()
        let locations = JunkScanner.Locations(
            home: folder.url, library: folder.url, varLog: folder.url, temporary: folder.url, volumes: folder.url,
            applications: [], symbolCache: folder.url.appendingPathComponent("symbols"), staging: folder.url)

        let cleaned = await JunkScanner(
            locations: locations, trashMover: log.mover()
        ).cleanItems(items + trashFolders)
        let failed = await JunkScanner(
            locations: locations, trashMover: failing.mover { _ in true }
        ).cleanItems([items[0]])

        #expect(
            cleaned.map(\.status) == [
                .moved(bytes: 7_000), .refused(.link), .refused(.protectedLocation), .refused(.inTrash),
                .refused(.inApplications), .refused(.protectedLocation), .refused(.inTrash), .refused(.inTrash),
            ])
        #expect(cleaned.map(\.url) == (items + trashFolders).map(\.url))
        #expect(log.paths == [file.path])
        #expect(failed.map(\.status) == [.failed(.other)])
        #expect(failing.paths == [file.path])
    }

    /// A status without the bytes a move freed, for items whose size on disk the file system decides.
    private static func ignoringBytes(_ status: RemovalOutcome.Status) -> RemovalOutcome.Status {
        if case .moved = status { .moved(bytes: 0) } else { status }
    }

    /// The File Review removal moves the files it may and says why it left the rest, each outcome with the URL it was
    /// handed; only the moved file counts.
    @Test func theFileReviewRemovalMovesFilesItMayAndSaysWhyItLeftTheRest() async throws {
        let folder = try TemporaryFolder()
        let (file, link, clarifys) = try Self.targets(folder)
        let log = TrashLog()
        let unstandardized = folder.url.appendingPathComponent("./a.bin")
        let through = try Self.throughLink(folder)
        let missing = folder.url.appendingPathComponent("missing.bin")

        let removed = await FileReviewScanner(trashMover: log.mover())
            .removeItems(at: [unstandardized, link, clarifys, through, missing])
        let failed = await FileReviewScanner(trashMover: TrashLog().mover { _ in true })
            .removeItems(at: [file])

        #expect(
            removed.map(\.status) == [
                .moved(bytes: 12_288), .refused(.link), .refused(.protectedLocation), .refused(.protectedLocation),
                .refused(.gone),
            ])
        #expect(removed.map(\.url) == [unstandardized, link, clarifys, through, missing])
        #expect(log.paths == [file.path])
        #expect(failed.map(\.status) == [.failed(.other)])
    }

    /// Storage Map moves what was picked as it is, a link and a link whose target is gone included, and says why it
    /// left the rest.
    @Test func theStorageMapRemovalMovesWhatWasPickedAsItIs() async throws {
        let folder = try TemporaryFolder()
        let (_, link, clarifys) = try Self.targets(folder)
        let log = TrashLog()
        let unstandardized = folder.url.appendingPathComponent("./a.bin")
        let through = try Self.throughLink(folder)
        // Storage Map moves a path as it was picked, so a `..` after a link is checked where the system goes.
        let sbin = folder.url.appendingPathComponent("sbin")
        try FileManager.default.createSymbolicLink(at: sbin, withDestinationURL: URL(fileURLWithPath: "/usr/sbin"))
        let dotted = URL(fileURLWithPath: sbin.path + "/../bin/true")
        let broken = folder.url.appendingPathComponent("broken.bin")
        try FileManager.default.createSymbolicLink(
            at: broken, withDestinationURL: folder.url.appendingPathComponent("nowhere.bin"))
        let missing = folder.url.appendingPathComponent("missing.bin")

        let removed = await StorageMapScanner(trashMover: log.mover()).removeItems(
            at: [unstandardized, link, clarifys, through, dotted, broken, missing])
        let failed = await StorageMapScanner(trashMover: TrashLog().mover { _ in true }).removeItems(at: [
            unstandardized
        ]
        )

        #expect(
            removed.map { Self.ignoringBytes($0.status) } == [
                .moved(bytes: 0), .moved(bytes: 0), .refused(.protectedLocation), .refused(.protectedLocation),
                .refused(.protectedLocation), .moved(bytes: 0), .refused(.gone),
            ])
        #expect(removed.first?.movedBytes == 12_288)
        #expect(removed.map(\.url) == [unstandardized, link, clarifys, through, dotted, broken, missing])
        #expect(log.paths == [unstandardized.path, link.path, broken.path])
        #expect(failed.map(\.status) == [.failed(.other)])
    }

    /// The applications removal moves a bundle, then its own files, then each group's files, measuring each as it
    /// goes, and says why it left the rest; a bundle that stays keeps its files where they are.
    @Test func theApplicationsRemovalMovesABundlesFilesOnlyAfterTheBundle() async throws {
        let folder = try TemporaryFolder()
        let (_, link, clarifys) = try Self.targets(folder)
        let bundle = try folder.file("A.app/Contents/Info.plist", bytes: 100).deletingLastPathComponent()
            .deletingLastPathComponent()
        let serviceFile = try folder.file("support/a", bytes: 100)
        let leftover = try folder.file("left/b", bytes: 10_000)
        let through = try Self.throughLink(folder)
        let app = InstalledAppInfo(
            bundleURL: bundle, bundleIdentifier: "com.test.a", displayName: "A", version: "1", vendor: "Test",
            totalSizeBytes: 5_000, serviceFiles: [serviceFile, link, clarifys, through])
        let group = LeftoverGroup(expectedBundleID: "b", serviceFiles: [leftover, link, through], totalSizeBytes: 1)
        let log = TrashLog()
        let refused = TrashLog()

        let removed = await Self.service(folder, log.mover()).removeApplicationsAndFiles(
            apps: [app], leftoverGroups: [group])
        let afterRefusal = await Self.service(folder, refused.mover { $0.pathExtension == "app" })
            .removeApplicationsAndFiles(apps: [app], leftoverGroups: [group])

        #expect(
            removed.map(\.status) == [
                .moved(bytes: 4_096), .moved(bytes: 4_096), .refused(.link), .refused(.protectedLocation),
                .refused(.protectedLocation), .moved(bytes: 12_288), .refused(.link), .refused(.protectedLocation),
            ])
        #expect(removed.map(\.url) == [bundle, serviceFile, link, clarifys, through, leftover, link, through])
        #expect(log.paths == [bundle.path, serviceFile.path, leftover.path])
        #expect(
            afterRefusal.map(\.status) == [
                .failed(.other), .moved(bytes: 12_288), .refused(.link), .refused(.protectedLocation),
            ])
        #expect(refused.paths == [bundle.path, leftover.path])
    }

    private static func service(_ folder: TemporaryFolder, _ mover: TrashMover) -> ApplicationsService {
        ApplicationsService(
            roots: ApplicationsService.Roots(
                home: folder.url, applications: folder.url, systemApplications: folder.url, library: folder.url),
            fetch: { _ in throw URLError(.notConnectedToInternet) }, selfBundleID: nil, spotlight: { _ in [] },
            lastUsed: { _ in nil }, installedApps: { [] }, runningBundleIDs: { [] }, trashMover: mover)
    }

    /// The startup removal moves only the user's own launch agents and says why it left the rest: a login item, an
    /// agent installed for all users, a link and an agent no longer there.
    @Test func theStartupRemovalMovesOnlyTheUsersOwnLaunchAgents() async throws {
        let folder = try TemporaryFolder()
        let (file, _, _) = try Self.targets(folder)
        let agent = try folder.file("LaunchAgents/com.test.agent.plist", bytes: 100)
        let agents = agent.deletingLastPathComponent()
        let link = agents.appendingPathComponent("link.plist")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: agent)
        let item = { (url: URL, kind: StartupItem.StartupKind) in
            StartupItem(
                name: url.lastPathComponent, path: url, iconPath: "", kind: kind,
                launchdLabel: url.deletingPathExtension().lastPathComponent)
        }
        let items = [
            item(agent, .backgroundAgent), item(agent, .loginItem), item(file, .backgroundAgent),
            item(link, .backgroundAgent), item(agents.appendingPathComponent("missing.plist"), .backgroundAgent),
        ]
        let log = TrashLog()

        let removed = await Self.maintenance(log.mover(), agents).removeStartupItems(items)
        let failed = await Self.maintenance(TrashLog().mover { _ in true }, agents).removeStartupItems([items[0]])

        #expect(
            removed.map(\.status) == [
                .moved(bytes: 0), .refused(.loginItem), .refused(.forAllUsers), .refused(.link), .refused(.gone),
            ])
        #expect(removed.map(\.url) == items.map(\.path))
        #expect(log.paths == [agent.path])
        #expect(failed.map(\.status) == [.failed(.other)])
    }

    /// A service that moves through `mover` and takes `agents` for the user's LaunchAgents folder, and runs nothing.
    private static func maintenance(_ mover: TrashMover, _ agents: URL) -> MaintenanceService {
        MaintenanceService(
            trashMover: mover, mailRoot: URL(fileURLWithPath: "/nonexistent-clarify-mail"), run: { _, _ in nil },
            output: { _, _ in nil }, userLaunchAgents: agents)
    }

    /// Cloud Files's Unsync holds no `TrashMover`: a file it cannot evict is reported failed and stays where it is,
    /// and a link, Clarify's own files and a path through a link into `/usr/bin` are refused before the eviction is
    /// asked.
    @Test func theCloudUnsyncNeverUsesTheTrash() async throws {
        let folder = try TemporaryFolder()
        let (file, link, clarifys) = try Self.targets(folder)
        let through = try Self.throughLink(folder)
        let entries = [file, link, clarifys, through].map {
            CloudFileEntry(name: $0.lastPathComponent, path: $0.path, provider: "iCloud Drive", sizeBytes: 30_000)
        }
        let evictions = TrashLog()

        let outcomes = await CloudDriveScanner(
            iCloudDrive: folder.url, cloudStorageRoot: folder.url, evict: evictions.failingEviction(),
            localState: { _ in nil }
        )
        .unsyncEntries(entries)

        #expect(
            outcomes.map(\.status) == [
                .failed(.notEvicted), .failed(.protectedLocation), .failed(.protectedLocation),
                .failed(.protectedLocation),
            ])
        #expect(evictions.paths == [file.path])
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(FileManager.default.fileExists(atPath: clarifys.path))
    }
}
