import ClarifyData
import ClarifyDomain
import Foundation
import Testing

/// A folder measured as a leaf and the same folder opened add up the same way: one entry reader serves both.
@Suite("StorageMapScanner measured and opened folders")
struct StorageMapMeasureTests {
    /// `box`: a .DS_Store, a 16 KiB file, an empty file, a link to the big file, and a file with a second hard link to
    /// it in the same folder. Sizes are what APFS allocates, in blocks of 4 KiB.
    private static func box(_ folder: TemporaryFolder, _ path: String) throws {
        try folder.file("\(path)/.DS_Store", bytes: 4_096)
        let big = try folder.file("\(path)/big.bin", bytes: 16_384)
        try folder.file("\(path)/empty.txt", bytes: 0)
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("\(path)/link"), withDestinationURL: big)
        let first = try folder.file("\(path)/hl1", bytes: 8_192)
        try FileManager.default.linkItem(at: first, to: folder.url.appendingPathComponent("\(path)/hl2"))
    }

    /// A folder below the scan's depth, and a bundle at any depth, are measured whole: every entry counts once but the
    /// hard link's second name, which adds no bytes.
    @Test func aMeasuredFolderCountsEveryEntry() async throws {
        let folder = try TemporaryFolder()
        try Self.box(folder, "root/box")
        try Self.box(folder, "root/p.bundle")

        let tree = await StorageMapScanner().buildDiskTree(
            rootURL: folder.url.appendingPathComponent("root"), maxDepth: 1
        ) { _, _, _ in }

        let box = try #require(tree.children.first { $0.name == "box" })
        let bundle = try #require(tree.children.first { $0.name == "p.bundle" })
        #expect(box.sizeBytes == 4_096 + 16_384 + 8_192)
        #expect(box.itemCount == 6)
        #expect(bundle.sizeBytes == box.sizeBytes)
        #expect(bundle.itemCount == box.itemCount)
    }

    /// The same folder opened lists its files but .DS_Store and the link, the empty file among them, and counts the
    /// hard link's bytes once.
    @Test func anOpenedFolderListsItsFiles() async throws {
        let folder = try TemporaryFolder()
        try Self.box(folder, "box")

        let children = await StorageMapScanner().loadChildren(
            for: StorageMapNode(url: folder.url.appendingPathComponent("box"), isDirectory: true))

        #expect(children.map(\.name).sorted() == ["big.bin", "empty.txt", "hl1", "hl2"])
        #expect(children.reduce(Int64(0)) { $0 + $1.sizeBytes } == 16_384 + 8_192)
    }

    /// Two names of one file in different folders count its bytes once in the root.
    @Test func aHardLinkAcrossFoldersCountsOnce() async throws {
        let folder = try TemporaryFolder()
        let first = try folder.file("root/a/x.bin", bytes: 8_192)
        try folder.file("root/b/y.bin", bytes: 4_096)
        try FileManager.default.linkItem(at: first, to: folder.url.appendingPathComponent("root/b/x-link.bin"))

        let tree = await StorageMapScanner().buildDiskTree(
            rootURL: folder.url.appendingPathComponent("root"), maxDepth: 1
        ) { _, _, _ in }

        #expect(tree.sizeBytes == 8_192 + 4_096)
    }
}
