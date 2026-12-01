import Foundation

/// Where a Storage Map scan is: the folder it reads, how far along it is and how many items it has counted.
nonisolated struct StorageMapScanProgress: Equatable, ProgressReport {
    var path: String
    var progress: Double
    var count: Int

    /// The progress after `report`, as the screen has always shown each report: its path and its count, and the
    /// furthest progress so far.
    func applying(_ report: StorageMapScanProgress) -> StorageMapScanProgress {
        StorageMapScanProgress(path: report.path, progress: max(progress, report.progress), count: report.count)
    }
}
