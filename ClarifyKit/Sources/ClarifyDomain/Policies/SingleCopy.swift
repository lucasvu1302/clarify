import Foundation

/// A live copy of Clarify and when its kernel process started.
public struct RunningCopy: Equatable, Sendable {
    public let processID: Int32
    public let started: Date

    public init(processID: Int32, started: Date) {
        self.processID = processID
        self.started = started
    }
}

/// Whether the newly launched copy stays running or hands activation over to an earlier copy.
public enum LaunchDecision: Equatable, Sendable {
    case run
    case handOver(to: Int32)
}

/// Keeps Clarify to a single running copy by kernel start time (`ADR-WS-2026-10-23-001`).
public enum SingleCopy {
    public static func decision(for current: RunningCopy, running: [RunningCopy]) -> LaunchDecision {
        let earliest = running.filter { $0.processID != current.processID }.min(by: startsBefore)
        guard let earliest, startsBefore(earliest, current) else { return .run }
        return .handOver(to: earliest.processID)
    }

    private static func startsBefore(_ one: RunningCopy, _ other: RunningCopy) -> Bool {
        (one.started, one.processID) < (other.started, other.processID)
    }
}
