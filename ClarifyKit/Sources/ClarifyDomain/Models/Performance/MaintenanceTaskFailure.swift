import Foundation

/// Why a maintenance task did not finish, as Run's completion says it (ADR-CLARIFY-2026-10-29-004).
public enum MaintenanceTaskFailure: Error, Sendable, Equatable, CaseIterable {
    /// One of its commands could not start, or ended with a status other than 0.
    case commandFailed
    /// The administrator's password was not given, so none of its commands ran (spec 30-014, R1).
    case passwordNotGiven
    /// Mail was open, so Compact Mail Index left Mail's index alone (spec 30-014, R2).
    case mailOpen
    /// Clarify could not read Mail's folder, as when it has no Full Disk Access.
    case mailUnreadable
    /// Mail's folder holds no message index to compact.
    case noMailIndex
}
