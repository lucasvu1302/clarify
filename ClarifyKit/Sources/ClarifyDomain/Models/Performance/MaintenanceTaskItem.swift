import Foundation

public struct MaintenanceTaskItem: Identifiable, Sendable {
    public let id = UUID()
    public let kind: MaintenanceTaskType
    public let description: String
    public var isSelected: Bool

    public init(kind: MaintenanceTaskType, description: String, isSelected: Bool) {
        self.kind = kind
        self.description = description
        self.isSelected = isSelected
    }
}
