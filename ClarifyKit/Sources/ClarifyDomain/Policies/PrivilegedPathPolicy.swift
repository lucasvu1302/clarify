import Foundation

/// What Clarify's privileged helper may stage for the Trash, unload or toggle. Both ClarifyData and ClarifyHelper
/// check every path against these rules, resolving only the parent folder so symbolic links stay symbolic links. The
/// rules read no disk: the callers resolve the parent folder and pass what they found (ADR-CLARIFY-2026-10-29-002).
public enum PrivilegedPathPolicy {
    /// System-wide folders whose third-party entries ClarifyHelper may stage for the Trash; never the folders themselves.
    public static let removableTrees = [
        "/Library/Application Support",
        "/Library/Audio/Plug-Ins",
        "/Library/Caches",
        "/Library/Logs",
        "/Library/LaunchAgents",
        "/Library/LaunchDaemons",
        "/Library/PreferencePanes",
        "/Library/Preferences",
        "/Library/PrivilegedHelperTools",
        "/Library/QuickLook",
        "/Library/Screen Savers",
        "/Library/ScriptingAdditions",
        "/Library/Spotlight",
        "/Users/Shared/Library/Application Support",
        "/Users/Shared/Library/Caches",
    ]

    /// System subtrees inside `removableTrees` that are never staged.
    private static let protectedSubtrees = [
        "/Library/Application Support/Apple",
        "/Library/Application Support/CrashReporter",
        "/Library/Application Support/com.apple.TCC",
        "/Library/Preferences/SystemConfiguration",
        "/Library/Preferences/OpenDirectory",
        "/Library/Preferences/DirectoryService",
        "/Library/Preferences/Audio",
        "/Library/Preferences/Logging",
        "/Library/Preferences/Security",
        "/Library/Preferences/.GlobalPreferences.plist",
    ]

    /// System category directories inside `removableTrees` whose children may be staged, but never the directories themselves.
    private static let nonRemovableCategoryDirectories = [
        "/Library/Logs/DiagnosticReports",
        "/Library/Audio/Plug-Ins/HAL",
        "/Library/Audio/Plug-Ins/Components",
        "/Library/Audio/Plug-Ins/VST",
        "/Library/Audio/Plug-Ins/VST3",
        "/Library/Audio/Plug-Ins/MAS",
        "/Library/Audio/Plug-Ins/Digidesign",
        "/Library/Application Support/Avid",
        "/Library/Application Support/Avid/Audio/Plug-Ins",
    ]

    /// The folders of launchd jobs and the tools they run, whose entries are also checked against `protectedJobPrefixes`.
    private static let launchdTrees = [
        "/Library/LaunchAgents",
        "/Library/LaunchDaemons",
        "/Library/PrivilegedHelperTools",
    ]

    /// Prefixes that no path component or launchd label may start with.
    private static let protectedPrefixes: [String] =
        ["com.apple.", "Apple", "com.lucasvu-labs.clarify"] + SafetyExclusionPolicy.protectedSecurityPrefixes

    /// Launchd labels and plist names of endpoint security, device management, VPN and firewall jobs, beyond
    /// `SafetyExclusionPolicy.protectedSecurityPrefixes`: Clarify never stops, switches off or removes these jobs, as
    /// doing so can leave the Mac unprotected, unmanaged or offline. They apply to launchd jobs only, not to apps.
    public static let protectedJobPrefixes = [
        "com.microsoft.fresno",
        "com.microsoft.dlp",
        "com.jamf.",
        "io.kandji.",
        "com.paloaltonetworks.",
        "com.zscaler.",
        "com.cisco.anyconnect",
        "com.cisco.secureclient",
        "com.opendns.",
        "com.malwarebytes.",
        "com.objective-see.",
        "com.google.santa",
        "com.northpolesec.",
    ]

    /// An entry to stage: its parent folder with symbolic links resolved, and its own final name untouched.
    public struct Target: Equatable, Sendable {
        public let folder: String
        public let name: String

        public init(folder: String, name: String) {
            self.folder = folder
            self.name = name
        }

        public var path: String { folder == "/" ? "/" + name : folder + "/" + name }
    }

    /// Splits an absolute path into its parent folder, as `resolvingFolder` resolves it, and its unexpanded last
    /// component. Returns `nil` when the path is relative, holds `.`, `..` or a NUL character, or `resolvingFolder`
    /// finds no parent folder.
    public static func target(ofPath path: String, resolvingFolder: (String) -> String?) -> Target? {
        guard path.hasPrefix("/"), !path.contains("\u{0}") else { return nil }
        let rawSegments = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard !rawSegments.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        var components = path.split(separator: "/").map(String.init)
        guard let name = components.popLast(), !name.isEmpty else { return nil }
        let parentPath = "/" + components.joined(separator: "/")
        guard let folder = resolvingFolder(parentPath) else { return nil }
        return Target(folder: folder, name: name)
    }

    /// `text` as the file system compares names: canonically decomposed and case folded, so `ſ` reads as `s`, `ﬆ` as
    /// `st` and `É` as `é`, the way APFS finds the same entry for each.
    public static func folded(_ text: String) -> String {
        text.decomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive], locale: nil)
            .precomposedStringWithCanonicalMapping
    }

    /// Checks whether a path whose parent folder is already resolved may be staged into `/private/var/tmp` for the Trash.
    public static func allowsStaging(
        ofResolvedPath path: String,
        allowSymlink: Bool = false,
        isSymbolicLink: Bool = false,
        isRestrictedApp: Bool = false
    ) -> Bool {
        guard !isRestrictedApp, !path.contains("\u{0}") else { return false }
        let canonical = canonicalizePrivateAliases(path)
        let folded = folded(canonical)
        let components = folded.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        guard folded.hasPrefix("/"),
            !components.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
        else { return false }

        guard !SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: canonical)) else { return false }

        if components.contains(where: { component in
            protectedPrefixes.contains { component.hasPrefix(Self.folded($0)) }
        }) {
            return false
        }

        // 1. Direct third-party installer receipt (.bom or .plist) in /private/var/db/receipts.
        if folded.hasPrefix("/private/var/db/receipts/") {
            guard !isSymbolicLink else { return false }
            return SafetyExclusionPolicy.isAllowedThirdPartyReceipt(atPath: canonical)
        }

        // 2. Direct symbolic link to an app's CLI tool in /usr/local/bin.
        if folded.hasPrefix("/usr/local/bin/") {
            let rest = folded.dropFirst("/usr/local/bin/".count)
            guard !rest.isEmpty, !rest.contains("/"), allowSymlink, isSymbolicLink else { return false }
            return true
        }

        // 3. Top-level third-party app bundle in /Applications.
        if folded.hasPrefix("/applications/") {
            let rest = folded.dropFirst("/applications/".count)
            guard !rest.contains("/"), rest.hasSuffix(".app"), !isSymbolicLink else { return false }
            return true
        }

        // 4. Third-party entries inside allowed system/shared Library trees.
        guard removableTrees.contains(where: { folded.hasPrefix(Self.folded($0) + "/") }) else {
            return false
        }
        if protectedSubtrees.contains(where: {
            let subtree = Self.folded($0)
            return folded == subtree || folded.hasPrefix(subtree + "/")
        }) {
            return false
        }
        let trimmedFolded = folded.hasSuffix("/") ? String(folded.dropLast()) : folded
        if nonRemovableCategoryDirectories.contains(where: { Self.folded($0) == trimmedFolded }) {
            return false
        }
        // 5. Launchd jobs and their tools: never a security, management or VPN job's.
        for tree in launchdTrees.map(Self.folded) where folded.hasPrefix(tree + "/") {
            let entry = folded.dropFirst(tree.count + 1).split(separator: "/").first.map(String.init) ?? ""
            if isProtectedJobName(entry) {
                return false
            }
        }
        return true
    }

    /// Only direct `.plist` files inside `/Library/LaunchDaemons` for jobs that are neither Apple's nor protected.
    public static func allowsBootout(ofResolvedPath path: String) -> Bool {
        let canonical = canonicalizePrivateAliases(path)
        let folded = folded(canonical)
        let prefix = "/library/launchdaemons/"
        guard folded.hasPrefix(prefix), folded.hasSuffix(".plist") else { return false }
        guard !folded.dropFirst(prefix.count).contains("/") else { return false }
        return allowsStaging(ofResolvedPath: canonical)
    }

    /// A launchd label the helper may enable or disable in the `system` domain: a strict grammar, as the label may
    /// reach a shell, and neither a protected name nor a protected job's.
    public static func allowsToggling(label: String) -> Bool {
        guard (3...255).contains(label.count),
            label.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil
        else { return false }
        return !isProtectedJobName(label)
    }

    /// Whether Clarify may switch the startup item with `label` on or off in `domain`. The user's own agents may carry
    /// any label launchd takes (`homebrew.mxcl.postgresql@16`), whatever it starts with: they are the user's to
    /// manage, and a name can be chosen to look like Apple's. Agents installed for all users keep the protected names
    /// and jobs; the helper's daemons keep its strict grammar too (`allowsToggling(label:)`).
    public static func allowsTogglingStartupItem(label: String, domain: StartupDomain) -> Bool {
        let wellFormed =
            !label.isEmpty && label.count <= 255 && !label.contains("/")
            && !label.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
        switch domain {
        case .loginItem: return false
        case .userAgent: return wellFormed
        case .systemAgent: return wellFormed && !isProtectedJobName(label)
        case .systemDaemon: return wellFormed && allowsToggling(label: label)
        }
    }

    /// Whether `name` (a bundle identifier, launchd label or final path component) starts with a protected OS, Clarify or security prefix.
    public static func isProtectedName(_ name: String) -> Bool {
        let folded = folded(name)
        return protectedPrefixes.contains { folded.hasPrefix(Self.folded($0)) }
    }

    /// Whether `name` (a launchd label or the name of a job's plist or tool) is a protected name or a protected job's.
    public static func isProtectedJobName(_ name: String) -> Bool {
        let folded = folded(name)
        return isProtectedName(name) || protectedJobPrefixes.contains { folded.hasPrefix(Self.folded($0)) }
    }

    private static func canonicalizePrivateAliases(_ path: String) -> String {
        if path.lowercased().hasPrefix("/var/") {
            return "/private" + path
        }
        if path.lowercased().hasPrefix("/tmp/") {
            return "/private" + path
        }
        return path
    }
}
