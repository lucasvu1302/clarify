import AppKit
import ClarifyDomain
import Foundation
import MachO
import Testing

@testable import ClarifyData

/// `scanFileReview(in:)` walks the user folders of each root, so these tests hand it temporary folders, never the
/// owner's home. The big files are sparse: they have the size the scanner reads but take no disk space. The scanner
/// hashes images with its own code only (ADR-CLARIFY-2026-10-29-005).
@Suite("FileReviewScanner")
struct FileReviewScannerTests {
    /// Collects the progress the scanner reports from its actor.
    private final class ProgressLog: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [(status: String, value: Double)] = []

        func add(_ status: String, _ value: Double) {
            lock.withLock { entries.append((status, value)) }
        }

        var statuses: [String] { lock.withLock { entries.map(\.status) } }
        var values: [Double] { lock.withLock { entries.map(\.value) } }
    }

    private func scan(_ roots: [URL], progress: ProgressLog = ProgressLog()) async -> FileReviewScanResult {
        await FileReviewScanner(trashMover: .refusing).scanFileReview(in: roots) {
            status, value in
            progress.add(status, value)
        }
    }

    /// The temporary folder sits behind the `/var` symbolic link; the scanner reports the resolved path.
    private func resolved(_ url: URL) -> String {
        url.resolvingSymlinksInPath().path
    }

    /// What a listed file shows besides its name: category, kind, size class and icon.
    private func badges(_ item: FileReviewItem) -> String {
        [item.category.rawValue, item.kindFilter.rawValue, item.sizeFilter.rawValue, item.iconType.rawValue]
            .joined(separator: " | ")
    }

    @Test func listsEveryFileOfTwentyMebibytesOrMoreLargestFirst() async throws {
        let folder = try TemporaryFolder()
        let march2024 = Date(timeIntervalSince1970: 1_709_251_200)
        let report = try folder.sparseFile("Documents/report.zip", bytes: 25_000_000, modified: march2024)
        let dump = try folder.sparseFile("WorkSpace/dump.sql", bytes: 600_000_000, modified: Date())
        try folder.sparseFile("Backups/archive.tar.gz", bytes: 1_200_000_000)
        try folder.sparseFile("Local Service/data.bin", bytes: 21_000_000)
        try folder.sparseFile("Pictures/poster.png", bytes: 30_000_000)
        try folder.sparseFile("Documents/notes.pdf", bytes: 20_000_000)

        let result = await scan([folder.url])

        #expect(
            result.largeUnopenedItems.map(\.name) == [
                "archive.tar.gz", "dump.sql", "poster.png", "report.zip", "data.bin", "notes.pdf",
            ])
        let zip = try #require(result.largeUnopenedItems.first { $0.name == "report.zip" })
        #expect(resolved(zip.url) == resolved(report))
        #expect(zip.sizeBytes == 25_000_000)
        #expect(zip.lastAccessDate == march2024)
        #expect(zip.breadcrumbPath.hasSuffix("\(folder.url.lastPathComponent) › Documents"))
        #expect(badges(zip) == "Large Unopened Files | Archives | Small | zip")
        let sql = try #require(result.largeUnopenedItems.first { $0.name == "dump.sql" })
        #expect(resolved(sql.url) == resolved(dump))
        #expect(badges(sql) == "Large Unopened Files | Documents | Average | sql")
        let archive = try #require(result.largeUnopenedItems.first { $0.name == "archive.tar.gz" })
        #expect(badges(archive) == "Large Unopened Files | Archives | Huge | gz")
        let data = try #require(result.largeUnopenedItems.first { $0.name == "data.bin" })
        #expect(badges(data) == "Large Unopened Files | Other | Small | genericDoc")
        let poster = try #require(result.largeUnopenedItems.first { $0.name == "poster.png" })
        #expect(badges(poster) == "Large Unopened Files | Other | Small | image")
    }

    @Test func downloadsListsFilesOfTwoMebibytesOrMoreInADownloadsFolderInstallersIncluded() async throws {
        let folder = try TemporaryFolder()
        let installer = try folder.sparseFile("Downloads/Setup.pkg", bytes: 3_000_000)
        try folder.sparseFile("Downloads/Movie.mov", bytes: 40_000_000)
        try folder.sparseFile("Downloads/disks/deep.iso", bytes: 5_000_000)
        try folder.sparseFile("Downloads/tiny.zip", bytes: 1_500_000)
        try folder.sparseFile("Documents/Other.dmg", bytes: 3_000_000)

        let result = await scan([folder.url])

        #expect(result.downloadItems.map(\.name) == ["Movie.mov", "deep.iso", "Setup.pkg"])
        let pkg = try #require(result.downloadItems.first { $0.name == "Setup.pkg" })
        #expect(resolved(pkg.url) == resolved(installer))
        #expect(pkg.sizeBytes == 3_000_000)
        #expect(badges(pkg) == "Downloads | Other | Small | dmg")
        let iso = try #require(result.downloadItems.first { $0.name == "deep.iso" })
        #expect(badges(iso) == "Downloads | Other | Small | dmg")
        let movie = try #require(result.downloadItems.first { $0.name == "Movie.mov" })
        #expect(badges(movie) == "Downloads | Other | Small | video")
        #expect(result.largeUnopenedItems.contains { $0.name == "Movie.mov" && $0.category == .largeUnopened })
        #expect(!result.largeUnopenedItems.contains { $0.name == "Setup.pkg" })
    }

    @Test func skipsHiddenFilesAndPackageContents() async throws {
        let folder = try TemporaryFolder()
        try folder.sparseFile("Documents/.hidden.bin", bytes: 30_000_000)
        try folder.sparseFile("Documents/Tool.app/Contents/Resources/payload.bin", bytes: 30_000_000)
        try folder.sparseFile("loose.bin", bytes: 30_000_000)

        let result = await scan([folder.url])

        #expect(result.largeUnopenedItems.isEmpty)
        #expect(result.downloadItems.isEmpty)
    }

    @Test func detectsRealDuplicatesByDigestAndLookalikePhotosByStem() async throws {
        let folder = try TemporaryFolder()
        try folder.file("Documents/clip.mp4", bytes: 1_500_000)
        try folder.file("Backups/clip copy.mp4", bytes: 1_500_000)
        try folder.file("Pictures/Screenshot 1.png", bytes: 300_000)
        try folder.file("Pictures/Screenshot 2.png", bytes: 350_000)

        let result = await scan([folder.url])

        #expect(result.duplicateGroups.count == 1)
        #expect(result.duplicateGroups.first?.copies.count == 2)
        #expect(result.lookalikePhotoGroups.count == 1)
        #expect(result.lookalikePhotoGroups.first?.photos.count == 2)
    }

    /// The scan Checkup asks for lists the large unopened files and the downloads alone: the duplicates and similar
    /// images `scanFileReview` finds in the same folders are neither hashed nor compared, and no step says they are
    /// (spec 30-011, R2.b).
    @Test func theLargeUnopenedScanHashesNothing() async throws {
        let folder = try TemporaryFolder()
        try folder.file("Documents/clip.mp4", bytes: 1_500_000)
        try folder.file("Backups/clip copy.mp4", bytes: 1_500_000)
        try folder.file("Pictures/Screenshot 1.png", bytes: 300_000)
        try folder.file("Pictures/Screenshot 2.png", bytes: 350_000)
        try folder.sparseFile("Documents/big.bin", bytes: 30_000_000)
        let progress = ProgressLog()

        let result = await FileReviewScanner(trashMover: .refusing).scanLargeUnopenedFiles(in: [folder.url]) {
            status, value in
            progress.add(status, value)
        }

        #expect(result.largeUnopenedItems.map(\.name) == ["big.bin"])
        #expect(result.duplicateGroups.isEmpty)
        #expect(result.lookalikePhotoGroups.isEmpty)
        #expect(!progress.statuses.contains("Comparing file hashes & photo similarity..."))
        #expect(progress.statuses.last == "Ready")
        #expect(progress.values.last == 1.0)
    }

    @Test func walksUserFoldersOfEveryRootAndReportsProgress() async throws {
        let first = try TemporaryFolder()
        let second = try TemporaryFolder()
        try first.sparseFile("Documents/first.bin", bytes: 30_000_000)
        try second.sparseFile("Pictures/second.bin", bytes: 40_000_000)
        let progress = ProgressLog()

        let result = await scan([first.url, second.url], progress: progress)

        #expect(result.largeUnopenedItems.map(\.name) == ["second.bin", "first.bin"])
        #expect(progress.statuses.last == "Ready")
        #expect(progress.values.last == 1.0)
        #expect(zip(progress.values, progress.values.dropFirst()).allSatisfy { $0 <= $1 })
    }

    /// A zero-filled image, which no decoder reads: it is grouped by its folder and the stem of its name.
    private func image(_ folder: TemporaryFolder, _ path: String, bytes: Int) throws {
        try folder.file(path, bytes: bytes)
    }

    /// Images without a hash are grouped with the first image of a group from the same folder whose name has the same
    /// stem: the name without its extension and its trailing spaces, dashes, underscores, brackets and digits.
    @Test func imagesWithoutAHashAreGroupedByFolderAndStem() async throws {
        let folder = try TemporaryFolder()
        try image(folder, "Pictures/Screenshot 1.png", bytes: 300_000)
        try image(folder, "Pictures/Screenshot 2.png", bytes: 350_000)
        try image(folder, "Pictures/Screenshot-3.png", bytes: 310_000)
        try image(folder, "Desktop2/Screenshot 1.png", bytes: 320_000)
        try image(folder, "Pictures/IMG_0001.jpg", bytes: 200_000)
        try image(folder, "Pictures/IMG_0002.jpg", bytes: 210_000)
        try image(folder, "Pictures/a.png", bytes: 330_000)

        let result = await scan([folder.url])

        let groups = result.lookalikePhotoGroups.map { group in group.photos.map(\.name) }
        #expect(
            Set(groups) == [
                ["Screenshot 2.png", "Screenshot-3.png", "Screenshot 1.png"], ["IMG_0002.jpg", "IMG_0001.jpg"],
            ])
        #expect(result.lookalikePhotoGroups.map(\.title).sorted() == ["IMG_0002.jpg", "Screenshot 2.png"])
    }

    /// Writes an app bundle whose executable is `executable` and whose Info.plist names it.
    private func app(_ folder: TemporaryFolder, _ path: String, executable: Data) throws {
        let info = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleExecutable": "Tool", "CFBundleName": "Tool"], format: .xml, options: 0)
        let plist = try folder.file(path + "/Contents/Info.plist", bytes: 0)
        try info.write(to: plist)
        let binary = try folder.file(path + "/Contents/MacOS/Tool", bytes: 0)
        try executable.write(to: binary)
    }

    /// Copies of an app (the same name whatever its case, the same executable) form a group once they weigh 100 KiB or
    /// more; an app whose name no other shares, or that weighs less, forms none.
    @Test func copiesOfAnAppFormAGroup() async throws {
        let folder = try TemporaryFolder()
        let big = Data((0..<150_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let small = Data((0..<50_000).map { UInt8(truncatingIfNeeded: $0 &* 17) })
        try app(folder, "Downloads/Tool.app", executable: big)
        try app(folder, "Backups/tool.app", executable: big)
        try app(folder, "Apps/Unique.app", executable: big)
        try app(folder, "Small1/Mini.app", executable: small)
        try app(folder, "Small2/mini.app", executable: small)

        let result = await scan([folder.url])

        let appGroups = result.duplicateGroups.filter { $0.iconType == .app }
        #expect(
            appGroups.map { Set($0.copies.map { resolved($0.url) }) } == [
                [
                    resolved(folder.url.appendingPathComponent("Backups/tool.app")),
                    resolved(folder.url.appendingPathComponent("Downloads/Tool.app")),
                ]
            ])
    }

    /// Each kind of large file gets the kind and the icon it had.
    @Test(arguments: [
        ("zip", "Archives", "zip"), ("rar", "Archives", "rar"), ("tar", "Archives", "gz"), ("gz", "Archives", "gz"),
        ("tgz", "Archives", "gz"), ("7z", "Archives", "genericDoc"), ("bz2", "Archives", "genericDoc"),
        ("pdf", "Documents", "genericDoc"), ("sql", "Documents", "sql"), ("csv", "Documents", "csv"),
        ("doc", "Documents", "genericDoc"), ("docx", "Documents", "genericDoc"), ("xls", "Documents", "genericDoc"),
        ("xlsx", "Documents", "genericDoc"), ("ppt", "Documents", "genericDoc"), ("pptx", "Documents", "genericDoc"),
        ("txt", "Documents", "genericDoc"), ("md", "Documents", "genericDoc"), ("json", "Documents", "genericDoc"),
        ("dmg", "Other", "dmg"), ("iso", "Other", "dmg"), ("mov", "Other", "video"), ("png", "Other", "image"),
        ("bin", "Other", "genericDoc"),
    ])
    func eachKindOfFileKeepsItsKindAndIcon(_ ext: String, _ kind: String, _ icon: String) async throws {
        let folder = try TemporaryFolder()
        try folder.sparseFile("Documents/file.\(ext)", bytes: 25_000_000)

        let result = await scan([folder.url])

        let item = try #require(result.largeUnopenedItems.first { $0.name == "file.\(ext)" })
        #expect(item.kindFilter.rawValue == kind)
        #expect(item.iconType.rawValue == icon)
    }

    /// A scan through the app's own scanner, of images any decoder reads, loads no other app's code
    /// (spec 026, R1.b).
    @Test func theAppsScannerLoadsNoOtherAppsCode() async throws {
        let folder = try TemporaryFolder()
        _ = try stripes(folder, "Pictures/one.png", width: 128, height: 96, pattern: 0)
        _ = try stripes(folder, "Pictures/two.png", width: 128, height: 96, pattern: 1)

        _ = await FileReviewScanner().scanFileReview(in: [folder.url]) { _, _ in }

        let loaded = (0..<_dyld_image_count()).compactMap { _dyld_get_image_name($0).map { String(cString: $0) } }
        #expect(!loaded.contains { $0.contains("CleanMyMac") })
    }

    /// The scanner's source opens no library, loads no bundle's code and looks up no symbol or class, so it cannot run
    /// another app's code (ADR-CLARIFY-2026-10-29-005; spec 026, R1.a). It reads the `CFBundleExecutable` key of an
    /// app's Info.plist, so `CFBundle` alone is not a call to look for.
    @Test func theScannerOpensNoLibrary() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyData/Scanners/FileReviewScanner.swift"),
            encoding: .utf8)

        #expect(source.count > 10_000)
        let calls = [
            "dlopen(", "dlsym(", "Contents/Frameworks", "Bundle(path:", "Bundle(url:", ".load()", "loadAndReturnError",
            "CFBundleLoadExecutable", "CFBundleGetFunctionPointerForName", "NSClassFromString",
        ]
        for call in calls {
            #expect(!source.contains(call), "FileReviewScanner.swift contains \(call)")
        }
    }

    /// A scan groups two photos that hash alike, in different folders and under unrelated names, and leaves out a photo
    /// that hashes differently, so each hash meets its own photo at the scan's call (spec 026, R2).
    @Test func aScanGroupsPhotosThatHashAlikeAcrossFolders() async throws {
        let folder = try TemporaryFolder()
        _ = try stripes(folder, "Pictures/trip/one.bmp", width: 256, height: 256, pattern: 2, as: .bmp)
        _ = try stripes(
            folder, "Documents/misc/other-name.bmp", width: 256, height: 256, pattern: 2, as: .bmp, dot: true)
        _ = try stripes(folder, "Pictures/trip/different.bmp", width: 256, height: 256, pattern: 5, as: .bmp)

        let result = await scan([folder.url])

        #expect(result.lookalikePhotoGroups.count == 1)
        let names = Set(result.lookalikePhotoGroups.first?.photos.map(\.name) ?? [])
        #expect(names == ["one.bmp", "other-name.bmp"])
    }

    /// Photos are hashed several at a time, each hash at its photo's place, as one at a time gives them; a file too
    /// small to hash, or not an image, has none (spec 026, R2.a and R2.b).
    @Test func photosHashSeveralAtATimeEachAtItsPlace() throws {
        let folder = try TemporaryFolder()
        let urls = [
            try stripes(folder, "Pictures/a.png", width: 128, height: 96, pattern: 0),
            try stripes(folder, "Pictures/tiny.png", width: 48, height: 48, pattern: 1),
            try stripes(folder, "Pictures/b.png", width: 128, height: 96, pattern: 2),
            try folder.file("Pictures/notes.txt", bytes: 300),
            try stripes(folder, "Pictures/c.png", width: 128, height: 96, pattern: 3),
            try stripes(folder, "Pictures/d.png", width: 128, height: 96, pattern: 4),
            try stripes(folder, "Pictures/thin.png", width: 200, height: 12, pattern: 5),
            try stripes(folder, "Pictures/e.png", width: 128, height: 96, pattern: 5),
            try stripes(folder, "Pictures/f.png", width: 128, height: 96, pattern: 6),
        ]

        let together = FileReviewScanner.perceptualHashes(for: urls, width: 4)
        let alone = FileReviewScanner.perceptualHashes(for: urls, width: 1)

        #expect(together.count == 9)
        #expect(together.indices.filter { together[$0] == nil } == [1, 3, 6])
        #expect(Set(together.compactMap { $0 }).count == 6)
        for (index, url) in urls.enumerated() {
            #expect(together[index] == FileReviewScanner.perceptualDHash256(for: url), "file \(index)")
        }
        #expect(together == alone)
    }

    /// Writes an image of grey stripes whose slope `pattern` sets, so each pattern hashes to different bits. With `dot`
    /// one corner pixel is white, so two files of one pattern differ in their bytes and hash alike.
    private func stripes(
        _ folder: TemporaryFolder, _ name: String, width: Int, height: Int, pattern: Int,
        as format: NSBitmapImageRep.FileType = .png, dot: Bool = false
    ) throws -> URL {
        let url = try folder.file(name, bytes: 0)
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 3,
                hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for x in 0..<width {
            for y in 0..<height {
                let level = CGFloat((x * (pattern + 1) + y * (7 - pattern)) % 64) / 63
                rep.setColor(NSColor(deviceRed: level, green: level, blue: level, alpha: 1), atX: x, y: y)
            }
        }
        if dot {
            rep.setColor(NSColor(deviceRed: 1, green: 1, blue: 1, alpha: 1), atX: 0, y: 0)
        }
        try #require(rep.representation(using: format, properties: [:])).write(to: url)
        return url
    }

    /// A scan cancelled at its first report walks no folder and finds nothing, where the same folder gives a large file
    /// (spec 014, R1.b).
    @Test func aScanCancelledAtItsFirstReportFindsNothing() async throws {
        let folder = try TemporaryFolder()
        try folder.sparseFile("Documents/report.zip", bytes: 25_000_000)
        let scanner = FileReviewScanner(trashMover: .refusing)

        let found = await scanner.scanFileReview(in: [folder.url]) { _, _ in }
        let cancelled = await Task {
            await scanner.scanFileReview(in: [folder.url]) { _, _ in withUnsafeCurrentTask { $0?.cancel() } }
        }.value

        #expect(found.largeUnopenedItems.map(\.name) == ["report.zip"])
        #expect(cancelled.largeUnopenedItems.isEmpty)
        #expect(cancelled.duplicateGroups.isEmpty)
        #expect(cancelled.lookalikePhotoGroups.isEmpty)
        #expect(cancelled.downloadItems.isEmpty)
    }

    /// `count` bytes of a pattern, the same for every call.
    private func patterned(_ count: Int) -> Data {
        Data((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    }

    /// `data` with its byte at `offset` flipped.
    private func flipping(_ data: Data, at offset: Int) -> Data {
        var changed = data
        changed[offset] ^= 0xFF
        return changed
    }

    /// Two files that share their first 64 KiB but not their whole content are not duplicates (spec 016, R1.a).
    @Test func filesAlikeOnlyInTheirFirst64KiBAreNotDuplicates() async throws {
        let folder = try TemporaryFolder()
        let content = patterned(120_000)
        try content.write(to: try folder.file("Documents/clip.mp4", bytes: 0))
        try flipping(content, at: 100_000).write(to: try folder.file("Backups/clip.mp4", bytes: 0))

        let result = await scan([folder.url])

        #expect(result.duplicateGroups.isEmpty)
    }

    /// Two files alike at their head, middle and end but not elsewhere, past the first MiB read, are not duplicates
    /// (spec 016, R1.b).
    @Test func filesAlikeOnlyWhereTheyAreSampledAreNotDuplicates() async throws {
        let folder = try TemporaryFolder()
        let content = patterned(3_000_000)
        try content.write(to: try folder.file("Documents/movie.mp4", bytes: 0))
        try flipping(content, at: 2_000_000).write(to: try folder.file("Backups/movie.mp4", bytes: 0))

        let result = await scan([folder.url])

        #expect(result.duplicateGroups.isEmpty)
    }

    /// Two apps of one name whose executables differ outside the sampled parts are not copies (spec 016, R2.a).
    @Test func appsWhoseExecutablesDifferAreNotCopies() async throws {
        let folder = try TemporaryFolder()
        let executable = patterned(150_000)
        try app(folder, "Downloads/Tool.app", executable: executable)
        try app(folder, "Backups/tool.app", executable: flipping(executable, at: 70_000))

        let result = await scan([folder.url])

        #expect(result.duplicateGroups.filter { $0.iconType == .app }.isEmpty)
    }
}
