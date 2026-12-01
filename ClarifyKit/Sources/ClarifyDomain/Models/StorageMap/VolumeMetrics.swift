import Foundation

public struct VolumeMetrics: Sendable {
    public let volumeName: String
    public let totalBytes: Int64
    public let usedBytes: Int64
    public let freeBytes: Int64

    public init(volumeName: String, totalBytes: Int64, usedBytes: Int64, freeBytes: Int64) {
        self.volumeName = volumeName
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.freeBytes = freeBytes
    }
}
