import AppIntents
import ClarifyComposition
import ClarifyDomain
import ClarifyPresentation
import Foundation

/// Read-only and navigation Shortcuts actions for Clarify (`INV2`: never deletes files without UI confirmation).

nonisolated struct OpenCheckupIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Checkup"
    static let description = IntentDescription("Opens Clarify on Checkup.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        MainShellView.requestDeepLink(.section(.checkup, startScan: false))
        return .result(dialog: "Opened Checkup in Clarify.")
    }
}

nonisolated struct OpenUninstallerIntent: AppIntent {
    static let title: LocalizedStringResource = "Open App Uninstaller"
    static let description = IntentDescription("Opens Clarify on the Uninstaller in Apps.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        MainShellView.requestDeepLink(.appsTab(.uninstaller))
        return .result(dialog: "Opened the Uninstaller in Clarify.")
    }
}

nonisolated struct CountInstalledAppsIntent: AppIntent {
    static let title: LocalizedStringResource = "Count Installed Applications"
    static let description = IntentDescription("Counts the applications Clarify's Uninstaller lists.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let manager = ClarifyRuntime.live().makeApplicationsManager()
        // Counting needs no update check, so the count reaches no update feed on the network.
        let apps = await manager.scanInstalledApplications(onProgress: nil, checkingUpdates: false)
        let count = apps.count
        let dialog: IntentDialog =
            count == 1 ? "Clarify found 1 installed application." : "Clarify found \(count) installed applications."
        return .result(value: count, dialog: dialog)
    }
}

nonisolated struct FindAppLeftoversIntent: AppIntent {
    static let title: LocalizedStringResource = "Find Application Leftovers"
    static let description = IntentDescription(
        "Scans for orphaned leftover files from removed applications and reports their size in bytes.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        // scanOrphanLeftovers lists the installed apps itself (Spotlight, the app folders, what runs), so no app scan
        // runs first and no update check reaches the network (ADR-CLARIFY-2026-10-30-008).
        let manager = ClarifyRuntime.live().makeApplicationsManager()
        guard let groups = await manager.scanOrphanLeftovers(allInstalledBundleIDs: []) else {
            return .result(
                value: 0,
                dialog: "Spotlight could not list installed applications, so Clarify did not check for leftovers."
            )
        }
        let totalBytes = groups.reduce(Int64(0)) { $0 + $1.totalSizeBytes }
        let formatted = totalBytes.formatted(.byteCount(style: .file))
        return .result(
            value: Int(clamping: totalBytes),
            dialog: groups.count == 1
                ? "Clarify found 1 leftover group (\(formatted))."
                : "Clarify found \(groups.count) leftover groups (\(formatted))."
        )
    }
}

nonisolated struct CountStartupItemsIntent: AppIntent {
    static let title: LocalizedStringResource = "Count Startup Items"
    static let description = IntentDescription(
        "Counts enabled background agents, daemons and login items on this Mac.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let maintainer = ClarifyRuntime.live().makePerformanceMaintainer()
        let summary = await maintainer.evaluateSystemOptimizationOpportunities { _ in }
        let enabledCount = summary.startupItems.filter(\.isEnabled).count
        return .result(
            value: enabledCount,
            dialog: "Startup items enabled: \(enabledCount) of \(summary.startupItems.count)."
        )
    }
}

nonisolated struct ClarifyShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenCheckupIntent(),
            phrases: ["Open Checkup in \(.applicationName)"],
            shortTitle: "Checkup",
            systemImageName: "sparkles"
        )
        AppShortcut(
            intent: FindAppLeftoversIntent(),
            phrases: ["Find app leftovers with \(.applicationName)"],
            shortTitle: "Find Leftovers",
            systemImageName: "shippingbox.and.arrow.backward.fill"
        )
        AppShortcut(
            intent: CountStartupItemsIntent(),
            phrases: ["Count startup items with \(.applicationName)"],
            shortTitle: "Startup Items",
            systemImageName: "bolt.fill"
        )
    }
}
