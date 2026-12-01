import AppKit
import ClarifyComposition
import ClarifyDomain
import ClarifyPresentation
import SwiftUI

@main
enum ClarifyMain {
    static func main() {
        ClarifyRuntime.handOverIfAnotherCopyRuns()
        ClarifyApp.main()
    }
}

public struct ClarifyApp: App {
    @NSApplicationDelegateAdaptor(ClarifyAppDelegate.self) var appDelegate
    @StateObject private var onboarding: OnboardingCoordinator
    private let dependencies: ClarifyDependencies

    public init() {
        let dependencies = ClarifyRuntime.live()
        // A copy that hands over to an earlier Clarify sets up nothing of its own: no Settings, status item or Trash
        // watcher (SingleCopyLaunch).
        if !ClarifyRuntime.isHandingOver {
            ClarifyRuntime.configure(dependencies)
        }
        self.dependencies = dependencies
        _onboarding = StateObject(wrappedValue: OnboardingCoordinator(probe: dependencies.permissions))
    }

    public var body: some Scene {
        WindowGroup {
            ZStack {
                if ClarifyRuntime.isHandingOver {
                    Color.clear
                } else if onboarding.currentStep == .completed {
                    MainShellView(dependencies: dependencies)
                        .transition(.opacity)
                } else {
                    OnboardingFlowView(coordinator: onboarding)
                        .transition(.opacity)
                }
            }
            // Bounded on both sides, the frame gives the window's minimum and ideal size without measuring the shell
            .frame(
                minWidth: 1120, idealWidth: 1200, maxWidth: .infinity, minHeight: 680, idealHeight: 720,
                maxHeight: .infinity)
        }
        .defaultSize(width: 1200, height: 720)
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unifiedCompact)
        .commands {
            // One main window: a deep link reaches one shell, and the scan orb's state is the window's
            CommandGroup(replacing: .newItem) {}

            // 1. Replace About item in App Menu
            CommandGroup(replacing: .appInfo) {
                Button("About Clarify") {
                    SettingsWindowController.shared.showAboutWindow()
                }
            }

            // 2. Replace Settings (⌘,) & add Clarify App Menu items
            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    SettingsWindowController.shared.showSettings(initialTab: .general)
                }
                .keyboardShortcut(",", modifiers: .command)

                Divider()

                Button("What's New") {
                    SettingsWindowController.shared.showWhatsNewWindow()
                }

                Button("Replay Setup Flow...") {
                    onboarding.replayOnboarding()
                }

                Divider()

                Button("Terms Of Service") {
                    SettingsWindowController.shared.showTermsWindow()
                }

                Button("Privacy Policy") {
                    SettingsWindowController.shared.showPrivacyPolicyWindow()
                }
            }

            // 3. Top-level "Action" menu
            CommandMenu("Action") {
                Button("Open Settings...") {
                    SettingsWindowController.shared.showSettings(initialTab: .general)
                }

                Button("Scanning Preferences...") {
                    SettingsWindowController.shared.showSettings(initialTab: .scanning)
                }

                Button("Manage Ignore List...") {
                    SettingsWindowController.shared.showSettings(initialTab: .ignoreList)
                }
            }
        }
    }
}
