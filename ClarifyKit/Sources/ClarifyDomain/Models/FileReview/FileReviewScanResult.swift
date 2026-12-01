import Foundation

public struct FileReviewScanResult: Sendable {
    public var largeUnopenedItems: [FileReviewItem]
    public var duplicateGroups: [DuplicateGroup]
    public var lookalikePhotoGroups: [LookalikePhotoGroup]
    public var downloadItems: [FileReviewItem]
    public var totalSortableFilesCount: Int?

    public init(
        largeUnopenedItems: [FileReviewItem],
        duplicateGroups: [DuplicateGroup],
        lookalikePhotoGroups: [LookalikePhotoGroup],
        downloadItems: [FileReviewItem],
        totalSortableFilesCount: Int? = nil
    ) {
        self.largeUnopenedItems = largeUnopenedItems
        self.duplicateGroups = duplicateGroups
        self.lookalikePhotoGroups = lookalikePhotoGroups
        self.downloadItems = downloadItems
        self.totalSortableFilesCount = totalSortableFilesCount
    }

    public var totalSortableFileCount: Int {
        if let totalSortableFilesCount {
            return totalSortableFilesCount
        }
        let dupCount = duplicateGroups.reduce(0) { $0 + $1.badgeCount }
        let simCount = lookalikePhotoGroups.reduce(0) { $0 + $1.photos.count }
        return dupCount + simCount + largeUnopenedItems.count + downloadItems.count
    }

    public var newDuplicateCount: Int {
        duplicateGroups.reduce(0) { $0 + $1.badgeCount }
    }

    public var newDuplicateBytes: Int64 {
        duplicateGroups.reduce(Int64(0)) { $0 + $1.totalSizeBytes }
    }

    public var lookalikePhotoCount: Int {
        lookalikePhotoGroups.reduce(0) { $0 + $1.photos.count }
    }

    public var lookalikePhotoBytes: Int64 {
        lookalikePhotoGroups.reduce(Int64(0)) { $0 + $1.totalSizeBytes }
    }

    public var largeUnopenedBytes: Int64 {
        largeUnopenedItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    public var downloadsBytes: Int64 {
        downloadItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    public var largeUnopenedFiles: [FileReviewItem] {
        largeUnopenedItems + downloadItems
    }

    public var totalBytes: Int64 {
        largeUnopenedBytes + downloadsBytes + lookalikePhotoBytes + newDuplicateBytes
    }
}
