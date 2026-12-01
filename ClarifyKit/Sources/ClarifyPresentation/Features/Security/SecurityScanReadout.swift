import ClarifyDomain
import Foundation

/// What Security's scan shows while it runs: the path the persistence scan reached, the deep scan's last file, and how
/// many files the deep scan has read. A screen starts empty and a new scan starts from `empty`
/// (ADR-CLARIFY-2026-10-29-004).
struct SecurityScanReadout: Equatable {
    var scanPath = ""
    var inspected = ""
    var filesScanned: Int?

    static let empty = SecurityScanReadout()

    /// The malware card's files line: the count the deep scan reported, "—" while it runs without one yet, and nothing
    /// once it ended or stopped without one.
    func filesScannedLine(running: Bool) -> String? {
        if let filesScanned { return SecurityScreen.scannedFilesText(filesScanned) }
        return running ? "—" : nil
    }
}
