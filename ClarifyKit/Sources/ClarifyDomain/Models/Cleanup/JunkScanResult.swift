import Foundation

public struct JunkScanResult: Sendable {
    public let items: [JunkItem]

    public init(items: [JunkItem]) {
        self.items = items
    }
    public var totalBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }
}
