import Darwin
import Foundation
import Testing

@testable import ClarifyData

/// `DirectoryMetrics` adds sizes up as the Junk and Applications scanners did, each with its own rules: the scanners'
/// old functions, copied below, are the references.
@Suite("DirectoryMetrics")
struct DirectoryMetricsTests {
    /// JunkScanner.calculateTreeMetrics on 2026-10-28, word for word.
    private static func junkReference(
        url: URL,
        maxFiles: Int,
        useLogicalSize: Bool = false
    ) -> (bytes: Int64, count: Int) {
        let fileManager = FileManager.default
        if let vals = try? url.resourceValues(forKeys: [
            .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
        ]) {
            if vals.isSymbolicLink == true {
                return (0, 0)
            }
            if vals.isDirectory == false {
                let bytes: Int64
                if useLogicalSize {
                    bytes = Int64(vals.fileSize ?? vals.totalFileAllocatedSize ?? 0)
                } else {
                    bytes = Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? vals.fileSize ?? 0)
                }
                return (bytes, 1)
            }
        }
        guard
            let enumerator = fileManager.enumerator(
                at: url,
                includingPropertiesForKeys: [
                    .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
                    .fileSizeKey,
                ],
                options: []
            )
        else { return (0, 0) }

        var total: Int64 = 0
        var count = 0
        while let itemURL = enumerator.nextObject() as? URL {
            if let values = try? itemURL.resourceValues(forKeys: [
                .isDirectoryKey, .isSymbolicLinkKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
            ]) {
                // Never call enumerator.skipDescendants() on a symlink: FileManager.DirectoryEnumerator
                // does not follow symlinks by default, and calling skipDescendants() on a leaf symlink
                // aborts enumeration of the remaining sibling entries in the current directory.
                if values.isSymbolicLink == true {
                    continue
                }
                if values.isDirectory != true {
                    if useLogicalSize {
                        total += Int64(values.fileSize ?? values.totalFileAllocatedSize ?? 0)
                    } else {
                        total += Int64(
                            values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0)
                    }
                    count += 1
                }
            }
            if count >= maxFiles { break }
        }
        return (total, max(count, 1))
    }

    /// A folder with files, a nested empty folder, links to a file and to a folder outside it, a FIFO, a sparse file and
    /// a folder of 30 files; the roots to measure, a file, a link, an empty folder and a missing path among them.
    private static func roots(in folder: TemporaryFolder) throws -> [URL] {
        try folder.file("a/1.bin", bytes: 10_000)
        try folder.file("a/b/2.bin", bytes: 5_000)
        try FileManager.default.createDirectory(
            at: folder.url.appendingPathComponent("a/b/c"), withIntermediateDirectories: true)
        let big = try folder.file("outside/big.bin", bytes: 1_000_000)
        for name in ["x", "y", "z"] {
            try folder.file("outside/three/\(name)", bytes: 1_000)
        }
        for (name, target) in [("a/link", big), ("a/0link", big), ("a/dirlink", big.deletingLastPathComponent())] {
            try FileManager.default.createSymbolicLink(
                at: folder.url.appendingPathComponent(name), withDestinationURL: target)
        }
        try FileManager.default.createSymbolicLink(
            at: folder.url.appendingPathComponent("a/dirlink3"),
            withDestinationURL: folder.url.appendingPathComponent("outside/three"))
        #expect(mkfifo(folder.url.appendingPathComponent("a/fifo").path, 0o644) == 0)
        try folder.sparseFile("a/sparse.bin", bytes: 1_000_000)
        for index in 0..<30 {
            try folder.file(String(format: "a/many/f%02d", index), bytes: 100)
        }
        return [
            "a", "a/1.bin", "a/link", "a/dirlink3", "a/b/c", "a/sparse.bin", "a/fifo", "a/many", "missing",
        ].map { folder.url.appendingPathComponent($0) }
    }

    /// The Junk scanner's rules, by allocated size and by length: links count nothing, a file counts itself, a folder
    /// its files, FIFOs included, until the cap; an empty folder counts one.
    @Test(arguments: [2, 10, 250_000])
    func theJunkRulesAreKept(maxFiles: Int) throws {
        let folder = try TemporaryFolder()
        for root in try Self.roots(in: folder) {
            #expect(
                DirectoryMetrics.measure(root, maxFiles: maxFiles) == Self.junkReference(url: root, maxFiles: maxFiles),
                "\(root.lastPathComponent)")
            #expect(
                DirectoryMetrics.measure(root, maxFiles: maxFiles, size: .logical)
                    == Self.junkReference(url: root, maxFiles: maxFiles, useLogicalSize: true),
                "\(root.lastPathComponent)")
        }
    }

    /// The tree's numbers themselves, so the references cannot both be wrong: the files in it by allocated size and by
    /// length, links and folders left out.
    @Test func theTreesNumbers() throws {
        let folder = try TemporaryFolder()
        let roots = try Self.roots(in: folder)
        let tree = roots[0]
        // 12,288 + 8,192 + 30 × 4,096: the FIFO and the sparse file take no space.
        let allocated: (bytes: Int64, count: Int) = (143_360, 34)
        // 10,000 + 5,000 + 1,000,000 + 30 × 100.
        let logical: (bytes: Int64, count: Int) = (1_018_000, 34)
        let none: (bytes: Int64, count: Int) = (0, 0)
        let empty: (bytes: Int64, count: Int) = (0, 1)
        #expect(Self.junkReference(url: tree, maxFiles: 250_000) == allocated)
        #expect(DirectoryMetrics.measure(tree, maxFiles: 250_000) == allocated)
        #expect(DirectoryMetrics.measure(tree, maxFiles: 250_000, size: .logical) == logical)
        #expect(DirectoryMetrics.measure(roots[2], maxFiles: 250_000) == none)
        #expect(DirectoryMetrics.measure(roots[4], maxFiles: 250_000) == empty)
    }
}
