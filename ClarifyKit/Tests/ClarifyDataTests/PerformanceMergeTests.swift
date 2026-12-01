import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

@Suite("Performance Purgr Merge & Scan Verification")
struct PerformanceMergeTests {
    private final class CommandBox: @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [String] = []

        var commands: [String] { lock.withLock { recorded } }

        func record(_ executable: URL, _ arguments: [String]) {
            lock.withLock {
                recorded.append(([executable.path] + arguments).joined(separator: " "))
            }
        }
    }

    private static func isMoved(_ outcome: RemovalOutcome) -> Bool {
        if case .moved = outcome.status { true } else { false }
    }

    private static func writePlist(_ dict: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try data.write(to: url)
    }

    @Test func scanMergeBeforeAndAfterComparisonDiscoversLaunchdStatesOwnershipAndFivePluginKinds() async throws {
        let folder = try TemporaryFolder()
        let appsDir = folder.url.appendingPathComponent("Apps")
        let userLib = folder.url.appendingPathComponent("UserLibrary")
        let sysLib = folder.url.appendingPathComponent("SystemLibrary")
        let userAgents = userLib.appendingPathComponent("LaunchAgents")
        let sysAgents = sysLib.appendingPathComponent("LaunchAgents")
        let sysDaemons = sysLib.appendingPathComponent("LaunchDaemons")

        // Installed apps
        let studioApp = appsDir.appendingPathComponent("Studio.app")
        try Self.writePlist(
            ["CFBundleIdentifier": "com.example.Studio", "CFBundleName": "Studio"],
            to: studioApp.appendingPathComponent("Contents/Info.plist")
        )
        _ = try folder.file("Apps/Studio.app/Contents/MacOS/Studio", bytes: 64)

        let backupApp = appsDir.appendingPathComponent("Backup.app")
        try Self.writePlist(
            ["CFBundleIdentifier": "com.example.Backup", "CFBundleName": "Backup"],
            to: backupApp.appendingPathComponent("Contents/Info.plist")
        )

        // 1. User agent linked by Program inside Studio.app, disabled in launchctl print-disabled
        let studioAgentPlist = userAgents.appendingPathComponent("com.example.Studio.agent.plist")
        try Self.writePlist(
            [
                "Label": "com.example.Studio.agent",
                "Program": studioApp.appendingPathComponent("Contents/MacOS/Studio").path,
                "RunAtLoad": true,
            ],
            to: studioAgentPlist
        )

        // 2. System agent linked by AssociatedBundleIdentifiers
        let associatedAgentPlist = sysAgents.appendingPathComponent("com.vendor.helper.plist")
        try Self.writePlist(
            [
                "Label": "com.vendor.helper",
                "AssociatedBundleIdentifiers": ["com.example.Backup"],
                "ProgramArguments": ["/usr/bin/true"],
            ],
            to: associatedAgentPlist
        )

        // 3. System daemon with missing target executable -> orphan detection
        let orphanDaemonPlist = sysDaemons.appendingPathComponent("com.removed.daemon.plist")
        let missingProgram = folder.url.appendingPathComponent("Removed.app/Contents/MacOS/removed-daemon")
        try Self.writePlist(
            [
                "Label": "com.removed.daemon",
                "Program": missingProgram.path,
            ],
            to: orphanDaemonPlist
        )

        // 4. Five plugin kinds across user and system Library folders + Apple/security/symlink items that must be excluded
        _ = try folder.file("UserLibrary/PreferencePanes/CustomPane.prefPane/Contents/Info.plist", bytes: 512)
        _ = try folder.file("UserLibrary/QuickLook/Previewer.qlgenerator/Contents/Info.plist", bytes: 512)
        _ = try folder.file("SystemLibrary/Spotlight/Indexer.mdimporter/Contents/Info.plist", bytes: 512)
        _ = try folder.file("UserLibrary/Screen Savers/Matrix.saver/Contents/Info.plist", bytes: 512)
        _ = try folder.file("SystemLibrary/Audio/Plug-Ins/VST3/Synth.vst3/Contents/Info.plist", bytes: 512)
        _ = try folder.file(
            "SystemLibrary/Audio/Plug-Ins/HAL/AppleTimeSyncAudioClock.driver/Contents/Info.plist", bytes: 512)
        let securityPlugin = sysLib.appendingPathComponent("PreferencePanes/SensorPane.prefPane")
        try Self.writePlist(
            ["CFBundleIdentifier": "com.crowdstrike.falcon.pane"],
            to: securityPlugin.appendingPathComponent("Contents/Info.plist")
        )
        let symlinkPlugin = userLib.appendingPathComponent("QuickLook/Linked.qlgenerator")
        try FileManager.default.createSymbolicLink(
            at: symlinkPlugin,
            withDestinationURL: userLib.appendingPathComponent("QuickLook/Previewer.qlgenerator")
        )

        let printDisabledGUI = """
            disabled services = {
                "com.example.Studio.agent" => disabled
                "com.vendor.helper" => false
            }
            """
        let printDisabledSystem = """
            disabled services = {
                "com.removed.daemon" => true
            }
            """

        let service = MaintenanceService(
            trashMover: .refusing,
            mailRoot: folder.url.appendingPathComponent("NoMail"),
            run: { _, _ in 0 },
            output: { executable, args in
                if executable.path == "/usr/bin/osascript" {
                    return (0, Data())
                }
                if executable.path == "/bin/launchctl", args.first == "print-disabled" {
                    if args.last == "system" {
                        return (0, Data(printDisabledSystem.utf8))
                    }
                    return (0, Data(printDisabledGUI.utf8))
                }
                return (0, Data())
            },
            userLaunchAgents: userAgents,
            systemLaunchAgents: sysAgents,
            systemLaunchDaemons: sysDaemons,
            userLibrary: userLib,
            systemLibrary: sysLib,
            applicationFolders: [appsDir],
            userID: 501
        )

        let summary = await service.evaluateSystemOptimizationOpportunities { _ in }
        let background = summary.startupItems.filter { $0.kind == .backgroundAgent }

        // Before/after parity + merged capabilities:
        // Legacy Clarify resolved Studio.app's display name for Program inside .app; merged scanner preserves that
        // while adding launchdLabel, domain, launchctl disabled state, and 4-tier ownership!
        let studioItem = try #require(background.first { $0.launchdLabel == "com.example.Studio.agent" })
        #expect(studioItem.name == "Studio.app")
        #expect(studioItem.domain == .userAgent)
        #expect(studioItem.isEnabled == false)
        #expect(studioItem.ownership == .app(name: "Studio", bundleURL: studioApp))

        let backupItem = try #require(background.first { $0.launchdLabel == "com.vendor.helper" })
        #expect(backupItem.domain == .systemAgent)
        #expect(backupItem.isEnabled == true)
        #expect(backupItem.ownership == .app(name: "Backup", bundleURL: backupApp))

        let orphanItem = try #require(background.first { $0.launchdLabel == "com.removed.daemon" })
        #expect(orphanItem.domain == .systemDaemon)
        #expect(orphanItem.isEnabled == false)
        #expect(orphanItem.ownership == .orphan(missingProgram: missingProgram))

        // All 5 PluginKind families scanned with user vs system-wide attribution
        #expect(summary.plugins.count == 5)
        #expect(Set(summary.plugins.map(\.kind)) == Set(PluginKind.allCases))
        #expect(summary.plugins.filter(\.isSystemWide).map(\.name).sorted() == ["Indexer", "Synth"])
    }

    @Test func togglesStartupItemsViaLaunchctlAndAdminFallbackAndRefusesProtectedLabels() async throws {
        let folder = try TemporaryFolder()
        let commands = CommandBox()
        let adminCancelled = AdministratorShell { _, _ in nil }
        let adminApproved = AdministratorShell { script, _ in
            #expect(script.contains("/bin/launchctl disable 'system/com.vendor.daemon'"))
            return "ok 0\n"
        }

        let serviceCancelled = MaintenanceService(
            trashMover: .refusing,
            mailRoot: folder.url,
            run: { exe, args in
                commands.record(exe, args)
                return 0
            },
            output: { exe, args in
                commands.record(exe, args)
                return (0, Data())
            },
            helperClient: .unavailable,
            administrator: adminCancelled,
            userID: 501
        )

        let userAgent = StartupItem(
            name: "Studio.app",
            path: folder.url.appendingPathComponent("com.example.Studio.agent.plist"),
            iconPath: "",
            kind: .backgroundAgent,
            domain: .userAgent,
            launchdLabel: "com.example.Studio.agent",
            isEnabled: true
        )
        let toggledUser = await serviceCancelled.setStartupItemEnabled(false, item: userAgent)
        #expect(toggledUser == .toggled(isEnabled: false))
        #expect(commands.commands.contains("/bin/launchctl disable gui/501/com.example.Studio.agent"))
        #expect(commands.commands.contains("/bin/launchctl bootout gui/501/com.example.Studio.agent"))

        // Negative: protected Apple daemon label is refused immediately
        let appleDaemon = StartupItem(
            name: "com.apple.Finder.plist",
            path: URL(fileURLWithPath: "/Library/LaunchDaemons/com.apple.Finder.plist"),
            iconPath: "",
            kind: .backgroundAgent,
            domain: .systemDaemon,
            launchdLabel: "com.apple.Finder",
            isEnabled: true
        )
        let refusedApple = await serviceCancelled.setStartupItemEnabled(false, item: appleDaemon)
        #expect(refusedApple == .refused(.protectedLocation))

        // Negative: system daemon when helper is unavailable and admin prompt is cancelled -> .passwordNotGiven
        let thirdPartyDaemon = StartupItem(
            name: "com.vendor.daemon.plist",
            path: folder.url.appendingPathComponent("com.vendor.daemon.plist"),
            iconPath: "",
            kind: .backgroundAgent,
            domain: .systemDaemon,
            launchdLabel: "com.vendor.daemon",
            isEnabled: true
        )
        let cancelledOutcome = await serviceCancelled.setStartupItemEnabled(false, item: thirdPartyDaemon)
        #expect(cancelledOutcome == .passwordNotGiven)

        // Positive fallback: AdministratorShell runs launchctl system toggle when approved
        let serviceApproved = MaintenanceService(
            trashMover: .refusing,
            mailRoot: folder.url,
            run: { _, _ in 0 },
            output: { _, _ in (0, Data()) },
            helperClient: .unavailable,
            administrator: adminApproved,
            userID: 501
        )
        let approvedOutcome = await serviceApproved.setStartupItemEnabled(false, item: thirdPartyDaemon)
        #expect(approvedOutcome == .toggled(isEnabled: false))
    }

    @Test func stagesSystemStartupItemsAndPluginsToTrashWhileRefusingArbitraryPaths() async throws {
        let folder = try TemporaryFolder()
        let userAgents = folder.url.appendingPathComponent("UserLibrary/LaunchAgents")
        let sysDaemons = folder.url.appendingPathComponent("SystemLibrary/LaunchDaemons")
        let sysPlugins = folder.url.appendingPathComponent("SystemLibrary/QuickLook")
        let userPlugins = folder.url.appendingPathComponent("UserLibrary/PreferencePanes")
        let staging = folder.url.appendingPathComponent("Staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let daemonPlist = try folder.file("SystemLibrary/LaunchDaemons/com.vendor.daemon.plist", bytes: 128)
        let outsidePlist = try folder.file("Elsewhere/com.vendor.random.plist", bytes: 128)
        let userPane = try folder.file("UserLibrary/PreferencePanes/UserPane.prefPane/Contents/Info.plist", bytes: 256)
            .deletingLastPathComponent().deletingLastPathComponent()
        let sysQL = try folder.file("SystemLibrary/QuickLook/SysPreview.qlgenerator/Contents/Info.plist", bytes: 256)
            .deletingLastPathComponent().deletingLastPathComponent()
        let applePlugin = URL(fileURLWithPath: "/Library/QuickLook/com.apple.qlgenerator")

        let trashed = CommandBox()
        let mover = TrashMover { url in
            trashed.record(url, [])
        }

        // Simulate AdministratorShell fallback staging the file into staging/clarify-stage.<suffix>, saying only the
        // suffix, as the real step does
        let admin = AdministratorShell { _, _ in
            let suffix = String(UUID().uuidString.prefix(6)).filter { $0.isLetter || $0.isNumber }
            let stagedDir = staging.appendingPathComponent("clarify-stage.\(suffix)")
            try? FileManager.default.createDirectory(at: stagedDir, withIntermediateDirectories: true)
            for item in [daemonPlist, sysQL] where FileManager.default.fileExists(atPath: item.path) {
                try? FileManager.default.moveItem(
                    at: item, to: stagedDir.appendingPathComponent(item.lastPathComponent))
                return "say 0 staged \(suffix)\nok 0\n"
            }
            return "fail 0\n"
        }

        let resolvedRoot = try #require(RemovalGuard.realPath(of: folder.url.path))
        let bootoutCalls = CommandBox()
        let service = MaintenanceService(
            trashMover: mover,
            mailRoot: folder.url,
            run: { exe, args in
                bootoutCalls.record(exe, args)
                return 0
            },
            output: { exe, args in
                bootoutCalls.record(exe, args)
                return (0, Data())
            },
            userLaunchAgents: userAgents,
            systemLaunchDaemons: sysDaemons,
            userLibrary: userPlugins.deletingLastPathComponent(),
            systemLibrary: sysPlugins.deletingLastPathComponent(),
            helperClient: .unavailable,
            administrator: admin,
            stagingDirectory: staging,
            additionalPrivilegedPrefixes: [resolvedRoot + "/"]
        )

        let appleUserAgent = try folder.file("UserLibrary/LaunchAgents/com.apple.Safari.agent.plist", bytes: 64)
        let startupOutcomes = await service.removeStartupItems([
            StartupItem(
                name: "com.vendor.daemon.plist", path: daemonPlist, iconPath: "", kind: .backgroundAgent,
                domain: .systemDaemon, launchdLabel: "com.vendor.daemon"),
            StartupItem(
                name: "com.vendor.random.plist", path: outsidePlist, iconPath: "", kind: .backgroundAgent,
                domain: .userAgent),
            StartupItem(
                name: "com.apple.Safari.agent.plist", path: appleUserAgent, iconPath: "", kind: .backgroundAgent,
                domain: .userAgent, launchdLabel: "com.apple.Safari.agent"),
        ])
        #expect(startupOutcomes.count == 3)
        #expect(Self.isMoved(startupOutcomes[0]))
        #expect(startupOutcomes[1].status == .refused(.forAllUsers))
        // The user's own agent is the user's, whatever its name (PS2), and is unloaded once its plist is in the Trash
        #expect(Self.isMoved(startupOutcomes[2]))
        #expect(bootoutCalls.commands == ["/bin/launchctl bootout gui/\(getuid())/com.apple.Safari.agent"])

        let appleDriver = URL(fileURLWithPath: "/Library/Audio/Plug-Ins/HAL/AppleTimeSyncAudioClock.driver")
        let pluginOutcomes = await service.removePlugins([
            PluginItem(url: userPane, name: "UserPane", kind: .preferencePane, sizeBytes: 256, isSystemWide: false),
            PluginItem(url: sysQL, name: "SysPreview", kind: .quickLook, sizeBytes: 256, isSystemWide: true),
            PluginItem(url: applePlugin, name: "com.apple", kind: .quickLook, sizeBytes: 100, isSystemWide: true),
            PluginItem(
                url: appleDriver, name: "AppleTimeSyncAudioClock", kind: .audioPlugin, sizeBytes: 100,
                isSystemWide: true),
        ])
        try #require(pluginOutcomes.count == 4)
        #expect(Self.isMoved(pluginOutcomes[0]))
        #expect(Self.isMoved(pluginOutcomes[1]))
        #expect(pluginOutcomes[2].status == .refused(.protectedLocation))
        #expect(pluginOutcomes[3].status == .refused(.protectedLocation))
        #expect(trashed.commands.count == 4)
    }
}
