import Foundation

/// One of the Recent Items lists macOS keeps, which Protection can clear.
public enum RecentItemsList: Sendable, Equatable, CaseIterable {
    case applications
    case documents
    case servers
}
