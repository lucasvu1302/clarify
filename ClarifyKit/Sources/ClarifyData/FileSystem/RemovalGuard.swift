import ClarifyDomain
import Foundation

/// The check a removal makes before it moves or evicts a file: `SafetyExclusionPolicy`'s, on the path as written and
/// on its real path, so a link cannot lead a removal into a place the policy guards. Every removal loop asks here
/// rather than of the policy itself; the scans' filters ask the policy, and resolve no link (ADR-CLARIFY-2026-10-29-002).
enum RemovalGuard {
    /// Whether `SafetyExclusionPolicy.isProtected(url:)` refuses `url` as written or where its links lead.
    static func isProtected(_ url: URL) -> Bool {
        forms(of: url).contains(where: SafetyExclusionPolicy.isProtected(url:))
    }

    /// Whether `SafetyExclusionPolicy.isSystemOrRootProtected(url:)` refuses `url` as written or where its links lead.
    static func isSystemOrRootProtected(_ url: URL) -> Bool {
        forms(of: url).contains(where: SafetyExclusionPolicy.isSystemOrRootProtected(url:))
    }

    /// `path` with its links resolved, as `realpath` gives it for the longest part of it that exists, the rest
    /// appended: `/var` becomes `/private/var`, which `resolvingSymlinksInPath()` would strip instead. Nil for a path
    /// that is not absolute.
    static func realPath(of path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        var existing = URL(fileURLWithPath: path).standardized
        var missing: [String] = []
        while existing.path != "/" {
            if let resolved = realpath(existing.path, nil) {
                defer { free(resolved) }
                let base = URL(fileURLWithPath: String(cString: resolved))
                return missing.reversed().reduce(base) { $0.appendingPathComponent($1) }.path
            }
            missing.append(existing.lastPathComponent)
            existing.deleteLastPathComponent()
        }
        return nil
    }

    /// `url`, followed by its real paths where they differ: the one `realPath(of:)` finds for the standardized path,
    /// and the one `realpath` finds for the path exactly as given, which follows a link before a `..` after it, as a
    /// move of `url` would.
    private static func forms(of url: URL) -> [URL] {
        let path = url.standardized.path
        var forms = [url]
        if let real = realPath(of: path), real != path {
            forms.append(URL(fileURLWithPath: real))
        }
        if let resolved = realpath(url.path, nil) {
            defer { free(resolved) }
            let asGiven = String(cString: resolved)
            if asGiven != path {
                forms.append(URL(fileURLWithPath: asGiven))
            }
        }
        return forms
    }
}
