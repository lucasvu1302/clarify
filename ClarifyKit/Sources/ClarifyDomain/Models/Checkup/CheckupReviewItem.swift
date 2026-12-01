import Foundation

public struct CheckupReviewItem: Identifiable, Sendable {
    public let id = UUID()
    public let name: String
    public let subtitle: String
    public let sizeBytes: Int64
    public let icon: String
    public var isSelected: Bool
    /// The junk the row shows, on Junk Sweep's rows: what Run cleans when the row is ticked.
    public let junkItem: JunkItem?

    /// Whether the row can be ticked: a junk row, unless its item lies in a Trash, which Clarify reports and never
    /// cleans (ADR-CLARIFY-2026-10-29-004).
    public var isTickable: Bool { junkItem.map { $0.category != .trashFolders } ?? false }

    public init(
        name: String, subtitle: String, sizeBytes: Int64 = 0, icon: String = "doc.fill", isSelected: Bool = true,
        junkItem: JunkItem? = nil
    ) {
        self.name = name
        self.subtitle = subtitle
        self.sizeBytes = sizeBytes
        self.icon = icon
        self.isSelected = isSelected
        self.junkItem = junkItem
    }
}
