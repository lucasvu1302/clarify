import AppKit
import ClarifyDomain
import SwiftUI

extension FileReviewScreen {
    // MARK: - Right File Table Column

    var filteredItemsForLargeUnopened: [FileReviewItem] {
        Self.listedFiles(
            of: .largeUnopened, in: scanResult, largeUnopenedFilter: activeLargeSubFilter,
            selectedItemIDs: selectedItemIDs,
            searchText: searchText, sortOrder: sortOrder)
    }

    var filteredItemsForDownloads: [FileReviewItem] {
        Self.listedFiles(
            of: .downloads, in: scanResult, largeUnopenedFilter: activeLargeSubFilter, selectedItemIDs: selectedItemIDs,
            searchText: searchText, sortOrder: sortOrder)
    }

    /// The files the table lists for `category`, matched by `searchText` and in `sortOrder`: Large Unopened through its
    /// sub-filter, Downloads through none, as the Downloads column shows no sub-filter of its own.
    static func listedFiles(
        of category: FileReviewCategoryKind, in result: FileReviewScanResult, largeUnopenedFilter: LargeFileSubFilter,
        selectedItemIDs: Set<UUID>, searchText: String, sortOrder: SortOrder
    ) -> [FileReviewItem] {
        switch category {
        case .largeUnopened:
            return listed(
                result.largeUnopenedItems, subFilter: largeUnopenedFilter, selectedItemIDs: selectedItemIDs,
                searchText: searchText, sortOrder: sortOrder)
        case .downloads:
            return listed(
                result.downloadItems, subFilter: .allFiles, selectedItemIDs: selectedItemIDs,
                searchText: searchText, sortOrder: sortOrder)
        case .duplicates, .lookalikePhotos:
            return []
        }
    }

    /// Whether the downloads come from Google Chrome's history, each with its profile; otherwise the scan found them
    /// in the Downloads folder, and the screen names that instead (ADR-CLARIFY-2026-10-29-004).
    static func downloadsComeFromChrome(_ items: [FileReviewItem]) -> Bool {
        !items.isEmpty && items.allSatisfy { $0.sourceProfile != nil }
    }

    /// The duplicate groups that `searchText` matches by their title or a copy's name or folder; all of them when the
    /// search is empty.
    static func duplicateGroups(_ groups: [DuplicateGroup], matching searchText: String) -> [DuplicateGroup] {
        guard !searchText.isEmpty else { return groups }
        return groups.filter { group in
            group.title.localizedCaseInsensitiveContains(searchText)
                || group.copies.contains { matches($0, searchText) }
        }
    }

    /// The similar photo groups that `searchText` matches by their title or a photo's name or folder; all of them when
    /// the search is empty.
    static func similarGroups(_ groups: [LookalikePhotoGroup], matching searchText: String) -> [LookalikePhotoGroup] {
        guard !searchText.isEmpty else { return groups }
        return groups.filter { group in
            group.title.localizedCaseInsensitiveContains(searchText)
                || group.photos.contains { matches($0, searchText) }
        }
    }

    /// The group a column shows: `selected` while the search shows it, otherwise the first group shown.
    static func shownGroupID(_ selected: UUID?, among shown: [UUID]) -> UUID? {
        if let selected, shown.contains(selected) { return selected }
        return shown.first
    }

    /// Whether `item`'s name or path contains `searchText`, as the file lists match it.
    private static func matches(_ item: FileReviewItem, _ searchText: String) -> Bool {
        item.name.localizedCaseInsensitiveContains(searchText)
            || item.breadcrumbPath.localizedCaseInsensitiveContains(searchText)
    }

    /// The ticked items of `items` the lists show for `searchText`: an item whose own name or path matches, as Large &
    /// Old Files, Downloads and Look-alike Photos list them, and every copy of a group of `duplicates` the search shows,
    /// as the Duplicates column lists all of a group's copies. Remove, its size and the footer's count take only these,
    /// never a ticked item the search hides (SPEC-CLARIFY-2026-11-30-001, R5; T11 review F2).
    static func shownSelected(
        _ items: [FileReviewItem], duplicates: [DuplicateGroup], selected: Set<UUID>, searchText: String
    ) -> [FileReviewItem] {
        guard !searchText.isEmpty else { return items.filter { selected.contains($0.id) } }
        let shownCopies = Set(duplicateGroups(duplicates, matching: searchText).flatMap(\.copies).map(\.id))
        return items.filter {
            selected.contains($0.id) && (matches($0, searchText) || shownCopies.contains($0.id))
        }
    }

    /// The ticked items the lists show for the search.
    var shownSelectedItems: [FileReviewItem] {
        Self.shownSelected(
            allItemsFlat, duplicates: scanResult.duplicateGroups, selected: selectedItemIDs, searchText: searchText)
    }

    func applySearchAndSort(to list: [FileReviewItem]) -> [FileReviewItem] {
        Self.searchedAndSorted(list, searchText: searchText, sortOrder: sortOrder)
    }

    /// The items of `list` that `subFilter` keeps, matched by `searchText` and in `sortOrder`.
    static func listed(
        _ list: [FileReviewItem], subFilter: LargeFileSubFilter, selectedItemIDs: Set<UUID>, searchText: String,
        sortOrder: SortOrder
    ) -> [FileReviewItem] {
        searchedAndSorted(
            list.filter { item in
                switch subFilter {
                case .allFiles: return true
                case .selected: return selectedItemIDs.contains(item.id)
                case .kind(let k): return item.kindFilter == k
                case .size(let s): return item.sizeFilter == s
                }
            }, searchText: searchText, sortOrder: sortOrder)
    }

    /// The photos of `group` its column shows for `searchText`, in the group's own order so the scanner's best photo
    /// stays first: the column's bulk ticks and its count take only these, never a photo the search hides
    /// (SPEC-CLARIFY-2026-11-30-001, R5).
    static func shownPhotos(of group: LookalikePhotoGroup, searchText: String, sortOrder: SortOrder) -> [FileReviewItem]
    {
        let shown = Set(searchedAndSorted(group.photos, searchText: searchText, sortOrder: sortOrder).map(\.id))
        return group.photos.filter { shown.contains($0.id) }
    }

    /// The items of `list` whose name or path contains `searchText`, in `sortOrder`.
    static func searchedAndSorted(_ list: [FileReviewItem], searchText: String, sortOrder: SortOrder)
        -> [FileReviewItem]
    {
        let searched = list.filter {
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

    /// The downloads grouped by the browser profile they came from, the largest first.
    static func profileSections(of items: [FileReviewItem]) -> [(
        profile: String, items: [FileReviewItem], totalBytes: Int64
    )] {
        let dict = Dictionary(grouping: items) { $0.sourceProfile ?? String(localized: "Downloads folder") }
        return dict.map { key, list in
            let bytes = list.reduce(Int64(0)) { $0 + $1.sizeBytes }
            return (profile: key, items: list, totalBytes: bytes)
        }
        .sorted { $0.totalBytes > $1.totalBytes }
    }

    /// The formatter the rows' dates use, with the region and time zone it was made in. The lists used to make one
    /// each time they drew; it is made again only when the region or the time zone changed since.
    static var rowDateFormatter: (locale: Locale, timeZone: TimeZone, formatter: DateFormatter)?

    /// A row's date, such as "Oct 12, 2026", in the region and time zone macOS uses now.
    static func rowDateText(_ date: Date) -> String {
        let locale = Locale.current
        let timeZone = TimeZone.current
        if let made = rowDateFormatter, made.locale == locale, made.timeZone == timeZone {
            return made.formatter.string(from: date)
        }
        let df = DateFormatter()
        df.dateFormat = String(localized: "MMM d, yyyy", comment: "Date pattern")
        rowDateFormatter = (locale, timeZone, df)
        return df.string(from: date)
    }

    func fileTableRightColumn(items: [FileReviewItem]) -> some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 4) {
                ForEach(items) { item in
                    fileRow(item)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
        }
    }

    func fileRow(_ item: FileReviewItem) -> some View {
        let isChecked = selectedItemIDs.contains(item.id)
        return FileReviewRow(item: item, isChecked: isChecked, note: removalNotes[item.id], images: images) {
            if isChecked {
                selectedItemIDs.remove(item.id)
            } else {
                selectedItemIDs.insert(item.id)
            }
        }
    }

    // MARK: - Dark-Frosted Manager Bottom Footer Bar

    var managerBottomBar: some View {
        let shownIDs = Set(shownSelectedItems.map(\.id))
        let count = shownIDs.count
        let bytes = model.selectedBytes(shownIDs)

        return ManagerFooter {
            HStack(spacing: 8) {
                Text(
                    count == 0 ? "No Items Selected" : "\(count) \((count == 1 ? "Item" : "Items").translated) Selected"
                )
                .font(.system(size: 12.5, weight: .bold))
                .foregroundColor(ManagerSurface.primaryText)

                Text("|")
                    .font(.system(size: 12))
                    .foregroundColor(ManagerSurface.mutedText)

                Text(bytes == 0 ? "0 KB" : ThemeStyle.formatBytes(bytes))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(ManagerSurface.secondaryText)
            }
        } action: {
            ManagerActionButton(
                title: "Remove",
                isEnabled: bytes > 0,
                accent: Self.managerPink,
                disabledFill: ManagerSurface.disabledActionFill
            ) {
                guard bytes > 0 else { return }
                removeSelectedReviewFiles()
            }
        }
    }
}
