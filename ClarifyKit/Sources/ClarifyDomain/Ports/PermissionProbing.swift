import Foundation

/// Asks macOS about the permissions Clarify uses, and triggers the prompts that register it: Full Disk Access,
/// Automation of System Events, App Management and the Background Helper (ADR-CLARIFY-2026-11-30-001).
public protocol PermissionProbing: Sendable {
    // Onboarding.
    func onboardingHasFullDiskAccess() -> Bool
    func touchSafariFolderForFullDiskAccess()

    // Settings › Permissions: current state.
    func checkAutomationPermission() -> Bool
    func checkAppManagementPermission(hasFDA: Bool) -> Bool
    func checkBackgroundHelperStatus() -> HelperStatus

    // Settings › Permissions: requests.
    func touchProtectedPathsForFullDiskAccess()
    func runSystemEventsAutomationProbe()
    func probeAppManagementAccess()
    func registerBackgroundHelper() throws
}
