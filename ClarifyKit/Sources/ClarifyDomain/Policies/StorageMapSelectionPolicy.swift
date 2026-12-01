import Foundation

/// The folders Storage Map marks as protected and lets no one select: the system's folders at the root of the disk, and
/// each user's Library.
public enum StorageMapSelectionPolicy {
    /// The folders at the root that Storage Map marks as protected.
    public static let rootProtectedNames: Set<String> = [
        "Users", "private", "System", "Applications", "Library", "usr", "opt", "bin", "sbin",
    ]

    /// Whether the folder at `url`, which Storage Map shows as `name`, is protected.
    public static func isSystemProtected(url: URL, name: String) -> Bool {
        let parentPath = url.deletingLastPathComponent().path
        if parentPath == "/" && rootProtectedNames.contains(name) {
            return true
        }
        // User home ~/Library is also marked with the protected "i" badge in Clarify
        if name == "Library" && url.deletingLastPathComponent().deletingLastPathComponent().path == "/Users" {
            return true
        }
        return false
    }
}
