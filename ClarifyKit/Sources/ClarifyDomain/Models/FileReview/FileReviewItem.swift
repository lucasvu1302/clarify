import Foundation

public struct FileReviewItem: Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let url: URL
    public let breadcrumbPath: String
    public let sizeBytes: Int64
    public let category: FileReviewCategoryKind
    public let kindFilter: FileReviewKindFilter
    public let sizeFilter: FileReviewSizeFilter
    public let lastAccessDate: Date
    public let iconType: IconBadgeType
    public let sourceProfile: String?

    public enum IconBadgeType: String, Sendable {
        case rar
        case zip
        case gz
        case dmg
        case sql
        case csv
        case video
        case app
        case image
        case genericDoc
    }

    public init(
        id: UUID = UUID(),
        name: String,
        url: URL,
        breadcrumbPath: String,
        sizeBytes: Int64,
        category: FileReviewCategoryKind,
        kindFilter: FileReviewKindFilter,
        sizeFilter: FileReviewSizeFilter,
        lastAccessDate: Date,
        iconType: IconBadgeType,
        sourceProfile: String? = nil
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.breadcrumbPath = breadcrumbPath
        self.sizeBytes = sizeBytes
        self.category = category
        self.kindFilter = kindFilter
        self.sizeFilter = sizeFilter
        self.lastAccessDate = lastAccessDate
        self.iconType = iconType
        self.sourceProfile = sourceProfile
    }
}
