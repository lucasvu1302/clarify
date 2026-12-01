import Foundation

/// Matches open macOS processes to an installed application bundle, including helper executables inside the bundle
/// and Gatekeeper AppTranslocation copies, without matching unrelated apps sharing a vendor prefix or another copy of
/// the same app installed elsewhere.
public enum AppProcessMatch {
    /// Whether a process belongs to `target`, as Purgr matched it:
    /// - its bundle or executable is the target's bundle or lies inside it;
    /// - or it carries the target's bundle id and runs with no bundle, from a translocated copy, or from a bundle that
    ///   is gone (`bundleExists`): another copy that still exists elsewhere under the same id is another app;
    /// - or, giving no bundle id, it runs from a translocated copy of a bundle of the target's file name.
    public static func belongs(
        processBundleID: String?,
        processBundleURL: URL?,
        executableURL: URL?,
        to target: AppBundleTarget,
        bundleExists: (URL) -> Bool = { _ in true }
    ) -> Bool {
        let targetPath = normalizedPath(target.bundleURL)
        for candidate in [processBundleURL, executableURL].compactMap({ $0 }) {
            let path = normalizedPath(candidate)
            if path == targetPath || path.hasPrefix(targetPath + "/") {
                return true
            }
        }

        if let processBundleID {
            guard !target.bundleID.isEmpty,
                processBundleID.caseInsensitiveCompare(target.bundleID) == .orderedSame
            else { return false }
            guard let processBundleURL else { return true }
            return isTranslocated(processBundleURL) || !bundleExists(processBundleURL)
        }

        let bundleName = target.bundleURL.standardizedFileURL.lastPathComponent.lowercased()
        guard bundleName.hasSuffix(".app"), let processBundleURL, isTranslocated(processBundleURL) else {
            return false
        }
        return normalizedPath(processBundleURL).lowercased().hasSuffix("/" + bundleName)
    }

    /// Whether `url` lies in a copy Gatekeeper translocated the app to.
    public static func isTranslocated(_ url: URL) -> Bool {
        normalizedPath(url).lowercased().contains("/apptranslocation/")
    }

    /// Whether `url` lies strictly inside `target`'s bundle, as a helper inside the app does.
    public static func isInside(_ url: URL, _ target: AppBundleTarget) -> Bool {
        normalizedPath(url).hasPrefix(normalizedPath(target.bundleURL) + "/")
    }

    private static func normalizedPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }
}
