import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyData

/// Storage Map reads a volume's own name and capacity, and has none when it cannot read them
/// (SPEC-CLARIFY-2026-10-29-028, R4; ADR-CLARIFY-2026-10-29-004).
@Suite("Storage Map volume")
struct StorageMapVolumeTests {
    /// A path whose volume cannot be read gives no figures, never 500 GB or a name made up for it (R4.a).
    @Test func anUnreadableVolumeHasNoFigures() {
        let missing = URL(fileURLWithPath: "/private/tmp/clarify-tests-\(UUID().uuidString)/nowhere")

        #expect(StorageMapScanner.queryVolumeMetrics(at: missing) == nil)
    }

    /// A temporary folder's volume gives that volume's own name and total, as the system reports them (R4.b).
    @Test func aVolumeGivesItsOwnNameAndTotal() throws {
        let folder = try TemporaryFolder()
        let values = try folder.url.resourceValues(forKeys: [.volumeNameKey, .volumeTotalCapacityKey])
        let total = try #require(values.volumeTotalCapacity)

        let metrics = try #require(StorageMapScanner.queryVolumeMetrics(at: folder.url))

        #expect(metrics.volumeName == values.volumeName)
        #expect(metrics.totalBytes == Int64(total))
        #expect(metrics.usedBytes + metrics.freeBytes == metrics.totalBytes)
    }
}
