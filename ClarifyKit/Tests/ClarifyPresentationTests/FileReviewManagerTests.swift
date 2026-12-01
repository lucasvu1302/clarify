import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Combine
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// File Review computes its totals and previews once per scan result instead of on every drawing. These compare the
/// new code with copies of the code it replaced, as `FileReviewScreen` had it on 2026-10-28.
@Suite("File Review totals and lists")
@MainActor
struct FileReviewManagerTests {
    // MARK: - The code these replace, as FileReviewScreen had it on 2026-10-28

    private static func oldAllItemsFlat(_ result: FileReviewScanResult) -> [FileReviewItem] {
        var list = result.largeUnopenedItems + result.downloadItems
        for g in result.duplicateGroups { list.append(contentsOf: g.copies) }
        for s in result.lookalikePhotoGroups { list.append(contentsOf: s.photos) }
        return list
    }

    /// The duplicate groups a removal left, as removeSelectedReviewFiles rebuilt them inline.
    private static func oldRemainingDuplicates(_ groups: [DuplicateGroup], removed idsToRemove: Set<UUID>)
        -> [DuplicateGroup]
    {
        groups.compactMap { group in
            let remaining = group.copies.filter { !idsToRemove.contains($0.id) }
            guard remaining.count >= 2 else { return nil }
            let remBytes = remaining.reduce(Int64(0)) { $0 + $1.sizeBytes }
            return DuplicateGroup(
                title: group.title,
                totalSizeBytes: remBytes,
                badgeCount: remaining.count,
                iconType: group.iconType,
                copies: remaining
            )
        }
    }

    /// The look-alike photo groups a removal left, as removeSelectedReviewFiles rebuilt them inline.
    private static func oldRemainingSimilar(_ groups: [LookalikePhotoGroup], removed idsToRemove: Set<UUID>)
        -> [LookalikePhotoGroup]
    {
        groups.compactMap { group in
            let remaining = group.photos.filter { !idsToRemove.contains($0.id) }
            guard remaining.count >= 2 else { return nil }
            let remBytes = remaining.reduce(Int64(0)) { $0 + $1.sizeBytes }
            return LookalikePhotoGroup(
                title: group.title,
                dateLabel: group.dateLabel,
                totalSizeBytes: remBytes,
                photos: remaining
            )
        }
    }

    private static func oldSelectedTotalBytes(_ result: FileReviewScanResult, _ selected: Set<UUID>) -> Int64 {
        oldAllItemsFlat(result).filter { selected.contains($0.id) }.reduce(0) { $0 + $1.sizeBytes }
    }

    private static func oldSimilarPreviewPhotoURL(at index: Int, groups: [LookalikePhotoGroup]) -> URL? {
        let preferredOrder = [2, 1, 0]
        let mappedIndex = index < preferredOrder.count ? preferredOrder[index] : index
        if mappedIndex < groups.count, let first = groups[mappedIndex].photos.first {
            return first.url
        }
        if index < groups.count, let first = groups[index].photos.first {
            return first.url
        }
        let allPhotos = groups.flatMap(\.photos)
        guard index < allPhotos.count else { return nil }
        return allPhotos[index].url
    }

    private static func oldListed(
        _ list: [FileReviewItem], subFilter: FileReviewScreen.LargeFileSubFilter, selected: Set<UUID>,
        searchText: String,
        sortOrder: FileReviewScreen.SortOrder
    ) -> [FileReviewItem] {
        let filtered = list.filter { item in
            switch subFilter {
            case .allFiles: return true
            case .selected: return selected.contains(item.id)
            case .kind(let k): return item.kindFilter == k
            case .size(let s): return item.sizeFilter == s
            }
        }
        let searched = filtered.filter {
            searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText)
                || $0.breadcrumbPath.localizedCaseInsensitiveContains(searchText)
        }
        switch sortOrder {
        case .size:
            return searched.sorted { $0.sizeBytes > $1.sizeBytes }
        case .name:
            return searched.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .date:
            return searched.sorted { $0.lastAccessDate > $1.lastAccessDate }
        }
    }

    private static func oldProfileSections(_ items: [FileReviewItem]) -> [(
        profile: String, items: [FileReviewItem], totalBytes: Int64
    )] {
        // Downloads without a profile come from the Downloads folder, named for it since spec 028 (R2), no longer
        // under a made-up "Primary" profile.
        let dict = Dictionary(grouping: items) { $0.sourceProfile ?? "Downloads folder" }
        return dict.map { key, list in
            let bytes = list.reduce(Int64(0)) { $0 + $1.sizeBytes }
            return (profile: key, items: list, totalBytes: bytes)
        }
        .sorted { $0.totalBytes > $1.totalBytes }
    }

    private static func oldRowDateText(_ date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = String(localized: "MMM d, yyyy", comment: "Date pattern")
        return df.string(from: date)
    }

    // MARK: - Fixtures

    private static func item(
        _ name: String, bytes: Int64, kind: FileReviewKindFilter = .other, size: FileReviewSizeFilter = .small,
        category: FileReviewCategoryKind = .largeUnopened, days: Double = 10, folder: String = "Desktop",
        profile: String? = nil
    ) -> FileReviewItem {
        FileReviewItem(
            name: name, url: URL(fileURLWithPath: "/tmp/clarify-tests-file-review/\(folder)/\(name)"),
            breadcrumbPath: "Users › tester › \(folder) › \(name)", sizeBytes: bytes, category: category,
            kindFilter: kind, sizeFilter: size,
            lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000 - days * 86_400),
            iconType: .genericDoc, sourceProfile: profile)
    }

    /// Items in two lists each, which the selected total counted once per list: a large unopened file that is also a
    /// duplicate's copy, one that is also a download, and a photo that is also a duplicate's copy.
    private static let shared = item("shared.iso", bytes: 7_000, kind: .archives, size: .huge, days: 90)
    private static let twice = item("twice.dmg", bytes: 3_000, kind: .archives, days: 15, profile: "Work")
    private static let sharedPhoto = item("shared.heic", bytes: 400, category: .lookalikePhotos)

    private static let large = [
        item("Backup.zip", bytes: 900, kind: .archives, size: .average, days: 400),
        item("work notes.pages", bytes: 300, kind: .documents, days: 30, folder: "Work"),
        item("Movie.mov", bytes: 2_000, size: .huge, days: 800),
        item("archive.ZIP.old", bytes: 300, kind: .archives, days: 200),
        item("Alpha.pdf", bytes: 50, kind: .documents, size: .average, days: 30),
        shared, twice,
    ]

    private static let downloads = [
        item("Installer.dmg", bytes: 700, kind: .archives, category: .downloads, days: 5, profile: "Work"),
        item("data.sql", bytes: 40, kind: .documents, category: .downloads, days: 6),
        item("photo.zip", bytes: 8, kind: .archives, category: .downloads, days: 7, profile: "Personal"),
        item("report.pdf", bytes: 1_500, kind: .documents, category: .downloads, days: 8, profile: "Work"),
        twice,
    ]

    private static let result = FileReviewScanResult(
        largeUnopenedItems: large,
        duplicateGroups: [
            DuplicateGroup(
                title: "shared.iso", totalSizeBytes: 7_000 + 6_000, badgeCount: 2, iconType: .genericDoc,
                copies: [shared, item("shared copy.iso", bytes: 6_000, category: .duplicates)]),
            DuplicateGroup(
                title: "shared.heic", totalSizeBytes: 800, badgeCount: 2, iconType: .image,
                copies: [sharedPhoto, item("shared copy.heic", bytes: 400, category: .duplicates)]),
        ],
        lookalikePhotoGroups: [
            LookalikePhotoGroup(
                title: "Beach", dateLabel: "Oct 2", totalSizeBytes: 430,
                photos: [
                    item("a.png", bytes: 10, category: .lookalikePhotos),
                    item("b.png", bytes: 20, category: .lookalikePhotos), sharedPhoto,
                ])
        ],
        downloadItems: downloads)

    // MARK: - Totals

    /// A removal keeps the groups left with two files or more, in order, with new ids and their sizes added up again,
    /// and drops the others, as the inline rebuilds did.
    @Test func theGroupsARemovalLeavesAreTheOldOnes() {
        func file(_ name: String, _ bytes: Int64) -> FileReviewItem {
            FileReviewItem(
                name: name, url: URL(fileURLWithPath: "/tmp/clarify-tests/\(name)"), breadcrumbPath: name,
                sizeBytes: bytes, category: .duplicates, kindFilter: .other, sizeFilter: .small,
                lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000), iconType: .zip)
        }
        let a = [file("a1", 1), file("a2", 2), file("a3", 4)]
        let b = [file("b1", 8), file("b2", 16)]
        let c = [file("c1", 32), file("c2", 64)]
        let duplicates = [
            DuplicateGroup(title: "A", totalSizeBytes: 7, badgeCount: 3, iconType: .zip, copies: a),
            DuplicateGroup(title: "B", totalSizeBytes: 24, badgeCount: 2, iconType: .csv, copies: b),
            DuplicateGroup(title: "C", totalSizeBytes: 96, badgeCount: 2, iconType: .dmg, copies: c),
        ]
        let similar = [
            LookalikePhotoGroup(title: "S", dateLabel: "Oct 1", totalSizeBytes: 7, photos: a),
            LookalikePhotoGroup(title: "T", dateLabel: "Oct 2", totalSizeBytes: 24, photos: b),
            LookalikePhotoGroup(title: "U", dateLabel: "Oct 3", totalSizeBytes: 96, photos: c),
        ]
        let removed: Set<UUID> = [a[0].id, b[0].id]
        func describe(_ group: DuplicateGroup) -> String {
            "\(group.title) \(group.totalSizeBytes) \(group.badgeCount) \(group.iconType) \(group.copies.map(\.name))"
        }
        func describe(_ group: LookalikePhotoGroup) -> String {
            "\(group.title) \(group.dateLabel) \(group.totalSizeBytes) \(group.photos.map(\.name))"
        }

        let newDuplicates = FileReviewScreen.remainingGroups(duplicates, files: \.copies, removed: removed) {
            group, remaining, remBytes in
            DuplicateGroup(
                title: group.title, totalSizeBytes: remBytes, badgeCount: remaining.count, iconType: group.iconType,
                copies: remaining)
        }
        let newSimilar = FileReviewScreen.remainingGroups(similar, files: \.photos, removed: removed) {
            group, remaining, remBytes in
            LookalikePhotoGroup(
                title: group.title, dateLabel: group.dateLabel, totalSizeBytes: remBytes, photos: remaining)
        }

        let oldDuplicates = Self.oldRemainingDuplicates(duplicates, removed: removed)
        let oldSimilar = Self.oldRemainingSimilar(similar, removed: removed)
        #expect(newDuplicates.map(describe) == oldDuplicates.map(describe))
        #expect(newSimilar.map(describe) == oldSimilar.map(describe))
        #expect(newDuplicates.map(describe) == [#"A 6 2 zip ["a2", "a3"]"#, #"C 96 2 dmg ["c1", "c2"]"#])
        #expect(newSimilar.map(describe) == [#"S Oct 1 6 ["a2", "a3"]"#, #"U Oct 3 96 ["c1", "c2"]"#])
        #expect(Set(newDuplicates.map(\.id)).isDisjoint(with: Set(duplicates.map(\.id))))
    }

    /// Remove, its size and the footer's count take only the ticked items the search shows: six photos ticked with
    /// no search, then a search that shows one, leave the other five where they are (T11 review F2).
    @Test func removeTakesOnlyTheTickedItemsTheSearchShows() throws {
        let photos = [
            "IMG_0410.heic", "IMG_0411.heic", "IMG_0412.heic", "IMG_0413.heic", "IMG_0414.heic", "IMG_0415.heic",
        ]
        .map { Self.item($0, bytes: 100, category: .lookalikePhotos) }
        let ticked = Set(photos.map(\.id))

        let fileTable = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(
                    "Sources/ClarifyPresentation/Features/FileReview/FileReviewScreen+FileTable.swift"),
            encoding: .utf8)
        let shown = FileReviewScreen.shownSelected(photos, duplicates: [], selected: ticked, searchText: "IMG_0412")
        let all = FileReviewScreen.shownSelected(photos, duplicates: [], selected: ticked, searchText: "")
        let screen = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Features/FileReview/FileReviewScreen.swift"),
            encoding: .utf8)

        #expect(shown.map(\.name) == ["IMG_0412.heic"])
        #expect(all.count == 6)
        #expect(screen.contains("let selectedItems = shownSelectedItems"))
        // The size Remove checks and the footer take the same items (T11 review).
        #expect(screen.contains("shownSelectedItems.reduce(0) { $0 + $1.sizeBytes }"))
        #expect(fileTable.contains("let shownIDs = Set(shownSelectedItems.map(\\.id))"))
        #expect(fileTable.contains("let bytes = model.selectedBytes(shownIDs)"))
    }

    /// A duplicate group the search shows lists every copy, so a ticked copy in another folder than the one the search
    /// matched is shown, counted and removed with it; a group the search hides keeps its ticks out (T11 review).
    @Test func everyCopyOfADuplicateGroupTheSearchShowsIsTaken() {
        let downloads = Self.item("report.pdf", bytes: 10, category: .duplicates, folder: "Downloads")
        let documents = Self.item("report.pdf", bytes: 10, category: .duplicates, folder: "Documents")
        let other = Self.item("notes.txt", bytes: 5, category: .duplicates, folder: "Documents")
        let otherCopy = Self.item("notes copy.txt", bytes: 5, category: .duplicates, folder: "Desktop")
        let groups = [
            DuplicateGroup(
                title: "report.pdf", totalSizeBytes: 20, badgeCount: 2, iconType: .genericDoc,
                copies: [downloads, documents]),
            DuplicateGroup(
                title: "notes.txt", totalSizeBytes: 10, badgeCount: 2, iconType: .genericDoc,
                copies: [other, otherCopy]),
        ]
        let items = groups.flatMap(\.copies)
        let ticked = Set(items.map(\.id))

        let shown = FileReviewScreen.shownSelected(items, duplicates: groups, selected: ticked, searchText: "Downloads")

        #expect(shown.map(\.id) == [downloads.id, documents.id])
    }

    /// A Look-alike Photos group whose search shows one photo: Select All in Group, Keep Best & Select Rest and the
    /// column's count take only the photos shown, in the group's order, so no photo the search hides is ticked
    /// (SPEC-CLARIFY-2026-11-30-001, R5).
    @Test func theSimilarBulkActionsTakeOnlyTheShownPhotos() throws {
        let photos = [
            "IMG_0410.heic", "IMG_0411.heic", "IMG_0412.heic", "IMG_0413.heic", "IMG_0414.heic", "IMG_0415.heic",
        ]
        .map { Self.item($0, bytes: 100, category: .lookalikePhotos) }
        let group = LookalikePhotoGroup(title: "Beach", dateLabel: "June", totalSizeBytes: 600, photos: photos)

        let shown = FileReviewScreen.shownPhotos(of: group, searchText: "IMG_0412", sortOrder: .size)
        let all = FileReviewScreen.shownPhotos(of: group, searchText: "", sortOrder: .name)
        let manager = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent(
                    "Sources/ClarifyPresentation/Features/FileReview/FileReviewScreen+Manager.swift"),
            encoding: .utf8)

        #expect(shown.map(\.name) == ["IMG_0412.heic"])
        #expect(all.map(\.name) == photos.map(\.name))
        // The column's menu and count use those photos (T11 review F8).
        #expect(
            manager.contains(
                "activeGroup.map { Self.shownPhotos(of: $0, searchText: searchText, sortOrder: sortOrder) }"))
        #expect(manager.contains("selectedItemIDs = Self.autoSelected(shownPhotos.map(\\.id), in: selectedItemIDs)"))
        #expect(manager.contains("for photo in shownPhotos { selectedItemIDs.insert(photo.id) }"))
        #expect(manager.contains("let selInGroup = shownPhotos.filter { selectedItemIDs.contains($0.id) }.count"))
    }

    /// The sort orders keep the raw values the menu shows and translates.
    @Test func theSortOrdersKeepTheirRawValues() {
        let raw: [String] = FileReviewScreen.SortOrder.allCases.map(\.rawValue)

        #expect(raw == ["Size", "Name", "Date"])
    }

    @Test func theSelectedTotalIsTheOldSum() {
        let model = FileReviewManagerModel(result: Self.result)
        let all = Set(Self.oldAllItemsFlat(Self.result).map(\.id))
        let selections: [Set<UUID>] = [
            [], [Self.large[0].id],
            [Self.large[1].id, Self.downloads[2].id, Self.result.lookalikePhotoGroups[0].photos[1].id],
            all, [UUID()], [Self.shared.id],
        ]
        for selection in selections {
            #expect(model.selectedBytes(selection) == Self.oldSelectedTotalBytes(Self.result, selection))
        }
        // Each of these is in two lists, and the total counted it twice.
        #expect(model.selectedBytes([Self.shared.id]) == 14_000)
        #expect(model.selectedBytes([Self.twice.id]) == 6_000)
        #expect(model.selectedBytes([Self.sharedPhoto.id]) == 800)
        #expect(model.selectedBytes([]) == 0)
    }

    @Test func theLargeUnopenedAndDownloadsTotalsAreTheOldSums() {
        let model = FileReviewManagerModel(result: Self.result)
        let items = Self.result.largeUnopenedItems
        #expect(model.largeUnopenedBytes == items.reduce(Int64(0)) { $0 + $1.sizeBytes })
        #expect(model.largeUnopenedBytes == 13_550)
        for kind in FileReviewKindFilter.allCases {
            #expect(
                model.largeUnopenedBytes(kind: kind)
                    == items.filter { $0.kindFilter == kind }.reduce(Int64(0)) { $0 + $1.sizeBytes })
        }
        for size in FileReviewSizeFilter.allCases {
            #expect(
                model.largeUnopenedBytes(size: size)
                    == items.filter { $0.sizeFilter == size }.reduce(Int64(0)) { $0 + $1.sizeBytes })
        }
        #expect(model.largeUnopenedBytes(kind: .archives) == 11_200)
        #expect(model.largeUnopenedBytes(size: .average) == 950)
        #expect(model.downloadsBytes == Self.result.downloadItems.reduce(Int64(0)) { $0 + $1.sizeBytes })
        #expect(
            FileReviewManagerModel(
                result: FileReviewScanResult(
                    largeUnopenedItems: [], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [])
            ).largeUnopenedBytes(kind: .other) == 0)
    }

    @Test func theSimilarPreviewsPickTheOldPhotos() {
        func group(_ photos: Int, _ label: String) -> LookalikePhotoGroup {
            LookalikePhotoGroup(
                title: label, dateLabel: "", totalSizeBytes: 0,
                photos: (0..<photos).map { Self.item("\(label)-\($0).png", bytes: 1, category: .lookalikePhotos) })
        }
        let layouts: [[LookalikePhotoGroup]] = [
            [], [group(2, "a")], [group(1, "a"), group(2, "b")], [group(1, "a"), group(2, "b"), group(2, "c")],
            [group(3, "a"), group(1, "b"), group(1, "c"), group(4, "d")],
            [group(0, "a"), group(3, "b"), group(0, "c")],
            [group(0, "a")],
        ]
        for groups in layouts {
            let model = FileReviewManagerModel(
                result: FileReviewScanResult(
                    largeUnopenedItems: [], duplicateGroups: [], lookalikePhotoGroups: groups, downloadItems: []))
            #expect(model.similarPreviewURLs == (0..<3).map { Self.oldSimilarPreviewPhotoURL(at: $0, groups: groups) })
        }
    }

    // MARK: - Lists

    @Test func theListsFilterSearchAndSortAsBefore() {
        let selected: Set<UUID> = [Self.large[1].id, Self.large[3].id, Self.downloads[0].id]
        let filters: [FileReviewScreen.LargeFileSubFilter] =
            [.allFiles, .selected] + FileReviewKindFilter.allCases.map { .kind($0) }
            + FileReviewSizeFilter.allCases.map { .size($0) }
        for list in [Self.large, Self.downloads, []] {
            for filter in filters {
                for search in ["", "WORK", "zip"] {
                    for order in FileReviewScreen.SortOrder.allCases {
                        let listed = FileReviewScreen.listed(
                            list, subFilter: filter, selectedItemIDs: selected, searchText: search, sortOrder: order)
                        let old = Self.oldListed(
                            list, subFilter: filter, selected: selected, searchText: search, sortOrder: order)
                        #expect(listed.map(\.id) == old.map(\.id), "\(filter) \(search) \(order)")
                    }
                }
            }
        }
        // "WORK" finds the notes by their folder, "zip" both archives by their names.
        #expect(
            FileReviewScreen.listed(
                Self.large, subFilter: .allFiles, selectedItemIDs: [], searchText: "WORK", sortOrder: .name
            ).map(\.name) == ["work notes.pages"])
        #expect(
            FileReviewScreen.listed(
                Self.large, subFilter: .allFiles, selectedItemIDs: [], searchText: "zip", sortOrder: .size
            ).map(\.name) == ["Backup.zip", "archive.ZIP.old"])
    }

    /// The sections are sorted by their totals, which differ here, so their order does not depend on the dictionary's.
    @Test func theDownloadsGroupByProfileAsBefore() {
        let selected: Set<UUID> = [Self.downloads[0].id, Self.downloads[2].id]
        for filter: FileReviewScreen.LargeFileSubFilter in [.allFiles, .selected, .kind(.documents)] {
            let items = FileReviewScreen.listed(
                Self.downloads, subFilter: filter, selectedItemIDs: selected, searchText: "", sortOrder: .date)
            for _ in 0..<2 {
                let sections = FileReviewScreen.profileSections(of: items)
                let old = Self.oldProfileSections(items)
                #expect(sections.map(\.profile) == old.map(\.profile))
                #expect(sections.map { $0.items.map(\.id) } == old.map { $0.items.map(\.id) })
                #expect(sections.map(\.totalBytes) == old.map(\.totalBytes))
            }
        }
        #expect(
            FileReviewScreen.profileSections(of: Self.downloads).map(\.profile) == [
                "Work", "Downloads folder", "Personal",
            ])
    }

    // MARK: - Dates

    @Test func theRowDatesReadAsAFormatterMadeForEachDrawingHadThem() {
        let original = NSTimeZone.default
        defer { NSTimeZone.default = original }
        // 2026-10-12 12:00 UTC: still the 12th west of UTC-12, already the 13th at UTC+14.
        let date = Date(timeIntervalSince1970: 1_791_806_400)
        #expect(FileReviewScreen.rowDateText(date) == Self.oldRowDateText(date))

        NSTimeZone.default = TimeZone(identifier: "Pacific/Pago_Pago")!
        let west = FileReviewScreen.rowDateText(date)
        #expect(west == Self.oldRowDateText(date))
        NSTimeZone.default = TimeZone(identifier: "Pacific/Kiritimati")!
        let east = FileReviewScreen.rowDateText(date)
        #expect(east == Self.oldRowDateText(date))
        #expect(west != east, "the shared formatter kept the time zone it was made in")
    }

    // MARK: - The image cache

    @Test func aPhotoIsReadOnceUntilANewResult() throws {
        let folder = try TemporaryPhotos()
        let red = try folder.png("red.png", red: 1, green: 0, blue: 0)
        let reads = PhotoReads()
        let cache = FileReviewImageCache(readPhoto: reads.read)

        #expect(cache.photo(at: red) != nil)
        #expect(cache.photo(at: red) != nil)
        #expect(reads.count(red) == 1)

        cache.removeAll()
        #expect(cache.photo(at: red) != nil)
        #expect(reads.count(red) == 2)
        #expect(FileReviewImageCache.cost(of: try #require(cache.photo(at: red))) == 64 * 48 * 4)
    }

    @Test func aPhotoThatCannotBeReadIsTriedAgain() throws {
        let folder = try TemporaryPhotos()
        let later = folder.url.appendingPathComponent("later.png")
        let reads = PhotoReads()
        let cache = FileReviewImageCache(readPhoto: reads.read)

        #expect(cache.photo(at: later) == nil)
        #expect(cache.photo(at: later) == nil)
        #expect(reads.count(later) == 2)

        _ = try folder.png("later.png", red: 0, green: 0, blue: 1)
        #expect(cache.photo(at: later) != nil)
        #expect(cache.photo(at: later) != nil)
        #expect(reads.count(later) == 3)
    }

    @Test func anIconIsFetchedOnceUntilANewResult() {
        var fetched: [String] = []
        let cache = FileReviewImageCache(
            icons: FileIconCache(fetch: { path in
                fetched.append(path)
                return NSImage(size: NSSize(width: 16, height: 16))
            }))
        _ = cache.icon(forFile: "/Applications/Sample.app")
        _ = cache.icon(forFile: "/Applications/Sample.app")
        _ = cache.icon(forFile: "/Applications/Other.app")
        #expect(fetched == ["/Applications/Sample.app", "/Applications/Other.app"])

        cache.removeAll()
        _ = cache.icon(forFile: "/Applications/Sample.app")
        #expect(fetched.count == 3)
    }
}

/// Counts the photos a cache reads, by URL.
@MainActor
final class PhotoReads {
    private(set) var urls: [URL] = []

    func read(_ url: URL) -> NSImage? {
        urls.append(url)
        return NSImage(contentsOf: url)
    }

    func count(_ url: URL) -> Int {
        urls.filter { $0 == url }.count
    }

    func counts(_ urls: URL...) -> [Int] {
        urls.map(count)
    }
}

/// Solid-color PNGs in a temporary folder, removed when the value goes.
final class TemporaryPhotos {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("clarify-file-review-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: url)
    }

    func png(_ name: String, red: CGFloat, green: CGFloat, blue: CGFloat) throws -> URL {
        try Self.png(name, red: red, green: green, blue: blue, in: url)
    }

    /// A 64 × 48 PNG of one color, written into `folder`.
    static func png(_ name: String, red: CGFloat, green: CGFloat, blue: CGFloat, in folder: URL) throws -> URL {
        let rep = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 48, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for y in 0..<48 {
            for x in 0..<64 {
                rep.setColor(NSColor(deviceRed: red, green: green, blue: blue, alpha: 1), atX: x, y: y)
            }
        }
        let file = folder.appendingPathComponent(name)
        try #require(rep.representation(using: .png, properties: [:])).write(to: file)
        return file
    }
}

extension HostedViewTests {
    /// File Review reads each photo once per scan result, however often its views are made again, and reads them again
    /// for a new result.
    @Suite("File Review photos")
    @MainActor
    struct FileReviewPhotos {
        /// What the screen reported about showing results, in order.
        private final class ResultStates {
            var states: [Bool] = []

            func record(_ showsResults: Bool) {
                states.append(showsResults)
            }
        }

        /// The screen, shown or not, as the bento card's previews come and go with the screen's stages.
        private final class Presence: ObservableObject {
            @Published var shown = true
        }

        private struct Toggled: View {
            @ObservedObject var presence: Presence
            let screen: () -> FileReviewScreen

            var body: some View {
                ZStack {
                    if presence.shown {
                        screen()
                    }
                }
            }
        }

        private static func result(photos: [URL]) -> FileReviewScanResult {
            FileReviewScanResult(
                largeUnopenedItems: [], duplicateGroups: [],
                lookalikePhotoGroups: photos.enumerated().map { index, url in
                    LookalikePhotoGroup(
                        title: "Group \(index)", dateLabel: "", totalSizeBytes: 1,
                        photos: [
                            FileReviewItem(
                                name: url.lastPathComponent, url: url, breadcrumbPath: url.lastPathComponent,
                                sizeBytes: 1, category: .lookalikePhotos, kindFilter: .other, sizeFilter: .small,
                                lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000), iconType: .image)
                        ])
                },
                downloadItems: [])
        }

        /// Every results stage says once, as it appears, that the screen shows its results; the intro and the scan say
        /// it does not, and the completed stage says nothing.
        @Test func eachStageSaysWhetherItShowsResults() async throws {
            try await preservingDefaults {
                let stages: [FileReviewScreen.Stage] = [
                    .intro, .scanning, .bentoSummary, .manager(.allFiles), .manager(.duplicatesFocused),
                    .manager(.lookalikePhotosFocused), .manager(.largeUnopenedFocused), .manager(.downloadsFocused),
                    .completed,
                ]
                var said: [[Bool]] = []

                for stage in stages {
                    let results = ResultStates()
                    let window = HostedView(
                        FileReviewScreen(
                            engine: FakeFileReviewScanner(), initialStage: stage,
                            initialResult: Self.result(photos: []),
                            onResultsStateChanged: results.record),
                        size: NSSize(width: 947, height: 720))
                    await window.settle()
                    said.append(results.states)
                    window.close()
                }

                let expected: [[Bool]] = [[false], [false], [true], [true], [true], [true], [true], [true], []]
                #expect(said == expected)
            }
        }

        @Test func eachPhotoIsReadOnceWhileItsViewsAreMadeAgain() async throws {
            try await preservingDefaults {
                let folder = try TemporaryPhotos()
                let red = try folder.png("red.png", red: 1, green: 0, blue: 0)
                let green = try folder.png("green.png", red: 0, green: 1, blue: 0)
                let later = folder.url.appendingPathComponent("later.png")
                let reads = PhotoReads()
                let cache = FileReviewImageCache(readPhoto: reads.read)
                let result = Self.result(photos: [red, green, later])
                let presence = Presence()
                let window = HostedView(
                    Toggled(presence: presence) {
                        FileReviewScreen(
                            engine: FakeFileReviewScanner(), initialStage: .bentoSummary, initialResult: result,
                            images: cache)
                    }, size: NSSize(width: 947, height: 720))
                defer { window.close() }
                await window.settle()
                #expect(reads.counts(red, green, later) == [1, 1, 1])

                @MainActor func showAgain() async {
                    presence.shown = false
                    await window.settle()
                    presence.shown = true
                    await window.settle()
                }
                await showAgain()
                #expect(reads.counts(red, green) == [1, 1], "a photo already read was read again")
                #expect(reads.count(later) == 2, "a photo that could not be read was not tried again")

                _ = try folder.png("later.png", red: 0, green: 0, blue: 1)
                await showAgain()
                await showAgain()
                #expect(reads.counts(red, green, later) == [1, 1, 3])
            }
        }

        private static func group(_ title: String, photos: [URL]) -> LookalikePhotoGroup {
            LookalikePhotoGroup(
                title: title, dateLabel: "", totalSizeBytes: Int64(photos.count),
                photos: photos.map { url in
                    FileReviewItem(
                        name: url.lastPathComponent, url: url, breadcrumbPath: url.lastPathComponent, sizeBytes: 1,
                        category: .lookalikePhotos, kindFilter: .other, sizeFilter: .small,
                        lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000), iconType: .image)
                })
        }

        /// Removing a photo shows what is left: the cards pick their previews again from it and read them again, as
        /// the removal lets go of every photo read before it. The fake engine records the removal and deletes nothing.
        @Test func aRemovalPreviewsWhatIsLeftAndReadsItAgain() async throws {
            try await preservingDefaults {
                let folder = try TemporaryPhotos()
                let red = try folder.png("red.png", red: 1, green: 0, blue: 0)
                let green = try folder.png("green.png", red: 0, green: 1, blue: 0)
                let blue = try folder.png("blue.png", red: 0, green: 0, blue: 1)
                let yellow = try folder.png("yellow.png", red: 1, green: 1, blue: 0)
                let groups = [
                    Self.group("Snapshot", photos: [red]), Self.group("Beach", photos: [green, blue]),
                    Self.group("Garden", photos: [yellow]),
                ]
                let reads = PhotoReads()
                let log = PortCallLog()
                let states = ResultStates()
                let window = HostedView(
                    FileReviewScreen(
                        engine: FakeFileReviewScanner(log: log), initialStage: .manager(.lookalikePhotosFocused),
                        initialResult: FileReviewScanResult(
                            largeUnopenedItems: [], duplicateGroups: [], lookalikePhotoGroups: groups, downloadItems: []
                        ),
                        initialCategory: .lookalikePhotos, initialSimilarGroupID: groups[0].id,
                        images: FileReviewImageCache(readPhoto: reads.read), onResultsStateChanged: states.record),
                    size: NSSize(width: 947, height: 720))
                defer { window.close() }
                await window.settle()
                // The groups' icons, and Snapshot's photo in the list.
                #expect(reads.counts(red, green, blue, yellow) == [1, 1, 0, 1])

                // Snapshot's photo, then Remove, then Done, at their places in the 947 x 720 window.
                window.click(at: NSPoint(x: 296.5, y: 720 - 139.5))
                await window.settle()
                window.click(at: NSPoint(x: 873.5, y: 720 - 681))
                try await window.wait { log.calls.contains("removeItems(at:)") }
                await window.settle()
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                try await window.wait { reads.count(blue) > 0 }

                // Groups of fewer than two photos are dropped, so only Beach is left, and the cards preview green,
                // blue and green.
                #expect(states.states.last == true)
                #expect(reads.counts(red, green, blue, yellow) == [1, 2, 1, 1])
            }
        }

        @Test func aNewResultReadsItsPhotosAgain() async throws {
            try await preservingDefaults {
                let folder = try TemporaryPhotos()
                let red = try folder.png("red.png", red: 1, green: 0, blue: 0)
                let reads = PhotoReads()
                let cache = FileReviewImageCache(readPhoto: reads.read)
                _ = cache.photo(at: red)
                let results = ResultStates()
                let window = HostedView(
                    FileReviewScreen(
                        engine: FakeFileReviewScanner(result: Self.result(photos: [red])), initialStage: .intro,
                        initialResult: FileReviewScanResult(
                            largeUnopenedItems: [], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: []),
                        images: cache, onResultsStateChanged: results.record),
                    size: NSSize(width: 947, height: 720))
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                try await window.wait { results.states.contains(true) }

                #expect(results.states.last == true)
                #expect(reads.count(red) == 2, "the new result's photo came from the last result's images")
            }
        }
    }
}

extension HostedViewTests {
    /// File Review's Remove through the screen, with a scanner that removes nothing and says what happened to each file.
    @Suite("File Review removal")
    @MainActor
    struct FileReviewRemoval {
        private static let size = NSSize(width: 947, height: 720)

        private static func file(_ name: String, bytes: Int64) -> FileReviewItem {
            FileReviewItem(
                name: name, url: URL(fileURLWithPath: "/tmp/clarify-tests-file-review/\(name)"),
                breadcrumbPath: "Users › tester › Desktop › \(name)", sizeBytes: bytes, category: .largeUnopened,
                kindFilter: .archives, sizeFilter: .huge, lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000),
                iconType: .genericDoc)
        }

        private static func result(_ files: [FileReviewItem]) -> FileReviewScanResult {
            FileReviewScanResult(
                largeUnopenedItems: files, duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [])
        }

        /// The pixels `view` settles on in a window of the screen's size.
        private static func pixels(_ view: some View) async throws -> Data {
            let window = HostedView(view, size: size)
            defer { window.close() }
            await window.settle()
            return try await window.settledPixels()
        }

        /// The completion as File Review draws it.
        private static func completion(
            _ metric: String, details: [(String, String)], title: String = "Files removed!",
            subtitle: String = "moved to Trash safely"
        ) -> some View {
            VStack(spacing: 0) {
                JunkSweepCompleteView(
                    title: title, cleanedMetric: metric, subtitle: subtitle,
                    details: details, accentColor: ModuleTheme.fileReview.primaryAccent
                ) {}
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        /// Ticks the two files of the Large Unopened list, the larger first, removes them with `statuses`, and hands back
        /// the pixels of the completion and, after Done, of the bento, then how many removals the engine was asked for
        /// once Remove is pressed again from the Large Unopened card: two while a file stayed ticked.
        private static func removeBoth(_ files: [FileReviewItem], statuses: [String: RemovalOutcome.Status])
            async throws -> (completion: Data, bento: Data, removals: Int)
        {
            let log = PortCallLog()
            let window = HostedView(
                FileReviewScreen(
                    engine: FakeFileReviewScanner(log: log, statuses: statuses),
                    initialStage: .manager(.largeUnopenedFocused), initialResult: result(files)),
                size: size)
            defer { window.close() }
            await window.settle()
            // The two rows, then Remove, at their places in the 947 x 720 window.
            window.click(at: NSPoint(x: 787, y: 720 - 139.5))
            await window.settle()
            window.click(at: NSPoint(x: 787, y: 720 - 197.5))
            await window.settle()
            window.click(at: NSPoint(x: 873.5, y: 720 - 681))
            try await window.wait { log.calls.contains("removeItems(at:)") }
            let completion = try await window.settledPixels()
            // Done.
            window.click(at: NSPoint(x: 473.5, y: 720 - 669))
            let bento = try await window.settledPixels(after: completion)
            // The Large Unopened card's Review, then Remove again.
            window.click(at: NSPoint(x: 573.5, y: 720 - 642))
            await window.settle()
            window.click(at: NSPoint(x: 873.5, y: 720 - 681))
            let removals = { log.calls.filter { $0 == "removeItems(at:)" }.count }
            try await window.wait { removals() == 2 }
            return (completion, bento, removals())
        }

        /// A file the Remove could not move stays on the cards, and the completion counts only the bytes moved and
        /// says how many files stayed (spec 008, R2.a).
        @Test func aFileTheRemoveCouldNotMoveStays() async throws {
            try await preservingDefaults {
                let archive = Self.file("Archive.zip", bytes: 5_000_000)
                let backup = Self.file("Backup.dmg", bytes: 3_000_000)

                let shown = try await Self.removeBoth(
                    [archive, backup],
                    statuses: [
                        archive.url.path: .moved(bytes: 5_000_000), backup.url.path: .refused(.protectedLocation),
                    ])

                // Part of the removal moved, so the title says so (SPEC-CLARIFY-2026-10-30-003, R2).
                let completion = try await Self.pixels(
                    Self.completion(
                        "5 MB", details: [("One item could not be removed", "3 MB")], title: "Files partly removed"))
                let bento = try await Self.pixels(
                    FileReviewScreen(
                        engine: FakeFileReviewScanner(), initialStage: .bentoSummary,
                        initialResult: Self.result([backup]))
                )
                #expect(shown.completion == completion)
                #expect(shown.bento == bento, "the cards still count the file that stayed")
                #expect(shown.removals == 2, "the file that stayed is still ticked")
            }
        }

        /// A Remove that moved nothing shows 0 KB freed, never what the files were expected to free, and leaves both
        /// files (spec 008, R2.b).
        @Test func aRemoveThatMovedNothingFreesNothing() async throws {
            try await preservingDefaults {
                let archive = Self.file("Archive.zip", bytes: 5_000_000)
                let backup = Self.file("Backup.dmg", bytes: 3_000_000)

                let shown = try await Self.removeBoth(
                    [archive, backup],
                    statuses: [archive.url.path: .failed(.noPermission), backup.url.path: .refused(.link)])

                // Nothing moved, so the title never calls it removed (SPEC-CLARIFY-2026-10-30-003, R2.a).
                let completion = try await Self.pixels(
                    Self.completion(
                        "0 KB", details: [("2 items could not be removed", "8 MB")], title: "Nothing was removed",
                        subtitle: "moved to the Trash"))
                let bento = try await Self.pixels(
                    FileReviewScreen(
                        engine: FakeFileReviewScanner(), initialStage: .bentoSummary,
                        initialResult: Self.result([archive, backup])))
                #expect(shown.completion == completion)
                #expect(shown.bento == bento)
                #expect(shown.removals == 2, "both files are still ticked")
            }
        }
    }

}

/// Removing from File Review touches only the files the user ticked and still sees (UF5, UF6, UF7).
@Suite("File Review selection")
@MainActor
struct FileReviewSelectionTests {
    private func item(_ name: String, bytes: Int64, category: FileReviewCategoryKind) -> FileReviewItem {
        FileReviewItem(
            name: name, url: URL(fileURLWithPath: "/tmp/clarify-tests-file-review/Downloads/\(name)"),
            breadcrumbPath: "Users › tester › Downloads › \(name)", sizeBytes: bytes, category: category,
            kindFilter: .archives, sizeFilter: .small, lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000),
            iconType: .genericDoc, sourceProfile: nil)
    }

    /// Auto-Select Duplicate Copies and Keep Best & Select Rest tick every copy but the first and untick the first,
    /// even after Select All in Group ticked it (UF6).
    @Test func autoSelectLeavesTheCopyToKeepUnticked() {
        let keep = UUID()
        let copyB = UUID()
        let copyC = UUID()
        let elsewhere = UUID()

        #expect(FileReviewScreen.autoSelected([keep, copyB, copyC], in: [keep, copyB, copyC]) == [copyB, copyC])
        #expect(FileReviewScreen.autoSelected([keep, copyB], in: [elsewhere]) == [copyB, elsewhere])
        #expect(FileReviewScreen.autoSelected([], in: [elsewhere]) == [elsewhere])
    }

    /// A removal takes away every row of a file it moved, in every list, and keeps ticks and notes only on items still
    /// listed: a copy that failed in a group dropped for having one file left is no tick no list shows (UF5, UF7).
    @Test func aRemovalTakesEveryRowOfAMovedFileAndKeepsOnlyListedTicks() {
        let moved = item("Foo (1).dmg", bytes: 60, category: .duplicates)
        let sameFile = FileReviewItem(
            name: moved.name, url: moved.url, breadcrumbPath: moved.breadcrumbPath, sizeBytes: moved.sizeBytes,
            category: .downloads, kindFilter: moved.kindFilter, sizeFilter: moved.sizeFilter,
            lastAccessDate: moved.lastAccessDate, iconType: moved.iconType, sourceProfile: nil)
        let failed = item("Foo (2).dmg", bytes: 60, category: .duplicates)
        let outcomes = [
            RemovalOutcome(url: moved.url, status: .moved(bytes: 60)),
            RemovalOutcome(url: failed.url, status: .failed(.noPermission)),
        ]

        let removed = FileReviewScreen.removedIDs(
            of: [moved, sameFile, failed], movedIDs: [moved.id], outcomes: outcomes)
        let notes = FileReviewScreen.stillListed([failed.id: "kept", sameFile.id: "gone"], listed: [failed.id])

        #expect(removed == [moved.id, sameFile.id])
        #expect(notes == [failed.id: "kept"])
    }
}
