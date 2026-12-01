import Foundation

/// Outcome of enabling or disabling a launchd startup item.
public enum StartupToggleOutcome: Equatable, Sendable {
    case toggled(isEnabled: Bool)
    case refused(RemovalOutcome.Refusal)
    case passwordNotGiven
    case failed(String)
}

/// The five families of third-party macOS plug-in bundles scanned in `~/Library` and `/Library`.
public enum PluginKind: String, CaseIterable, Sendable, Codable {
    case preferencePane = "Preference Panes"
    case quickLook = "Quick Look Plug-Ins"
    case spotlight = "Spotlight Importers"
    case screenSaver = "Screen Savers"
    case audioPlugin = "Audio Plug-Ins"
}

/// One user or system-wide plug-in bundle discovered by `Performance`.
public struct PluginItem: Identifiable, Hashable, Sendable {
    public let id: UUID
    public let url: URL
    public let name: String
    public let kind: PluginKind
    public let sizeBytes: Int64
    public let isSystemWide: Bool
    public var isSelectedForRemoval: Bool

    public init(
        id: UUID = UUID(),
        url: URL,
        name: String,
        kind: PluginKind,
        sizeBytes: Int64,
        isSystemWide: Bool,
        isSelectedForRemoval: Bool = false
    ) {
        self.id = id
        self.url = url
        self.name = name
        self.kind = kind
        self.sizeBytes = sizeBytes
        self.isSystemWide = isSystemWide
        self.isSelectedForRemoval = isSelectedForRemoval
    }
}
