import Foundation

/// Safety exclusion policy guarding system files, SIP paths, security tools, and user documents against accidental
/// deletion. It compares paths as APFS does, whatever their case, and takes `/var`, `/tmp` and `/etc` for the
/// `/private` folders they link to. It reads no file, so a path through another link is checked as written; the
/// removal loops also check where it leads (`RemovalGuard` in ClarifyData, ADR-CLARIFY-2026-10-29-002).
public struct SafetyExclusionPolicy: Sendable {
    public static let systemProtectedPrefixes: [String] = [
        "/System",
        "/bin",
        "/sbin",
        "/usr/bin",
        "/usr/sbin",
        "/Library/Apple",
        "/Library/SystemExtensions",
        "/private/var/db",
    ]

    /// Endpoint security and firewall software whose removal can break host protection or network connectivity.
    public static let protectedSecurityPrefixes: [String] = [
        "com.crowdstrike.",
        "com.sentinelone.",
        "at.obdev.littlesnitch",
        "com.jamfsoftware.",
        "com.sophos.",
        "com.microsoft.wdav",
    ]

    public static let userCriticalPaths: [String] = [
        "Documents",
        "Desktop",
        "Pictures",
        "Music",
        "Movies",
        "Library/Mobile Documents",  // iCloud Drive
    ]

    /// The roots `isSystemOrRootProtected` refuses as they are; the user's home, read at each call, is the other one.
    private static let rootAnchors: Set<String> = [
        "/",
        "/Users",
        "/Applications",
        "/Library",
        "/System",
        "/Volumes",
        "/private",
        "/var",
        "/tmp",
        "/usr",
        "/bin",
        "/sbin",
        "/etc",
        "/dev",
        "/cores",
    ]

    /// The folders of the home `isSystemOrRootProtected` refuses as they are, though not what is inside them.
    private static let topLevelUserFolders: [String] = userCriticalPaths + ["Downloads", "Library"]

    /// The folders at the root that link into `/private`.
    private static let privateLinks = ["/var", "/tmp", "/etc"]

    private static let receiptsPrefix = "/private/var/db/receipts/"

    /// The lists above as the checks compare them.
    private static let comparedPrefixes = systemProtectedPrefixes.map(comparable)
    private static let comparedAnchors = Set(rootAnchors.map(comparable))
    private static let comparedCriticalPaths = userCriticalPaths.map { $0.lowercased() }
    private static let comparedTopLevelFolders = topLevelUserFolders.map { $0.lowercased() }

    /// `path` as the checks compare it: lowercased, as APFS ignores case, and through `/private` when it starts at
    /// `/var`, `/tmp` or `/etc`, which link there.
    private static func comparable(_ path: String) -> String {
        let folded = path.lowercased()
        for link in privateLinks where folded == link || folded.hasPrefix(link + "/") {
            return "/private" + folded
        }
        return folded
    }

    /// The home as the checks compare it, read at each call.
    private static var comparedHome: String {
        comparable(FileManager.default.homeDirectoryForCurrentUser.standardized.path)
    }

    private static func hasProtectedPrefix(_ path: String) -> Bool {
        comparedPrefixes.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    private static func isClarifys(_ path: String) -> Bool {
        path.contains("clarify.app") || path.contains("com.lucasvu-labs.clarify")
    }

    /// Direct `.bom` or `.plist` package receipt files of third-party installers inside `/private/var/db/receipts`.
    /// Never matches the receipts directory itself, nested paths, Apple's own receipts, or Clarify's.
    public static func isAllowedThirdPartyReceipt(atPath rawPath: String) -> Bool {
        isAllowedThirdPartyReceipt(comparable(rawPath))
    }

    private static func isAllowedThirdPartyReceipt(_ path: String) -> Bool {
        guard path.hasPrefix(receiptsPrefix) else { return false }
        let name = String(path.dropFirst(receiptsPrefix.count))
        guard !name.isEmpty, !name.contains("/"), !name.hasPrefix(".") else { return false }
        guard name.hasSuffix(".bom") || name.hasSuffix(".plist") else { return false }
        return !name.hasPrefix("com.apple.") && !isClarifys(path)
    }

    public static func isProtected(url: URL) -> Bool {
        let path = comparable(url.standardized.path)

        if isAllowedThirdPartyReceipt(path) {
            return false
        }

        // 1. Check system protected root prefixes
        if hasProtectedPrefix(path) {
            return true
        }

        // 2. Check user critical documents folders
        let home = comparedHome
        for critical in comparedCriticalPaths {
            let criticalPath = home + "/" + critical
            if path == criticalPath || path.hasPrefix(criticalPath + "/") {
                return true
            }
        }

        // 3. Protect Clarify itself
        return isClarifys(path)
    }

    /// Guards system roots, top-level OS directories, top-level user directories themselves, and Clarify's own
    /// bundle when a user explicitly selects individual files or folders for Trash removal (e.g. Storage Map, File Review).
    public static func isSystemOrRootProtected(url: URL) -> Bool {
        let path = comparable(url.standardized.path)
        let home = comparedHome

        if path == home || comparedAnchors.contains(path) {
            return true
        }

        if hasProtectedPrefix(path) {
            return true
        }

        // Block trashing an entire top-level user folder itself (e.g. ~/Documents or ~/Library),
        // while allowing individual items inside them when explicitly chosen by the user.
        if comparedTopLevelFolders.contains(where: { path == home + "/" + $0 }) {
            return true
        }

        return isClarifys(path)
    }

    /// Whether an installed application bundle is protected from uninstallation or reset: part of macOS (`/System` or
    /// carrying the `SF_RESTRICTED` flag), Clarify itself, an endpoint security tool, or in the Uninstaller's list of
    /// the user's `IgnoreList`. The other lists (updates, duplicates and the rest) never keep an app from being removed.
    public static func isAppProtected(
        bundleURL: URL,
        bundleIdentifier: String?,
        isSystemRestricted: Bool = false,
        ignoreList: IgnoreList? = nil
    ) -> Bool {
        if isSystemRestricted || isSystemOrRootProtected(url: bundleURL) {
            return true
        }
        if let id = bundleIdentifier?.lowercased() {
            if id == "com.lucasvu-labs.clarify"
                || protectedSecurityPrefixes.contains(where: { id.hasPrefix($0) })
            {
                return true
            }
        }
        if let ignoreList,
            ignoreList.contains(bundleURL.standardized.path, category: IgnoreCategory.uninstaller.rawValue)
        {
            return true
        }
        return false
    }
}
