import Foundation

/// Runs the Performance tasks only an administrator may run.
public protocol PrivilegedCommandRunning: Sendable {
    /// Runs the commands of `tasks` as the administrator, in one script behind one password prompt, and says why each
    /// task that did not finish did not; a task the answer leaves out finished (spec 30-014, R1).
    func runAsAdministrator(_ tasks: [MaintenanceTaskType]) async -> [MaintenanceTaskType: MaintenanceTaskFailure]
}
