import AppKit

/// The icons Finder shows for files, each fetched once until `removeAll()`, as a screen's next scan replaces what it
/// shows, or until `removeIcon(forFile:)`. macOS may let them go when memory runs short; an icon let go is fetched
/// again when it is drawn.
final class FileIconCache {
    static let countLimit = 256

    // Made when first used: the shell makes each screen again, and with it a cache that SwiftUI throws away, each time
    // it draws.
    private lazy var icons: NSCache<NSString, NSImage> = {
        let icons = NSCache<NSString, NSImage>()
        icons.countLimit = Self.countLimit
        return icons
    }()
    private let fetch: (String) -> NSImage

    init(fetch: @escaping (String) -> NSImage = { NSWorkspace.shared.icon(forFile: $0) }) {
        self.fetch = fetch
    }

    /// The icon Finder shows for the file at `path`.
    func icon(forFile path: String) -> NSImage {
        if let icon = icons.object(forKey: path as NSString) {
            return icon
        }
        let icon = fetch(path)
        icons.setObject(icon, forKey: path as NSString)
        return icon
    }

    func removeAll() {
        icons.removeAllObjects()
    }

    /// Lets go of the icon of the file at `path`, so it is fetched again if the file is shown again.
    func removeIcon(forFile path: String) {
        icons.removeObject(forKey: path as NSString)
    }
}
