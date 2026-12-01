import ClarifyDomain
import ClarifyHelperInterface
import Darwin
import Foundation
import Testing
import os

@testable import ClarifyData

/// Upkeep's engine on temporary folders: what it unloads and when, the switches it allows and how it turns a job
/// on, what it reads from a plist, how it names a job's owner and how it measures plug-ins (spec 30-006, R6, R8).
extension PerformanceMergeTests {
    /// The launchd commands a service ran, in order, without the path of `launchctl`.
    private final class Launchctl: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []

        var commands: [String] { lock.withLock { recorded } }

        func record(_ executable: URL, _ arguments: [String]) {
            guard executable.lastPathComponent == "launchctl", arguments.first != "print-disabled" else { return }
            lock.withLock { recorded.append(arguments.joined(separator: " ")) }
        }
    }

    private struct Folders {
        let folder: TemporaryFolder
        let userAgents: URL
        let systemAgents: URL
        let systemDaemons: URL
        let staging: URL
        let trash: URL

        init(home: String = "Home") throws {
            folder = try TemporaryFolder()
            userAgents = folder.url.appendingPathComponent("\(home)/Library/LaunchAgents")
            systemAgents = folder.url.appendingPathComponent("Library/LaunchAgents")
            systemDaemons = folder.url.appendingPathComponent("Library/LaunchDaemons")
            staging = folder.url.appendingPathComponent("staging")
            trash = folder.url.appendingPathComponent("Trash")
            for url in [userAgents, systemAgents, systemDaemons, staging, trash] {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }

        var resolved: String { (RemovalGuard.realPath(of: folder.url.path) ?? folder.url.path) + "/" }

        func service(
            launchctl: Launchctl, trashMover: TrashMover? = nil, helper: PrivilegedHelperClient = .unavailable,
            administrator: AdministratorShell = .unavailable
        ) -> MaintenanceService {
            MaintenanceService(
                trashMover: trashMover ?? testTrash(trash), mailRoot: folder.url.appendingPathComponent("NoMail"),
                run: { executable, arguments in
                    launchctl.record(executable, arguments)
                    return 0
                },
                output: { executable, arguments in
                    launchctl.record(executable, arguments)
                    return (0, Data())
                },
                userLaunchAgents: userAgents, systemLaunchAgents: systemAgents, systemLaunchDaemons: systemDaemons,
                userLibrary: userAgents.deletingLastPathComponent(),
                systemLibrary: systemAgents.deletingLastPathComponent(),
                helperClient: helper, administrator: administrator, stagingDirectory: staging,
                additionalPrivilegedPrefixes: [resolved], userID: 501)
        }

        func agent(_ url: URL, label: String?, domain: StartupDomain) -> StartupItem {
            StartupItem(
                name: url.lastPathComponent, path: url, iconPath: "", kind: .backgroundAgent, domain: domain,
                launchdLabel: label)
        }
    }

    @Test func nothingIsUnloadedForALinkAGoneItemOrADeclinedPassword() async throws {
        let folders = try Folders()
        let real = try folders.folder.file("Home/Library/LaunchAgents/com.vendor.real.plist", bytes: 4)
        let link = folders.userAgents.appendingPathComponent("com.vendor.link.plist")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let systemAgent = try folders.folder.file("Library/LaunchAgents/com.vendor.shared.plist", bytes: 4)
        let daemon = try folders.folder.file("Library/LaunchDaemons/com.vendor.daemon.plist", bytes: 4)
        let launchctl = Launchctl()
        let service = folders.service(launchctl: launchctl, administrator: AdministratorShell { _, _ in nil })

        let refused = await service.removeStartupItems([
            folders.agent(link, label: "com.vendor.link", domain: .userAgent),
            folders.agent(
                folders.userAgents.appendingPathComponent("gone.plist"), label: "com.vendor.gone", domain: .userAgent),
            folders.agent(systemAgent, label: "com.vendor.shared", domain: .systemAgent),
            folders.agent(daemon, label: "com.vendor.daemon", domain: .systemDaemon),
        ])
        let refusedCommands = launchctl.commands
        let moved = await service.removeStartupItems([folders.agent(real, label: "com.vendor.real", domain: .userAgent)]
        )

        #expect(
            refused.map(\.status) == [
                .refused(.link), .refused(.gone), .refused(.administratorDeclined), .refused(.administratorDeclined),
            ])
        #expect(refusedCommands == [])
        #expect(moved.map(\.status) == [.moved(bytes: 0)])
        #expect(launchctl.commands == ["bootout gui/501/com.vendor.real"])
        #expect(FileManager.default.fileExists(atPath: systemAgent.path))
        #expect(FileManager.default.fileExists(atPath: daemon.path))
    }

    @Test func theUsersOwnItemsAreTheirsWhateverTheirNames() async throws {
        let folders = try Folders(home: "appleseed")
        let agent = try folders.folder.file("appleseed/Library/LaunchAgents/com.vendor.agent.plist", bytes: 4)
        let lookalike = try folders.folder.file("appleseed/Library/LaunchAgents/com.apple.questd.plist", bytes: 4)
        let systemLookalike = try folders.folder.file("Library/LaunchAgents/com.jamf.agent.plist", bytes: 4)
        let userPlugin = try folders.folder.file("appleseed/Library/QuickLook/com.apple.Thing.qlgenerator/x", bytes: 4)
            .deletingLastPathComponent()
        let systemPlugin = try folders.folder.file("Library/QuickLook/com.apple.Other.qlgenerator/x", bytes: 4)
            .deletingLastPathComponent()
        let launchctl = Launchctl()
        let service = folders.service(launchctl: launchctl)

        let outcomes = await service.removeStartupItems([
            folders.agent(agent, label: "com.vendor.agent", domain: .userAgent),
            folders.agent(lookalike, label: "com.apple.questd", domain: .userAgent),
            folders.agent(systemLookalike, label: "com.jamf.agent", domain: .systemAgent),
        ])
        let scanned = PluginFolderScanner.scan(
            userLibrary: folders.userAgents.deletingLastPathComponent(),
            systemLibrary: folders.systemAgents.deletingLastPathComponent())
        let pluginOutcomes = await service.removePlugins([
            PluginItem(url: userPlugin, name: "com.apple.Thing", kind: .quickLook, sizeBytes: 4, isSystemWide: false),
            PluginItem(url: systemPlugin, name: "com.apple.Other", kind: .quickLook, sizeBytes: 4, isSystemWide: true),
        ])

        #expect(outcomes.map(\.status) == [.moved(bytes: 0), .moved(bytes: 0), .refused(.protectedLocation)])
        #expect(scanned.map(\.name) == ["com.apple.Thing"])
        #expect(pluginOutcomes.map(\.status) == [.moved(bytes: 4), .refused(.protectedLocation)])
    }

    @Test func aSwitchTakesAnyWellFormedLabelOfTheUsersAndLoadsAJobItTurnsOn() async throws {
        let folders = try Folders()
        let postgres = try folders.folder.file("Home/Library/LaunchAgents/homebrew.mxcl.postgresql@16.plist", bytes: 4)
        let lookalike = try folders.folder.file("Home/Library/LaunchAgents/com.apple.questd.plist", bytes: 4)
        let launchctl = Launchctl()
        let service = folders.service(launchctl: launchctl)
        let item = folders.agent(postgres, label: "homebrew.mxcl.postgresql@16", domain: .userAgent)

        let on = await service.setStartupItemEnabled(true, item: item)
        let off = await service.setStartupItemEnabled(false, item: item)
        let lookalikeOff = await service.setStartupItemEnabled(
            false, item: folders.agent(lookalike, label: "com.apple.questd", domain: .userAgent))
        let protectedDaemon = await service.setStartupItemEnabled(
            false,
            item: folders.agent(
                folders.systemDaemons.appendingPathComponent("com.jamf.protect.daemon.plist"),
                label: "com.jamf.protect.daemon", domain: .systemDaemon))

        #expect(
            [on, off, lookalikeOff] == [
                .toggled(isEnabled: true), .toggled(isEnabled: false), .toggled(isEnabled: false),
            ])
        #expect(protectedDaemon == .refused(.protectedLocation))
        #expect(
            launchctl.commands == [
                "enable gui/501/homebrew.mxcl.postgresql@16",
                "bootstrap gui/501 \(postgres.standardized.path)",
                "disable gui/501/homebrew.mxcl.postgresql@16",
                "bootout gui/501/homebrew.mxcl.postgresql@16",
                "disable gui/501/com.apple.questd",
                "bootout gui/501/com.apple.questd",
            ])
    }

    @Test func aDaemonSwitchGoesToTheHelperByItsPlistAndSaysWhyInClarifysWords() async throws {
        let folders = try Folders()
        let daemon = try folders.folder.file("Library/LaunchDaemons/com.vendor.daemon.plist", bytes: 4)
        let helper = StagingHelperObject(
            stagingRoot: folders.staging, allowedPrefix: folders.resolved,
            daemonReply: "Command exited with status 113.")
        let listener = HelperTestListener(helper)
        let client = PrivilegedHelperClient(
            timeout: 2, operationTimeout: 5, additionalAllowedPrefixes: [folders.resolved],
            makeConnection: listener.connect)
        let service = folders.service(launchctl: Launchctl(), helper: client)

        let outcome = await service.setStartupItemEnabled(
            false, item: folders.agent(daemon, label: "com.vendor.daemon", domain: .systemDaemon))

        #expect(helper.requests == ["disable com.vendor.daemon.plist"])
        #expect(outcome == .failed("launchctl could not update com.vendor.daemon."))
    }

    @Test func startupItemsAndPlugInsGoThroughTheHelperWhenItServes() async throws {
        let folders = try Folders()
        let daemon = try folders.folder.file("Library/LaunchDaemons/com.vendor.daemon.plist", bytes: 4)
        let plugin = try folders.folder.file("Library/QuickLook/Vendor.qlgenerator/x", bytes: 4)
            .deletingLastPathComponent()
        let outside = try folders.folder.file("Library/LaunchDaemons/com.vendor.other.plist", bytes: 4)
        let helper = StagingHelperObject(stagingRoot: folders.staging, allowedPrefix: folders.resolved)
        let listener = HelperTestListener(helper)
        let liar = StagingHelperObject(
            stagingRoot: folders.staging, allowedPrefix: folders.resolved, behavior: .replyOutside)
        let liarListener = HelperTestListener(liar)
        let libraryPath = (RemovalGuard.realPath(of: folders.folder.url.path) ?? "") + "/Library/"
        let trash = testTrash(folders.trash) { (RemovalGuard.realPath(of: $0.path) ?? $0.path).hasPrefix(libraryPath) }
        func client(_ listener: HelperTestListener) -> PrivilegedHelperClient {
            PrivilegedHelperClient(
                timeout: 2, operationTimeout: 5, additionalAllowedPrefixes: [folders.resolved],
                makeConnection: listener.connect)
        }
        let service = folders.service(launchctl: Launchctl(), trashMover: trash, helper: client(listener))
        let liarService = folders.service(launchctl: Launchctl(), trashMover: trash, helper: client(liarListener))

        let startup = await service.removeStartupItems([
            folders.agent(daemon, label: "com.vendor.daemon", domain: .systemDaemon)
        ])
        let plugins = await service.removePlugins([
            PluginItem(url: plugin, name: "Vendor", kind: .quickLook, sizeBytes: 4, isSystemWide: true)
        ])
        let lied = await liarService.removeStartupItems([
            folders.agent(outside, label: "com.vendor.other", domain: .systemDaemon)
        ])

        #expect(startup.map(\.status) == [.moved(bytes: 0)])
        #expect(plugins.map(\.status) == [.moved(bytes: 4)])
        #expect(helper.requests == ["unload+stage com.vendor.daemon.plist", "stage Vendor.qlgenerator"])
        #expect(lied.map(\.status) == [.failed(.other)])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folders.trash.path).count == 2)
    }

    @Test func aPlistClarifyCannotReadGetsNoSwitch() async throws {
        let folders = try Folders()
        let unreadable = try folders.folder.file("Home/Library/LaunchAgents/com.vendor.agent.plist", bytes: 0)
        try PropertyListSerialization.data(
            fromPropertyList: ["Label": "com.vendor.agentd"], format: .xml, options: 0
        ).write(to: unreadable)
        #expect(chmod(unreadable.path, 0) == 0)
        defer { _ = chmod(unreadable.path, 0o644) }

        let summary = await folders.service(launchctl: Launchctl()).evaluateSystemOptimizationOpportunities { _ in }

        let item = try #require(summary.startupItems.first { $0.path.lastPathComponent == "com.vendor.agent.plist" })
        #expect(item.launchdLabel == nil)
        #expect(!item.canBeToggled)
    }

    @Test func aProgramBehindAClosedFolderOrOnADiskNotConnectedIsNotOrphaned() throws {
        let folder = try TemporaryFolder()
        let closed = try folder.file("Closed/agentd", bytes: 4).deletingLastPathComponent()
        #expect(chmod(closed.path, 0) == 0)
        defer { _ = chmod(closed.path, 0o755) }
        let catalog = LaunchdStartupScanner.InstalledCatalog(applicationFolders: [], appWithIdentifier: { _ in nil })

        let behindClosed = catalog.resolveOwnership(
            plist: ["Program": closed.appendingPathComponent("agentd").path], label: "com.vendor.agent")
        let disconnected = catalog.resolveOwnership(
            plist: ["Program": "/Volumes/ClarifyTestDiskNotConnected/bin/agentd"], label: "com.vendor.agent")
        let missing = catalog.resolveOwnership(
            plist: ["Program": folder.url.appendingPathComponent("gone/agentd").path], label: "com.vendor.agent")

        #expect(behindClosed == .developer("Vendor"))
        #expect(disconnected == .developer("Vendor"))
        #expect(missing == .orphan(missingProgram: folder.url.appendingPathComponent("gone/agentd")))
    }

    @Test func aDeveloperIsReadOnlyFromAReverseDomainLabel() {
        let catalog = LaunchdStartupScanner.InstalledCatalog(applicationFolders: [], appWithIdentifier: { _ in nil })

        let owners = ["homebrew.mxcl.redis", "com.vendor.agent", "at.obdev.littlesnitch.daemon", "local.backup"].map {
            catalog.resolveOwnership(plist: ["Program": "/usr/bin/true"], label: $0)
        }

        #expect(owners == [.unidentified, .developer("Vendor"), .developer("Obdev"), .unidentified])
    }

    @Test func aPlugInsSizeIsTheSpaceItTakesAndACancelledScanFindsNothing() async throws {
        let folder = try TemporaryFolder()
        try folder.sparseFile("System/Library/QuickLook/Sparse.qlgenerator/Contents/blob", bytes: 50_000_000)
        try folder.file("System/Library/QuickLook/Sparse.qlgenerator/Contents/Info.plist", bytes: 100)
        let library = folder.url.appendingPathComponent("System/Library")

        let plugins = PluginFolderScanner.scan(
            userLibrary: folder.url.appendingPathComponent("User"), systemLibrary: library)
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return (
                PluginFolderScanner.scan(
                    userLibrary: folder.url.appendingPathComponent("User"), systemLibrary: library),
                DirectoryMetrics.measureTree(library).isComplete, DirectoryMetrics.folderItems(in: library)
            )
        }.value

        let size = try #require(plugins.first?.sizeBytes)
        #expect(size > 0 && size < 1_000_000)
        #expect(cancelled.0.isEmpty)
        #expect(!cancelled.1)
        #expect(cancelled.2.isEmpty)
    }
}
