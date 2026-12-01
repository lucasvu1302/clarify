import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// A home, a Trash, an applications folder and a system library under a temporary folder, for the Trash watcher's
/// tests. Nothing here reads the owner's folders or reaches the owner's Trash: the mover moves into `bin`.
final class TrashWatcherFixture: @unchecked Sendable {
    let folder: TemporaryFolder
    let home: URL
    let trash: URL
    let applications: URL
    let systemLibrary: URL
    let bin: URL
    private let lock = NSLock()
    private var movedPaths: [String] = []

    init() throws {
        folder = try TemporaryFolder()
        home = folder.url.appendingPathComponent("home")
        trash = home.appendingPathComponent(".Trash")
        applications = folder.url.appendingPathComponent("Applications")
        systemLibrary = folder.url.appendingPathComponent("SystemLibrary")
        bin = folder.url.appendingPathComponent("bin")
        for url in [home.appendingPathComponent("Library"), trash, applications, systemLibrary, bin] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
    }

    /// The paths the mover was asked to move, in order.
    var moved: [String] { lock.withLock { movedPaths } }

    /// A mover that records each URL and moves it into `bin`, never to a Trash.
    var mover: TrashMover {
        TrashMover { url in
            self.lock.withLock { self.movedPaths.append(url.path) }
            let target = self.bin.appendingPathComponent(UUID().uuidString)
            try FileManager.default.moveItem(at: url, to: target)
        }
    }

    /// Writes an app bundle at `url` whose Info.plist gives `id` and `name`.
    @discardableResult
    func app(_ url: URL, id: String, name: String) throws -> URL {
        let plist = url.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(
            at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let info: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name]
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: plist)
        return url
    }

    /// A file of `bytes` at `relativePath` inside the home folder.
    @discardableResult
    func homeFile(_ relativePath: String, bytes: Int = 4_096) throws -> URL {
        try folder.file("home/" + relativePath, bytes: bytes)
    }

    func watcher(
        applicationFolders: [URL]? = nil,
        supportFolders: [URL] = [],
        copiesOfBundleID: @escaping @Sendable (String) -> [URL] = { _ in [] },
        installedApps: @escaping @Sendable () async -> [URL]? = { [] },
        runningBundleIDs: @escaping @Sendable () async -> [String] = { [] },
        ignoreList: @escaping @Sendable () -> IgnoreList = { IgnoreList([:]) },
        ledger: TrashLedger = TrashLedger()
    ) -> TrashFolderWatcher {
        TrashFolderWatcher(
            home: home,
            systemLibrary: systemLibrary,
            applicationFolders: applicationFolders ?? [applications],
            supportFolders: supportFolders,
            copiesOfBundleID: copiesOfBundleID,
            installedApps: installedApps,
            runningBundleIDs: runningBundleIDs,
            ignoreList: ignoreList,
            ledger: ledger,
            trashMover: mover
        )
    }
}

@Suite("TrashFolderWatcher Inspection & Safety")
struct TrashFolderWatcherTests {
    private static func paths(_ candidate: TrashedAppCandidate?) -> Set<String> {
        Set((candidate?.leftoverURLs ?? []).map { $0.resolvingSymlinksInPath().path })
    }

    private static func real(_ url: URL) -> String {
        url.resolvingSymlinksInPath().path
    }

    /// Only what the app left in the user's home folder is offered: no launch agent, no system library item, no
    /// privileged helper, each with its size (R1.a).
    @Test func offersOnlyHomeLeftoversThatAreNotLaunchItems() async throws {
        let fixture = try TrashWatcherFixture()
        let studio = try fixture.app(
            fixture.trash.appendingPathComponent("Studio.app"), id: "com.example.Studio", name: "Studio")
        let support = try fixture.homeFile("Library/Application Support/com.example.Studio/db.sqlite", bytes: 8_192)
            .deletingLastPathComponent()
        let prefs = try fixture.homeFile("Library/Preferences/com.example.Studio.plist", bytes: 512)
        try fixture.homeFile("Library/LaunchAgents/com.example.Studio.agent.plist", bytes: 512)
        try fixture.folder.file("SystemLibrary/LaunchDaemons/com.example.Studio.helper.plist", bytes: 512)
        try fixture.folder.file("SystemLibrary/PrivilegedHelperTools/com.example.Studio.helper", bytes: 512)
        try fixture.folder.file("SystemLibrary/Application Support/com.example.Studio/x.bin", bytes: 512)

        let candidates = await fixture.watcher().inspectTrashedBundles([studio], ignoredBundleIDs: [])

        #expect(candidates.count == 1)
        #expect(Self.paths(candidates.first) == [Self.real(support), Self.real(prefs)])
        #expect(candidates.first?.leftovers.allSatisfy { $0.sizeBytes > 0 } == true)
    }

    /// A bundle whose id is too short to name its own files, such as `com`, never prompts (R1.e).
    @Test func aBundleIdWithFewerThanThreePartsNeverPrompts() async throws {
        let fixture = try TrashWatcherFixture()
        let vpn = try fixture.app(fixture.trash.appendingPathComponent("FreeVPN.app"), id: "com", name: "FreeVPN")
        try fixture.homeFile("Library/Preferences/com.plist", bytes: 512)
        try fixture.homeFile("Library/Caches/com/data.bin", bytes: 512)

        let candidates = await fixture.watcher().inspectTrashedBundles([vpn], ignoredBundleIDs: [])

        #expect(candidates.isEmpty)
    }

    /// A probe folder that is a link, or a leftover that is one, is never offered, wherever it leads (R1.c).
    @Test func linkedProbeFoldersAndLinkedLeftoversAreNotOffered() async throws {
        let fixture = try TrashWatcherFixture()
        let tool = try fixture.app(
            fixture.trash.appendingPathComponent("Tool.app"), id: "com.example.tool", name: "Tool")
        let documents = fixture.folder.url.appendingPathComponent("Documents")
        try fixture.folder.file("Documents/thesis.pages", bytes: 4_096)
        try FileManager.default.createDirectory(
            at: fixture.home.appendingPathComponent("Library/Developer"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: fixture.home.appendingPathComponent("Library/Developer/com.example.tool"),
            withDestinationURL: documents)
        try FileManager.default.createDirectory(
            at: fixture.home.appendingPathComponent("Library/Caches"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: fixture.home.appendingPathComponent("Library/Caches/com.example.tool"),
            withDestinationURL: documents)
        let prefs = try fixture.homeFile("Library/Preferences/com.example.tool.plist", bytes: 512)

        let candidates = await fixture.watcher().inspectTrashedBundles([tool], ignoredBundleIDs: [])

        #expect(Self.paths(candidates.first) == [Self.real(prefs)])
        #expect(FileManager.default.fileExists(atPath: documents.appendingPathComponent("thesis.pages").path))
    }

    /// Of four apps put in the Trash, each with leftovers in the home folder, only the plain one prompts: a security
    /// tool Clarify protects, an Apple app and an app silenced with Don't Ask Again, its id given in another case,
    /// never do (T11 review, tests-inv4#2).
    @Test func protectedAppleAndSilencedAppsNeverPrompt() async throws {
        let fixture = try TrashWatcherFixture()
        let plain = try fixture.app(
            fixture.trash.appendingPathComponent("Studio.app"), id: "com.example.Studio", name: "Studio")
        let sensor = try fixture.app(
            fixture.trash.appendingPathComponent("Sensor.app"), id: "com.crowdstrike.falcon.App", name: "Sensor")
        let apple = try fixture.app(
            fixture.trash.appendingPathComponent("Pages.app"), id: "com.apple.iWork.Pages", name: "Pages")
        let silenced = try fixture.app(
            fixture.trash.appendingPathComponent("Notes Pro.app"), id: "com.example.NotesPro", name: "Notes Pro")
        for id in ["com.example.Studio", "com.crowdstrike.falcon.App", "com.apple.iWork.Pages", "com.example.NotesPro"]
        {
            try fixture.homeFile("Library/Preferences/\(id).plist", bytes: 512)
        }

        let candidates = await fixture.watcher().inspectTrashedBundles(
            [plain, sensor, apple, silenced], ignoredBundleIDs: ["COM.EXAMPLE.NOTESPRO"])

        #expect(candidates.map(\.bundleIdentifier) == ["com.example.Studio"])
    }

    /// An app that still runs, that Spotlight or a support folder still lists outside the Trash, or that another app
    /// embeds, is still installed, and an unknown list of apps never reads as gone: none prompts (R1.d).
    @Test func anAppThatRunsOrIsInstalledElsewhereNeverPrompts() async throws {
        let fixture = try TrashWatcherFixture()
        let studio = try fixture.app(
            fixture.trash.appendingPathComponent("Studio.app"), id: "com.example.Studio", name: "Studio")
        try fixture.homeFile("Library/Preferences/com.example.Studio.plist", bytes: 512)
        let elsewhere = try fixture.app(
            fixture.folder.url.appendingPathComponent("External/Studio.app"), id: "com.example.Studio", name: "Studio")
        let supportFolder = fixture.folder.url.appendingPathComponent("AppSupport")
        try fixture.app(supportFolder.appendingPathComponent("Studio.app"), id: "com.example.Studio", name: "Studio")
        let suiteApps = fixture.folder.url.appendingPathComponent("SuiteApps")
        try fixture.app(suiteApps.appendingPathComponent("Suite.app"), id: "com.example.Suite", name: "Suite")
        try fixture.app(
            suiteApps.appendingPathComponent("Suite.app/Contents/Library/LoginItems/StudioHelper.app"),
            id: "com.example.Studio", name: "StudioHelper")

        let running = await fixture.watcher(runningBundleIDs: { ["com.example.studio"] })
            .inspectTrashedBundles([studio], ignoredBundleIDs: [])
        let spotlight = await fixture.watcher(installedApps: { [elsewhere] })
            .inspectTrashedBundles([studio], ignoredBundleIDs: [])
        let unknown = await fixture.watcher(installedApps: { nil })
            .inspectTrashedBundles([studio], ignoredBundleIDs: [])
        let support = await fixture.watcher(supportFolders: [supportFolder])
            .inspectTrashedBundles([studio], ignoredBundleIDs: [])
        let embedded = await fixture.watcher(applicationFolders: [fixture.applications, suiteApps])
            .inspectTrashedBundles([studio], ignoredBundleIDs: [])
        let gone = await fixture.watcher().inspectTrashedBundles([studio], ignoredBundleIDs: [])

        #expect(running.isEmpty)
        #expect(spotlight.isEmpty)
        #expect(unknown.isEmpty)
        #expect(support.isEmpty)
        #expect(embedded.isEmpty)
        #expect(gone.count == 1)
    }

    /// The ignore list is matched against where the app was installed, not its place in the Trash, and against each
    /// leftover (R1.e).
    @Test func theIgnoreListMatchesTheInstalledLocationAndEachLeftover() async throws {
        let fixture = try TrashWatcherFixture()
        let foo = try fixture.app(fixture.trash.appendingPathComponent("Foo.app"), id: "com.example.Foo", name: "Foo")
        try fixture.homeFile("Library/Preferences/com.example.Foo.plist", bytes: 512)
        let bar = try fixture.app(fixture.trash.appendingPathComponent("Bar.app"), id: "com.example.Bar", name: "Bar")
        try fixture.homeFile("Library/Caches/com.example.Bar/cache.bin", bytes: 2_048)
        let barPrefs = try fixture.homeFile("Library/Preferences/com.example.Bar.plist", bytes: 512)
        let ignored = IgnoreList([
            "Uninstaller": [fixture.applications.appendingPathComponent("Foo.app").path],
            "Junk Files": [fixture.home.appendingPathComponent("Library/Caches/com.example.Bar").path],
        ])

        let candidates = await fixture.watcher(ignoreList: { ignored })
            .inspectTrashedBundles([foo, bar], ignoredBundleIDs: [])

        #expect(candidates.map(\.bundleIdentifier) == ["com.example.Bar"])
        #expect(Self.paths(candidates.first) == [Self.real(barPrefs)])
    }

    /// While another app of the same vendor is installed, the files named after the vendor's ids are not offered:
    /// they may be that app's (ADR-CLARIFY-2026-10-30-008).
    @Test func filesAnotherInstalledAppMayOwnAreNotOffered() async throws {
        let fixture = try TrashWatcherFixture()
        let sync = try fixture.app(
            fixture.trash.appendingPathComponent("Acme Sync.app"), id: "com.acme.sync", name: "Acme Sync")
        try fixture.homeFile("Library/Preferences/com.acme.sync.plist", bytes: 512)
        try fixture.app(
            fixture.applications.appendingPathComponent("Acme Sync Pro.app"), id: "com.acme.syncpro",
            name: "Acme Sync Pro")

        let candidates = await fixture.watcher().inspectTrashedBundles([sync], ignoredBundleIDs: [])

        #expect(candidates.isEmpty)
    }

    /// An app whose Info.plist leaves its display name and bundle name blank is named by its bundle's file name, and its
    /// blank name never makes the whole Logs folder a leftover (UL19).
    @Test func aBlankNameIsReadAsTheBundlesFileName() async throws {
        let fixture = try TrashWatcherFixture()
        let studio = fixture.trash.appendingPathComponent("Studio.app")
        let plist = studio.appendingPathComponent("Contents/Info.plist")
        try FileManager.default.createDirectory(
            at: plist.deletingLastPathComponent(), withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.example.Studio", "CFBundleDisplayName": "", "CFBundleName": "  ",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: plist)
        let prefs = try fixture.homeFile("Library/Preferences/com.example.Studio.plist", bytes: 512)
        try fixture.homeFile("Library/Logs/Other/other.log", bytes: 512)

        let candidates = await fixture.watcher().inspectTrashedBundles([studio], ignoredBundleIDs: [])

        #expect(candidates.first?.displayName == "Studio")
        #expect(Self.paths(candidates.first) == [Self.real(prefs)])
    }

    /// The inspection reads files off the caller's actor, so the main thread never stalls on it (R4.a).
    @MainActor
    @Test func theInspectionRunsOffTheMainThread() async throws {
        let fixture = try TrashWatcherFixture()
        let studio = try fixture.app(
            fixture.trash.appendingPathComponent("Studio.app"), id: "com.example.Studio", name: "Studio")
        let threads = ThreadLog()
        let watcher = fixture.watcher(copiesOfBundleID: { _ in
            threads.record()
            return []
        })

        _ = await watcher.inspectTrashedBundles([studio], ignoredBundleIDs: [])

        #expect(threads.onMain == [false])
    }

    /// Move to Trash moves only the ticked leftovers it offered, through the user's own mover, and says nothing about
    /// a URL it never offered (R2.a).
    @Test func cleanMovesOnlyTheTickedLeftoversItOffered() async throws {
        let fixture = try TrashWatcherFixture()
        let studio = try fixture.app(
            fixture.trash.appendingPathComponent("Studio.app"), id: "com.example.Studio", name: "Studio")
        let support = try fixture.homeFile("Library/Application Support/com.example.Studio/db.sqlite")
            .deletingLastPathComponent()
        let prefs = try fixture.homeFile("Library/Preferences/com.example.Studio.plist", bytes: 512)
        let caches = try fixture.homeFile("Library/Caches/com.example.Studio/c.bin").deletingLastPathComponent()
        let stranger = try fixture.homeFile("Notes/keep.txt", bytes: 64)
        let watcher = fixture.watcher()
        let candidates = await watcher.inspectTrashedBundles([studio], ignoredBundleIDs: [])
        let offered = try #require(candidates.first).leftoverURLs
        let ticked = offered.filter { $0.lastPathComponent != "com.example.Studio.plist" }

        let outcomes = await watcher.cleanTrashedAppLeftovers(candidates, selected: Set(ticked + [stranger]))

        #expect(offered.count == 3)
        #expect(Set(fixture.moved) == Set(ticked.map(\.path)))
        #expect(outcomes.count == 2)
        #expect(outcomes.allSatisfy { $0.movedBytes > 0 })
        #expect(FileManager.default.fileExists(atPath: prefs.path))
        #expect(FileManager.default.fileExists(atPath: stranger.path))
        _ = (support, caches)
    }

    /// Just before moving, each candidate and leftover is checked again: an app put back, installed again or running
    /// keeps its files, and a leftover turned into a link stays (R2.b).
    @Test func cleanChecksEachCandidateAndLeftoverAgain() async throws {
        let fixture = try TrashWatcherFixture()
        let studio = try fixture.app(
            fixture.trash.appendingPathComponent("Studio.app"), id: "com.example.Studio", name: "Studio")
        try fixture.homeFile("Library/Preferences/com.example.Studio.plist", bytes: 512)
        let caches = try fixture.homeFile("Library/Caches/com.example.Studio/c.bin").deletingLastPathComponent()
        let candidates = await fixture.watcher().inspectTrashedBundles([studio], ignoredBundleIDs: [])
        let all = Set(try #require(candidates.first).leftoverURLs)

        let running = await fixture.watcher(runningBundleIDs: { ["com.example.Studio"] })
            .cleanTrashedAppLeftovers(candidates, selected: all)
        let installedCopy = try fixture.app(
            fixture.applications.appendingPathComponent("Studio.app"), id: "com.example.Studio", name: "Studio")
        let reinstalled = await fixture.watcher().cleanTrashedAppLeftovers(candidates, selected: all)
        try FileManager.default.removeItem(at: installedCopy)
        try FileManager.default.removeItem(at: caches)
        try FileManager.default.createSymbolicLink(
            at: caches, withDestinationURL: fixture.folder.url.appendingPathComponent("bin"))
        let relinked = await fixture.watcher().cleanTrashedAppLeftovers(
            candidates, selected: [caches.standardizedFileURL])
        try FileManager.default.removeItem(at: studio)
        let putBack = await fixture.watcher().cleanTrashedAppLeftovers(candidates, selected: all)

        #expect(fixture.moved.isEmpty)
        #expect(running.allSatisfy { $0.status == .refused(.appRunning) })
        #expect(reinstalled.allSatisfy { $0.status == .refused(.inApplications) })
        #expect(relinked.allSatisfy { $0.movedBytes == 0 })
        #expect(putBack.allSatisfy { $0.status == .refused(.inApplications) })
        #expect(running.count == 2 && reinstalled.count == 2 && relinked.count == 1 && putBack.count == 2)
    }

    /// A leftover outside the home folder is refused even when a caller hands it over ticked (R2, INV2).
    @Test func cleanRefusesALeftoverOutsideTheHomeFolder() async throws {
        let fixture = try TrashWatcherFixture()
        let studio = try fixture.app(
            fixture.trash.appendingPathComponent("Studio.app"), id: "com.example.Studio", name: "Studio")
        let daemon = try fixture.folder.file("SystemLibrary/LaunchDaemons/com.example.Studio.plist", bytes: 512)
        let candidate = TrashedAppCandidate(
            bundleURL: studio, bundleIdentifier: "com.example.Studio", displayName: "Studio",
            leftovers: [TrashedLeftover(url: daemon, sizeBytes: 512)])

        let outcomes = await fixture.watcher().cleanTrashedAppLeftovers([candidate], selected: [daemon])

        #expect(fixture.moved.isEmpty)
        #expect(outcomes.map(\.status) == [.refused(.protectedLocation)])
    }

    /// A shown prompt keeps only the candidates whose bundle is still in the Trash (R3.b).
    @Test func candidatesStillInTrashDropsTheBundlesThatLeft() async throws {
        let fixture = try TrashWatcherFixture()
        let studio = try fixture.app(
            fixture.trash.appendingPathComponent("Studio.app"), id: "com.example.Studio", name: "Studio")
        let tool = try fixture.app(fixture.trash.appendingPathComponent("Tool.app"), id: "com.example.Tool", name: "T")
        let make = { (url: URL, id: String) in
            TrashedAppCandidate(bundleURL: url, bundleIdentifier: id, displayName: id, leftovers: [])
        }
        try FileManager.default.removeItem(at: tool)

        let kept = await fixture.watcher().candidatesStillInTrash([
            make(studio, "com.example.Studio"), make(tool, "com.example.Tool"),
        ])

        #expect(kept.map(\.bundleIdentifier) == ["com.example.Studio"])
    }

    /// A volume whose Trash for this user does not exist yet is watched all the same, as FSEvents reports what is
    /// made inside a watched path later (R4.c).
    @Test func eachVolumesTrashIsWatchedBeforeItExists() throws {
        let fixture = try TrashWatcherFixture()
        let volume = fixture.folder.url.appendingPathComponent("Volumes/SSD")
        try FileManager.default.createDirectory(at: volume, withIntermediateDirectories: true)

        let folders = TrashFolderWatcher.trashFolders(home: fixture.home, volumes: [volume], userID: 501)

        #expect(folders.map(\.path) == [fixture.trash.path, volume.appendingPathComponent(".Trashes/501").path])
    }
}

/// Records, for each call, whether it ran on the main thread.
final class ThreadLog: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [Bool] = []

    var onMain: [Bool] { lock.withLock { calls } }

    func record() {
        let main = Thread.isMainThread
        lock.withLock { calls.append(main) }
    }
}
