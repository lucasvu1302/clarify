import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

@testable import ClarifyPresentation

/// What Settings says of the Background Helper when this build or its user cannot use it, when its registration
/// fails, and once it runs (spec 30-006, R7, US3, US5, US9, LN10).
extension SettingsPermissionRowTests {
    /// A probe whose helper registration fails and leaves the helper unregistered, as a stale embedded helper does.
    private final class FailingRegistrationProbe: PermissionProbing, @unchecked Sendable {
        private let fake = FakePermissionProbe(answers: .init(automation: true, appManagement: true))
        func onboardingHasFullDiskAccess() -> Bool { false }
        func touchSafariFolderForFullDiskAccess() {}
        func checkAutomationPermission() -> Bool { true }
        func checkAppManagementPermission(hasFDA: Bool) -> Bool { true }
        func checkBackgroundHelperStatus() -> HelperStatus { .notRegistered }
        func touchProtectedPathsForFullDiskAccess() {}
        func runSystemEventsAutomationProbe() {}
        func probeAppManagementAccess() {}
        func registerBackgroundHelper() throws {
            throw NSError(
                domain: "SMAppServiceErrorDomain", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "The helper's signature is not valid."])
        }
    }

    @Test func aBuildThatCannotUseTheHelperCountsThreePermissionsAndAsksForNoneMore() {
        let settings = FakeSettings(enabledNodes: [], fullDiskAccess: true)
        let probe = FakePermissionProbe(
            answers: FakePermissionProbe.Answers(automation: true, appManagement: true, backgroundHelper: .notFound))
        var opened: [String] = []
        let monitor = PermissionMonitor(settings: settings, probe: probe, openPane: { opened.append($0) })
        let screen = SettingsScreen(initialTab: .permissions, settings: settings, permissionMonitor: monitor)

        let message = monitor.requestBackgroundHelper()

        #expect(monitor.permissionCount == 3)
        #expect(monitor.grantedCount == 3)
        #expect(!screen.isAvailable(.backgroundHelper))
        #expect(screen.nextMissingPolicy == nil)
        #expect(opened == [])
        #expect(message.contains("signed Release build"))
    }

    @Test func aRegistrationThatFailsSaysWhyAndOpensNothing() {
        var opened: [String] = []
        let monitor = PermissionMonitor(
            settings: FakeSettings(enabledNodes: []), probe: FailingRegistrationProbe(), openPane: { opened.append($0) }
        )

        let message = monitor.requestBackgroundHelper()

        #expect(message.contains("The helper's signature is not valid."))
        #expect(!message.contains("signed build"))
        #expect(opened == [])
    }

    @Test func aRunningHelpersSettingsOpenLoginItems() {
        var opened: [String] = []
        let monitor = PermissionMonitor(
            settings: FakeSettings(enabledNodes: []),
            probe: FakePermissionProbe(answers: .init(backgroundHelper: .enabled)), openPane: { opened.append($0) })

        let message = monitor.requestBackgroundHelper()

        #expect(opened == ["x-apple.systempreferences:com.apple.LoginItems-Settings.extension"])
        #expect(message.contains("turn Background Helper off"))
        #expect(monitor.permissionCount == 4)
    }
}
