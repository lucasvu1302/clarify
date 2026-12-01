import Foundation

public struct LookalikePhotoGroup: Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let dateLabel: String
    public let totalSizeBytes: Int64
    public let photos: [FileReviewItem]

    public init(
        id: UUID = UUID(),
        title: String,
        dateLabel: String,
        totalSizeBytes: Int64,
        photos: [FileReviewItem]
    ) {
        self.id = id
        self.title = title
        self.dateLabel = dateLabel
        self.totalSizeBytes = totalSizeBytes
        self.photos = photos
    }
}
