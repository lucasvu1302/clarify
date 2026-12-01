import ClarifyDomain
import ClarifyHelperInterface
import Foundation
import Testing
import os

@testable import ClarifyData

/// What Apps' removal reports for root-owned items, through the helper or the administrator's step: where
/// an item waits when the Trash refuses it, what a lost reply leaves, a refusal for what it is, and an outcome for
/// every file of an app whatever became of its bundle (spec 30-006, R3, R4, PC9, UL20).
extension PrivilegedHelperClientTests {
    /// The folders of one test: a home, an Applications folder, a Library, receipts, a staging folder and a Trash.
    struct RootFolders {
        let folder: TemporaryFolder
        let home: URL
        let applications: URL
        let library: URL
        let staging: URL
        let trash: URL
        let resolved: String

        init() throws {
            folder = try TemporaryFolder()
            home = folder.url.appendingPathComponent("Home")
            applications = folder.url.appendingPathComponent("Applications")
            library = folder.url.appendingPathComponent("Library")
            staging = folder.url.appendingPathComponent("staging")
            trash = folder.url.appendingPathComponent("Trash")
            for url in [home, applications, library, staging, trash, folder.url.appendingPathComponent("receipts")] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
            resolved = (RemovalGuard.realPath(of: folder.url.path) ?? folder.url.path) + "/"
        }

        func service(
            trashMover: TrashMover, helper: PrivilegedHelperClient = .unavailable,
            administrator: AdministratorShell = .unavailable
        ) -> ApplicationsService {
            ApplicationsService(
                roots: .init(
                    home: home, applications: applications,
                    systemApplications: folder.url.appendingPathComponent("SystemApplications"), library: library,
                    receipts: folder.url.appendingPathComponent("receipts")),
                fetch: { _ in throw URLError(.badURL) }, selfBundleID: "com.lucasvu-labs.clarify",
                spotlight: { _ in [] },
                lastUsed: { _ in nil }, installedApps: { [] }, runningBundleIDs: { [] }, trashMover: trashMover,
                helperClient: helper, administrator: administrator, stagingDirectory: staging,
                additionalPrivilegedPrefixes: [resolved])
        }

        func client(_ helper: StagingHelperObject, listener: HelperTestListener) -> PrivilegedHelperClient {
            PrivilegedHelperClient(
                timeout: 2, operationTimeout: 5, additionalAllowedPrefixes: [resolved], makeConnection: listener.connect
            )
        }

        /// A leftover group of one root-owned file in the Library, which the Trash refuses as the user.
        func leftover(_ name: String) throws -> (url: URL, group: LeftoverGroup) {
            let url = try folder.file("Library/Application Support/\(name)", bytes: 4)
            let group = LeftoverGroup(
                expectedBundleID: "com.vendor.\(name.lowercased())", serviceFiles: [url], totalSizeBytes: 4,
                displayName: name)
            return (url, group)
        }

        /// A Trash that refuses, as the user, what is in the Library or Applications, and accepts the rest.
        func trashRefusingRootPlaces(alsoRefusing extra: @escaping @Sendable (URL) -> Bool = { _ in false })
            -> TrashMover
        {
            let library = (RemovalGuard.realPath(of: library.path) ?? library.path) + "/"
            let applications = (RemovalGuard.realPath(of: applications.path) ?? applications.path) + "/"
            return testTrash(trash) { url in
                let resolved = RemovalGuard.realPath(of: url.path) ?? url.path
                return resolved.hasPrefix(library) || resolved.hasPrefix(applications) || extra(url)
            }
        }
    }

    @Test func aStagedItemTheTrashRefusesWaitsInStagingAndSaysWhere() async throws {
        let folders = try RootFolders()
        let (url, group) = try folders.leftover("Vendor")
        let helper = StagingHelperObject(stagingRoot: folders.staging, allowedPrefix: folders.resolved)
        let listener = HelperTestListener(helper)
        let stagingPath = (RemovalGuard.realPath(of: folders.staging.path) ?? folders.staging.path) + "/"
        let service = folders.service(
            trashMover: folders.trashRefusingRootPlaces { $0.path.hasPrefix(stagingPath) },
            helper: folders.client(helper, listener: listener))

        let outcomes = await service.removeApplicationsAndFiles(apps: [], leftoverGroups: [group])

        let status = try #require(outcomes.first?.status)
        guard case .failed(.leftInStaging(let place)) = status else {
            Issue.record("expected leftInStaging, got \(status)")
            return
        }
        #expect(place.lastPathComponent == "Vendor")
        #expect(place.deletingLastPathComponent().lastPathComponent.hasPrefix("clarify-stage."))
        #expect(FileManager.default.fileExists(atPath: place.path))
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func aLostReplyNeverAsksForThePasswordAndFindsWhereTheItemWent() async throws {
        let folders = try RootFolders()
        let (moved, movedGroup) = try folders.leftover("Moved")
        let (kept, keptGroup) = try folders.leftover("Kept")
        let prompts = OSAllocatedUnfairLock(initialState: 0)
        let shell = AdministratorShell { _, _ in
            prompts.withLock { $0 += 1 }
            return nil
        }
        let stagingThenDrop = StagingHelperObject(
            stagingRoot: folders.staging, allowedPrefix: folders.resolved, behavior: .stageThenDrop)
        let dropping = StagingHelperObject(
            stagingRoot: folders.staging, allowedPrefix: folders.resolved, behavior: .drop)
        let firstListener = HelperTestListener(stagingThenDrop)
        let secondListener = HelperTestListener(dropping)

        let found = await folders.service(
            trashMover: folders.trashRefusingRootPlaces(),
            helper: folders.client(stagingThenDrop, listener: firstListener), administrator: shell
        ).removeApplicationsAndFiles(apps: [], leftoverGroups: [movedGroup])
        let stayed = await folders.service(
            trashMover: folders.trashRefusingRootPlaces(),
            helper: folders.client(dropping, listener: secondListener), administrator: shell
        ).removeApplicationsAndFiles(apps: [], leftoverGroups: [keptGroup])

        #expect(found.map(\.status) == [.moved(bytes: 4096)])
        #expect(!FileManager.default.fileExists(atPath: moved.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folders.trash.path).count == 1)
        #expect(stayed.map(\.status) == [.failed(.other)])
        #expect(FileManager.default.fileExists(atPath: kept.path))
        #expect(prompts.withLock { $0 } == 0)
    }

    @Test func aRefusalReadsAsAProtectedPlaceNotAsMissingPermission() async throws {
        let folders = try RootFolders()
        let (_, group) = try folders.leftover("Refused")
        let helper = StagingHelperObject(
            stagingRoot: folders.staging, allowedPrefix: folders.resolved, behavior: .refuse)
        let listener = HelperTestListener(helper)

        let outcomes = await folders.service(
            trashMover: folders.trashRefusingRootPlaces(), helper: folders.client(helper, listener: listener)
        ).removeApplicationsAndFiles(apps: [], leftoverGroups: [group])

        #expect(outcomes.map(\.status) == [.refused(.protectedLocation)])
    }

    @Test func everyFileOfARootAppGetsAnOutcomeWhateverBecameOfItsBundle() async throws {
        let folders = try RootFolders()
        let app = try folders.folder.file("Applications/Suite.app/Contents/MacOS/Suite", bytes: 4)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let daemon = try folders.folder.file("Library/LaunchDaemons/com.suite.daemon.plist", bytes: 4)
        let preference = try folders.folder.file("Home/Library/Preferences/com.suite.app.plist", bytes: 4)
        let shell = AdministratorShell(trustedOwner: getuid()) { script, _ in
            let sanitized = script.replacingOccurrences(of: "/bin/launchctl", with: "/usr/bin/true")
            let result = await CommandRunner().output(
                of: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", sanitized])
            return result.map { .output(String(decoding: $0.output, as: UTF8.self)) } ?? .notStarted
        }
        let stagingPath = (RemovalGuard.realPath(of: folders.staging.path) ?? folders.staging.path) + "/"
        let service = folders.service(
            trashMover: folders.trashRefusingRootPlaces {
                $0.path.hasPrefix(stagingPath) && $0.lastPathComponent == "Suite.app"
            },
            administrator: shell)
        let info = InstalledAppInfo(
            bundleURL: app, bundleIdentifier: "com.suite.app", displayName: "Suite", version: "1.0", vendor: "Suite",
            totalSizeBytes: 12, serviceFiles: [daemon, preference])

        let outcomes = await service.removeApplicationsAndFiles(apps: [info], leftoverGroups: [])

        #expect(outcomes.map(\.url) == [app, daemon, preference])
        guard case .failed(.leftInStaging(let bundlePlace)) = outcomes[0].status else {
            Issue.record("expected the bundle left in staging, got \(outcomes[0].status)")
            return
        }
        #expect(FileManager.default.fileExists(atPath: bundlePlace.path))
        #expect(outcomes[1].status == .moved(bytes: 4096))
        #expect(outcomes[2].status == .failed(.other))
        #expect(FileManager.default.fileExists(atPath: preference.path))
    }

    @Test func aNameWithALineBreakNeverReachesTheAdministratorsScript() async throws {
        let folders = try RootFolders()
        let (_, group) = try folders.leftover("Foo\nBar")
        let prompts = OSAllocatedUnfairLock(initialState: 0)
        let shell = AdministratorShell { _, _ in
            prompts.withLock { $0 += 1 }
            return "ok 0\n"
        }

        let outcomes = await folders.service(trashMover: folders.trashRefusingRootPlaces(), administrator: shell)
            .removeApplicationsAndFiles(apps: [], leftoverGroups: [group])

        #expect(outcomes.map(\.status) == [.failed(.other)])
        #expect(prompts.withLock { $0 } == 0)
    }

    @Test func aRootAppsFileWithALineBreakNeverReachesTheAdministratorsScript() async throws {
        let folders = try RootFolders()
        let app = try folders.folder.file("Applications/Suite.app/Contents/MacOS/Suite", bytes: 4)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let odd = try folders.folder.file("Library/Application Support/Suite\nData", bytes: 4)
        let scripts = OSAllocatedUnfairLock(initialState: [String]())
        let shell = AdministratorShell(trustedOwner: getuid()) { script, _ in
            scripts.withLock { $0.append(script) }
            let sanitized = script.replacingOccurrences(of: "/bin/launchctl", with: "/usr/bin/true")
            let result = await CommandRunner().output(
                of: URL(fileURLWithPath: "/bin/sh"), arguments: ["-c", sanitized])
            return result.map { .output(String(decoding: $0.output, as: UTF8.self)) } ?? .notStarted
        }
        let info = InstalledAppInfo(
            bundleURL: app, bundleIdentifier: "com.suite.app", displayName: "Suite", version: "1.0", vendor: "Suite",
            totalSizeBytes: 8, serviceFiles: [odd])

        let outcomes = await folders.service(trashMover: folders.trashRefusingRootPlaces(), administrator: shell)
            .removeApplicationsAndFiles(apps: [info], leftoverGroups: [])

        #expect(outcomes.map(\.url) == [app, odd])
        #expect(outcomes.last?.status == .failed(.other))
        #expect(FileManager.default.fileExists(atPath: odd.path))
        #expect(!scripts.withLock { $0 }.contains { $0.contains("Suite\nData") })
    }
}
