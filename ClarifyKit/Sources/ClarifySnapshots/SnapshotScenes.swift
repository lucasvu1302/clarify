import AppKit
import ClarifyComposition
import ClarifyDomain
import ClarifyPresentation
import SwiftUI

/// The scenes `make snapshots` draws: every screen in the state it opens in, every Settings tab and window,
/// and the menu bar panel. Nothing here starts a scan or a cleanup.
enum SnapshotScenes {
    static let windowSize = NSSize(width: 1200, height: 720)
    static let screenSize = NSSize(width: 947, height: 720)

    static func renderAll() {
        renderScreens()
        renderSettings()
        renderModals()
        renderMenuBarPanel()
    }

    private static func renderScreens() {
        let dependencies = ClarifyRuntime.live()
        ClarifyRuntime.configure(dependencies)
        let onboarding = OnboardingCoordinator(probe: dependencies.permissions)
        onboarding.currentStep = .requestFullDiskAccess
        SnapshotRenderer.render("onboarding", size: windowSize, OnboardingFlowView(coordinator: onboarding))
        SnapshotRenderer.render("shell", size: windowSize, MainShellView(dependencies: dependencies))
        SnapshotRenderer.render(
            "screen-checkup", size: screenSize, CheckupScreen(orchestrator: dependencies.makeCheckup()))
        SnapshotRenderer.render(
            "screen-junk-sweep", size: screenSize, JunkSweepScreen(engine: dependencies.makeJunkScanner()))
        SnapshotRenderer.render(
            "screen-security", size: screenSize,
            SecurityScreen(
                scanner: dependencies.makePersistenceScanner(), fileSystem: dependencies.fileSystem,
                appQuitter: dependencies.appQuitter))
        SnapshotRenderer.render(
            "screen-upkeep", size: screenSize,
            UpkeepScreen(
                engine: dependencies.makePerformanceMaintainer(), helperClient: dependencies.makePrivilegedRunner(),
                appQuitter: dependencies.appQuitter)
        )
        SnapshotRenderer.render(
            "screen-apps", size: screenSize,
            AppsScreen(engine: dependencies.makeApplicationsManager()))
        SnapshotRenderer.render(
            "screen-file-review", size: screenSize, FileReviewScreen(engine: dependencies.makeFileReviewScanner()))
        SnapshotRenderer.render(
            "screen-storage-map", size: screenSize, StorageMapScreen(engine: dependencies.makeStorageMapScanner()))
        SnapshotRenderer.render(
            "screen-cloud-files", size: screenSize, CloudFilesScreen(cloudFiles: dependencies.cloudFiles))
        SnapshotRenderer.render("screen-quick-tools", size: screenSize, QuickToolsScreen { _ in })
        SnapshotRenderer.render(
            "screen-live-monitor", size: screenSize, LiveMonitorScreen(service: dependencies.makeTelemetry()))
        SnapshotRenderer.render(
            "screen-privacy", size: screenSize, PrivacyScreen(engine: dependencies.makePrivacyScanner()))
    }

    private static func renderSettings() {
        for tab in SettingsTab.allCases {
            SettingsWindowController.shared.showSettings(initialTab: tab)
            let name = "settings-" + tab.rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
            SnapshotRenderer.renderWindow(name) {
                $0.title.isEmpty && $0.contentView?.frame.width == SettingsWindowController.settingsWindowSize.width
            }
        }
    }

    private static func renderModals() {
        let modals: [(String, String, () -> Void)] = [
            ("modal-about", "About Clarify", { SettingsWindowController.shared.showAboutWindow() }),
            ("modal-whats-new", "What's New in Clarify", { SettingsWindowController.shared.showWhatsNewWindow() }),
            ("modal-terms", "Terms of Service", { SettingsWindowController.shared.showTermsWindow() }),
            ("modal-privacy-policy", "Privacy Policy", { SettingsWindowController.shared.showPrivacyPolicyWindow() }),
            (
                "modal-screen-cleaning", "Screen Cleaning Mode",
                { SettingsWindowController.shared.showScreenCleaningModeWindow() }
            ),
        ]
        for (name, title, open) in modals {
            open()
            // The app titles its windows in the language it runs in (make snapshots-vi).
            let shown = Bundle.main.localizedString(forKey: title, value: nil, table: nil)
            SnapshotRenderer.renderWindow(name) { $0.title == shown }
        }
    }

    private static func renderMenuBarPanel() {
        StatusBarMenuController.shared.showMenuPanel()
        SnapshotRenderer.renderWindow("menu-bar-panel") {
            String(describing: type(of: $0)).contains("KeyableMenuPanel")
        }
        StatusBarMenuController.shared.hideMenuPanel()
    }
}
