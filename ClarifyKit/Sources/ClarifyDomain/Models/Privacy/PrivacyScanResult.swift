import Foundation

public struct PrivacyScanResult: Sendable {
    public let items: [PrivacyItem]

    public init(items: [PrivacyItem]) {
        self.items = items
    }
    public var totalTracesCount: Int {
        items.reduce(0) { $0 + $1.itemCount }
    }
}
