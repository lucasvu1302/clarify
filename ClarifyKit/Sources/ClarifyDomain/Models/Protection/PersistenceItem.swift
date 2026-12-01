import Foundation

public struct PersistenceItem: Sendable, Identifiable {
    public let id = UUID()
    public let name: String
    public let location: Location
    public let executablePath: String?
    public let isSuspicious: Bool
    public let reason: String
    /// The file Security's Remove moves to the Trash for this threat, such as a launch agent's plist rather than its
    /// program; `executablePath` unless the scan named another.
    public let removalPath: String?

    public init(
        name: String,
        location: Location,
        executablePath: String?,
        isSuspicious: Bool,
        reason: String,
        removalPath: String? = nil
    ) {
        self.name = name
        self.location = location
        self.executablePath = executablePath
        self.isSuspicious = isSuspicious
        self.reason = reason
        self.removalPath = removalPath ?? executablePath
    }

    public var path: URL {
        URL(fileURLWithPath: executablePath ?? "/Library/LaunchAgents/\(name).plist")
    }

    public enum Location: String, Sendable, CaseIterable {
        case userLaunchAgent = "~/Library/LaunchAgents"
        case systemLaunchAgent = "/Library/LaunchAgents"
        case systemLaunchDaemon = "/Library/LaunchDaemons"
        case loginItem = "Login Items"
    }
}
