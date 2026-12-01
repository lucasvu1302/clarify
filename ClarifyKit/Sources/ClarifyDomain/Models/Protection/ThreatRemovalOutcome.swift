import Foundation

/// What Security's Remove did with one threat: moved its file to the Trash, left it alone and why, or failed to move
/// it.
public struct ThreatRemovalOutcome: Sendable, Equatable {
    /// Why Remove leaves a threat's file alone.
    public enum Refusal: Sendable, Equatable {
        /// The threat names no file, or its file is gone.
        case noFile
        /// The file belongs to an app in an applications folder; an app is uninstalled from Applications.
        case application
        /// The file is one people edit by hand, such as a crontab.
        case editByHand
        /// `SafetyExclusionPolicy` protects the file.
        case protectedLocation
    }

    /// Why moving a threat's file to the Trash failed.
    public enum Failure: Sendable, Equatable {
        /// macOS did not let Clarify move it, as for a file root owns.
        case noPermission
        case other
    }

    public enum Status: Sendable, Equatable {
        case removed
        case refused(Refusal)
        case failed(Failure)
    }

    public let threatID: UUID
    public let status: Status

    public init(threatID: UUID, status: Status) {
        self.threatID = threatID
        self.status = status
    }
}
