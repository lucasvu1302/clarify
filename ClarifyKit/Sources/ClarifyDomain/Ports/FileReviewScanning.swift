import Foundation

/// Finds large unopened files, duplicates, look-alike photos, and application downloads for File Review and Checkup
/// by scanning visible user directories under each root.
public protocol FileReviewScanning: Sendable {
    func scanFileReview(
        in roots: [URL],
        onProgress: @Sendable @escaping (String, Double) -> Void
    ) async -> FileReviewScanResult
    /// The large unopened files and the downloads alone, which Checkup lists: no file is hashed for duplicates and no
    /// image compared, which File Review's own scan (`scanFileReview`) does.
    func scanLargeUnopenedFiles(
        in roots: [URL],
        onProgress: @Sendable @escaping (String, Double) -> Void
    ) async -> FileReviewScanResult
    /// Moves each file to the Trash and says what happened to each, in order.
    func removeItems(at urls: [URL]) async -> [RemovalOutcome]
}
