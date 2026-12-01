import Foundation

/// Coalesces `.app` arrivals in Trash folders so dragging multiple apps at once yields one prompt,
/// and suppresses duplicate events for the same path within `memory` seconds.
public struct TrashEventDebouncer: Sendable {
    public enum Action: Equatable, Sendable {
        case ignore
        case flush(at: Date)
        case flushNow
    }

    public let quietPeriod: TimeInterval
    public let maximumWait: TimeInterval
    public let memory: TimeInterval

    private var pending: [URL] = []
    private var batchStartedAt: Date?
    private var reportedAt: [String: Date] = [:]

    public init(quietPeriod: TimeInterval = 1.2, maximumWait: TimeInterval = 3.5, memory: TimeInterval = 300) {
        self.quietPeriod = quietPeriod
        self.maximumWait = maximumWait
        self.memory = memory
    }

    public var hasPending: Bool { !pending.isEmpty }

    public mutating func receive(_ app: URL, at now: Date) -> Action {
        reportedAt = reportedAt.filter { now.timeIntervalSince($0.value) < memory }
        let key = app.standardizedFileURL.path
        guard reportedAt[key] == nil else { return .ignore }
        reportedAt[key] = now
        pending.append(app)
        let started = batchStartedAt ?? now
        batchStartedAt = started
        return now.timeIntervalSince(started) >= maximumWait
            ? .flushNow
            : .flush(at: now.addingTimeInterval(quietPeriod))
    }

    public mutating func flush() -> [URL] {
        defer {
            pending.removeAll()
            batchStartedAt = nil
        }
        return pending
    }

    public mutating func forget(_ app: URL) {
        reportedAt[app.standardizedFileURL.path] = nil
    }
}

/// Pure path helpers for Trash bundle detection.
public enum TrashAppPath {
    public static func isInTrash(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    public static func appBundle(containing eventPath: String) -> URL? {
        guard eventPath.hasPrefix("/") else { return nil }
        var url = URL(fileURLWithPath: eventPath)
        var outermost: URL?
        while url.path != "/" && !url.path.isEmpty {
            if url.pathExtension.lowercased() == "app" {
                outermost = url
            }
            url.deleteLastPathComponent()
        }
        return outermost
    }
}
