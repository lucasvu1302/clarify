import AppKit

/// The photos and app icons File Review draws for one scan result. Each is read once, on the main actor, until
/// `removeAll()` as a new result replaces this one; a photo that cannot be read is tried again the next time it is
/// drawn. A decoded photo keeps its pixels (one of 4000 × 3000 about 36 MB), so the photos are held up to
/// `photoCostLimit`, and macOS may let them go when memory runs short; a photo let go is read again when it is drawn.
final class FileReviewImageCache {
    static let photoCostLimit = 256 << 20
    static let countLimit = 256

    // Made when first used: the shell makes a new screen, and with it a cache that SwiftUI throws away, each time it
    // draws.
    private lazy var photos: NSCache<NSURL, NSImage> = {
        let photos = NSCache<NSURL, NSImage>()
        photos.totalCostLimit = Self.photoCostLimit
        photos.countLimit = Self.countLimit
        return photos
    }()
    private let icons: FileIconCache
    private let readPhoto: (URL) -> NSImage?

    init(
        readPhoto: @escaping (URL) -> NSImage? = { NSImage(contentsOf: $0) }, icons: FileIconCache = FileIconCache()
    ) {
        self.readPhoto = readPhoto
        self.icons = icons
    }

    /// The photo at `url`, or nil while it cannot be read.
    func photo(at url: URL) -> NSImage? {
        if let photo = photos.object(forKey: url as NSURL) {
            return photo
        }
        guard let photo = readPhoto(url) else { return nil }
        photos.setObject(photo, forKey: url as NSURL, cost: Self.cost(of: photo))
        return photo
    }

    /// The icon Finder shows for the file at `path`.
    func icon(forFile path: String) -> NSImage {
        icons.icon(forFile: path)
    }

    func removeAll() {
        photos.removeAllObjects()
        icons.removeAll()
    }

    /// The bytes the photo's largest bitmap takes once decoded.
    static func cost(of photo: NSImage) -> Int {
        (photo.representations.map { $0.pixelsWide * $0.pixelsHigh }.max() ?? 0) * 4
    }
}
