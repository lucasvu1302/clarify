import Foundation

/// A report a scan sends as it goes.
nonisolated protocol ProgressReport: Sendable {
    /// The report to show for this one and `report`, when `report` comes while this one waits to be shown. A screen
    /// that showed both in turn would have shown the same.
    func applying(_ report: Self) -> Self
}

/// A scan's reports, from whichever thread sends them, shown on the main actor at most once at a time. Reports that
/// come while one is waiting to be shown join it, so a busy main thread skips the frames in between instead of
/// falling behind; what it shows next is the same as if it had shown every report.
nonisolated final class ProgressCoalescer<Report: ProgressReport>: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: Report?
    private let show: @MainActor @Sendable (Report) -> Void

    init(show: @escaping @MainActor @Sendable (Report) -> Void) {
        self.show = show
    }

    func report(_ report: Report) {
        let isFirst: Bool = lock.withLock {
            let isFirst = pending == nil
            pending = pending.map { $0.applying(report) } ?? report
            return isFirst
        }
        if isFirst {
            Task { @MainActor in
                self.flush()
            }
        }
    }

    /// Shows the report waiting, if one is.
    @MainActor func flush() {
        let waiting: Report? = lock.withLock {
            defer { pending = nil }
            return pending
        }
        if let waiting {
            show(waiting)
        }
    }
}
