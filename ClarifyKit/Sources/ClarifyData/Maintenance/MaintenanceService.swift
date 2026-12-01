import AppKit
import ClarifyDomain
import Darwin
import Foundation
import os

/// Engine for Clarify Performance component: Maintenance Tasks, Login Items, Launchd Background Items & Plug-In Extensions
public actor MaintenanceService {
    private let trashMover: TrashMover
    /// The folder of Mail's data, whose `V*/MailData/Envelope Index` databases Compact Mail Index vacuums.
    private let mailRoot: URL
    /// Runs a command and returns once it has ended, with its exit status; nil when it cannot start.
    private let run: @Sendable (_ executable: URL, _ arguments: [String]) async -> Int32?
    /// Runs a command and returns its exit status and output; nil when it cannot start.
    private let output: @Sendable (_ executable: URL, _ arguments: [String]) async -> (status: Int32, output: Data)?
    /// The user's own LaunchAgents folder, the only one whose agents a removal may move without root staging.
    private let userLaunchAgents: URL
    private let systemLaunchAgents: URL
    private let systemLaunchDaemons: URL
    private let userLibrary: URL
    private let systemLibrary: URL
    private let applicationFolders: [URL]
    private let appWithIdentifier: @Sendable (String) -> URL?
    private let helperClient: PrivilegedHelperClient
    private let administrator: AdministratorShell
    private let stagingDirectory: URL
    private let additionalPrivilegedPrefixes: [String]
    private let userID: uid_t
    /// Whether Mail runs now, as the shared quit step sees it: Compact Mail Index leaves Mail's index alone while it does
    /// (spec 30-014, R2).
    private let mailIsOpen: @Sendable () async -> Bool

    private static let currentUser = AdministratorShell.Owner(user: getuid(), group: getgid())
    private static let logger = Logger(subsystem: "com.lucasvu-labs.clarify", category: "maintenance")

    private static var administratorStagePrompt: String {
        String(
            localized:
                "Clarify needs an administrator's password to move system startup items or plug-ins to the Trash.")
    }

    private static var administratorTogglePrompt: String {
        String(localized: "Clarify needs an administrator's password to change a system background service.")
    }

    public init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        self.init(
            trashMover: .live, mailRoot: home.appendingPathComponent("Library/Mail"),
            run: { await CommandRunner().run($0, arguments: $1) },
            output: { await CommandRunner().output(of: $0, arguments: $1) },
            userLaunchAgents: home.appendingPathComponent("Library/LaunchAgents"),
            systemLaunchAgents: URL(fileURLWithPath: "/Library/LaunchAgents"),
            systemLaunchDaemons: URL(fileURLWithPath: "/Library/LaunchDaemons"),
            userLibrary: home.appendingPathComponent("Library"),
            systemLibrary: URL(fileURLWithPath: "/Library"),
            applicationFolders: [
                URL(fileURLWithPath: "/Applications"),
                home.appendingPathComponent("Applications"),
            ],
            appWithIdentifier: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
            helperClient: PrivilegedHelperClient(),
            administrator: .live,
            stagingDirectory: URL(fileURLWithPath: "/private/var/tmp"),
            mailIsOpen: { await !RunningAppQuitter().runningApps(among: ["com.apple.mail"]).isEmpty })
    }

    /// A service that trashes through `trashMover`, for the tests that touch nothing else.
    init(trashMover: TrashMover) {
        self.init(
            trashMover: trashMover, mailRoot: URL(fileURLWithPath: "/nonexistent-clarify-mail"),
            run: { _, _ in nil }, output: { _, _ in nil })
    }

    /// Testable initializer allowing custom roots, command runners, helper/administrator doubles and launchctl UID.
    init(
        trashMover: TrashMover, mailRoot: URL,
        run: @escaping @Sendable (_ executable: URL, _ arguments: [String]) async -> Int32?,
        output: @escaping @Sendable (_ executable: URL, _ arguments: [String]) async -> (status: Int32, output: Data)?,
        userLaunchAgents: URL = URL(fileURLWithPath: "/nonexistent-clarify-launch-agents"),
        systemLaunchAgents: URL = URL(fileURLWithPath: "/nonexistent-clarify-system-launch-agents"),
        systemLaunchDaemons: URL = URL(fileURLWithPath: "/nonexistent-clarify-system-launch-daemons"),
        userLibrary: URL = URL(fileURLWithPath: "/nonexistent-clarify-user-library"),
        systemLibrary: URL = URL(fileURLWithPath: "/nonexistent-clarify-system-library"),
        applicationFolders: [URL] = [],
        appWithIdentifier: @escaping @Sendable (String) -> URL? = { _ in nil },
        helperClient: PrivilegedHelperClient = .unavailable,
        administrator: AdministratorShell = .unavailable,
        stagingDirectory: URL = URL(fileURLWithPath: "/private/var/tmp"),
        additionalPrivilegedPrefixes: [String] = [],
        userID: uid_t = getuid(),
        mailIsOpen: @escaping @Sendable () async -> Bool = { false }
    ) {
        self.trashMover = trashMover
        self.mailRoot = mailRoot
        self.run = run
        self.output = output
        self.userLaunchAgents = userLaunchAgents
        self.systemLaunchAgents = systemLaunchAgents
        self.systemLaunchDaemons = systemLaunchDaemons
        self.userLibrary = userLibrary
        self.systemLibrary = systemLibrary
        self.applicationFolders = applicationFolders
        self.appWithIdentifier = appWithIdentifier
        self.helperClient = helperClient
        self.administrator = administrator
        self.stagingDirectory = stagingDirectory
        self.additionalPrivilegedPrefixes = additionalPrivilegedPrefixes
        self.userID = userID
        self.mailIsOpen = mailIsOpen
    }

    public func evaluateSystemOptimizationOpportunities(
        onProgress: @Sendable @escaping (Double) -> Void
    ) async -> PerformanceAuditSummary {
        onProgress(0.20)
        let taskItems = Self.taskItems
        onProgress(0.55)

        let startupList = await discoverStartupAndBackgroundItems()
        onProgress(0.85)

        let pluginList = PluginFolderScanner.scan(userLibrary: userLibrary, systemLibrary: systemLibrary)
        onProgress(1.0)

        return PerformanceAuditSummary(
            availableTasks: MaintenanceTaskType.allCases,
            tasks: taskItems,
            startupItems: startupList,
            plugins: pluginList
        )
    }

    /// Every task, ticked.
    private static var taskItems: [MaintenanceTaskItem] {
        MaintenanceTaskType.allCases.map { MaintenanceTaskItem(kind: $0, description: $0.subtitle, isSelected: true) }
    }

    /// The maintenance tasks alone, with no startup item: nothing asks System Events for the login items or reads the
    /// LaunchAgents folders (spec 30-007, R3).
    public func evaluateMaintenanceTasks(
        onProgress: @Sendable @escaping (Double) -> Void
    ) async -> PerformanceAuditSummary {
        onProgress(1.0)
        return PerformanceAuditSummary(
            availableTasks: MaintenanceTaskType.allCases, tasks: Self.taskItems, startupItems: [], plugins: [])
    }

    /// Moves user launch agents directly to the Trash and stages system launch agents/daemons through `ClarifyHelper`
    /// (or a single `AdministratorShell` prompt when the helper is off). Any path outside the three launchd folders is
    /// refused with `.forAllUsers`. A job is unloaded only once its plist left its folder: an agent after its plist is
    /// in the Trash, a daemon by the helper or the administrator's step as it stages the plist; a link, a gone item, a
    /// refused item or a declined password unloads nothing. Names count only for jobs installed for all users: the
    /// user's own agents are the user's, whatever they are called (spec 30-006, PS2, PS6, PS7).
    public func removeStartupItems(_ items: [StartupItem]) async -> [RemovalOutcome] {
        let userAgentsPrefix = userLaunchAgents.standardized.path + "/"
        let sysAgentsPrefix = systemLaunchAgents.standardized.path + "/"
        let sysDaemonsPrefix = systemLaunchDaemons.standardized.path + "/"

        var results = [RemovalOutcome?](repeating: nil, count: items.count)
        var pendingSteps: [(index: Int, url: URL, step: RootStageStep, agentLabel: String?)] = []

        for (index, item) in items.enumerated() {
            let standardized = item.path.standardized
            if RemovalGuard.isProtected(standardized) || AppBundleInspector.isSystemRestricted(standardized) {
                results[index] = RemovalOutcome(url: item.path, status: .refused(.protectedLocation))
                continue
            }
            if item.kind != .backgroundAgent {
                results[index] = RemovalOutcome(url: item.path, status: .refused(.loginItem))
                continue
            }

            let inUserAgents = standardized.path.hasPrefix(userAgentsPrefix)
            let inSysAgents = standardized.path.hasPrefix(sysAgentsPrefix)
            let inSysDaemons = standardized.path.hasPrefix(sysDaemonsPrefix)

            if inUserAgents {
                let status = trashMover.remove(standardized, measure: { 0 })
                if case .moved = status, let label = item.launchdLabel {
                    await bootOutOfUserSession(label)
                }
                results[index] = RemovalOutcome(url: item.path, status: status)
            } else if inSysAgents || inSysDaemons {
                if PrivilegedPathPolicy.isProtectedJobName(standardized.lastPathComponent)
                    || item.launchdLabel.map(PrivilegedPathPolicy.isProtectedJobName) == true
                {
                    results[index] = RemovalOutcome(url: item.path, status: .refused(.protectedLocation))
                    continue
                }
                let staged = await attemptTrashOrPrivilegedStage(
                    standardized: standardized,
                    unloadingDaemon: inSysDaemons,
                    forcePrivilegedStage: true,
                    measure: { 0 }
                )
                let agentLabel = inSysAgents ? item.launchdLabel : nil
                if let immediate = staged.immediate {
                    if case .moved = immediate, let agentLabel {
                        await bootOutOfUserSession(agentLabel)
                    }
                    results[index] = RemovalOutcome(url: item.path, status: immediate)
                } else if let step = staged.rootStep {
                    pendingSteps.append((index, item.path, step, agentLabel))
                }
            } else {
                results[index] = RemovalOutcome(url: item.path, status: .refused(.forAllUsers))
            }
        }

        if !pendingSteps.isEmpty {
            let shellOutcomes = await administrator.run(
                pendingSteps.map(\.step.step),
                prompt: Self.administratorStagePrompt
            )
            for (offset, pending) in pendingSteps.enumerated() {
                let shellResult = offset < shellOutcomes.count ? shellOutcomes[offset] : nil
                let status = finishStagedShellOutcome(shellResult, bytes: pending.step.bytes)
                if case .moved = status, let label = pending.agentLabel {
                    await bootOutOfUserSession(label)
                }
                results[pending.index] = RemovalOutcome(url: pending.url, status: status)
            }
        }

        return results.enumerated().map { idx, outcome in
            outcome ?? RemovalOutcome(url: items[idx].path, status: .failed(.other))
        }
    }

    /// Unloads the agent `label` from the user's own session, by its service name, as its plist has gone.
    private func bootOutOfUserSession(_ label: String) async {
        let launchctl = URL(fileURLWithPath: "/bin/launchctl")
        let service = "gui/\(userID)/\(label)"
        if await output(launchctl, ["bootout", service]) == nil {
            _ = await run(launchctl, ["bootout", service])
        }
    }

    /// Turns a background item's job on or off now: off unloads it, and on loads it again, so the switch tells what
    /// runs. The user's own agents may carry any well-formed label; system daemons go through `ClarifyHelper` by their
    /// plist, or one administrator's step (spec 30-006, PS8, PS9, LN5).
    public func setStartupItemEnabled(_ enabled: Bool, item: StartupItem) async -> StartupToggleOutcome {
        guard item.kind == .backgroundAgent else {
            return .refused(.loginItem)
        }
        guard let label = item.launchdLabel, !label.isEmpty else {
            return .failed(String(localized: "Missing launchd label."))
        }
        if RemovalGuard.isProtected(item.path.standardized)
            || !PrivilegedPathPolicy.allowsTogglingStartupItem(label: label, domain: item.domain)
        {
            return .refused(.protectedLocation)
        }

        let launchctl = URL(fileURLWithPath: "/bin/launchctl")
        switch item.domain {
        case .loginItem:
            return .refused(.loginItem)
        case .userAgent, .systemAgent:
            let target = "gui/\(userID)/\(label)"
            let verb = enabled ? "enable" : "disable"
            let status: Int32?
            if let out = await output(launchctl, [verb, target]) {
                status = out.status
            } else {
                status = await run(launchctl, [verb, target])
            }
            guard status == 0 else {
                let message =
                    enabled
                    ? String(localized: "launchctl could not enable \(label).")
                    : String(localized: "launchctl could not disable \(label).")
                return .failed(message)
            }
            let follow = enabled ? ["bootstrap", "gui/\(userID)", item.path.standardized.path] : ["bootout", target]
            if await output(launchctl, follow) == nil {
                _ = await run(launchctl, follow)
            }
            return .toggled(isEnabled: enabled)

        case .systemDaemon:
            do {
                try await helperClient.setDaemon(plistAt: item.path.standardized, enabled: enabled)
                return .toggled(isEnabled: enabled)
            } catch PrivilegedHelperError.unavailable {
                let quotedTarget = AdministratorShell.quoted("system/\(label)")
                let quotedPlist = AdministratorShell.quoted(item.path.standardized.path)
                let step: String
                if enabled {
                    step =
                        "/bin/launchctl enable \(quotedTarget) && (/bin/launchctl bootstrap system \(quotedPlist) >/dev/null 2>&1 || true)"
                } else {
                    step =
                        "/bin/launchctl disable \(quotedTarget) && (/bin/launchctl bootout \(quotedTarget) >/dev/null 2>&1 || true)"
                }
                let outcomes = await administrator.run([step], prompt: Self.administratorTogglePrompt)
                guard let first = outcomes.first else {
                    return .failed(String(localized: "Administrator command did not run."))
                }
                switch first.result {
                case .done:
                    return .toggled(isEnabled: enabled)
                case .notRun:
                    return .passwordNotGiven
                case .notStarted:
                    return .failed(String(localized: "Administrator command did not run."))
                case .failed:
                    return .failed(String(localized: "launchctl could not update \(label)."))
                }
            } catch PrivilegedHelperError.outcomeUnknown {
                return .failed(String(localized: "Timed out waiting for ClarifyHelper."))
            } catch {
                Self.logger.error(
                    "ClarifyHelper could not switch a daemon: \(String(describing: error), privacy: .private)")
                return .failed(String(localized: "launchctl could not update \(label)."))
            }
        }
    }

    public func removePlugins(_ plugins: [PluginItem]) async -> [RemovalOutcome] {
        var results = [RemovalOutcome?](repeating: nil, count: plugins.count)
        var pendingSteps: [(index: Int, url: URL, step: RootStageStep)] = []

        for (index, plugin) in plugins.enumerated() {
            let standardized = plugin.url.standardized
            if RemovalGuard.isProtected(standardized) || AppBundleInspector.isSystemRestricted(standardized)
                || (plugin.isSystemWide
                    && (PrivilegedPathPolicy.isProtectedName(standardized.lastPathComponent)
                        || AppBundleInspector.bundleIdentifier(of: standardized).map(
                            PrivilegedPathPolicy.isProtectedName)
                            == true))
            {
                results[index] = RemovalOutcome(url: plugin.url, status: .refused(.protectedLocation))
                continue
            }

            if !plugin.isSystemWide {
                let status = trashMover.remove(standardized, measure: { max(plugin.sizeBytes, 0) })
                results[index] = RemovalOutcome(url: plugin.url, status: status)
                continue
            }

            let staged = await attemptTrashOrPrivilegedStage(
                standardized: standardized,
                unloadingDaemon: false,
                forcePrivilegedStage: false,
                measure: { max(plugin.sizeBytes, 0) }
            )
            if let immediate = staged.immediate {
                results[index] = RemovalOutcome(url: plugin.url, status: immediate)
            } else if let step = staged.rootStep {
                pendingSteps.append((index, plugin.url, step))
            }
        }

        if !pendingSteps.isEmpty {
            let shellOutcomes = await administrator.run(
                pendingSteps.map(\.step.step),
                prompt: Self.administratorStagePrompt
            )
            for (offset, pending) in pendingSteps.enumerated() {
                let shellResult = offset < shellOutcomes.count ? shellOutcomes[offset] : nil
                let status = finishStagedShellOutcome(shellResult, bytes: pending.step.bytes)
                results[pending.index] = RemovalOutcome(url: pending.url, status: status)
            }
        }

        return results.enumerated().map { idx, outcome in
            outcome ?? RemovalOutcome(url: plugins[idx].url, status: .failed(.other))
        }
    }

    private func discoverStartupAndBackgroundItems() async -> [StartupItem] {
        var items: [StartupItem] = []
        let fm = FileManager.default

        // 1. Discover real macOS Login Items (.app bundles)
        var loginAppPaths: [String] = await loginItemPaths()
        if loginAppPaths.isEmpty {
            if let files = try? fm.contentsOfDirectory(at: userLaunchAgents, includingPropertiesForKeys: nil) {
                for file in files where file.pathExtension.lowercased() == "plist" {
                    if let data = try? Data(contentsOf: file),
                        let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                            as? [String: Any],
                        (plist["RunAtLoad"] as? Bool) == true
                    {
                        let (_, resolvedPath) = resolveLaunchAgentDisplayAndIcon(
                            plistURL: file, plist: plist, ownership: .unidentified)
                        if resolvedPath.hasSuffix(".app") && fm.fileExists(atPath: resolvedPath) {
                            loginAppPaths.append(resolvedPath)
                        }
                    }
                }
            }
        }

        let sortedLoginPaths = Array(Set(loginAppPaths)).sorted {
            URL(fileURLWithPath: $0).lastPathComponent.localizedCaseInsensitiveCompare(
                URL(fileURLWithPath: $1).lastPathComponent
            ) == .orderedAscending
        }

        for appPath in sortedLoginPaths {
            let url = URL(fileURLWithPath: appPath)
            let appName = url.lastPathComponent
            items.append(
                StartupItem(name: appName, path: url, iconPath: appPath, kind: .loginItem, domain: .loginItem)
            )
        }

        // 2. Query launchctl override databases for user & system domains
        let launchctl = URL(fileURLWithPath: "/bin/launchctl")
        let guiOutput =
            (await output(launchctl, ["print-disabled", "gui/\(userID)"]))
            .flatMap { String(data: $0.output, encoding: .utf8) } ?? ""
        let systemOutput =
            (await output(launchctl, ["print-disabled", "system"]))
            .flatMap { String(data: $0.output, encoding: .utf8) } ?? ""
        let userOverrides = LaunchdStartupScanner.disabledStates(fromPrintDisabled: guiOutput)
        let systemOverrides = LaunchdStartupScanner.disabledStates(fromPrintDisabled: systemOutput)

        let catalog = LaunchdStartupScanner.InstalledCatalog(
            applicationFolders: applicationFolders,
            appWithIdentifier: appWithIdentifier
        )

        let agentSources: [(dir: URL, domain: StartupDomain, overrides: [String: Bool])] = [
            (userLaunchAgents, .userAgent, userOverrides),
            (systemLaunchAgents, .systemAgent, userOverrides),
            (systemLaunchDaemons, .systemDaemon, systemOverrides),
        ]

        var backgroundItems: [StartupItem] = []
        for source in agentSources {
            guard let files = try? fm.contentsOfDirectory(at: source.dir, includingPropertiesForKeys: nil) else {
                continue
            }
            for file in files where file.pathExtension.lowercased() == "plist" {
                let plist = (try? Data(contentsOf: file)).flatMap {
                    try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) as? [String: Any]
                }
                // A plist Clarify cannot read, or with no label, gives no switch: a label guessed from the file name
                // could switch another job, or none (PS15).
                let label = (plist?["Label"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                let disabled = label.flatMap { source.overrides[$0] } ?? (plist?["Disabled"] as? Bool) ?? false
                let ownership =
                    plist.map {
                        catalog.resolveOwnership(
                            plist: $0, label: label ?? file.deletingPathExtension().lastPathComponent)
                    } ?? .unidentified
                let (displayName, resolvedIconPath) = resolveLaunchAgentDisplayAndIcon(
                    plistURL: file,
                    plist: plist,
                    ownership: ownership
                )
                backgroundItems.append(
                    StartupItem(
                        name: displayName,
                        path: file,
                        iconPath: resolvedIconPath,
                        kind: .backgroundAgent,
                        domain: source.domain,
                        launchdLabel: label,
                        isEnabled: !disabled,
                        ownership: ownership
                    )
                )
            }
        }

        backgroundItems.sort {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        items.append(contentsOf: backgroundItems)
        return items
    }

    /// The paths of the login items System Events lists that exist.
    func loginItemPaths() async -> [String] {
        let script = "tell application \"System Events\" to get the path of every login item"
        guard let result = await output(URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", script]),
            let out = String(data: result.output, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !out.isEmpty
        else {
            return []
        }
        return
            out
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && FileManager.default.fileExists(atPath: $0) }
    }

    private func resolveLaunchAgentDisplayAndIcon(
        plistURL: URL,
        plist: [String: Any]?,
        ownership: StartupItemOwnership
    ) -> (String, String) {
        let fm = FileManager.default
        if let plist {
            var executablePath: String? = plist["Program"] as? String
            if executablePath == nil, let args = plist["ProgramArguments"] as? [String], let first = args.first {
                executablePath = first
            }
            if let exec = executablePath, let range = exec.range(of: ".app/") {
                let appBundlePath = String(exec[..<range.upperBound].dropLast())
                let appName = URL(fileURLWithPath: appBundlePath).lastPathComponent
                if fm.fileExists(atPath: appBundlePath) {
                    return (appName, appBundlePath)
                } else {
                    return (appName, plistURL.path)
                }
            }
        }
        if case .app(_, let bundleURL) = ownership, fm.fileExists(atPath: bundleURL.path) {
            return (plistURL.lastPathComponent, bundleURL.path)
        }
        return (plistURL.lastPathComponent, plistURL.path)
    }

    /// Sends the tasks of `tasks` only an administrator may run to `helperClient` together, behind one password prompt,
    /// then runs Compact Mail Index, and says why each that did not finish did not (spec 30-014, R1, R2).
    public func executeTasks(
        _ tasks: [MaintenanceTaskType], helperClient: any PrivilegedCommandRunning
    ) async -> [MaintenanceTaskType: MaintenanceTaskFailure] {
        let administratorTasks = tasks.filter(\.needsAdministrator)
        var failures = administratorTasks.isEmpty ? [:] : await helperClient.runAsAdministrator(administratorTasks)
        if tasks.contains(.vacuumMailDatabase) {
            do {
                try await vacuumMailEnvelope()
            } catch let failure as MaintenanceTaskFailure {
                failures[.vacuumMailDatabase] = failure
            } catch {
                failures[.vacuumMailDatabase] = .commandFailed
            }
        }
        return failures
    }

    /// Vacuums each Mail database with sqlite3, which `run` starts without holding the actor, then throws the first
    /// vacuum that failed. While Mail runs it touches nothing, and it throws when it found no database to vacuum.
    func vacuumMailEnvelope() async throws {
        if await mailIsOpen() {
            throw MaintenanceTaskFailure.mailOpen
        }
        let fileManager = FileManager.default
        let subdirs: [URL]
        do {
            subdirs = try fileManager.contentsOfDirectory(at: mailRoot, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile {
            throw MaintenanceTaskFailure.noMailIndex
        } catch {
            throw MaintenanceTaskFailure.mailUnreadable
        }

        var failure: MaintenanceCommandFailure?
        var vacuumed = 0
        var unreadable = false
        for dir in subdirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where dir.lastPathComponent.hasPrefix("V") {
            let mailData = dir.appendingPathComponent("MailData")
            let dbURL = mailData.appendingPathComponent("Envelope Index")
            if fileManager.fileExists(atPath: dbURL.path) {
                vacuumed += 1
                let status = await run(URL(fileURLWithPath: "/usr/bin/sqlite3"), [dbURL.path, "VACUUM;"])
                if status != 0, failure == nil {
                    failure = MaintenanceCommandFailure(command: "/usr/bin/sqlite3", status: status)
                }
            } else {
                do {
                    _ = try fileManager.contentsOfDirectory(atPath: mailData.path)
                } catch CocoaError.fileReadNoSuchFile {
                } catch {
                    unreadable = true
                }
            }
        }
        if let failure {
            throw failure
        }
        if vacuumed == 0 {
            throw unreadable ? MaintenanceTaskFailure.mailUnreadable : MaintenanceTaskFailure.noMailIndex
        }
    }

    // MARK: - Privileged Staging Helpers

    private struct RootStageStep {
        let bytes: Int64
        let step: String
    }

    /// Moves `standardized` to the Trash as the user when it can and may, else stages it as root: through
    /// `ClarifyHelper` (unloading a daemon's job as it does), or a step of the administrator's script. Links, gone
    /// items and items the policy refuses stay, and nothing is unloaded for them.
    private func attemptTrashOrPrivilegedStage(
        standardized: URL,
        unloadingDaemon: Bool,
        forcePrivilegedStage: Bool,
        measure: () -> Int64
    ) async -> (immediate: RemovalOutcome.Status?, rootStep: RootStageStep?) {
        if TrashMover.isSymbolicLink(standardized) {
            return (.refused(.link), nil)
        }
        guard TrashMover.isPresent(standardized) else {
            return (.refused(.gone), nil)
        }
        let bytes = measure()
        if !unloadingDaemon && !forcePrivilegedStage {
            do {
                try trashMover.move(standardized)
                return (.moved(bytes: bytes), nil)
            } catch {
                guard TrashMover.isPermissionDenied(error) else {
                    return (.failed(.other), nil)
                }
            }
        }

        guard let target = PrivilegedPathPolicy.target(of: standardized),
            allowsPrivilegedTarget(target)
        else {
            return (.refused(.protectedLocation), nil)
        }
        if let status = await PrivilegedStaging.stageThroughHelper(
            standardized, name: target.name, allowSymlink: false, unloadingDaemon: unloadingDaemon, bytes: bytes,
            helperClient: helperClient, staging: stagingDirectory, trashMover: trashMover)
        {
            return (status, nil)
        }
        guard AdministratorShell.isStageableName(target.name) else {
            return (.failed(.other), nil)
        }
        let step = AdministratorShell.stageEntryStep(
            targetPath: target.path,
            targetName: target.name,
            bootout: unloadingDaemon,
            staging: stagingDirectory,
            owner: Self.currentUser
        )
        return (nil, RootStageStep(bytes: bytes, step: step))
    }

    private func allowsPrivilegedTarget(_ target: PrivilegedPathPolicy.Target) -> Bool {
        let isLink = TrashMover.isSymbolicLink(URL(fileURLWithPath: target.path))
        let isRestricted = AppBundleInspector.isSystemRestricted(URL(fileURLWithPath: target.path))
        if PrivilegedPathPolicy.allowsStaging(
            ofResolvedPath: target.path,
            allowSymlink: false,
            isSymbolicLink: isLink,
            isRestrictedApp: isRestricted)
        {
            return true
        }
        guard !isRestricted,
            !SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: target.path))
        else {
            return false
        }
        return additionalPrivilegedPrefixes.contains { target.path.hasPrefix($0) }
    }

    private func finishStagedShellOutcome(
        _ outcome: AdministratorShell.StepResult?,
        bytes: Int64
    ) -> RemovalOutcome.Status {
        PrivilegedStaging.shellOutcome(outcome, bytes: bytes, staging: stagingDirectory, trashMover: trashMover)
    }
}
