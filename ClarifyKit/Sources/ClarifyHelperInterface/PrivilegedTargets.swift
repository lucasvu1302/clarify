import ClarifyDomain
import Darwin
import Foundation

extension PrivilegedPathPolicy {
    /// Splits an absolute path into its parent folder, every symbolic link in it resolved by `realpath`, and its
    /// unexpanded last component, so a link stays a link. Nil when the path is relative, holds `.`, `..` or a NUL
    /// character, or its parent folder does not exist.
    public static func resolvedTarget(ofPath path: String) -> Target? {
        target(ofPath: path, resolvingFolder: resolvedFolder)
    }

    public static func resolvedTarget(of url: URL) -> Target? {
        resolvedTarget(ofPath: url.path(percentEncoded: false))
    }

    /// `path` with every symbolic link in it resolved, as `realpath` gives it; nil when it does not exist.
    static func resolvedFolder(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
