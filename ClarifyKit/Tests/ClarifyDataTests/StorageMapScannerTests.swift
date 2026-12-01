import ClarifyData
import ClarifyDomain
import Foundation
import Testing

@Suite("StorageMapScanner real disk tree and lazy drill-down")
struct StorageMapScannerTests {
    @Test("Builds real disk tree without artificial byte inflation and supports lazy drill-down")
    func buildsRealTreeAndLoadsDeepChildrenLazily() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("clarify-storage-map-\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Create a deep nested directory structure: level1/level2/level3/level4/deep.bin
        let level1 = tempRoot.appendingPathComponent("private", isDirectory: true)
        let level2 = level1.appendingPathComponent("tmp", isDirectory: true)
        let level3 = level2.appendingPathComponent("cache-session", isDirectory: true)
        let level4 = level3.appendingPathComponent("payloads", isDirectory: true)
        try fm.createDirectory(at: level4, withIntermediateDirectories: true)

        let deepFile = level4.appendingPathComponent("artifact.bin")
        let payload = Data(repeating: 0xAB, count: 16_384)
        try payload.write(to: deepFile)

        let scanner = StorageMapScanner()
        // Scan with maxDepth = 1 so `private` is scanned at depth 1 and its children (`tmp`) are not pre-expanded
        let tree = await scanner.buildDiskTree(rootURL: tempRoot, maxDepth: 1) { _, _, _ in }

        #expect(tree.sizeBytes >= 16_384)
        #expect(tree.sizeBytes < 10_000_000)  // Never inflated to 37.7 GB / 278 GB / 402 GB

        let privateNode = try #require(tree.children.first { $0.name == "private" })
        #expect(privateNode.isDirectory)
        #expect(privateNode.children.isEmpty)

        // Lazily drill down into `private` -> `tmp` -> `cache-session` -> `payloads`
        let privateChildren = await scanner.loadChildren(for: privateNode)
        let tmpNode = try #require(privateChildren.first { $0.name == "tmp" })
        #expect(tmpNode.isDirectory)

        let tmpChildren = await scanner.loadChildren(for: tmpNode)
        let sessionNode = try #require(tmpChildren.first { $0.name == "cache-session" })
        #expect(sessionNode.isDirectory)

        let sessionChildren = await scanner.loadChildren(for: sessionNode)
        let payloadsNode = try #require(sessionChildren.first { $0.name == "payloads" })
        #expect(payloadsNode.isDirectory)

        let payloadChildren = await scanner.loadChildren(for: payloadsNode)
        let artifactNode = try #require(payloadChildren.first { $0.name == "artifact.bin" })
        #expect(!artifactNode.isDirectory)
        #expect(artifactNode.sizeBytes >= 16_384)
    }

    @Test("Groups more than 10 children into a drillable Smaller items cluster")
    func groupsTailChildrenIntoSmallerItemsCluster() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("clarify-storage-map-cluster-\(UUID().uuidString)")
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        for idx in 1...14 {
            let fileURL = tempRoot.appendingPathComponent(String(format: "file-%02d.dat", idx))
            let data = Data(repeating: UInt8(idx), count: idx * 4_096)
            try data.write(to: fileURL)
        }

        let scanner = StorageMapScanner()
        let tree = await scanner.buildDiskTree(rootURL: tempRoot, maxDepth: 2) { _, _, _ in }

        #expect(tree.children.count == 10)
        let smallerCluster = try #require(tree.children.last)
        #expect(smallerCluster.isSmallerCluster)
        #expect(smallerCluster.name == "Smaller items")
        #expect(smallerCluster.children.count == 5)
    }

    /// A Logic project is a package: its node is one item, not a folder to open (spec 019, R5.a).
    @Test func aLogicProjectIsAPackage() async throws {
        let folder = try TemporaryFolder()
        try folder.file("Song.logicx/Alternatives/000/ProjectData", bytes: 4_096)

        let tree = await StorageMapScanner().buildDiskTree(rootURL: folder.url, maxDepth: 3) { _, _, _ in }

        let song = try #require(tree.children.first { $0.name == "Song.logicx" })
        #expect(!song.isDirectory)
        #expect(song.subtitleKind == "Package")
    }

    /// A tree built in a cancelled task reads no folder: its root has no child, where the same folder gives two (spec
    /// 014, R1.c).
    @Test func aTreeBuiltInACancelledTaskReadsNoFolder() async throws {
        let folder = try TemporaryFolder()
        try folder.file("a/one.bin", bytes: 4_096)
        try folder.file("b/two.bin", bytes: 4_096)
        let scanner = StorageMapScanner()

        let built = await scanner.buildDiskTree(rootURL: folder.url, maxDepth: 2) { _, _, _ in }
        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await scanner.buildDiskTree(rootURL: folder.url, maxDepth: 2) { _, _, _ in }
        }.value

        #expect(built.children.map(\.name).sorted() == ["a", "b"])
        #expect(cancelled.children.isEmpty)
    }

    /// A folder's children load in a cancelled task all the same, as a drill-down never stops halfway (spec 014,
    /// R2.a).
    @Test func childrenLoadInACancelledTaskAllTheSame() async throws {
        let folder = try TemporaryFolder()
        try folder.file("a/one.bin", bytes: 4_096)
        try folder.file("b/two.bin", bytes: 4_096)
        let node = StorageMapNode(url: folder.url, isDirectory: true)

        let loaded = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await StorageMapScanner().loadChildren(for: node)
        }.value

        #expect(loaded.map(\.name).sorted() == ["a", "b"])
        #expect(loaded.allSatisfy { $0.sizeBytes == 4_096 })
    }
}

/// How Storage Map groups a folder's children into "Smaller items", how its dates read, and how its progress ends, as
/// the scanner had them on 2026-10-28.
@Suite("StorageMapScanner grouping and dates")
struct StorageMapScannerGroupingTests {
    /// The grouping as the scanner had it, word for word, but for the cluster's date, which the shapes leave out.
    private static func oldGroupAndSort(_ children: [StorageMapNode], parentURL: URL) -> [StorageMapNode] {
        guard !children.isEmpty else { return [] }

        let sorted = children.sorted { lhs, rhs in
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        guard sorted.count > 10 else {
            return sorted
        }

        let head = Array(sorted.prefix(9))
        let tail = Array(sorted.dropFirst(9))
        let tailSize = tail.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let tailItems = tail.reduce(0) { $0 + max($1.itemCount, 1) }

        let smallerNode = StorageMapNode(
            url: parentURL.appendingPathComponent("Smaller items"),
            name: "Smaller items",
            isDirectory: true,
            sizeBytes: tailSize,
            itemCount: max(tailItems, tail.count),
            subtitleKind: "Grouped items",
            isSmallerCluster: true,
            children: oldGroupAndSort(tail, parentURL: parentURL)
        )
        return head + [smallerNode]
    }

    /// Each node's name, size, item count, cluster flag, path and kind, in order and nested.
    private static func shape(_ nodes: [StorageMapNode], depth: Int = 0) -> [String] {
        nodes.flatMap { node in
            [
                "\(depth)|\(node.name)|\(node.sizeBytes)|\(node.itemCount)|\(node.isSmallerCluster)|\(node.url.path)"
                    + "|\(node.subtitleKind)"
            ] + shape(node.children, depth: depth + 1)
        }
    }

    /// The nodes a grouping placed, its clusters left out.
    private static func leaves(_ nodes: [StorageMapNode]) -> [StorageMapNode] {
        nodes.flatMap { $0.isSmallerCluster ? leaves($0.children) : [$0] }
    }

    /// How many "Smaller items" levels hang under `nodes`.
    private static func clusterLevels(_ nodes: [StorageMapNode]) -> Int {
        guard let last = nodes.last, last.isSmallerCluster else { return 0 }
        return 1 + clusterLevels(last.children)
    }

    /// A folder of `count` files is grouped as it was: by size, ties by name, nine a level and the rest in a cluster,
    /// whose size and item count are those of what it holds. `tied` gives every file the same size.
    @Test(
        arguments: [(0, 0, 0), (1, 1, 0), (10, 10, 0), (11, 10, 1), (19, 10, 1), (20, 10, 2), (100, 10, 10)],
        [
            false, true,
        ])
    func aFoldersChildrenAreGroupedAsTheyWere(expected: (count: Int, topLevel: Int, clusters: Int), tied: Bool)
        async throws
    {
        let folder = try TemporaryFolder()
        for index in 0..<expected.count {
            try folder.file(String(format: "f-%03d.dat", index), bytes: tied ? 4_096 : (expected.count - index) * 4_096)
        }
        let tree = await StorageMapScanner().buildDiskTree(rootURL: folder.url, maxDepth: 1) { _, _, _ in }

        #expect(Self.leaves(tree.children).count == expected.count)
        #expect(tree.children.count == expected.topLevel)
        #expect(Self.clusterLevels(tree.children) == expected.clusters)
        #expect(
            Self.shape(tree.children)
                == Self.shape(Self.oldGroupAndSort(Self.leaves(tree.children), parentURL: folder.url)))
    }

    /// A file, a folder and a bundle show their modification time in the same pattern, whether the tree is built or a
    /// folder is opened.
    @Test func theDatesReadAsBefore() async throws {
        let folder = try TemporaryFolder()
        try folder.file("a.dat", bytes: 4_096)
        try folder.file("d/inner.dat", bytes: 4_096)
        try folder.file("p.bundle/Contents/inner.dat", bytes: 4_096)
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        for name in ["a.dat", "d", "p.bundle"] {
            try FileManager.default.setAttributes(
                [.modificationDate: modified], ofItemAtPath: folder.url.appendingPathComponent(name).path)
        }
        let reference = DateFormatter()
        reference.dateFormat = String(localized: "MMM d, yyyy 'at' HH:mm", comment: "Date pattern")
        let expected = reference.string(from: modified)

        let tree = await StorageMapScanner().buildDiskTree(rootURL: folder.url, maxDepth: 1) { _, _, _ in }
        let opened = await StorageMapScanner().loadChildren(for: StorageMapNode(url: folder.url, isDirectory: true))
        for nodes in [tree.children, opened] {
            let dates = ["a.dat", "d", "p.bundle"].map { name in nodes.first { $0.name == name }?.modifiedDateString }
            #expect(dates == [expected, expected, expected])
        }
    }

    /// The scan reports its end once, last, at 1.0.
    @Test func theScanEndsWithOneReportOfItsEnd() async throws {
        let folder = try TemporaryFolder()
        for index in 0..<30 {
            try folder.file("dir-\(index % 3)/f-\(index).dat", bytes: 4_096)
        }
        let reports = ProgressReports()
        _ = await StorageMapScanner().buildDiskTree(rootURL: folder.url, maxDepth: 2) { _, progress, _ in
            reports.append(progress)
        }
        #expect(reports.values.filter { $0 == 1.0 }.count == 1)
        #expect(reports.values.last == 1.0)
    }
}

/// The progress values a scan reported, from whichever thread.
private final class ProgressReports: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [Double] = []

    var values: [Double] { lock.withLock { recorded } }

    func append(_ value: Double) {
        lock.withLock { recorded.append(value) }
    }
}
