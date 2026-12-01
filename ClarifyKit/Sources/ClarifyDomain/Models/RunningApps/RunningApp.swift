import Foundation

/// An open app, as a step that asks apps to quit lists it.
public struct RunningApp: Sendable, Equatable, Identifiable {
    public let bundleID: String
    /// Its name, as the system shows it.
    public let name: String
    /// Its bundle's path, for its icon; nil when the system gives none.
    public let path: String?

    public var id: String { bundleID }

    public init(bundleID: String, name: String, path: String?) {
        self.bundleID = bundleID
        self.name = name
        self.path = path
    }
}
