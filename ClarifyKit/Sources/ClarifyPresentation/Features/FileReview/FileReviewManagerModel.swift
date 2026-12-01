import ClarifyDomain
import Foundation

/// What File Review shows of one scan result that stays the same until the next result, computed once as the result
/// arrives instead of on every drawing: the sizes behind the selected total, the Large Unopened Files and Downloads
/// totals, and the photos the Look-alike Photos card previews.
struct FileReviewManagerModel {
    /// Each item's bytes by its id, added up over every list the item is in, as the selected total counts them.
    let sizeByID: [UUID: Int64]
    let largeUnopenedBytes: Int64
    let largeUnopenedBytesByKind: [FileReviewKindFilter: Int64]
    let largeUnopenedBytesBySize: [FileReviewSizeFilter: Int64]
    let downloadsBytes: Int64
    /// The photo each of the Look-alike Photos card's three previews shows, or nil where it draws its placeholder.
    let similarPreviewURLs: [URL?]

    init(result: FileReviewScanResult) {
        var sizeByID: [UUID: Int64] = [:]
        for item in result.largeUnopenedItems + result.downloadItems {
            sizeByID[item.id, default: 0] += item.sizeBytes
        }
        for group in result.duplicateGroups {
            for copy in group.copies {
                sizeByID[copy.id, default: 0] += copy.sizeBytes
            }
        }
        for group in result.lookalikePhotoGroups {
            for photo in group.photos {
                sizeByID[photo.id, default: 0] += photo.sizeBytes
            }
        }
        self.sizeByID = sizeByID

        var byKind: [FileReviewKindFilter: Int64] = [:]
        var bySize: [FileReviewSizeFilter: Int64] = [:]
        for item in result.largeUnopenedItems {
            byKind[item.kindFilter, default: 0] += item.sizeBytes
            bySize[item.sizeFilter, default: 0] += item.sizeBytes
        }
        largeUnopenedBytes = result.largeUnopenedItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
        largeUnopenedBytesByKind = byKind
        largeUnopenedBytesBySize = bySize
        downloadsBytes = result.downloadItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
        similarPreviewURLs = (0..<3).map { Self.similarPreviewURL(at: $0, in: result.lookalikePhotoGroups) }
    }

    /// The bytes of the items whose ids are in `ids`.
    func selectedBytes(_ ids: Set<UUID>) -> Int64 {
        ids.reduce(Int64(0)) { $0 + (sizeByID[$1] ?? 0) }
    }

    func largeUnopenedBytes(kind: FileReviewKindFilter) -> Int64 {
        largeUnopenedBytesByKind[kind] ?? 0
    }

    func largeUnopenedBytes(size: FileReviewSizeFilter) -> Int64 {
        largeUnopenedBytesBySize[size] ?? 0
    }

    /// The prototype's choice of photo for the card's preview at `index`: the first photo of the third, second and
    /// first group, then of the group at `index`, then the photo at `index` among all of them.
    static func similarPreviewURL(at index: Int, in groups: [LookalikePhotoGroup]) -> URL? {
        let preferredOrder = [2, 1, 0]
        let mappedIndex = index < preferredOrder.count ? preferredOrder[index] : index
        if mappedIndex < groups.count, let first = groups[mappedIndex].photos.first {
            return first.url
        }
        if index < groups.count, let first = groups[index].photos.first {
            return first.url
        }
        let allPhotos = groups.flatMap(\.photos)
        guard index < allPhotos.count else { return nil }
        return allPhotos[index].url
    }
}
