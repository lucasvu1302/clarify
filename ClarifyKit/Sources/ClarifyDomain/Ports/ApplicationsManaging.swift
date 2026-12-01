import Foundation

/// Lists installed apps, their leftovers and installer files, and removes them, for the Applications screen and Smart
/// Care.
public protocol ApplicationsManaging: Sendable {
    func scanInstalledApplications(onProgress: (@Sendable (Double) -> Void)?) async -> [InstalledAppInfo]
    /// The installed apps as `scanInstalledApplications(onProgress:)` finds them; with `checkingUpdates` false it checks
    /// no update, so it reaches no network and every app comes back with no update and not failed.
    func scanInstalledApplications(onProgress: (@Sendable (Double) -> Void)?, checkingUpdates: Bool) async
        -> [InstalledAppInfo]
    /// What apps no longer installed left in the user's Library, or nil when Clarify could not list the apps installed
    /// on this Mac and so cannot tell a leftover from a live app's files (ADR-CLARIFY-2026-10-30-008).
    func scanOrphanLeftovers(allInstalledBundleIDs: Set<String>) async -> [LeftoverGroup]?
    func scanInstallationFiles() async -> [LeftoverGroup]
    /// Moves each app's bundle to the Trash, then its own files once the bundle went, then each group's files, and
    /// says what happened to each, in that order.
    func removeApplicationsAndFiles(apps: [InstalledAppInfo], leftoverGroups: [LeftoverGroup]) async -> [RemovalOutcome]
    /// Moves an app's resettable support files to the Trash while leaving the `.app` bundle, shared containers and
    /// installer receipts untouched.
    func resetApplication(_ app: InstalledAppInfo, urls: [URL]?, keepPreferences: Bool) async -> [RemovalOutcome]
    /// Direct non-symlink children of `folder` for Expert Mode folder drill-down.
    func loadFolderItems(in folder: URL) async -> [FolderItem]
    /// Inspects a single `.app` bundle dropped onto Clarify or opened via deep link.
    func inspectApplication(at bundleURL: URL) async -> InstalledAppInfo?
    /// Current and candidate handlers for the five Default Apps roles.
    func loadDefaultAppBindings() async -> [DefaultAppBinding]
    /// Sets `bundleURL` as the default handler for `role`.
    func setDefaultApplication(_ bundleURL: URL, for role: DefaultAppRole) async -> Bool
}

extension ApplicationsManaging {
    public func scanInstalledApplications(onProgress: (@Sendable (Double) -> Void)?, checkingUpdates: Bool) async
        -> [InstalledAppInfo]
    {
        await scanInstalledApplications(onProgress: onProgress)
    }

    public func scanInstallationFiles() async -> [LeftoverGroup] { [] }
    public func loadFolderItems(in folder: URL) async -> [FolderItem] { [] }
    public func inspectApplication(at bundleURL: URL) async -> InstalledAppInfo? { nil }
    public func loadDefaultAppBindings() async -> [DefaultAppBinding] { [] }
    public func setDefaultApplication(_ bundleURL: URL, for role: DefaultAppRole) async -> Bool { false }
}
