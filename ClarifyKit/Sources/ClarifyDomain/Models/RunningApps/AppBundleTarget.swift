import Foundation

/// Identifies an installed app bundle whose open processes should be checked or asked to quit.
public struct AppBundleTarget: Sendable, Equatable, Hashable {
    public let bundleID: String
    public let bundleURL: URL
    public let displayName: String

    public init(bundleID: String, bundleURL: URL, displayName: String) {
        self.bundleID = bundleID
        self.bundleURL = bundleURL
        self.displayName = displayName
    }
}
