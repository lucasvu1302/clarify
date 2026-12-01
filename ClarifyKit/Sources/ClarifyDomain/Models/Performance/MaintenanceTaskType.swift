import Foundation

/// Upkeep's maintenance tasks, each one a command this Mac has: macOS 26 has no `purge` and no `periodic`, so the
/// tasks that ran them are gone (spec 30-005, R2.c).
public enum MaintenanceTaskType: String, Sendable, CaseIterable, Identifiable {
    case flushDNS = "Flush DNS Cache"
    case rebuildSpotlight = "Reindex Spotlight"
    case vacuumMailDatabase = "Compact Mail Index"

    public var id: String { rawValue }

    /// Whether only an administrator may run the task's commands (spec 30-014, R1).
    public var needsAdministrator: Bool {
        switch self {
        case .flushDNS, .rebuildSpotlight: true
        case .vacuumMailDatabase: false
        }
    }

    public var icon: String {
        switch self {
        case .flushDNS: return "network"
        case .rebuildSpotlight: return "magnifyingglass.circle.fill"
        case .vacuumMailDatabase: return "envelope.badge.shield.half.filled"
        }
    }

    /// What the task's command does, and nothing it may bring about (spec 30-005, R2), and whether it runs as the
    /// administrator (spec 30-014, R1.e).
    public var subtitle: String {
        switch self {
        case .flushDNS:
            return "Asks dscacheutil and mDNSResponder to empty the DNS cache, as the administrator."
        case .rebuildSpotlight:
            return
                "Erases the startup disk's Spotlight index with mdutil, as the administrator; Spotlight builds it again."
        case .vacuumMailDatabase:
            return "Compacts Mail's message index with SQLite's VACUUM."
        }
    }
}
