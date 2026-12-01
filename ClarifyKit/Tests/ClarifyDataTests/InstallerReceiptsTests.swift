import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// What an app's installer receipts give it: only what its own package put in place and Clarify can move, matched by
/// exact install paths, its owner or its own id; and pkgutil runs with a time limit and stops with its scan (lane B,
/// UL6, UL7, UL20, UL23, UL24, UL27; SPEC-CLARIFY-2026-11-30-004 R4). The tests answer for pkgutil and keep every path
/// under a temporary folder that stands for the disk's root.
@Suite("Installer receipts")
struct InstallerReceiptsTests {
    private struct Disk {
        let folder: TemporaryFolder
        var root: URL { folder.url }

        init() throws {
            folder = try TemporaryFolder()
        }

        @discardableResult
        func file(_ path: String) throws -> URL {
            try folder.file(path, bytes: 64)
        }

        func receipt(_ id: String, prefix: String, process: String = "installer") throws {
            let url = try folder.file("private/var/db/receipts/\(id).plist", bytes: 0)
            try PropertyListSerialization.data(
                fromPropertyList: [
                    "PackageIdentifier": id, "InstallPrefixPath": prefix, "InstallProcessName": process,
                ],
                format: .xml, options: 0
            ).write(to: url)
        }

        var receipts: [InstallerReceipts.Receipt] {
            InstallerReceipts.receipts(in: root.appendingPathComponent("private/var/db/receipts"))
        }

        func relative(_ url: URL) -> String {
            let bases = [root.path, "/private" + root.path]
            let base = bases.first { url.path.hasPrefix($0 + "/") }
            return base.map { String(url.path.dropFirst($0.count + 1)) } ?? url.path
        }
    }

    /// pkgutil's answers, by its arguments joined with spaces.
    private static func pkgutil(_ answers: [String: [String]]) -> @Sendable ([String]) async -> [String]? {
        { arguments in answers[arguments.joined(separator: " ")] ?? [] }
    }

    /// A package that puts one AAX plug-in into the Avid folder others share gives the app that plug-in alone, never the
    /// Avid folder (R4.a; UL27).
    @Test func aPluginInASharedVendorFolderIsTheItem() async throws {
        let disk = try Disk()
        try disk.file("Applications/Vendor.app/Contents/Info.plist")
        try disk.file("Library/Application Support/Avid/Audio/Plug-Ins/X.aaxplugin/Contents/Info.plist")
        try disk.file("Library/Application Support/Avid/Audio/Plug-Ins/Other.aaxplugin/Contents/Info.plist")
        try disk.receipt("com.vendor.aax.pkg", prefix: "/")
        let bundle = disk.root.appendingPathComponent("Applications/Vendor.app")
        let payload = [
            "Library", "Library/Application Support", "Library/Application Support/Avid",
            "Library/Application Support/Avid/Audio", "Library/Application Support/Avid/Audio/Plug-Ins",
            "Library/Application Support/Avid/Audio/Plug-Ins/X.aaxplugin",
            "Library/Application Support/Avid/Audio/Plug-Ins/X.aaxplugin/Contents",
            "Library/Application Support/Avid/Audio/Plug-Ins/X.aaxplugin/Contents/Info.plist",
        ]

        let records = await InstallerReceipts.packages(
            for: bundle, bundleIdentifier: "com.vendor.app", receipts: disk.receipts, root: disk.root,
            pkgutil: Self.pkgutil([
                "--file-info /Applications/Vendor.app": ["pkgid: com.vendor.aax.pkg"],
                "--files com.vendor.aax.pkg": payload,
            ]))

        #expect(
            records.flatMap(\.installed).map(disk.relative) == [
                "Library/Application Support/Avid/Audio/Plug-Ins/X.aaxplugin"
            ])
    }

    /// A receipt of the copy in /Applications never belongs to the copy in ~/Applications (R4.b; UL24).
    @Test func anotherCopysReceiptIsNeverMatched() async throws {
        let disk = try Disk()
        try disk.file("Applications/Foo.app/Contents/Info.plist")
        try disk.file("Users/me/Applications/Foo.app/Contents/Info.plist")
        try disk.receipt("com.vendor.foo.pkg", prefix: "Applications/Foo.app")

        let records = await InstallerReceipts.packages(
            for: disk.root.appendingPathComponent("Users/me/Applications/Foo.app"), bundleIdentifier: "com.other.foo",
            receipts: disk.receipts, root: disk.root, pkgutil: Self.pkgutil([:]))

        #expect(records.isEmpty)
    }

    /// A receipt matched only because its id starts like the app's is shared and unticked; one of an id embedded in the
    /// app, as Python's, is not matched at all (R4.c; UL6).
    @Test func aReceiptMatchedByItsIDAloneIsShared() async throws {
        let disk = try Disk()
        try disk.file("Applications/App.app/Contents/Info.plist")
        try disk.file("Library/Application Support/Vendor Plugins/plugin.bin")
        try disk.receipt("com.vendor.app.plugins", prefix: "/")
        try disk.receipt("org.python.python", prefix: "/")

        let records = await InstallerReceipts.packages(
            for: disk.root.appendingPathComponent("Applications/App.app"), bundleIdentifier: "com.vendor.app",
            receipts: disk.receipts, root: disk.root,
            pkgutil: Self.pkgutil([
                "--files com.vendor.app.plugins": [
                    "Library", "Library/Application Support", "Library/Application Support/Vendor Plugins",
                    "Library/Application Support/Vendor Plugins/plugin.bin",
                ]
            ]))

        #expect(records.map(\.identifier) == ["com.vendor.app.plugins"])
        #expect(records.map(\.isShared) == [true])
    }

    /// A Mac App Store receipt matched only because its id starts like the app's is shared and unticked like any other;
    /// the app's own store receipt stays the app's (R4.c; lane B, review F8).
    @Test func aStoreReceiptMatchedByItsIDAloneIsShared() async throws {
        let disk = try Disk()
        try disk.file("Applications/App.app/Contents/Info.plist")
        try disk.receipt("com.vendor.app", prefix: "/Applications", process: "storedownloadd")
        try disk.receipt("com.vendor.app.extra", prefix: "/Applications", process: "storedownloadd")

        let records = await InstallerReceipts.packages(
            for: disk.root.appendingPathComponent("Applications/App.app"), bundleIdentifier: "com.vendor.app",
            receipts: disk.receipts, root: disk.root,
            pkgutil: Self.pkgutil(["--file-info /Applications/App.app": ["pkgid: com.vendor.app"]]))

        #expect(
            Dictionary(uniqueKeysWithValues: records.map { ($0.identifier, $0.isShared) })
                == ["com.vendor.app": false, "com.vendor.app.extra": true])
    }

    /// The payload of a package that put one file into a folder holding files from elsewhere.
    private static let acmePayload = [
        "Library", "Library/Application Support", "Library/Application Support/Acme Plugins",
        "Library/Application Support/Acme Plugins/x.bin",
    ]

    /// A folder that holds what the package did not install is never the item, only what the package put in it (R4.a;
    /// lane B, review F3).
    @Test func aFolderHoldingWhatThePackageDidNotInstallIsNotTheItem() async throws {
        let disk = try Disk()
        try disk.file("Applications/Vendor.app/Contents/Info.plist")
        try disk.file("Library/Application Support/Acme Plugins/x.bin")
        try disk.file("Library/Application Support/Acme Plugins/theirs.bin")
        try disk.receipt("com.vendor.acme.pkg", prefix: "/")

        let records = await InstallerReceipts.packages(
            for: disk.root.appendingPathComponent("Applications/Vendor.app"), bundleIdentifier: "com.vendor.app",
            receipts: disk.receipts, root: disk.root,
            pkgutil: Self.pkgutil([
                "--file-info /Applications/Vendor.app": ["pkgid: com.vendor.acme.pkg"],
                "--files com.vendor.acme.pkg": Self.acmePayload,
            ]))

        #expect(records.flatMap(\.installed).map(disk.relative) == ["Library/Application Support/Acme Plugins/x.bin"])
    }

    /// A folder Clarify cannot read is never taken for one that holds only what the package installed: unreadable is
    /// never empty, so the package's own file is the item (lane B, review F3).
    @Test func anUnreadableFolderIsNeverTheItem() async throws {
        let disk = try Disk()
        try disk.file("Applications/Vendor.app/Contents/Info.plist")
        try disk.file("Library/Application Support/Acme Plugins/x.bin")
        try disk.file("Library/Application Support/Acme Plugins/theirs.bin")
        try disk.receipt("com.vendor.acme.pkg", prefix: "/")
        let folder = disk.root.appendingPathComponent("Library/Application Support/Acme Plugins").path
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: folder)

        let records = await InstallerReceipts.packages(
            for: disk.root.appendingPathComponent("Applications/Vendor.app"), bundleIdentifier: "com.vendor.app",
            receipts: disk.receipts, root: disk.root,
            pkgutil: Self.pkgutil([
                "--file-info /Applications/Vendor.app": ["pkgid: com.vendor.acme.pkg"],
                "--files com.vendor.acme.pkg": Self.acmePayload,
            ]))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)

        #expect(records.flatMap(\.installed).map(disk.relative) == ["Library/Application Support/Acme Plugins/x.bin"])
    }

    /// A receipt whose install path climbs out of its folder with ".." is ignored (R4.d; UL7).
    @Test func aReceiptThatClimbsOutOfItsFolderIsIgnored() throws {
        let disk = try Disk()
        try disk.receipt("com.vendor.climb", prefix: "Users/Shared/Library/Application Support/../Vendor")
        try disk.receipt("com.vendor.plain", prefix: "Applications/Plain.app")

        #expect(disk.receipts.map(\.identifier) == ["com.vendor.plain"])
    }

    /// What a package installed where Clarify cannot move it, here a folder the user cannot write to and the helper may
    /// not touch, is listed unticked (R4.e; UL20).
    @Test func payloadClarifyCannotMoveIsUnticked() throws {
        let disk = try Disk()
        let locked = disk.root.appendingPathComponent("Locked", isDirectory: true)
        let kext = try disk.file("Locked/Vendor.kext/Contents/Info.plist").deletingLastPathComponent()
            .deletingLastPathComponent()
        let movable = try disk.file("Movable/Vendor.bundle/Contents/Info.plist").deletingLastPathComponent()
            .deletingLastPathComponent()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        let identity = ServiceFileSearch.AppIdentity(
            name: "Vendor", bundleIdentifier: "com.vendor.app", appGroups: [], bundleName: "Vendor",
            bundleURL: disk.root.appendingPathComponent("Applications/Vendor.app"), embeddedIdentifiers: [],
            executableNames: [], embeddedNames: [], developerNames: [],
            packages: [
                InstallerReceipts.PackageRecord(identifier: "com.vendor.pkg", receipts: [], installed: [kext, movable])
            ],
            sharedIdentifiers: [], sharedNames: [], otherAppNames: [])
        let roots = ServiceFileSearch.SearchRoots(
            userLibrary: disk.root.appendingPathComponent("home/Library"),
            systemLibrary: disk.root.appendingPathComponent("Library"),
            sharedLibrary: nil, userCache: nil, userTemp: nil, commandLineFolders: [], receipts: nil)

        let files = ServiceFileSearch.discover(
            for: identity, bundleSize: DirectoryMetrics.TreeMeasure(allocatedBytes: 0, logicalBytes: 0, counts: nil),
            in: roots)
        let byName = Dictionary(uniqueKeysWithValues: files.map { ($0.url.lastPathComponent, $0.selectedByDefault) })

        #expect(byName["Vendor.kext"] == false)
        #expect(byName["Vendor.bundle"] == true)
    }

    /// A command that does not answer in time is stopped and gives nothing, and so does one whose task is cancelled
    /// (R4.f; UL23).
    @Test func aCommandThatHangsIsStopped() async {
        let clock = ContinuousClock()
        let start = clock.now
        let timedOut = await InstallerReceipts.boundedOutput(
            of: URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"], timeout: .milliseconds(200))
        let afterTimeout = clock.now - start

        let task = Task {
            await InstallerReceipts.boundedOutput(
                of: URL(fileURLWithPath: "/bin/sleep"), arguments: ["5"], timeout: .seconds(30))
        }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        let cancelled = await task.value
        let afterCancel = clock.now - start

        #expect(timedOut == nil)
        #expect(afterTimeout < .seconds(2))
        #expect(cancelled == nil)
        #expect(afterCancel < .seconds(3))
    }

    /// pkgutil's answers are kept while the receipts folder does not change: a second scan asks nothing again, and a
    /// change of the folder asks afresh (R4.f; UL23).
    @Test func pkgutilsAnswersAreKeptUntilTheReceiptsChange() async throws {
        final class Calls: @unchecked Sendable {
            let lock = NSLock()
            var count = 0
        }
        let disk = try Disk()
        try disk.file("Applications/Kept.app/Contents/Info.plist")
        try disk.receipt("com.vendor.kept.pkg", prefix: "Applications/Kept.app")
        let calls = Calls()
        let receipts = disk.root.appendingPathComponent("private/var/db/receipts")
        let run: @Sendable ([String]) async -> [String]? = { _ in
            calls.lock.withLock { calls.count += 1 }
            return []
        }
        let cached = InstallerReceipts.cachedPkgutil(run, receipts: receipts)

        _ = await cached(["--file-info", "/Applications/Kept.app"])
        _ = await cached(["--file-info", "/Applications/Kept.app"])
        let afterTwo = calls.lock.withLock { calls.count }
        try await Task.sleep(for: .milliseconds(1_100))
        try disk.receipt("com.vendor.new.pkg", prefix: "Applications/New.app")
        _ = await InstallerReceipts.cachedPkgutil(run, receipts: receipts)(["--file-info", "/Applications/Kept.app"])

        #expect(afterTwo == 1)
        #expect(calls.lock.withLock { calls.count } == 2)
    }
}
