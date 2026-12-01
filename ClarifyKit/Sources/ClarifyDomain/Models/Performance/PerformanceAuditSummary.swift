import Foundation

public struct PerformanceAuditSummary: Sendable {
    public let availableTasks: [MaintenanceTaskType]
    public let tasks: [MaintenanceTaskItem]
    public let startupItems: [StartupItem]
    public let plugins: [PluginItem]

    public init(
        availableTasks: [MaintenanceTaskType],
        tasks: [MaintenanceTaskItem],
        startupItems: [StartupItem],
        plugins: [PluginItem] = []
    ) {
        self.availableTasks = availableTasks
        self.tasks = tasks
        self.startupItems = startupItems
        self.plugins = plugins
    }
    public var availableTaskCount: Int { availableTasks.count }
}
