import Foundation

/// Lists maintenance tasks and startup items, and runs tasks, for the Performance screen and Checkup.
public protocol PerformanceMaintaining: Sendable {
    func evaluateSystemOptimizationOpportunities(
        onProgress: @Sendable @escaping (Double) -> Void
    ) async -> PerformanceAuditSummary
    /// The maintenance tasks alone, with no startup item, for Checkup, which shows none: no login item is asked for.
    func evaluateMaintenanceTasks(onProgress: @Sendable @escaping (Double) -> Void) async -> PerformanceAuditSummary
    /// Runs `tasks` and says why each that did not finish did not; a task the answer leaves out finished. The tasks only
    /// an administrator may run go to `helperClient` together, so one password prompt covers them (spec 30-014, R1).
    func executeTasks(_ tasks: [MaintenanceTaskType], helperClient: any PrivilegedCommandRunning) async
        -> [MaintenanceTaskType: MaintenanceTaskFailure]
    /// Moves each startup item to the Trash, if it may, and says what happened to each, in order.
    func removeStartupItems(_ items: [StartupItem]) async -> [RemovalOutcome]
    /// Enables or disables a launchd startup item through `launchctl` or the privileged helper.
    func setStartupItemEnabled(_ enabled: Bool, item: StartupItem) async -> StartupToggleOutcome
    /// Moves selected third-party plug-in bundles to the Trash (staging system-wide bundles when needed).
    func removePlugins(_ plugins: [PluginItem]) async -> [RemovalOutcome]
}
