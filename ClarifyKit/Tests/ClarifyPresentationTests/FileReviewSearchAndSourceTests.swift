import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

@testable import ClarifyPresentation

/// File Review's filters and search act only where they show, and its Downloads say where they came from
/// (SPEC-CLARIFY-2026-10-29-028, R1–R3; ADR-CLARIFY-2026-10-29-004).
@Suite("File Review search, filters and sources")
struct FileReviewSearchAndSourceTests {
    private static func item(
        _ name: String, kind: FileReviewKindFilter = .other, category: FileReviewCategoryKind = .downloads,
        profile: String? = nil, folder: String = "Downloads"
    ) -> FileReviewItem {
        FileReviewItem(
            name: name, url: URL(fileURLWithPath: "/tmp/clarify-tests-file-review/\(folder)/\(name)"),
            breadcrumbPath: "Users › tester › \(folder) › \(name)", sizeBytes: 5_000, category: category,
            kindFilter: kind, sizeFilter: .small, lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000),
            iconType: .genericDoc, sourceProfile: profile)
    }

    /// Downloads list every download whatever filter Large Unopened has, while Large Unopened keeps to its own (R1.a).
    @Test func downloadsIgnoreLargeUnopenedsFilter() {
        let dmg = Self.item("Installer.dmg", kind: .archives)
        let notes = Self.item("Old notes.pages", kind: .documents, category: .largeUnopened, folder: "Documents")
        let result = FileReviewScanResult(
            largeUnopenedItems: [notes], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [dmg])

        let downloads = FileReviewScreen.listedFiles(
            of: .downloads, in: result, largeUnopenedFilter: .kind(.documents), selectedItemIDs: [], searchText: "",
            sortOrder: .size)
        let largeUnopened = FileReviewScreen.listedFiles(
            of: .largeUnopened, in: result, largeUnopenedFilter: .kind(.archives), selectedItemIDs: [], searchText: "",
            sortOrder: .size)

        #expect(downloads.map(\.name) == ["Installer.dmg"])
        #expect(largeUnopened.isEmpty, "Large Unopened still keeps to its own filter")
    }

    /// Downloads found in the Downloads folder are named for it, never for Chrome or a made-up profile (R2.a).
    @Test func folderDownloadsSayTheyComeFromTheFolder() {
        let items = [Self.item("a.zip"), Self.item("b.pkg")]

        #expect(!FileReviewScreen.downloadsComeFromChrome(items))
        #expect(FileReviewScreen.profileSections(of: items).map(\.profile) == ["Downloads folder"])
    }

    /// Chrome's downloads keep their profile, and the card names Chrome (R2.b).
    @Test func chromeDownloadsKeepTheirProfile() {
        let items = [Self.item("a.zip", profile: "Work"), Self.item("b.pkg", profile: "Work")]

        #expect(FileReviewScreen.downloadsComeFromChrome(items))
        #expect(FileReviewScreen.profileSections(of: items).map(\.profile) == ["Work"])
    }

    /// With text in the search field, Duplicates and Look-alike Photos list only the groups it matches, by their title
    /// or a file's name or folder; an empty search lists every group (R3.a, R3.b).
    @Test func searchFiltersDuplicateAndSimilarGroups() {
        let report = DuplicateGroup(
            title: "report.pdf", totalSizeBytes: 10, badgeCount: 2, iconType: .genericDoc,
            copies: [
                Self.item("report.pdf", category: .duplicates, folder: "Documents"),
                Self.item("report copy.pdf", category: .duplicates, folder: "Backups"),
            ])
        let photo = DuplicateGroup(
            title: "photo.jpg", totalSizeBytes: 10, badgeCount: 2, iconType: .genericDoc,
            copies: [
                Self.item("photo.jpg", category: .duplicates, folder: "Pictures"),
                Self.item("photo 2.jpg", category: .duplicates, folder: "Pictures"),
            ])
        let beach = LookalikePhotoGroup(
            title: "beach.heic", dateLabel: "Oct 1, 2026", totalSizeBytes: 10,
            photos: [
                Self.item("beach.heic", category: .lookalikePhotos, folder: "Pictures"),
                Self.item("beach 2.heic", category: .lookalikePhotos, folder: "Pictures"),
            ])
        let cat = LookalikePhotoGroup(
            title: "cat.jpg", dateLabel: "Oct 2, 2026", totalSizeBytes: 10,
            photos: [Self.item("cat.jpg", category: .lookalikePhotos, folder: "Pictures")])

        #expect(FileReviewScreen.duplicateGroups([report, photo], matching: "report").map(\.title) == ["report.pdf"])
        #expect(
            FileReviewScreen.duplicateGroups([report, photo], matching: "BACKUPS").map(\.title) == ["report.pdf"],
            "a copy's folder matches too")
        #expect(
            FileReviewScreen.duplicateGroups([report, photo], matching: "").map(\.title) == ["report.pdf", "photo.jpg"])
        #expect(FileReviewScreen.similarGroups([beach, cat], matching: "cat").map(\.title) == ["cat.jpg"])
        #expect(FileReviewScreen.similarGroups([beach, cat], matching: "").map(\.title) == ["beach.heic", "cat.jpg"])
    }

    /// A column shows the group picked while the search shows it, else the first group shown, and none when the search
    /// shows none (R3.a).
    @Test func aColumnShowsThePickedGroupWhileTheSearchShowsIt() {
        let first = UUID()
        let picked = UUID()
        let hidden = UUID()

        #expect(FileReviewScreen.shownGroupID(picked, among: [first, picked]) == picked)
        #expect(FileReviewScreen.shownGroupID(hidden, among: [first, picked]) == first)
        #expect(FileReviewScreen.shownGroupID(nil, among: [first, picked]) == first)
        #expect(FileReviewScreen.shownGroupID(picked, among: []) == nil)
    }
}

/// Storage Map's disk footer fills its bar with the share in use as it is (SPEC-CLARIFY-2026-10-29-028, R4.c).
@Suite("Storage Map disk footer")
@MainActor
struct StorageMapDiskFooterTests {
    private static func share(_ used: Int64, of total: Int64) -> Double {
        Double(
            StorageMapScreen.usedFraction(
                of: VolumeMetrics(volumeName: "Data", totalBytes: total, usedBytes: used, freeBytes: total - used)))
    }

    /// A map whose volume could not be read draws no disk footer, and draws it once the figures are read; it reads the
    /// volume once, when the screen is made, not at each drawing (R4; review note of 2026-10-29).
    @Test func aMapWithoutDiskFiguresLeavesTheFooterOut() async throws {
        try await preservingDefaults {
            let tree = StorageMapFixtures.tree(children: 4)
            @MainActor func pixels(_ metrics: VolumeMetrics?, log: PortCallLog) async throws -> Data {
                let window = HostedView(
                    StorageMapScreen(
                        engine: FakeStorageMapScanner(log: log, volumeMetrics: metrics), initialStage: .map,
                        rootNode: tree, layoutSeed: 7),
                    size: NSSize(width: 947, height: 720))
                defer { window.close() }
                return try await window.settledPixels()
            }
            let unreadable = PortCallLog()

            let without = try await pixels(nil, log: unreadable)
            let with = try await pixels(
                VolumeMetrics(volumeName: "Data", totalBytes: 1_000, usedBytes: 400, freeBytes: 600), log: PortCallLog()
            )

            #expect(without != with, "the footer shows only with the volume's figures")
            #expect(unreadable.calls == ["queryVolumeMetrics()"], "the map does not read the volume again as it draws")
        }
    }

    /// The bar is as full as the volume, from nearly empty to nearly full.
    @Test func theBarShowsTheShareInUse() {
        #expect(abs(Self.share(98, of: 100) - 0.98) < 0.000_1)
        #expect(abs(Self.share(5, of: 100) - 0.05) < 0.000_1)
        #expect(Self.share(0, of: 0) == 0)
    }
}
