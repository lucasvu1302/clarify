import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// Which files an app's scan lists and ticks: never another installed app's, another copy's, a vendor's shared folder
/// or macOS's own, whatever the app's bundle says about itself (lane B, UL4, UL9, UL10, UL14, UL15, UL19, UL21, UL22,
/// UL26, UL28; SPEC-CLARIFY-2026-11-30-004 R3, R9.c). Everything lives in temporary folders.
@Suite("Applications leftover matching")
struct ApplicationsLeftoverMatchTests {
    private struct Mac {
        let folder: TemporaryFolder
        let roots: ApplicationsService.Roots

        init() throws {
            folder = try TemporaryFolder()
            for name in ["home/Library", "Applications", "System/Applications", "Library", "var/C", "var/T"] {
                try FileManager.default.createDirectory(
                    at: folder.url.appendingPathComponent(name), withIntermediateDirectories: true)
            }
            roots = ApplicationsService.Roots(
                home: folder.url.appendingPathComponent("home"),
                applications: folder.url.appendingPathComponent("Applications"),
                systemApplications: folder.url.appendingPathComponent("System/Applications"),
                library: folder.url.appendingPathComponent("Library"),
                userCache: folder.url.appendingPathComponent("var/C"),
                userTemp: folder.url.appendingPathComponent("var/T"))
        }

        var service: ApplicationsService {
            ApplicationsService(
                roots: roots, fetch: { _ in throw URLError(.notConnectedToInternet) }, selfBundleID: nil,
                spotlight: { _ in [] }, lastUsed: { _ in nil }, installedApps: { [] }, runningBundleIDs: { [] },
                trashMover: .refusing)
        }

        func plist(_ path: String, _ values: [String: Any]) throws {
            let url = try folder.file(path, bytes: 0)
            try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0).write(to: url)
        }

        func app(_ path: String, id: String, extra: [String: Any] = [:]) throws {
            try plist(path + "/Contents/Info.plist", ["CFBundleIdentifier": id].merging(extra) { $1 })
        }

        @discardableResult
        func folder(_ path: String) throws -> String {
            try self.folder.file(path + "/data", bytes: 64)
            return path
        }

        @discardableResult
        func file(_ path: String) throws -> String {
            try self.folder.file(path, bytes: 64)
            return path
        }

        /// Each file the app lists, by path under the temporary folder, with whether it is ticked.
        func listed(_ app: InstalledAppInfo) -> [String: Bool] {
            let bases = [folder.url.path, "/private" + folder.url.path]
            return Dictionary(
                app.detailedServiceFiles.filter { $0.kind != .bundle }.map { file in
                    let base = bases.first { file.url.path.hasPrefix($0 + "/") }
                    return (
                        base.map { String(file.url.path.dropFirst($0.count + 1)) } ?? file.url.path,
                        file.selectedByDefault
                    )
                }, uniquingKeysWith: { first, _ in first })
        }

        func scan(_ id: String) async throws -> [String: Bool] {
            let apps = await service.scanInstalledApplications(onProgress: nil, checkingUpdates: false)
            return listed(try #require(apps.first { $0.bundleIdentifier == id }))
        }
    }

    /// Acme Sync never lists Acme Sync Pro's daemon, preferences, caches or ByHost files, nor IntelliJ IDEA those of
    /// its Community edition: the longer id of another installed app wins (R3.a; UL14, UL15).
    @Test func anotherInstalledAppsFilesAreNeverListed() async throws {
        let mac = try Mac()
        try mac.app("Applications/Sync.app", id: "com.acme.sync")
        try mac.app("Applications/SyncPro.app", id: "com.acme.syncpro")
        try mac.app("Applications/IDEA.app", id: "com.jetbrains.intellij")
        try mac.app("Applications/IDEA CE.app", id: "com.jetbrains.intellij.ce")
        let daemon = try mac.file("Library/LaunchDaemons/com.acme.syncpro.helper.plist")
        let own = try mac.file("Library/LaunchDaemons/com.acme.sync.helper.plist")
        let ceByHost = try mac.file("home/Library/Preferences/ByHost/com.jetbrains.intellij.ce.0A1B.plist")
        let ceCache = try mac.folder("var/C/com.jetbrains.intellij.ce")
        let ideaCache = try mac.folder("var/C/com.jetbrains.intellij")

        let sync = try await mac.scan("com.acme.sync")
        let idea = try await mac.scan("com.jetbrains.intellij")

        #expect(sync[daemon] == nil)
        #expect(sync[own] == true)
        #expect(idea[ceByHost] == nil)
        #expect(idea[ceCache] == nil)
        #expect(idea[ideaCache] == true)
    }

    /// Two copies under one bundle id share its files: each lists them unticked, so removing one copy keeps the
    /// other's settings and caches (R3.b; UL9).
    @Test func anotherCopyKeepsItsSharedFiles() async throws {
        let mac = try Mac()
        try mac.app("Applications/Editor.app", id: "com.test.editor")
        try mac.app("Applications/Editor-beta.app", id: "com.test.editor")
        let prefs = try mac.file("home/Library/Preferences/com.test.editor.plist")
        let cache = try mac.folder("home/Library/Caches/com.test.editor")

        let apps = await mac.service.scanInstalledApplications(onProgress: nil, checkingUpdates: false)

        #expect(apps.count == 2)
        for app in apps {
            let listed = mac.listed(app)
            #expect(listed[prefs] == false)
            #expect(listed[cache] == false)
            #expect(app.serviceFiles.isEmpty)
        }
    }

    /// A link to the app, as /Applications/Safari.app is, or the app's own copy as LaunchServices names it, is the
    /// app itself and no other copy: its files stay ticked (R3.b; UL9).
    @Test func aLinkToTheAppIsNoOtherCopy() async throws {
        let mac = try Mac()
        try mac.app("home/Applications/Real.app", id: "com.test.real")
        let prefs = try mac.file("home/Library/Preferences/com.test.real.plist")
        try FileManager.default.createSymbolicLink(
            at: mac.roots.applications.appendingPathComponent("Real.app"),
            withDestinationURL: mac.roots.home.appendingPathComponent("Applications/Real.app"))
        let real = mac.roots.home.appendingPathComponent("Applications/Real.app")
        let service = ApplicationsService(
            roots: mac.roots, fetch: { _ in throw URLError(.notConnectedToInternet) }, selfBundleID: nil,
            spotlight: { _ in [] }, lastUsed: { _ in nil }, installedApps: { [] }, runningBundleIDs: { [] },
            trashMover: .refusing, otherCopies: { _ in [real] })

        let inspected = try #require(await service.inspectApplication(at: real))

        #expect(mac.listed(inspected)[prefs] == true)
    }

    /// The ids of the apps installed in the applications folders and one folder down, for a caller with no scan at
    /// hand such as the Trash watcher, which passes them as `otherIdentifiers` (UL14, IN9).
    @Test func theInstalledAppsIDsComeFromTheFoldersOneLevelDown() throws {
        let mac = try Mac()
        try mac.app("Applications/Top.app", id: "com.test.top")
        try mac.app("Applications/Suite/Inner.app", id: "com.test.inner")
        try mac.app("Applications/Suite/Inner.app/Contents/Helpers/Nested.app", id: "com.test.nested")

        let ids = ApplicationsService.installedAppIdentifiers(in: [mac.roots.applications])

        #expect(Set(ids) == ["com.test.top", "com.test.inner"])
    }

    /// An app whose name in its Info.plist is empty never lists the user's whole Logs folder (R3.c; UL19).
    @Test func anEmptyNameNeverListsTheLogsFolder() async throws {
        let mac = try Mac()
        try mac.app(
            "Applications/Blank.app", id: "com.test.blank", extra: ["CFBundleDisplayName": "", "CFBundleName": " "])
        let logs = try mac.folder("home/Library/Logs")
        let ownLogs = try mac.folder("home/Library/Logs/Blank")

        let blank = try await mac.scan("com.test.blank")

        #expect(blank[logs] == nil)
        #expect(blank[ownLogs] == true)
    }

    /// The name of an app inside Firefox never lists macOS's CrashReporter folder; a folder an embedded app wrote
    /// under its own exact name is still listed (R3.d; UL21).
    @Test func macOSsOwnFoldersAreNeverListed() async throws {
        let mac = try Mac()
        try mac.app("Applications/Firefox.app", id: "org.mozilla.firefox")
        try mac.app(
            "Applications/Firefox.app/Contents/MacOS/crashreporter.app", id: "org.mozilla.crashreporter",
            extra: ["CFBundleExecutable": "crashreporter"])
        try mac.app("Applications/Firefox.app/Contents/MacOS/Updater Tool.app", id: "org.mozilla.updater-tool")
        let crashReporter = try mac.folder("home/Library/Application Support/CrashReporter")
        let ownTool = try mac.folder("home/Library/Application Support/Updater Tool")

        let firefox = try await mac.scan("org.mozilla.firefox")

        // The folder is probed by the embedded app's name, so look for it whatever its case.
        #expect(!firefox.keys.contains { $0.lowercased() == crashReporter.lowercased() })
        #expect(firefox[ownTool] == true)
    }

    /// A bundle whose Contents/Library is a link to a Library folder lends the app none of that folder's daemons
    /// (R3.e; UL4).
    @Test func aLinkedLibraryInsideABundleLendsNoLabel() async throws {
        let mac = try Mac()
        try mac.app("Applications/Foo.app", id: "com.test.foo")
        try mac.plist("Library/LaunchDaemons/com.other.daemon.plist", ["Label": "com.other.daemon"])
        try FileManager.default.createSymbolicLink(
            at: mac.folder.url.appendingPathComponent("Applications/Foo.app/Contents/Library"),
            withDestinationURL: mac.roots.library)
        let otherPrefs = try mac.file("home/Library/Preferences/com.other.daemon.plist")

        let parts = AppBundleInspector.embeddedParts(of: mac.roots.applications.appendingPathComponent("Foo.app"))
        let foo = try await mac.scan("com.test.foo")

        #expect(!parts.identifiers.contains("com.other.daemon"))
        #expect(foo[otherPrefs] == nil)
    }

    /// A helper whose id is outside the app's own family, as Office's licensing helper inside Word, is listed unticked
    /// even when the app is inspected before any scan; one whose launchd job runs from inside the bundle stays ticked;
    /// an Apple id inside an Apple app is never ticked (R3.f; UL10, UL28).
    @Test func helpersOutsideTheAppsFamilyAreListedUnticked() async throws {
        let mac = try Mac()
        try mac.app("Applications/Word.app", id: "com.microsoft.Word")
        try mac.file("Applications/Word.app/Contents/Library/LaunchServices/com.microsoft.office.licensingV2.helper")
        try mac.plist(
            "Applications/Word.app/Contents/Library/LaunchDaemons/com.vendor.worddaemon.plist",
            ["Label": "com.vendor.worddaemon"])
        try mac.plist(
            "Library/LaunchDaemons/com.microsoft.office.licensingV2.helper.plist",
            [
                "Label": "com.microsoft.office.licensingV2.helper",
                "Program": "/Library/PrivilegedHelperTools/com.microsoft.office.licensingV2.helper",
            ])
        let licensingPlist = "Library/LaunchDaemons/com.microsoft.office.licensingV2.helper.plist"
        let licensingTool = try mac.file("Library/PrivilegedHelperTools/com.microsoft.office.licensingV2.helper")
        let wordPath = mac.roots.applications.appendingPathComponent("Word.app").path
        try mac.plist(
            "Library/LaunchDaemons/com.vendor.worddaemon.plist",
            [
                "Label": "com.vendor.worddaemon", "BundleProgram": "Contents/MacOS/worddaemon",
                "AssociatedBundleIdentifiers": ["com.microsoft.Word"],
                "Program": wordPath + "/Contents/MacOS/worddaemon",
            ])
        let ownDaemon = "Library/LaunchDaemons/com.vendor.worddaemon.plist"
        try mac.app("Applications/Preview Beta.app", id: "com.apple.PreviewBeta")
        try mac.app("Applications/Preview Beta.app/Contents/XPCServices/Net.xpc", id: "com.apple.WebKit.Networking")
        let webkitCache = try mac.folder("home/Library/Caches/com.apple.WebKit.Networking")

        let word = try #require(
            await mac.service.inspectApplication(at: mac.roots.applications.appendingPathComponent("Word.app")))
        let listed = mac.listed(word)
        let preview = try await mac.scan("com.apple.PreviewBeta")

        #expect(listed[licensingPlist] == false)
        #expect(listed[licensingTool] == false)
        #expect(listed[ownDaemon] == true)
        // macOS's own id from outside the app's family: never ticked, and not even listed by name.
        #expect(preview[webkitCache] != true)
    }

    /// The Application Scripts folder of an app group is shared by the apps of that group: listed unticked (R3.g;
    /// UL22).
    @Test func anAppGroupsScriptsFolderIsSharedAndUnticked() throws {
        let mac = try Mac()
        let own = try mac.folder("home/Library/Application Scripts/com.test.suite.word")
        let group = try mac.folder("home/Library/Application Scripts/group.com.test.suite")
        let identity = ServiceFileSearch.AppIdentity(
            name: "Word", bundleIdentifier: "com.test.suite.word", appGroups: ["group.com.test.suite"],
            bundleName: "Word", bundleURL: mac.roots.applications.appendingPathComponent("Word.app"),
            embeddedIdentifiers: [], executableNames: [], embeddedNames: [], developerNames: [], packages: [],
            sharedIdentifiers: [], sharedNames: [], otherAppNames: [])
        let roots = ServiceFileSearch.SearchRoots(
            userLibrary: mac.roots.home.appendingPathComponent("Library"), systemLibrary: mac.roots.library,
            sharedLibrary: nil, userCache: nil, userTemp: nil, commandLineFolders: [], receipts: nil)

        let files = ServiceFileSearch.discover(
            for: identity, bundleSize: DirectoryMetrics.TreeMeasure(allocatedBytes: 0, logicalBytes: 0, counts: nil),
            in: roots)
        let byName = Dictionary(uniqueKeysWithValues: files.map { ($0.url.lastPathComponent, $0) })

        #expect(byName[(own as NSString).lastPathComponent]?.selectedByDefault == true)
        #expect(byName[(group as NSString).lastPathComponent]?.selectedByDefault == false)
        #expect(byName[(group as NSString).lastPathComponent]?.isShared == true)
    }

    /// The walk of a bundle stops when its task is cancelled, and never enters Xcode's Developer or SharedFrameworks
    /// trees (R9.c; UL26).
    @Test func aBundleWalkStopsWhenCancelledAndSkipsHeavyTrees() async throws {
        let mac = try Mac()
        try mac.app("Applications/Big.app", id: "com.test.big")
        for index in 0..<40 {
            try mac.app("Applications/Big.app/Contents/Helpers/H\(index).app", id: "com.test.big.h\(index)")
        }
        try mac.app("Applications/Big.app/Contents/Developer/Tools/Deep.app", id: "com.test.big.deep")
        try mac.app("Applications/Big.app/Contents/SharedFrameworks/X.framework/Shared.app", id: "com.test.big.shared")
        let bundle = mac.roots.applications.appendingPathComponent("Big.app")

        let whole = AppBundleInspector.embeddedParts(of: bundle)
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return AppBundleInspector.embeddedParts(of: bundle)
        }.value

        #expect(whole.identifiers.count == 40)
        #expect(!whole.identifiers.contains("com.test.big.deep"))
        #expect(!whole.identifiers.contains("com.test.big.shared"))
        #expect(cancelled.identifiers.isEmpty)
    }
}
