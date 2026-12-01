import ClarifyDomain
import Foundation

/// Folder trees for the Storage Map tests, under `/tmp/clarify-tests-storage-map`, which nothing reads.
nonisolated enum StorageMapFixtures {
    static let root = URL(fileURLWithPath: "/tmp/clarify-tests-storage-map")

    /// The ten sizes the layout goldens use, the largest first, then the Smaller items cluster.
    static let sizes: [Int64] = [
        278_000_000_000, 120_000_000_000, 50_000_000_000, 9_000_000_000, 3_000_000_000, 700_000_000, 80_000_000,
        5_000_000, 500,
    ]

    static func children(_ count: Int, cluster: Bool = false) -> [StorageMapNode] {
        var nodes = sizes.prefix(count).enumerated().map { index, bytes in
            StorageMapNode(
                url: root.appendingPathComponent("Folder \(index)"), isDirectory: true, sizeBytes: bytes,
                itemCount: index + 1)
        }
        if cluster {
            nodes.append(
                StorageMapNode(
                    url: root.appendingPathComponent("Smaller items"), name: "Smaller items", isDirectory: true,
                    sizeBytes: 400, itemCount: 30, isSmallerCluster: true))
        }
        return nodes
    }

    static func tree(children count: Int, cluster: Bool = false) -> StorageMapNode {
        let nodes = children(count, cluster: cluster)
        return StorageMapNode(
            url: root, name: "Storage Map Test", isDirectory: true, sizeBytes: nodes.reduce(0) { $0 + $1.sizeBytes },
            itemCount: nodes.count, children: nodes)
    }
}
