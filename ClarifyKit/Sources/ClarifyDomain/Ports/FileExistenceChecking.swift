import Foundation

/// Says whether a file exists, for screens that show an item only when its app is installed.
public protocol FileExistenceChecking: Sendable {
    func fileExists(atPath path: String) -> Bool
}
