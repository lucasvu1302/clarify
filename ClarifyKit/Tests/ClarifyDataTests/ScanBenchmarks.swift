import ClarifyDomain
import CoreGraphics
import Darwin
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import ClarifyData

/// Whether `CLARIFY_BENCH=1` asks for the benchmarks.
private let benchmarksEnabled = ProcessInfo.processInfo.environment["CLARIFY_BENCH"] == "1"

/// Times the scanners on a fixed tree in the temporary directory and checks that what they return does not change,
/// for the refactor's measurements before and after each batch. The suite runs only with `CLARIFY_BENCH=1`, so
/// `make check` skips it:
///
///     CLARIFY_BENCH=1 CLARIFY_BENCH_LABEL=baseline swift test --package-path ClarifyKit -c release \
///         --filter ScanBenchmarks
///
/// Each benchmark appends its median, under the label, to `build/refactor/bench/timings.tsv`. Its first run saves a
/// digest of what the scanner returned in `build/refactor/bench/`, and every later run must return the same.
@Suite("ScanBenchmarks", .serialized, .enabled(if: benchmarksEnabled))
struct ScanBenchmarks {
    /// How many times each scan runs; the median is recorded.
    private static let runs = 5

    @Test func fileReviewScan() async throws {
        let tree = try BenchmarkTree.home()
        defer { tree.remove() }
        var timings: [Duration] = []
        var digests: Set<String> = []
        for _ in 0..<Self.runs {
            let start = ContinuousClock.now
            // The scanner hashes images with its own code only (ADR-CLARIFY-2026-10-29-005).
            let result = await FileReviewScanner(trashMover: .refusing).scanFileReview(in: [
                tree.root
            ]) { _, _ in }
            timings.append(ContinuousClock.now - start)
            digests.insert(Self.digest(of: result, in: tree))
        }
        #expect(digests.count == 1, "the File Review scan returned different results for the same tree")
        try BenchmarkRecord.timings("fileReviewScan", timings)
        try BenchmarkRecord.check(digests.first ?? "", named: "fileReview")
    }

    @Test func storageMapTree() async throws {
        let tree = try BenchmarkTree.home()
        defer { tree.remove() }
        var timings: [Duration] = []
        var digests: Set<String> = []
        for _ in 0..<Self.runs {
            let start = ContinuousClock.now
            let node = await StorageMapScanner().buildDiskTree(rootURL: tree.root, maxDepth: 4) { _, _, _ in }
            timings.append(ContinuousClock.now - start)
            var lines: [String] = []
            Self.describe(node, in: tree, depth: 0, into: &lines)
            digests.insert(lines.joined(separator: "\n") + "\n")
        }
        #expect(digests.count == 1, "the Storage Map tree differed for the same folder")
        try BenchmarkRecord.timings("storageMapTree", timings)
        try BenchmarkRecord.check(digests.first ?? "", named: "storage-map-tree")
    }

    @Test func storageMapDrillDown() async throws {
        let tree = try BenchmarkTree.home()
        defer { tree.remove() }
        let deepest = try #require(tree.deepestFolder)
        let folders = [tree.root.appendingPathComponent("Bulk"), deepest]
        var timings: [Duration] = []
        var digests: Set<String> = []
        for _ in 0..<Self.runs {
            var lines: [String] = []
            let start = ContinuousClock.now
            for folder in folders {
                let children = await StorageMapScanner().loadChildren(
                    for: StorageMapNode(url: folder, isDirectory: true))
                for child in children { Self.describe(child, in: tree, depth: 0, into: &lines) }
            }
            timings.append(ContinuousClock.now - start)
            digests.insert(lines.joined(separator: "\n") + "\n")
        }
        #expect(digests.count == 1, "Storage Map listed different children for the same folders")
        try BenchmarkRecord.timings("storageMapDrillDown", timings)
        try BenchmarkRecord.check(digests.first ?? "", named: "storage-map-drill-down")
    }

    /// The process's memory before a Storage Map scan of 100,000 files, while it holds the tree and after it lets go.
    @Test func storageMapMemory() async throws {
        // Building the tree leaves autoreleased objects behind; drain them so they do not count as the scan's.
        let tree = try autoreleasepool { try BenchmarkTree.wide() }
        defer { tree.remove() }
        let before = BenchmarkRecord.footprintMegabytes()
        var holding = 0.0
        var items = 0
        do {
            let node = await StorageMapScanner().buildDiskTree(rootURL: tree.root, maxDepth: 4) { _, _, _ in }
            holding = BenchmarkRecord.footprintMegabytes()
            items = node.itemCount
        }
        let released = BenchmarkRecord.footprintMegabytes()
        try BenchmarkRecord.metrics(
            "storageMapMemory",
            [("before_mb", before), ("holding_mb", holding), ("released_mb", released), ("items", Double(items))])
    }

    @Test func telemetrySample() throws {
        let reader = SystemTelemetryReader()
        _ = reader.sampleCurrentTelemetry()
        var timings: [Duration] = []
        var last: SystemTelemetry?
        for _ in 0..<50 {
            let start = ContinuousClock.now
            last = reader.sampleCurrentTelemetry()
            timings.append(ContinuousClock.now - start)
        }
        try BenchmarkRecord.timings("telemetrySample", timings)
        let sample = try #require(last)
        let digest = [
            "model \(sample.deviceModelName)",
            "memory \(sample.memoryTotalBytes)",
            "disk \(sample.diskTotalBytes)",
            // The battery's cycle count and health change by themselves over days, so only their presence is kept.
            "battery \(sample.batteryLevelPercent == nil ? "none" : "present")",
            "cycles \(sample.batteryCycleCount == nil ? "none" : "present")",
            "health \(sample.batteryHealthPercent == nil ? "none" : "present")",
        ]
        try BenchmarkRecord.check(digest.joined(separator: "\n") + "\n", named: "telemetry")
    }

    // MARK: - Digests

    private static func digest(of result: FileReviewScanResult, in tree: BenchmarkTree) -> String {
        var lines = ["sortable \(result.totalSortableFilesCount.map(String.init) ?? "nil")"]
        for item in result.largeUnopenedItems { lines.append("large " + describe(item, in: tree)) }
        for item in result.downloadItems { lines.append("download " + describe(item, in: tree)) }
        for group in result.duplicateGroups {
            lines.append(
                "duplicates \(group.title) | \(group.totalSizeBytes) | \(group.badgeCount) | \(group.iconType.rawValue)"
            )
            for copy in group.copies { lines.append("  " + describe(copy, in: tree)) }
        }
        for group in result.lookalikePhotoGroups {
            lines.append("similar \(group.title) | \(group.totalSizeBytes) | \(group.photos.count)")
            for photo in group.photos { lines.append("  " + describe(photo, in: tree)) }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func describe(_ item: FileReviewItem, in tree: BenchmarkTree) -> String {
        [
            tree.relativePath(of: item.url), item.name, item.breadcrumbPath, String(item.sizeBytes),
            item.category.rawValue, item.kindFilter.rawValue, item.sizeFilter.rawValue, item.iconType.rawValue,
            "\(tree.daysAgo(item.lastAccessDate))d", item.sourceProfile ?? "-",
        ].joined(separator: " | ")
    }

    /// One line per node, indented by depth. The modification date is left out: the tree is built anew each run.
    private static func describe(_ node: StorageMapNode, in tree: BenchmarkTree, depth: Int, into lines: inout [String])
    {
        let fields = [
            tree.relativePath(of: node.url), node.name, node.isDirectory ? "folder" : "file", String(node.sizeBytes),
            String(node.itemCount), node.subtitleKind, node.isSmallerCluster ? "cluster" : "-",
            String(node.children.count),
        ]
        lines.append(String(repeating: "  ", count: depth) + fields.joined(separator: " | "))
        for child in node.children { describe(child, in: tree, depth: depth + 1, into: &lines) }
    }
}

/// Where the benchmarks write their timings and digests: `build/refactor/bench` in the repository, which git ignores.
enum BenchmarkRecord {
    static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("build/refactor/bench", isDirectory: true)

    static var label: String { ProcessInfo.processInfo.environment["CLARIFY_BENCH_LABEL"] ?? "unlabelled" }

    static func timings(_ name: String, _ durations: [Duration]) throws {
        let milliseconds = durations.map {
            Double($0.components.seconds) * 1_000 + Double($0.components.attoseconds) / 1e15
        }
        let median = milliseconds.sorted()[milliseconds.count / 2]
        let runs = milliseconds.map { String(format: "%.2f", $0) }.joined(separator: ",")
        try append("\(label)\t\(name)\tmedian_ms\t\(String(format: "%.2f", median))\truns_ms\t\(runs)")
        print("benchmark \(label) \(name): median \(String(format: "%.2f", median)) ms over \(durations.count) runs")
    }

    static func metrics(_ name: String, _ values: [(String, Double)]) throws {
        for (key, value) in values {
            try append("\(label)\t\(name)\t\(key)\t\(String(format: "%.1f", value))\t-\t-")
            print("benchmark \(label) \(name): \(key) \(String(format: "%.1f", value))")
        }
    }

    /// Saves `digest` the first time; later, records an issue when it differs, and writes what came out beside it.
    static func check(_ digest: String, named name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let saved = folder.appendingPathComponent("\(name).digest.txt")
        guard let expected = try? String(contentsOf: saved, encoding: .utf8) else {
            try digest.write(to: saved, atomically: true, encoding: .utf8)
            return
        }
        if expected != digest {
            let actual = folder.appendingPathComponent("\(name).actual.txt")
            try digest.write(to: actual, atomically: true, encoding: .utf8)
            Issue.record("\(name) returned something else than \(saved.lastPathComponent); see \(actual.path)")
        }
    }

    /// The memory the system charges to this process, as Activity Monitor's Memory column shows it.
    static func footprintMegabytes() -> Double {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, rebound)
            }
        }
        return result == 0 ? Double(usage.ri_phys_footprint) / 1_048_576 : -1
    }

    private static func append(_ line: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("timings.tsv")
        let existing = (try? String(contentsOf: file, encoding: .utf8)) ?? "label\tbenchmark\tmeasure\tvalue\truns\t-\n"
        try (existing + line + "\n").write(to: file, atomically: true, encoding: .utf8)
    }
}

/// A folder tree under `<temporary directory>/clarify-bench`, built from a fixed seed so every run scans the same
/// names, sizes, bytes and dates.
struct BenchmarkTree {
    let root: URL
    let builtAt: Date
    /// The deepest folder of the home tree, for a drill-down below the scan's depth.
    private(set) var deepestFolder: URL?

    private init(named name: String) throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("clarify-bench", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        builtAt = Date()
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    /// `url`'s path below the root, so the digests do not depend on where the temporary directory is.
    func relativePath(of url: URL) -> String {
        let path = url.standardizedFileURL.path
        for prefix in [root.standardizedFileURL.path, root.resolvingSymlinksInPath().path] {
            if path == prefix { return "." }
            if path.hasPrefix(prefix + "/") { return String(path.dropFirst(prefix.count + 1)) }
        }
        return path
    }

    func daysAgo(_ date: Date) -> Int {
        Int((builtAt.timeIntervalSince(date) / 86_400).rounded())
    }

    /// A home folder for the File Review and Storage Map scans: about 30,000 files in 400 folders up to six deep,
    /// 200 duplicate pairs, files of one size with different bytes, installers in Downloads, large files old and
    /// new, three clusters of similar photos and two screenshots that cannot be decoded, six app bundles of which
    /// two are the same app, symbolic links, a hard-linked pair, and one folder of 10,000 files.
    static func home() throws -> BenchmarkTree {
        var tree = try BenchmarkTree(named: "home")
        var writer = TreeWriter(root: tree.root, builtAt: tree.builtAt)
        var random = SeededGenerator(seed: 0xC1A2_1F00_0000_0001)

        var folders: [(url: URL, depth: Int)] = [(tree.root.appendingPathComponent("Projects"), 1)]
        try writer.folder(folders[0].url)
        for index in 0..<400 {
            var parent = folders[random.below(folders.count)]
            if parent.depth >= 6 { parent = folders[0] }
            let url = parent.url.appendingPathComponent("dir-\(index)", isDirectory: true)
            try writer.folder(url)
            folders.append((url, parent.depth + 1))
        }
        tree.deepestFolder = folders.max { $0.depth < $1.depth }?.url
        let extensions = ["txt", "log", "dat", "csv", "pdf", "bin", "md", "json"]
        for index in 0..<19_000 {
            let folder = folders[random.below(folders.count)].url
            let file = folder.appendingPathComponent("file-\(index).\(extensions[random.below(extensions.count)])")
            if index.isMultiple(of: 50) {
                // 100 KiB or more, in a size no other file has: a duplicate candidate left alone in its size.
                try writer.sparse(file, bytes: 102_400 + Int64(index))
            } else {
                try writer.write(file, Data(count: 1 + random.below(4_095)))
            }
        }

        for pair in 0..<200 {
            let bytes = random.bytes(150_000 + pair * 13)
            try writer.write("Documents/dupes/a/pair-\(pair).bin", bytes)
            try writer.write("Documents/dupes/b/copy-\(pair).bin", bytes)
        }
        for sample in 0..<20 {
            try writer.write("Documents/same-size/sample-\(sample).dat", random.bytes(300_000))
        }
        try writer.link("Documents/link-file.bin", to: "Documents/dupes/a/pair-0.bin")
        try writer.link("Projects/link-dupes", to: "Documents/dupes")
        try writer.write("Projects/hard-a.bin", random.bytes(1_048_576))
        try writer.hardLink("Projects/hard-b.bin", to: "Projects/hard-a.bin")

        let downloads = ["Setup.dmg", "Tools.pkg", "Photos.zip", "Clip.mov", "Backup.tar.gz", "Report.pdf"]
        for (index, name) in downloads.enumerated() {
            try writer.sparse("Downloads/\(name)", bytes: 2_000_000 + Int64(index) * 1_048_583)
            if index % 2 == 1 { try writer.date("Downloads/\(name)", daysAgo: 200 + index) }
        }
        try writer.write("Downloads/readme.txt", Data(count: 1_200))
        try writer.sparse("Downloads/Nested/Old Installer.dmg", bytes: 3_500_000)

        for index in 0..<6 {
            try writer.sparse("Archive/old-\(index).mov", bytes: 60_000_000 + Int64(index) * 7_340_033)
            try writer.date("Archive/old-\(index).mov", daysAgo: 400 + index * 30)
            try writer.sparse("Archive/recent-\(index).zip", bytes: 21_000_000 + Int64(index) * 3_145_739)
        }
        try writer.sparse("Archive/cache.db", bytes: 70_000_000)
        try writer.date("Archive/cache.db", daysAgo: 500)

        for cluster in 0..<3 {
            for variant in 0..<4 {
                try writer.photo("Pictures/cluster-\(cluster)/photo-\(variant).png", cluster: cluster, random: &random)
            }
        }
        try writer.write("Pictures/Screenshot 1.png", Data(count: 140_000))
        try writer.write("Pictures/Screenshot 2.png", Data(count: 141_000))

        let alpha = random.bytes(300_000)
        try writer.app("Applications/Alpha.app", named: "Alpha", executable: alpha)
        try writer.app("Projects/dir-0/Alpha.app", named: "Alpha", executable: alpha)
        for name in ["Beta", "Gamma", "Delta", "Epsilon"] {
            try writer.app(
                "Applications/\(name).app", named: name, executable: random.bytes(250_000 + random.below(50_000)))
        }

        for index in 0..<10_000 {
            try writer.write("Bulk/item-\(index).dat", Data(count: (index % 4 + 1) * 2_048))
        }
        return tree
    }

    /// 100 folders of 1,000 files each, for the memory benchmark. The files are 4 KiB sparse files: Storage Map leaves
    /// empty files out of the tree.
    static func wide() throws -> BenchmarkTree {
        let tree = try BenchmarkTree(named: "wide")
        let fm = FileManager.default
        for folder in 0..<100 {
            let url = tree.root.appendingPathComponent("folder-\(folder)", isDirectory: true)
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
            for file in 0..<1_000 {
                let path = url.appendingPathComponent("file-\(file)").path
                guard fm.createFile(atPath: path, contents: nil), truncate(path, 4_096) == 0 else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
        }
        return tree
    }
}

/// Writes the benchmark tree's files, creating each folder once.
private struct TreeWriter {
    let root: URL
    let builtAt: Date
    private var folders: Set<String> = []

    init(root: URL, builtAt: Date) {
        self.root = root
        self.builtAt = builtAt
    }

    mutating func folder(_ url: URL) throws {
        guard folders.insert(url.path).inserted else { return }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    mutating func write(_ relativePath: String, _ data: Data) throws {
        try write(root.appendingPathComponent(relativePath), data)
    }

    mutating func write(_ url: URL, _ data: Data) throws {
        try folder(url.deletingLastPathComponent())
        try data.write(to: url)
    }

    /// A file of `bytes` that takes no disk space.
    mutating func sparse(_ relativePath: String, bytes: Int64) throws {
        try sparse(root.appendingPathComponent(relativePath), bytes: bytes)
    }

    mutating func sparse(_ url: URL, bytes: Int64) throws {
        try write(url, Data())
        guard truncate(url.path, off_t(bytes)) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    mutating func link(_ relativePath: String, to destination: String) throws {
        let url = root.appendingPathComponent(relativePath)
        try folder(url.deletingLastPathComponent())
        try FileManager.default.createSymbolicLink(
            at: url, withDestinationURL: root.appendingPathComponent(destination))
    }

    func hardLink(_ relativePath: String, to existing: String) throws {
        try FileManager.default.linkItem(
            at: root.appendingPathComponent(existing), to: root.appendingPathComponent(relativePath))
    }

    /// Sets the file's creation, modification and access dates to `days` before the tree was built.
    func date(_ relativePath: String, daysAgo days: Int) throws {
        var url = root.appendingPathComponent(relativePath)
        let date = builtAt.addingTimeInterval(-Double(days) * 86_400)
        var values = URLResourceValues()
        values.creationDate = date
        try url.setResourceValues(values)
        let seconds = Int(date.timeIntervalSince1970)
        let times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
        guard utimes(url.path, times) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// A 512 by 512 PNG: the cluster's smooth pattern under faint noise of its own, so the photos of one cluster look
    /// alike while every file has different bytes.
    mutating func photo(_ relativePath: String, cluster: Int, random: inout SeededGenerator) throws {
        let url = root.appendingPathComponent(relativePath)
        try folder(url.deletingLastPathComponent())
        let side = 512
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        let across = Double(cluster + 1) * 0.011
        let down = Double(cluster + 2) * 0.017
        for y in 0..<side {
            for x in 0..<side {
                let base = 128 + 70 * sin(Double(x) * across + Double(cluster)) + 50 * cos(Double(y) * down)
                let index = (y * side + x) * 4
                for channel in 0..<3 {
                    let value = base + Double(random.below(13)) - 6 + Double(channel * 10)
                    pixels[index + channel] = UInt8(max(0, min(255, value)))
                }
            }
        }
        let image: CGImage? = pixels.withUnsafeMutableBytes { buffer in
            CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )?.makeImage()
        }
        guard let image,
            let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    }

    mutating func app(_ relativePath: String, named name: String, executable: Data) throws {
        let bundle = root.appendingPathComponent(relativePath)
        let info: [String: String] = [
            "CFBundleExecutable": name, "CFBundleIdentifier": "com.example.bench.\(name.lowercased())",
            "CFBundleName": name,
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try write(bundle.appendingPathComponent("Contents/Info.plist"), plist)
        try write(bundle.appendingPathComponent("Contents/MacOS/\(name)"), executable)
    }
}

/// SplitMix64, so the tree is the same on every run.
struct SeededGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// A number in `0..<bound`.
    mutating func below(_ bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    mutating func bytes(_ count: Int) -> Data {
        var data = Data(count: count)
        data.withUnsafeMutableBytes { buffer in
            var index = 0
            while index < count {
                let word = next()
                for offset in 0..<min(8, count - index) {
                    buffer[index + offset] = UInt8(truncatingIfNeeded: word >> (UInt64(offset) * 8))
                }
                index += 8
            }
        }
        return data
    }
}
