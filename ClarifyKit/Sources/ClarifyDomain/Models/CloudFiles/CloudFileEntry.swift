import Foundation

public struct CloudFileEntry: Identifiable, Sendable {
    public let id = UUID()
    public let name: String
    public let path: String
    public let provider: String
    public let sizeBytes: Int64
    public var isSelected: Bool = true

    public init(name: String, path: String, provider: String, sizeBytes: Int64, isSelected: Bool = true) {
        self.name = name
        self.path = path
        self.provider = provider
        self.sizeBytes = sizeBytes
        self.isSelected = isSelected
    }
}
