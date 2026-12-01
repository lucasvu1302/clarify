import Foundation

public final class StorageMapNode: @unchecked Sendable, Identifiable {
    public let id = UUID()
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public var sizeBytes: Int64
    public var itemCount: Int
    public var subtitleKind: String
    public var modifiedDateString: String
    public var isSmallerCluster: Bool
    public var children: [StorageMapNode]

    public init(
        url: URL,
        name: String? = nil,
        isDirectory: Bool,
        sizeBytes: Int64 = 0,
        itemCount: Int = 1,
        subtitleKind: String = "Folder",
        modifiedDateString: String = "Oct 24, 2026 at 09:15",
        isSmallerCluster: Bool = false,
        children: [StorageMapNode] = []
    ) {
        self.url = url
        if let customName = name, !customName.isEmpty {
            self.name = customName
        } else if url.path == "/" {
            self.name = FileManager.default.displayName(atPath: "/")
        } else {
            self.name = url.lastPathComponent.isEmpty ? url.path : url.lastPathComponent
        }
        self.isDirectory = isDirectory
        self.sizeBytes = sizeBytes
        self.itemCount = itemCount
        self.subtitleKind = subtitleKind
        self.modifiedDateString = modifiedDateString
        self.isSmallerCluster = isSmallerCluster
        self.children = children
    }
}
