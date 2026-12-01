import ClarifyDomain
import ClarifyHelperInterface
import Foundation
import Testing
import os

@testable import ClarifyData

@Suite("PrivilegedHelperClient & Fallback Integration")
struct PrivilegedHelperClientTests {
    @Test("client exchanges version, staging, daemon and maintenance calls over XPC and blocks out-of-scope paths")
    func clientXPCAndScopeChecks() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clarify-helper-client-\(UUID().uuidString)")
        let fakeLibrary = root.appendingPathComponent("Library/Application Support")
        let stagingDir = root.appendingPathComponent("Staging")
        let cacheDir = root.appendingPathComponent("SymbolCache")
        try FileManager.default.createDirectory(at: fakeLibrary, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let vendorDir = fakeLibrary.appendingPathComponent("Zoom")
        try FileManager.default.createDirectory(at: vendorDir, withIntermediateDirectories: true)
        try Data("zoom-cache".utf8).write(to: vendorDir.appendingPathComponent("db.bin"))
        try Data("sym".utf8).write(to: cacheDir.appendingPathComponent("sym.bin"))

        let resolvedRoot = try #require(RemovalGuard.realPath(of: root.path))
        let service = TestHelperService(
            version: "1.0.0",
            stagingRoot: stagingDir,
            symbolCache: cacheDir,
            allowedPrefix: resolvedRoot + "/Library/"
        )
        let listener = AnonymousHelperListener(exported: service)
        let client = PrivilegedHelperClient(
            timeout: 3,
            operationTimeout: 3,
            additionalAllowedPrefixes: [resolvedRoot + "/Library/"]
        ) {
            listener.connect()
        }

        #expect(await client.helperVersion() == "1.0.0")

        let stagedVendor = try await client.stageItemForTrash(at: vendorDir)
        #expect(!FileManager.default.fileExists(atPath: vendorDir.path))
        #expect(FileManager.default.fileExists(atPath: stagedVendor.appendingPathComponent("db.bin").path))

        let stagedSymbols = try await client.stageSymbolCache()
        #expect(stagedSymbols.partialError == nil)
        #expect(FileManager.default.fileExists(atPath: stagedSymbols.stagedURL.appendingPathComponent("sym.bin").path))

        let daemons = root.appendingPathComponent("Library/LaunchDaemons")
        try FileManager.default.createDirectory(at: daemons, withIntermediateDirectories: true)
        try await client.setDaemon(plistAt: daemons.appendingPathComponent("com.docker.vmnetd.plist"), enabled: false)
        try await client.runMaintenanceTask(.flushDNS)
        #expect(service.recordedCalls.contains("disable com.docker.vmnetd.plist"))
        #expect(service.recordedCalls.contains("task flushDNS"))

        // Out-of-scope system path never leaves the client.
        let countBefore = service.recordedCalls.count
        await #expect(throws: PrivilegedHelperError.self) {
            _ = try await client.stageItemForTrash(at: URL(fileURLWithPath: "/System/Library/CoreServices"))
        }
        await #expect(throws: PrivilegedHelperError.self) {
            try await client.setDaemon(
                plistAt: URL(fileURLWithPath: "/Library/LaunchDaemons/com.apple.tccd.plist"), enabled: false)
        }
        #expect(service.recordedCalls.count == countBefore)
    }

    @Test(
        "PrivilegedCommandRunner uses ClarifyHelper without prompting and falls back to AdministratorShell when unavailable"
    )
    func privilegedCommandRunnerHelperAndFallback() async {
        let shellCalls = OSAllocatedUnfairLock(initialState: 0)
        let recordingShell = AdministratorShell { script, _ in
            shellCalls.withLock { $0 += 1 }
            return script.contains("n=0") ? "ok 0\nok 1\n" : nil
        }

        // 1. Helper enabled: runs over XPC, AdministratorShell is NEVER invoked.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clarify-pcr-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let service = TestHelperService(version: "1.0.0", stagingRoot: root, symbolCache: root, allowedPrefix: nil)
        let listener = AnonymousHelperListener(exported: service)
        let activeClient = PrivilegedHelperClient(timeout: 2, operationTimeout: 2) { listener.connect() }

        let runnerWithHelper = PrivilegedCommandRunner(helperClient: activeClient, administrator: recordingShell)
        let helperFailures = await runnerWithHelper.runAsAdministrator([.flushDNS, .rebuildSpotlight])
        #expect(helperFailures.isEmpty)
        #expect(shellCalls.withLock { $0 } == 0)
        #expect(service.recordedCalls == ["task flushDNS", "task rebuildSpotlight"])

        // 2. Helper unavailable: falls back to one AdministratorShell call.
        let runnerFallback = PrivilegedCommandRunner(helperClient: .unavailable, administrator: recordingShell)
        let fallbackFailures = await runnerFallback.runAsAdministrator([.flushDNS, .rebuildSpotlight])
        #expect(fallbackFailures.isEmpty)
        #expect(shellCalls.withLock { $0 } == 1)
    }

    @Test(
        "JunkScanner cleans coresymbolicationd cache through ClarifyHelper into Trash without AdministratorShell")
    func junkScannerUsesHelperForSymbolCache() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clarify-junk-helper-\(UUID().uuidString)")
        let cacheDir = root.appendingPathComponent("coresymbolicationd")
        let stagingDir = root.appendingPathComponent("staging")
        let trashDir = root.appendingPathComponent("Trash")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: trashDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data(repeating: 0x5A, count: 128 * 1024).write(to: cacheDir.appendingPathComponent("symbols.blob"))

        let shellInvocations = OSAllocatedUnfairLock(initialState: 0)
        let shell = AdministratorShell { _, _ in
            shellInvocations.withLock { $0 += 1 }
            return nil
        }

        let service = TestHelperService(
            version: "1.0.0",
            stagingRoot: stagingDir,
            symbolCache: cacheDir,
            allowedPrefix: nil
        )
        let listener = AnonymousHelperListener(exported: service)
        let client = PrivilegedHelperClient(timeout: 2, operationTimeout: 2) { listener.connect() }

        let trashMover = TrashMover { item in
            let dest = trashDir.appendingPathComponent("\(UUID().uuidString)-\(item.lastPathComponent)")
            try FileManager.default.moveItem(at: item, to: dest)
        }
        let locations = JunkScanner.Locations(
            home: root,
            library: root.appendingPathComponent("Library"),
            varLog: root.appendingPathComponent("varlog"),
            temporary: root.appendingPathComponent("tmp"),
            volumes: root.appendingPathComponent("Volumes"),
            applications: [],
            symbolCache: cacheDir,
            staging: stagingDir
        )
        let scanner = JunkScanner(
            locations: locations,
            trashMover: trashMover,
            symbolCache: { .init(bytes: 128 * 1024, count: 1) },
            administrator: shell,
            helperClient: client
        )

        let item = JunkItem(
            url: cacheDir,
            sizeBytes: 128 * 1024,
            category: .systemCache,
            isSafeToAutoSelect: true
        )
        let outcomes = await scanner.cleanItems([item])
        #expect(outcomes == [RemovalOutcome(url: cacheDir, status: .moved(bytes: 128 * 1024))])
        #expect(shellInvocations.withLock { $0 } == 0)
        let trashedEntries = try FileManager.default.contentsOfDirectory(atPath: trashDir.path)
        #expect(trashedEntries.count == 1)

        // F4: Partial symbol-cache error (one good entry + one external hard link rejected) still moves the staged
        // entry into Trash so nothing is stranded in staging, while reporting .failed(.other).
        let externalAnchor = root.appendingPathComponent("external-anchor.bin")
        try Data("anchor".utf8).write(to: externalAnchor)
        try Data("good-sym".utf8).write(to: cacheDir.appendingPathComponent("good.blob"))
        #expect(link(externalAnchor.path, cacheDir.appendingPathComponent("bad-hardlink.blob").path) == 0)

        let partialOutcomes = await scanner.cleanItems([item])
        #expect(partialOutcomes == [RemovalOutcome(url: cacheDir, status: .failed(.other))])
        let trashedAfterPartial = try FileManager.default.contentsOfDirectory(atPath: trashDir.path)
        #expect(trashedAfterPartial.count == 2)
        #expect((try FileManager.default.contentsOfDirectory(atPath: stagingDir.path)).isEmpty)
        #expect(FileManager.default.fileExists(atPath: cacheDir.appendingPathComponent("bad-hardlink.blob").path))
    }

    @Test(
        "ApplicationsService stages root-owned /Library daemons & receipts to Trash via Helper or single-prompt Shell fallback"
    )
    func applicationsServiceHelperAndFallbackStaging() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clarify-apps-helper-\(UUID().uuidString)")
        let home = root.appendingPathComponent("Home")
        let appsDir = root.appendingPathComponent("Applications")
        let sysAppsDir = root.appendingPathComponent("SystemApplications")
        let libraryDir = root.appendingPathComponent("Library")
        let launchDaemonsDir = libraryDir.appendingPathComponent("LaunchDaemons")
        let appSupportDir = libraryDir.appendingPathComponent("Application Support")
        let receiptsDir = root.appendingPathComponent("receipts")
        let stagingDir = root.appendingPathComponent("staging")
        let trashDir = root.appendingPathComponent("Trash")

        for folder in [home, appsDir, sysAppsDir, launchDaemonsDir, appSupportDir, receiptsDir, stagingDir, trashDir] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        defer { try? FileManager.default.removeItem(at: root) }

        let resolvedRoot = try #require(RemovalGuard.realPath(of: root.path))

        // Case A: Helper enabled — boots out LaunchDaemon, stages root-owned files, moves them to Trash, 0 shell prompts.
        let appA = appsDir.appendingPathComponent("Orbit.app")
        try FileManager.default.createDirectory(
            at: appA.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try Data("bin".utf8).write(to: appA.appendingPathComponent("Contents/MacOS/Orbit"))
        let daemonPlistA = launchDaemonsDir.appendingPathComponent("com.orbit.daemon.plist")
        let supportDirA = appSupportDir.appendingPathComponent("Orbit")
        try Data("plist".utf8).write(to: daemonPlistA)
        try FileManager.default.createDirectory(at: supportDirA, withIntermediateDirectories: true)
        try Data(repeating: 0x11, count: 4096).write(to: supportDirA.appendingPathComponent("data.db"))

        let helperService = TestHelperService(
            version: "1.0.0",
            stagingRoot: stagingDir,
            symbolCache: stagingDir,
            allowedPrefix: resolvedRoot + "/"
        )
        let listener = AnonymousHelperListener(exported: helperService)
        let helperClient = PrivilegedHelperClient(
            timeout: 2,
            operationTimeout: 2,
            additionalAllowedPrefixes: [resolvedRoot + "/"]
        ) {
            listener.connect()
        }

        let resolvedLibraryPrefix = try #require(RemovalGuard.realPath(of: libraryDir.path)) + "/"
        let permissionDeniedForLibraryTrashMover = TrashMover { url in
            let resolved = RemovalGuard.realPath(of: url.path) ?? url.standardized.path
            if resolved.hasPrefix(resolvedLibraryPrefix) {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
            }
            let dest = trashDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: dest)
        }

        let shellCount = OSAllocatedUnfairLock(initialState: 0)
        let unusedShell = AdministratorShell { _, _ in
            shellCount.withLock { $0 += 1 }
            return nil
        }

        let serviceWithHelper = ApplicationsService(
            roots: .init(
                home: home,
                applications: appsDir,
                systemApplications: sysAppsDir,
                library: libraryDir,
                receipts: receiptsDir
            ),
            fetch: { _ in throw URLError(.badURL) },
            selfBundleID: "com.lucasvu-labs.clarify",
            spotlight: { _ in [] },
            lastUsed: { _ in nil },
            installedApps: { [] },
            runningBundleIDs: { [] },
            trashMover: permissionDeniedForLibraryTrashMover,
            helperClient: helperClient,
            administrator: unusedShell,
            stagingDirectory: stagingDir,
            additionalPrivilegedPrefixes: [resolvedRoot + "/"]
        )

        let infoA = InstalledAppInfo(
            bundleURL: appA,
            bundleIdentifier: "com.orbit.app",
            displayName: "Orbit",
            version: "1.0",
            vendor: "Orbit",
            totalSizeBytes: 4200,
            serviceFiles: [daemonPlistA, supportDirA]
        )
        let outcomesA = await serviceWithHelper.removeApplicationsAndFiles(apps: [infoA], leftoverGroups: [])
        #expect(outcomesA.count == 3)
        #expect(outcomesA.allSatisfy { if case .moved = $0.status { true } else { false } })
        #expect(shellCount.withLock { $0 } == 0)
        #expect(helperService.recordedCalls.contains { $0.hasPrefix("bootout ") })
        #expect(!FileManager.default.fileExists(atPath: daemonPlistA.path))
        #expect(!FileManager.default.fileExists(atPath: supportDirA.path))

        // Case B: Helper unavailable & user declines password -> .refused(.administratorDeclined) in ONE prompt!
        let appB = appsDir.appendingPathComponent("Nova.app")
        try FileManager.default.createDirectory(
            at: appB.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try Data("bin".utf8).write(to: appB.appendingPathComponent("Contents/MacOS/Nova"))
        let supportB1 = appSupportDir.appendingPathComponent("NovaCore")
        let supportB2 = appSupportDir.appendingPathComponent("NovaAgent")
        try Data("b1".utf8).write(to: supportB1)
        try Data("b2".utf8).write(to: supportB2)

        let declinedPrompts = OSAllocatedUnfairLock(initialState: 0)
        let declinedShell = AdministratorShell { _, _ in
            declinedPrompts.withLock { $0 += 1 }
            return nil
        }

        let serviceDeclined = ApplicationsService(
            roots: .init(
                home: home,
                applications: appsDir,
                systemApplications: sysAppsDir,
                library: libraryDir,
                receipts: receiptsDir
            ),
            fetch: { _ in throw URLError(.badURL) },
            selfBundleID: "com.lucasvu-labs.clarify",
            spotlight: { _ in [] },
            lastUsed: { _ in nil },
            installedApps: { [] },
            runningBundleIDs: { [] },
            trashMover: permissionDeniedForLibraryTrashMover,
            helperClient: .unavailable,
            administrator: declinedShell,
            stagingDirectory: stagingDir,
            additionalPrivilegedPrefixes: [resolvedRoot + "/"]
        )

        let infoB = InstalledAppInfo(
            bundleURL: appB,
            bundleIdentifier: "com.nova.app",
            displayName: "Nova",
            version: "1.0",
            vendor: "Nova",
            totalSizeBytes: 200,
            serviceFiles: [supportB1, supportB2]
        )
        let outcomesB = await serviceDeclined.removeApplicationsAndFiles(apps: [infoB], leftoverGroups: [])
        #expect(declinedPrompts.withLock { $0 } == 1)
        #expect(outcomesB[1].status == RemovalOutcome.Status.refused(.administratorDeclined))
        #expect(outcomesB[2].status == RemovalOutcome.Status.refused(.administratorDeclined))
        #expect(FileManager.default.fileExists(atPath: supportB1.path))
        #expect(FileManager.default.fileExists(atPath: supportB2.path))

        // Case C (F2): Root-owned .app bundle in /Applications + root-owned /Library daemon + user ~/Library pref
        // batches into ONE single AdministratorShell prompt (both when declined and when approved via /bin/sh).
        let appC = appsDir.appendingPathComponent("PkgSuite.app")
        try FileManager.default.createDirectory(
            at: appC.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try Data("pkg-bin".utf8).write(to: appC.appendingPathComponent("Contents/MacOS/PkgSuite"))
        let daemonC = launchDaemonsDir.appendingPathComponent("com.pkgsuite.daemon.plist")
        let userPrefC = home.appendingPathComponent("Library/Preferences/com.pkgsuite.app.plist")
        try FileManager.default.createDirectory(
            at: userPrefC.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("daemon".utf8).write(to: daemonC)
        try Data("user-pref".utf8).write(to: userPrefC)

        let resolvedAppsPrefix = try #require(RemovalGuard.realPath(of: appsDir.path)) + "/"
        let rootBundleAndLibraryDeniedMover = TrashMover { url in
            let resolved = RemovalGuard.realPath(of: url.path) ?? url.standardized.path
            if resolved.hasPrefix(resolvedAppsPrefix) || resolved.hasPrefix(resolvedLibraryPrefix) {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
            }
            let dest = trashDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: dest)
        }

        let pkgDeclinedPrompts = OSAllocatedUnfairLock(initialState: 0)
        let pkgDeclinedService = ApplicationsService(
            roots: .init(
                home: home,
                applications: appsDir,
                systemApplications: sysAppsDir,
                library: libraryDir,
                receipts: receiptsDir
            ),
            fetch: { _ in throw URLError(.badURL) },
            selfBundleID: "com.lucasvu-labs.clarify",
            spotlight: { _ in [] },
            lastUsed: { _ in nil },
            installedApps: { [] },
            runningBundleIDs: { [] },
            trashMover: rootBundleAndLibraryDeniedMover,
            helperClient: .unavailable,
            administrator: AdministratorShell { _, _ in
                pkgDeclinedPrompts.withLock { $0 += 1 }
                return nil
            },
            stagingDirectory: stagingDir,
            additionalPrivilegedPrefixes: [resolvedRoot + "/"]
        )
        let infoC = InstalledAppInfo(
            bundleURL: appC,
            bundleIdentifier: "com.pkgsuite.app",
            displayName: "PkgSuite",
            version: "1.0",
            vendor: "PkgSuite",
            totalSizeBytes: 300,
            serviceFiles: [daemonC, userPrefC]
        )
        let declinedPkgOutcomes = await pkgDeclinedService.removeApplicationsAndFiles(apps: [infoC], leftoverGroups: [])
        #expect(pkgDeclinedPrompts.withLock { $0 } == 1)
        // Every item gets an outcome: the bundle and the daemon its step staged were declined, and the user's file
        // stays with the bundle (spec 30-006, PC9).
        #expect(
            declinedPkgOutcomes == [
                RemovalOutcome(url: appC, status: .refused(.administratorDeclined)),
                RemovalOutcome(url: daemonC, status: .refused(.administratorDeclined)),
                RemovalOutcome(url: userPrefC, status: .refused(.administratorDeclined)),
            ])
        #expect(FileManager.default.fileExists(atPath: appC.path))
        #expect(FileManager.default.fileExists(atPath: daemonC.path))
        #expect(FileManager.default.fileExists(atPath: userPrefC.path))

        // Now run with a real local /bin/sh shell stub (as the current user on temp dirs) to verify single-prompt move!
        let pkgApprovedPrompts = OSAllocatedUnfairLock(initialState: 0)
        let pkgApprovedService = ApplicationsService(
            roots: .init(
                home: home,
                applications: appsDir,
                systemApplications: sysAppsDir,
                library: libraryDir,
                receipts: receiptsDir
            ),
            fetch: { _ in throw URLError(.badURL) },
            selfBundleID: "com.lucasvu-labs.clarify",
            spotlight: { _ in [] },
            lastUsed: { _ in nil },
            installedApps: { [] },
            runningBundleIDs: { [] },
            trashMover: rootBundleAndLibraryDeniedMover,
            helperClient: .unavailable,
            administrator: AdministratorShell(trustedOwner: getuid()) { script, _ in
                pkgApprovedPrompts.withLock { $0 += 1 }
                let sanitized = script.replacingOccurrences(of: "/bin/launchctl", with: "/usr/bin/true")
                let result = await CommandRunner().output(
                    of: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", sanitized])
                guard let result, result.status == 0 else { return .declined }
                return .output(String(decoding: result.output, as: UTF8.self))
            },
            stagingDirectory: stagingDir,
            additionalPrivilegedPrefixes: [resolvedRoot + "/"]
        )
        let approvedPkgOutcomes = await pkgApprovedService.removeApplicationsAndFiles(apps: [infoC], leftoverGroups: [])
        #expect(pkgApprovedPrompts.withLock { $0 } == 1)
        #expect(approvedPkgOutcomes.count == 3)
        #expect(approvedPkgOutcomes.allSatisfy { if case .moved = $0.status { true } else { false } })
        #expect(!FileManager.default.fileExists(atPath: appC.path))
        #expect(!FileManager.default.fileExists(atPath: daemonC.path))
        #expect(!FileManager.default.fileExists(atPath: userPrefC.path))
    }

    /// When the Trash refuses coresymbolicationd's cache once the helper staged it, the cache stays where it was
    /// staged, now the user's, and its row says where it waits (SPEC-CLARIFY-2026-11-30-001, R2.c and D13).
    @Test func aStagedSymbolCacheTheTrashRefusesSaysWhereItWaits() async throws {
        let folder = try TemporaryFolder()
        let root = URL(fileURLWithPath: try #require(RemovalGuard.realPath(of: folder.url.path)))
        let staging = root.appendingPathComponent("staging")
        let cache = root.appendingPathComponent("symbols")
        for dir in [staging, cache] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data("sym".utf8).write(to: cache.appendingPathComponent("sym.bin"))
        let service = TestHelperService(
            version: "1.0.0", stagingRoot: staging, symbolCache: cache, allowedPrefix: root.path + "/")
        let listener = AnonymousHelperListener(exported: service)
        let client = PrivilegedHelperClient(
            timeout: 3, operationTimeout: 3, additionalAllowedPrefixes: [root.path + "/"]
        ) {
            listener.connect()
        }
        let locations = JunkScanner.Locations(
            home: root.appendingPathComponent("home"), library: root.appendingPathComponent("Library"),
            varLog: root.appendingPathComponent("var/log"), temporary: root.appendingPathComponent("tmp"),
            volumes: root.appendingPathComponent("Volumes"), applications: [], symbolCache: cache, staging: staging)
        let scanner = JunkScanner(locations: locations, trashMover: .refusing, helperClient: client)
        let item = JunkItem(
            url: cache, sizeBytes: 100_000, category: .systemCache, isSafeToAutoSelect: true, itemCount: 1,
            customTitle: "com.apple.coresymbolicationd")

        let status = try #require(await scanner.cleanItems([item]).first?.status)

        guard case .failed(.leftInStaging(let place)) = status else {
            Issue.record("expected the cache to wait in staging, got \(status)")
            return
        }
        #expect(place.deletingLastPathComponent().lastPathComponent.hasPrefix("clarify-symbols."))
        #expect(FileManager.default.fileExists(atPath: place.appendingPathComponent("sym.bin").path))
    }

    /// When the helper staged coresymbolicationd's cache but its reply was lost, the user's staging folder made since
    /// the request goes to the Trash: the cache is not reported as a plain failure with no place (T11 review,
    /// helper-staging#3).
    @Test func aSymbolCacheStagedWithALostReplyStillGoesToTheTrash() async throws {
        let folder = try TemporaryFolder()
        let root = URL(fileURLWithPath: try #require(RemovalGuard.realPath(of: folder.url.path)))
        let staging = root.appendingPathComponent("staging")
        let cache = root.appendingPathComponent("symbols")
        let trash = root.appendingPathComponent("Trash")
        for dir in [staging, cache, trash] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data("sym".utf8).write(to: cache.appendingPathComponent("sym.bin"))
        let service = TestHelperService(
            version: "1.0.0", stagingRoot: staging, symbolCache: cache, allowedPrefix: root.path + "/",
            dropsSymbolCacheReply: true)
        let listener = AnonymousHelperListener(exported: service)
        let client = PrivilegedHelperClient(
            timeout: 2, operationTimeout: 2, additionalAllowedPrefixes: [root.path + "/"]
        ) {
            listener.connect()
        }
        let locations = JunkScanner.Locations(
            home: root.appendingPathComponent("home"), library: root.appendingPathComponent("Library"),
            varLog: root.appendingPathComponent("var/log"), temporary: root.appendingPathComponent("tmp"),
            volumes: root.appendingPathComponent("Volumes"), applications: [], symbolCache: cache, staging: staging)
        let scanner = JunkScanner(
            locations: locations, trashMover: testTrash(trash), helperClient: client)
        let item = JunkItem(
            url: cache, sizeBytes: 100_000, category: .systemCache, isSafeToAutoSelect: true, itemCount: 1,
            customTitle: "com.apple.coresymbolicationd")

        let status = try #require(await scanner.cleanItems([item]).first?.status)

        #expect(status == .moved(bytes: 100_000))
        #expect((try FileManager.default.contentsOfDirectory(atPath: trash.path)).count == 1)
        #expect(service.recordedCalls.filter { $0 == "stageSymbolCache" }.count == 1, "the request is never sent again")
    }

    /// The cache may hold a new entry by the time a lost reply is noticed: the staging folder made since the request
    /// still goes to the Trash, rather than the outcome saying nothing moved (T11 review F4).
    @Test func aSymbolCacheRefilledAfterALostReplyStillPutsTheStagedFolderInTheTrash() async throws {
        let folder = try TemporaryFolder()
        let root = URL(fileURLWithPath: try #require(RemovalGuard.realPath(of: folder.url.path)))
        let staging = root.appendingPathComponent("staging")
        let cache = root.appendingPathComponent("symbols")
        let trash = root.appendingPathComponent("Trash")
        for dir in [staging, cache, trash] {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data("sym".utf8).write(to: cache.appendingPathComponent("sym.bin"))
        let service = TestHelperService(
            version: "1.0.0", stagingRoot: staging, symbolCache: cache, allowedPrefix: root.path + "/",
            dropsSymbolCacheReply: true, refillsSymbolCache: true)
        let listener = AnonymousHelperListener(exported: service)
        let client = PrivilegedHelperClient(
            timeout: 2, operationTimeout: 2, additionalAllowedPrefixes: [root.path + "/"]
        ) {
            listener.connect()
        }
        let locations = JunkScanner.Locations(
            home: root.appendingPathComponent("home"), library: root.appendingPathComponent("Library"),
            varLog: root.appendingPathComponent("var/log"), temporary: root.appendingPathComponent("tmp"),
            volumes: root.appendingPathComponent("Volumes"), applications: [], symbolCache: cache, staging: staging)
        let scanner = JunkScanner(locations: locations, trashMover: testTrash(trash), helperClient: client)
        let item = JunkItem(
            url: cache, sizeBytes: 100_000, category: .systemCache, isSafeToAutoSelect: true, itemCount: 1,
            customTitle: "com.apple.coresymbolicationd")

        let status = try #require(await scanner.cleanItems([item]).first?.status)

        #expect(status == .moved(bytes: 100_000))
        #expect((try FileManager.default.contentsOfDirectory(atPath: trash.path)).count == 1)
    }
}

private final class AnonymousHelperListener: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    private let listener = NSXPCListener.anonymous()
    private let exported: NSObject

    init(exported: NSObject) {
        self.exported = exported
        super.init()
        listener.delegate = self
        listener.resume()
    }

    deinit {
        listener.invalidate()
    }

    func connect() -> NSXPCConnection {
        NSXPCConnection(listenerEndpoint: listener.endpoint)
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ClarifyHelperService.makeInterface()
        connection.exportedObject = exported
        connection.resume()
        return true
    }
}

private final class TestHelperService: NSObject, ClarifyHelperProtocol, @unchecked Sendable {
    private let version: String
    private let stagingRoot: URL
    private let symbolCache: URL
    private let allowedPrefix: String?
    /// Whether the symbol cache request drops the connection once the cache is staged, so its reply is lost.
    private let dropsSymbolCacheReply: Bool
    /// Whether coresymbolicationd writes a new entry into the cache right after it was staged, as it may by the time a
    /// lost reply is noticed.
    private let refillsSymbolCache: Bool
    private let log = OSAllocatedUnfairLock(initialState: [String]())

    init(
        version: String, stagingRoot: URL, symbolCache: URL, allowedPrefix: String?,
        dropsSymbolCacheReply: Bool = false, refillsSymbolCache: Bool = false
    ) {
        self.version = version
        self.stagingRoot = stagingRoot
        self.symbolCache = symbolCache
        self.allowedPrefix = allowedPrefix
        self.dropsSymbolCacheReply = dropsSymbolCacheReply
        self.refillsSymbolCache = refillsSymbolCache
    }

    var recordedCalls: [String] { log.withLock { $0 } }

    func helperVersion(withReply reply: @escaping @Sendable (String) -> Void) {
        reply(version)
    }

    func stageItemForTrash(
        atPath path: String,
        allowSymlink: Bool,
        unloadingDaemon: Bool,
        withReply reply: @escaping @Sendable (String?, String?) -> Void
    ) {
        if unloadingDaemon {
            log.withLock { $0.append("bootout \(path)") }
        }
        log.withLock { $0.append("stage \(path)") }
        guard let target = PrivilegedPathPolicy.resolvedTarget(ofPath: path) else {
            reply(nil, "Cannot resolve \(path)")
            return
        }
        let allowed =
            PrivilegedPathPolicy.allowsStaging(
                ofResolvedPath: target.path,
                allowSymlink: allowSymlink,
                isSymbolicLink: StageMover.isSymbolicLink(target.path),
                isRestrictedApp: StageMover.isSystemRestricted(target.path))
            || (allowedPrefix.map { target.path.hasPrefix($0) } ?? false)
        guard allowed else {
            reply(nil, "Refused \(path)")
            return
        }
        do {
            let staged = try StageMover.stage(
                target,
                in: stagingRoot,
                owner: StageMover.Owner(user: getuid(), group: getgid())
            ) { _, _ in }
            reply(staged.path(percentEncoded: false), nil)
        } catch {
            reply(nil, error.localizedDescription)
        }
    }

    func stageSymbolCache(withReply reply: @escaping @Sendable (String?, String?) -> Void) {
        log.withLock { $0.append("stageSymbolCache") }
        do {
            let outcome = try StageMover.stageDirectoryContents(
                of: symbolCache,
                named: "com.apple.coresymbolicationd test",
                in: stagingRoot,
                owner: StageMover.Owner(user: getuid(), group: getgid())
            ) { _, _ in }
            if refillsSymbolCache {
                try? Data("new".utf8).write(to: symbolCache.appendingPathComponent("new.bin"))
            }
            if dropsSymbolCacheReply {
                NSXPCConnection.current()?.invalidate()
                return
            }
            reply(outcome.stagedURL?.path(percentEncoded: false), outcome.error)
        } catch {
            reply(nil, error.localizedDescription)
        }
    }

    func setDaemonEnabled(plistPath: String, enabled: Bool, withReply reply: @escaping @Sendable (String?) -> Void) {
        log.withLock {
            $0.append("\(enabled ? "enable" : "disable") \(URL(fileURLWithPath: plistPath).lastPathComponent)")
        }
        reply(nil)
    }

    func runMaintenanceTask(_ taskKey: String, withReply reply: @escaping @Sendable (String?) -> Void) {
        log.withLock { $0.append("task \(taskKey)") }
        reply(nil)
    }
}
