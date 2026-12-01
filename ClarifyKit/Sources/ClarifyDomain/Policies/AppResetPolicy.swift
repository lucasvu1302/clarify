import Foundation

/// Selects which discovered service files belong to an Application Reset: the app's own user data (caches,
/// preferences, saved state, web data, logs, its container, and support files found by name or id). The `.app` bundle,
/// its launch items, what its installer packages put in place, installer receipts, CLI links, developer data and shared
/// group containers stay, so the app stays installed and no background service is stopped.
public enum AppResetPolicy {
    /// The kinds of file a Reset moves.
    private static let resettableKinds: Set<ServiceFileKind> = [
        .caches, .preferences, .savedState, .webData, .logs, .container, .applicationSupport,
    ]

    public static func resettableFiles(for app: InstalledAppInfo, keepPreferences: Bool) -> [ServiceFile] {
        guard !app.isSystemRestricted else { return [] }
        let candidates: [ServiceFile]
        if !app.detailedServiceFiles.isEmpty {
            candidates = app.detailedServiceFiles
        } else {
            candidates = app.serviceFiles.map { url in
                let kind: ServiceFileKind = isPreferenceLocation(url) ? .preferences : .applicationSupport
                return ServiceFile(url: url, kind: kind, size: app.fileSizes[url] ?? 0)
            }
        }

        return candidates.filter { file in
            guard resettableKinds.contains(file.kind), !file.isFromReceipt else { return false }
            // Kept preferences keep a sandboxed app's whole container too, where its preferences are.
            if keepPreferences
                && (file.kind == .preferences || file.kind == .container || isPreferenceLocation(file.url))
            {
                return false
            }
            guard file.selectedByDefault, !file.isShared else { return false }
            return isAllowedResetTarget(file.url, of: app)
        }
    }

    /// The URLs of `chosen` a Reset of `app` may move: each that is one of `resettableFiles` or lies inside one, in
    /// `chosen`'s order.
    public static func resetURLs(for app: InstalledAppInfo, chosen: [URL], keepPreferences: Bool) -> [URL] {
        let roots = resettableFiles(for: app, keepPreferences: keepPreferences).map(\.url)
        return chosen.filter { url in
            roots.contains { root in
                normalizedPath(url) == normalizedPath(root) || NestedSelection.contains(url, in: root)
            }
        }
    }

    public static func isAllowedResetTarget(_ url: URL, of app: InstalledAppInfo) -> Bool {
        guard !app.isSystemRestricted else { return false }
        let targetPath = normalizedPath(url)
        let bundlePath = normalizedPath(app.bundleURL)
        if targetPath == bundlePath || targetPath.hasPrefix(bundlePath + "/") {
            return false
        }
        if SafetyExclusionPolicy.isProtected(url: url) || SafetyExclusionPolicy.isSystemOrRootProtected(url: url) {
            return false
        }
        return true
    }

    private static func isPreferenceLocation(_ url: URL) -> Bool {
        let parent = url.standardizedFileURL.deletingLastPathComponent().lastPathComponent
        return parent == "Preferences" || parent == "ByHost"
    }

    private static func normalizedPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        return path
    }
}
