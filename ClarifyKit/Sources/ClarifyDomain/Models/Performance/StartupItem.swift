import Foundation

/// Where a startup item lives, which decides whether changing or removing it requires administrator privileges.
public enum StartupDomain: String, CaseIterable, Sendable, Codable {
    case loginItem
    case userAgent
    case systemAgent
    case systemDaemon

    public var needsAdministrator: Bool {
        self == .systemAgent || self == .systemDaemon
    }
}

/// How a launchd job is tied to an installed app or vendor, strongest evidence first:
/// `AssociatedBundleIdentifiers` -> `Program` inside `.app` -> `SMAuthorizedClients` -> label family -> orphan check.
public enum StartupItemOwnership: Equatable, Sendable {
    case app(name: String, bundleURL: URL)
    case developer(String)
    case unidentified
    case orphan(missingProgram: URL)

    public static func == (lhs: StartupItemOwnership, rhs: StartupItemOwnership) -> Bool {
        switch (lhs, rhs) {
        case (.app(let ln, let lu), .app(let rn, let ru)):
            return ln == rn && canonicalPath(lu) == canonicalPath(ru)
        case (.developer(let lv), .developer(let rv)):
            return lv == rv
        case (.unidentified, .unidentified):
            return true
        case (.orphan(let lu), .orphan(let ru)):
            return canonicalPath(lu) == canonicalPath(ru)
        default:
            return false
        }
    }

    /// `url`'s path as written, standardized, without a trailing slash and with `/var` read as `/private/var`: a
    /// comparison never reads the disk (ADR-CLARIFY-2026-10-29-002, spec 30-006 CV13).
    private static func canonicalPath(_ url: URL) -> String {
        var path = url.standardizedFileURL.path(percentEncoded: false)
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        if path.hasPrefix("/var/") {
            path = "/private" + path
        }
        return path
    }

    public var subtitle: String? {
        switch self {
        case .app(let name, _): name
        case .developer(let vendor): vendor
        case .unidentified: nil
        case .orphan(let missing): String(localized: "Orphaned (\(missing.lastPathComponent) missing)")
        }
    }

    /// `AssociatedBundleIdentifiers` as launchd reads it: one identifier or a list of them.
    public static func associatedIdentifiers(_ value: Any?) -> [String] {
        let identifiers = (value as? [String]) ?? (value as? String).map { [$0] } ?? []
        return identifiers.filter { !$0.isEmpty }
    }

    /// The outermost `.app` bundle on an absolute path.
    public static func outermostApp(in path: String) -> String? {
        guard path.hasPrefix("/") else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard let index = parts.firstIndex(where: { $0.count > 4 && $0.lowercased().hasSuffix(".app") }) else {
            return nil
        }
        return "/" + parts[...index].joined(separator: "/")
    }

    /// Bundle identifiers named in a code-signing requirement (`SMAuthorizedClients`).
    public static func identifiers(inRequirement requirement: String) -> [String] {
        requirement.matches(of: /\bidentifier(?:\s*=\s*|\s+)(?:"([^"]+)"|([A-Za-z0-9][A-Za-z0-9.\-_]*))/).compactMap {
            match in
            (match.1 ?? match.2).map(String.init)
        }
    }

    /// The most specific installed app identifier whose family matches `label`.
    public static func app(forLabel label: String, among identifiers: [String]) -> String? {
        identifiers.filter { sameFamily(label, $0) }.max { $0.count < $1.count }
    }

    private static func sameFamily(_ candidate: String, _ identifier: String) -> Bool {
        let candidateFolded = candidate.lowercased()
        let idFolded = identifier.lowercased()
        guard candidateFolded != idFolded else { return true }
        guard candidateFolded.hasPrefix(idFolded),
            idFolded.split(separator: ".").count >= 2
        else { return false }
        let rest = candidateFolded.dropFirst(idFolded.count)
        return rest.first == "." || rest.first == "-"
    }
}

public struct StartupItem: Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let path: URL
    public let iconPath: String
    public let kind: StartupKind
    public var isSelectedForRemoval: Bool
    public let domain: StartupDomain
    public let launchdLabel: String?
    public var isEnabled: Bool
    public let ownership: StartupItemOwnership

    public init(
        id: UUID = UUID(),
        name: String,
        path: URL,
        iconPath: String,
        kind: StartupKind,
        isSelectedForRemoval: Bool = false,
        domain: StartupDomain? = nil,
        launchdLabel: String? = nil,
        isEnabled: Bool = true,
        ownership: StartupItemOwnership = .unidentified
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.iconPath = iconPath
        self.kind = kind
        self.isSelectedForRemoval = isSelectedForRemoval
        self.domain = domain ?? (kind == .loginItem ? .loginItem : .userAgent)
        self.launchdLabel = launchdLabel
        self.isEnabled = isEnabled
        self.ownership = ownership
    }

    public var canBeToggled: Bool {
        kind == .backgroundAgent && launchdLabel != nil
    }

    public enum StartupKind: String, Sendable {
        case loginItem = "Login Items"
        case backgroundAgent = "Background Items"
    }
}
