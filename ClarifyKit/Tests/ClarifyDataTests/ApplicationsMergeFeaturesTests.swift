import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

@Suite("Applications Merge Features", .serialized)
struct ApplicationsMergeFeaturesTests {
    @Test func runningAppQuitterMatchesNestedHelpersAndTranslocatedProcessesPolitely() async {
        let target = AppBundleTarget(
            bundleID: "com.vendor.Editor",
            bundleURL: URL(fileURLWithPath: "/Applications/Editor.app"),
            displayName: "Editor"
        )
        let helperProcess = RunningAppQuitter.OpenApp(
            pid: 101,
            bundleID: nil,
            name: "editor-worker",
            path: nil,
            executablePath: "/Applications/Editor.app/Contents/MacOS/editor-worker"
        )
        let translocated = RunningAppQuitter.OpenApp(
            pid: 102,
            bundleID: nil,
            name: "Editor",
            path: "/private/var/folders/ab/cd/T/AppTranslocation/UUID-1/d/Editor.app",
            executablePath: "/private/var/folders/ab/cd/T/AppTranslocation/UUID-1/d/Editor.app/Contents/MacOS/Editor"
        )
        let unrelated = RunningAppQuitter.OpenApp(
            pid: 201,
            bundleID: "com.vendor.EditorLite",
            name: "EditorLite",
            path: "/Applications/EditorLite.app",
            executablePath: "/Applications/EditorLite.app/Contents/MacOS/EditorLite"
        )

        final class ProcessBox: @unchecked Sendable {
            let lock = NSLock()
            var current: [RunningAppQuitter.OpenApp]
            var terminated: [Int32] = []
            init(_ current: [RunningAppQuitter.OpenApp]) { self.current = current }
        }
        let box = ProcessBox([helperProcess, translocated, unrelated])
        let quitter = RunningAppQuitter(
            openApps: { box.lock.withLock { box.current } },
            terminate: { pid in
                box.lock.withLock {
                    box.terminated.append(pid)
                    box.current.removeAll { $0.pid == pid }
                }
            },
            pause: { _ in }
        )

        let found = await quitter.runningApps(matching: [target])
        #expect(found == [RunningApp(bundleID: "com.vendor.Editor", name: "Editor", path: "/Applications/Editor.app")])

        let closed = await quitter.quit(target, timeout: .milliseconds(200))
        #expect(closed)
        #expect(box.lock.withLock { box.terminated } == [101, 102])
        #expect(box.lock.withLock { box.current.map(\.pid) } == [201])
    }

    @Test func resetApplicationMovesSelectedSupportFilesToTrashWhileKeepingBundleAndSharedData() async throws {
        let folder = try TemporaryFolder()
        let bundle = try folder.file("Applications/ResetMe.app/Contents/Info.plist", bytes: 64)
            .deletingLastPathComponent().deletingLastPathComponent()
        let cache = try folder.file("Library/Caches/com.example.ResetMe/cache.db", bytes: 512)
            .deletingLastPathComponent()
        let prefs = try folder.file("Library/Preferences/com.example.ResetMe.plist", bytes: 128)
        let group = try folder.file("Library/Group Containers/group.com.example/shared.db", bytes: 256)
            .deletingLastPathComponent()
        let trashRoot = folder.url.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trashRoot, withIntermediateDirectories: true)

        let mover = TrashMover { item in
            let dest = trashRoot.appendingPathComponent("\(UUID().uuidString)-\(item.lastPathComponent)")
            try FileManager.default.moveItem(at: item, to: dest)
        }
        let service = ApplicationsService(
            roots: .init(
                home: folder.url,
                applications: folder.url.appendingPathComponent("Applications"),
                systemApplications: folder.url.appendingPathComponent("SystemApps"),
                library: folder.url.appendingPathComponent("SystemLibrary")
            ),
            fetch: { _ in throw URLError(.notConnectedToInternet) },
            selfBundleID: "com.lucasvu-labs.clarify",
            spotlight: { _ in [] },
            lastUsed: { _ in nil },
            installedApps: { [bundle] },
            runningBundleIDs: { [] },
            trashMover: mover
        )

        let app = InstalledAppInfo(
            bundleURL: bundle,
            bundleIdentifier: "com.example.ResetMe",
            displayName: "ResetMe",
            version: "1.0",
            vendor: "Example",
            totalSizeBytes: 1_000,
            serviceFiles: [cache, prefs],
            detailedServiceFiles: [
                ServiceFile(url: bundle, kind: .bundle, size: 64),
                ServiceFile(url: cache, kind: .caches, size: 512),
                ServiceFile(url: prefs, kind: .preferences, size: 128),
                ServiceFile(url: group, kind: .groupContainer, size: 256, isShared: true),
            ]
        )

        // Keep preferences = true moves only cache, keeping bundle, prefs and shared group container
        let outcomesKeepPrefs = await service.resetApplication(app, urls: nil, keepPreferences: true)
        #expect(outcomesKeepPrefs.count == 1)
        #expect(outcomesKeepPrefs.first?.url == cache)
        #expect(FileManager.default.fileExists(atPath: bundle.path))
        #expect(!FileManager.default.fileExists(atPath: cache.path))
        #expect(FileManager.default.fileExists(atPath: prefs.path))
        #expect(FileManager.default.fileExists(atPath: group.path))

        // Restricted app is refused even if caller passes explicit URLs
        let restrictedApp = InstalledAppInfo(
            bundleURL: bundle,
            bundleIdentifier: "com.example.ResetMe",
            displayName: "ResetMe",
            version: "1.0",
            vendor: "Example",
            totalSizeBytes: 1_000,
            serviceFiles: [prefs],
            isSystemRestricted: true,
            detailedServiceFiles: [ServiceFile(url: prefs, kind: .preferences, size: 128)]
        )
        let refused = await service.resetApplication(restrictedApp, urls: [prefs, bundle], keepPreferences: false)
        #expect(refused.allSatisfy { $0.status == .refused(.protectedLocation) })
        #expect(FileManager.default.fileExists(atPath: prefs.path))
    }

    @Test func loadFolderItemsAndInspectSingleBundleSupportExpertModeAndDragDrop() async throws {
        let folder = try TemporaryFolder()
        let appBundle = folder.url.appendingPathComponent("Dropped/SampleTool.app", isDirectory: true)
        let contents = appBundle.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.example.SampleTool",
            "CFBundleDisplayName": "Sample Tool",
            "CFBundleShortVersionString": "3.2.1",
            "CFBundleVersion": "321",
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))

        let support = try folder.file("Library/Application Support/Sample Tool/big.bin", bytes: 4_096)
            .deletingLastPathComponent()
        _ = try folder.file("Library/Application Support/Sample Tool/small.bin", bytes: 128)
        let link = support.appendingPathComponent("symlink.bin")
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: support.appendingPathComponent("small.bin"))

        let service = ApplicationsService(
            roots: .init(
                home: folder.url,
                applications: folder.url.appendingPathComponent("Applications"),
                systemApplications: folder.url.appendingPathComponent("SystemApps"),
                library: folder.url.appendingPathComponent("SystemLibrary")
            ),
            fetch: { _ in throw URLError(.notConnectedToInternet) },
            selfBundleID: "com.lucasvu-labs.clarify",
            spotlight: { _ in [] },
            lastUsed: { _ in nil },
            installedApps: { [appBundle] },
            runningBundleIDs: { [] },
            trashMover: .refusing
        )

        let children = await service.loadFolderItems(in: support)
        #expect(children.map { $0.url.lastPathComponent } == ["big.bin", "small.bin"])

        let inspected = try #require(await service.inspectApplication(at: appBundle))
        #expect(inspected.bundleIdentifier == "com.example.SampleTool")
        #expect(inspected.displayName == "Sample Tool")
        #expect(inspected.version == "3.2.1")
        #expect(inspected.serviceFiles.contains(support))
    }

    /// An app inside another bundle, such as a login item helper, is never inspected, removed or reset: moving it would
    /// break the bundle that holds it (lane B, UL17; SPEC-CLARIFY-2026-11-30-004 R6.c).
    @Test func anAppInsideAnotherBundleIsNeverInspectedRemovedOrReset() async throws {
        let folder = try TemporaryFolder()
        let helper = folder.url.appendingPathComponent("Applications/Foo.app/Contents/Library/LoginItems/Helper.app")
        let contents = helper.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "com.foo.helper"], format: .xml, options: 0
        ).write(to: contents.appendingPathComponent("Info.plist"))
        let cache = try folder.file("Library/Caches/com.foo.helper/cache.db", bytes: 64).deletingLastPathComponent()
        let trash = folder.url.appendingPathComponent("Trash", isDirectory: true)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        let service = ApplicationsService(
            roots: .init(
                home: folder.url, applications: folder.url.appendingPathComponent("Applications"),
                systemApplications: folder.url.appendingPathComponent("SystemApps"),
                library: folder.url.appendingPathComponent("SystemLibrary")),
            fetch: { _ in throw URLError(.notConnectedToInternet) }, selfBundleID: nil, spotlight: { _ in [] },
            lastUsed: { _ in nil }, installedApps: { [] }, runningBundleIDs: { [] },
            trashMover: TrashMover { item in
                try FileManager.default.moveItem(
                    at: item, to: trash.appendingPathComponent("\(UUID().uuidString)-\(item.lastPathComponent)"))
            })
        let app = InstalledAppInfo(
            bundleURL: helper, bundleIdentifier: "com.foo.helper", displayName: "Helper", version: "1.0",
            vendor: "Foo", totalSizeBytes: 1, serviceFiles: [cache],
            detailedServiceFiles: [
                ServiceFile(url: helper, kind: .bundle, size: 1), ServiceFile(url: cache, kind: .caches, size: 64),
            ])

        let inspected = await service.inspectApplication(at: helper)
        let removed = await service.removeApplicationsAndFiles(apps: [app], leftoverGroups: [])
        let reset = await service.resetApplication(app, urls: nil, keepPreferences: false)

        #expect(inspected == nil)
        #expect(removed.map(\.status) == [.refused(.protectedLocation)])
        #expect(reset.map(\.status) == [.refused(.protectedLocation)])
        #expect(FileManager.default.fileExists(atPath: helper.path))
        #expect(FileManager.default.fileExists(atPath: cache.path))
    }

    @Test func skippedAppUpdatesPersistInSettingsStoreAndSuppressMatchingOrOlderOffers() async throws {
        final class SkippedBox: @unchecked Sendable {
            private let lock = NSLock()
            var map: [String: String] = ["com.example.app": "2.1.0"]
            func current() -> [String: String] { lock.withLock { map } }
            func clear() { lock.withLock { map.removeAll() } }
        }
        let skipped = SkippedBox()

        let folder = try TemporaryFolder()
        let appBundle = folder.url.appendingPathComponent("Applications/Example.app", isDirectory: true)
        let contents = appBundle.appendingPathComponent("Contents", isDirectory: true)
        let receiptDir = contents.appendingPathComponent("_MASReceipt", isDirectory: true)
        try FileManager.default.createDirectory(at: receiptDir, withIntermediateDirectories: true)
        try Data("receipt".utf8).write(to: receiptDir.appendingPathComponent("receipt"))
        let info: [String: Any] = [
            "CFBundleIdentifier": "com.example.App",
            "CFBundleName": "Example",
            "CFBundleShortVersionString": "1.0.0",
        ]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))

        let makeService = { (remoteVersion: String) in
            ApplicationsService(
                roots: .init(
                    home: folder.url,
                    applications: folder.url.appendingPathComponent("Applications"),
                    systemApplications: folder.url.appendingPathComponent("SystemApps"),
                    library: folder.url.appendingPathComponent("SystemLibrary")
                ),
                fetch: { req in
                    let payload = #"{"resultCount":1,"results":[{"version":"\#(remoteVersion)"}]}"#
                    let resp = HTTPURLResponse(
                        url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    return (Data(payload.utf8), resp)
                },
                selfBundleID: "com.lucasvu-labs.clarify",
                spotlight: { _ in [] },
                lastUsed: { _ in nil },
                installedApps: { [appBundle] },
                runningBundleIDs: { [] },
                trashMover: .refusing
            )
        }

        // Scanner always keeps the genuine latest offer on InstalledAppInfo so "Show Skipped" can display & restore it,
        // while InstalledAppInfo.isUpdateSkipped(in:) suppresses matching/older offers until a newer release ships!
        let skippedScan = await makeService("2.1.0").scanInstalledApplications()
        let scanned210 = try #require(skippedScan.first)
        #expect(scanned210.hasUpdateAvailable == true)
        #expect(scanned210.updateNewVersion == "2.1.0")
        #expect(scanned210.isUpdateSkipped(in: skipped.current()) == true)

        // Newer version 2.2.0 surfaces again automatically without being suppressed
        let newerScan = await makeService("2.2.0").scanInstalledApplications()
        let scanned220 = try #require(newerScan.first)
        #expect(scanned220.hasUpdateAvailable == true)
        #expect(scanned220.updateNewVersion == "2.2.0")
        #expect(scanned220.isUpdateSkipped(in: skipped.current()) == false)

        // Restoring unskips 2.1.0
        skipped.clear()
        #expect(scanned210.isUpdateSkipped(in: skipped.current()) == false)
    }
}
