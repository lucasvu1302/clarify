import Foundation

public struct DuplicateGroup: Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let totalSizeBytes: Int64
    public let badgeCount: Int
    public let iconType: FileReviewItem.IconBadgeType
    public let copies: [FileReviewItem]

    public init(
        id: UUID = UUID(),
        title: String,
        totalSizeBytes: Int64,
        badgeCount: Int,
        iconType: FileReviewItem.IconBadgeType,
        copies: [FileReviewItem]
    ) {
        self.id = id
        self.title = title
        self.totalSizeBytes = totalSizeBytes
        self.badgeCount = badgeCount
        self.iconType = iconType
        self.copies = copies
    }
}
