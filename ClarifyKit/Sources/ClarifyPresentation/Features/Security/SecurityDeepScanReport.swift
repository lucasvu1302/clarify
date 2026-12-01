import Foundation

/// One report of Security's background malware scan: the file it inspected and how many files it has scanned.
nonisolated struct SecurityDeepScanReport: Equatable, ProgressReport {
    var inspectedText: String
    var fileCount: Int

    /// The newer report, as the card has always shown the reports one after the other.
    func applying(_ report: SecurityDeepScanReport) -> SecurityDeepScanReport {
        report
    }
}
