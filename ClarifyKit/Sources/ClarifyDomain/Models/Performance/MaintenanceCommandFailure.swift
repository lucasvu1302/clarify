import Foundation

/// A maintenance command that did not succeed: it could not start, or it ended with a status other than 0. A task
/// runs all its commands, then reports the first that failed.
public struct MaintenanceCommandFailure: Error, Sendable, Equatable {
    /// The command's executable.
    public let command: String
    /// The status the command ended with; nil when it could not start.
    public let status: Int32?

    public init(command: String, status: Int32?) {
        self.command = command
        self.status = status
    }
}
