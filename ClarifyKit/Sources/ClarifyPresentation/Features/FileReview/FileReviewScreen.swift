import AppKit
import ClarifyDomain
import SwiftUI

// The screen's stages are drawn by extensions in FileReviewScreen+*.swift, so its state and helpers are internal
// rather than private (ADR-CLARIFY-2026-10-28-003); nothing outside these files uses them.

/// Clarify File Review UI:
/// Intro -> Scanning -> Bento Summary Dashboard (4 Cards + Show All Files) -> Dark-Frosted "File Review Manager"
public struct FileReviewScreen: View {
    public var onResultsStateChanged: ((Bool) -> Void)?

    enum Stage: Equatable {
        case intro
        case scanning
        case bentoSummary
        case manager(ManagerMode)
        case completed
    }

    enum ManagerMode: Equatable {
        case allFiles  // 3-Column Full Manager
        case duplicatesFocused  // 2-Column Duplicates Manager
        case lookalikePhotosFocused  // 2-Column Look-alike Photos Photo Comparison Manager
        case largeUnopenedFocused  // 3-Column Manager opened directly on Large Unopened Files
        case downloadsFocused  // 2-Column Chrome & Browser Downloads Manager
    }

    enum LargeFileSubFilter: Equatable {
        case allFiles
        case selected
        case kind(FileReviewKindFilter)
        case size(FileReviewSizeFilter)
    }

    public enum SortOrder: String, CaseIterable {
        case size = "Size"
        case name = "Name"
        case date = "Date"
    }

    @State var stage: Stage = .intro
    @State var scanProgress: Double = 0.0
    @State var scanStatusText: String = "Inspecting Downloads, Documents, Desktop, and Media folders..."
    @State var scanResult = FileReviewScanResult(
        largeUnopenedItems: [],
        duplicateGroups: [],
        lookalikePhotoGroups: [],
        downloadItems: []
    )

    // Manager States
    @State var activeCategory: FileReviewCategoryKind = .largeUnopened
    @State var activeLargeSubFilter: LargeFileSubFilter = .allFiles
    @State var selectedDuplicateGroupID: UUID?
    @State var selectedSimilarGroupID: UUID?
    @State var selectedItemIDs: Set<UUID> = []
    @State var sortOrder: SortOrder = .size
    @State var showingSearchField: Bool = false
    @State var searchText: String = ""
    @State var cleanedBytes: Int64 = 0
    /// How many files the last removal moved, for the completion's title.
    @State var movedCount = 0
    /// Why each file the last Remove left stayed, shown in place of where it is.
    @State var removalNotes: [UUID: String] = [:]
    /// The bytes of the files the last Remove left.
    @State var keptBytes: Int64 = 0
    /// Whether a removal runs; Remove does nothing until it ends.
    @State var isRemoving = false
    /// The scan that runs, and the number of the last one started; what an older scan reports is dropped.
    @State var scanTask: Task<Void, Never>?
    @State var scanGeneration = 0
    /// The totals and previews of `scanResult`, computed once when the result arrives.
    @State var model = Self.emptyModel
    /// The photos and app icons drawn for `scanResult`, read once until the next result.
    @State var images = FileReviewImageCache()

    /// The model of no result, made once rather than each time the shell makes the screen again.
    static let emptyModel = FileReviewManagerModel(
        result: FileReviewScanResult(
            largeUnopenedItems: [], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: []))

    let engine: any FileReviewScanning
    let theme: ModuleTheme = .fileReview
    static var managerPink: Color { ModuleTheme.fileReview.primaryAccent }
    let managerLavender = ManagerSurface.selectedRow

    public init(engine: any FileReviewScanning, onResultsStateChanged: ((Bool) -> Void)? = nil) {
        self.engine = engine
        self.onResultsStateChanged = onResultsStateChanged
    }

    /// A screen that opens on `initialStage` with `initialResult`, its manager on `initialCategory` and these groups,
    /// its search field shown or not, for the tests.
    init(
        engine: any FileReviewScanning, initialStage: Stage, initialResult: FileReviewScanResult,
        initialCategory: FileReviewCategoryKind = .largeUnopened, initialSimilarGroupID: UUID? = nil,
        initialDuplicateGroupID: UUID? = nil, showingSearchField: Bool = false,
        images: FileReviewImageCache = FileReviewImageCache(), onResultsStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.engine = engine
        self.onResultsStateChanged = onResultsStateChanged
        _stage = State(initialValue: initialStage)
        _scanResult = State(initialValue: initialResult)
        _model = State(initialValue: FileReviewManagerModel(result: initialResult))
        _images = State(initialValue: images)
        _activeCategory = State(initialValue: initialCategory)
        _selectedSimilarGroupID = State(initialValue: initialSimilarGroupID)
        _selectedDuplicateGroupID = State(initialValue: initialDuplicateGroupID)
        _showingSearchField = State(initialValue: showingSearchField)
    }

    var allItemsFlat: [FileReviewItem] {
        var list = scanResult.largeUnopenedItems + scanResult.downloadItems
        for g in scanResult.duplicateGroups { list.append(contentsOf: g.copies) }
        for s in scanResult.lookalikePhotoGroups { list.append(contentsOf: s.photos) }
        return list
    }

    /// The bytes of the ticked items the search shows, added up from the items themselves: what a removal expects to
    /// free.
    var selectedTotalBytes: Int64 {
        shownSelectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    public var body: some View {
        VStack(spacing: 0) {
            switch stage {
            case .intro:
                introContent
                    .onAppear {
                        onResultsStateChanged?(false)
                    }
            case .scanning:
                scanningContent
                    .onAppear {
                        onResultsStateChanged?(false)
                    }
            case .bentoSummary:
                bentoSummaryDashboard
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged)
            case .manager(let mode):
                fileReviewManagerSheet(mode: mode)
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged)
            case .completed:
                let text = Self.completionText(movedCount: movedCount, keptCount: removalNotes.count)
                JunkSweepCompleteView(
                    title: text.title,
                    cleanedMetric: ThemeStyle.formatBytes(cleanedBytes),
                    subtitle: text.subtitle,
                    details: RemovalNotes.notRemovedDetail(count: removalNotes.count, keptBytes: keptBytes),
                    accentColor: theme.primaryAccent
                ) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        stage = .bentoSummary
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The completion's title and the words after its number, for a removal that moved `movedCount` items and left
    /// `keptCount`: nothing moved never gets a success title (ADR-CLARIFY-2026-10-29-004).
    static func completionText(movedCount: Int, keptCount: Int) -> (title: String, subtitle: String) {
        if movedCount == 0 { return ("Nothing was removed", "moved to the Trash") }
        return (keptCount > 0 ? "Files partly removed" : "Files removed!", "moved to Trash safely")
    }

    // MARK: - Stage 1: Intro Screen

    var introContent: some View {
        StandardIntroView(
            theme: theme,
            title: "File Review",
            subtitle: "Review duplicates, look-alike photos, large unopened files and downloads.",
            categories: [
                IntroCategoryItem(
                    fallbackSymbol: "doc.zipper",
                    title: "Large Unopened Files"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "doc.on.doc.fill",
                    title: "Duplicates"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "photo.on.rectangle.angled",
                    title: "Look-alike Photos"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "arrow.down.circle.fill",
                    title: "Downloads"
                ),
            ],
            fallbackHeroSymbol: IconCatalog.sectionSymbol(.fileReview),
            buttonTitle: "Scan",
            onScan: startScan
        )
    }

    // MARK: - Stage 2: Scanning Screen

    var scanningContent: some View {
        StandardScanningView(
            theme: theme,
            title: "Looking for files to review...",
            subtitle: scanStatusText,
            progress: scanProgress,
            fallbackSymbol: IconCatalog.sectionSymbol(.fileReview)
        ) {
            stopScan()
            withAnimation { stage = .intro }
        }
    }

    // MARK: - Actions

    /// Stops the scan that runs, if one does: its task is cancelled, and nothing it reports later reaches the screen.
    func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        scanGeneration += 1
    }

    func startScan() {
        stopScan()
        let generation = scanGeneration
        withAnimation(.easeInOut(duration: 0.25)) {
            stage = .scanning
            scanProgress = 0.08
            scanStatusText = "Inspecting user folders and downloads..."
        }
        scanTask = Task {
            let res = await engine.scanFileReview(in: [FileManager.default.homeDirectoryForCurrentUser]) { status, p in
                Task { @MainActor in
                    guard generation == self.scanGeneration else { return }
                    self.scanStatusText = status
                    self.scanProgress = max(self.scanProgress, p)
                }
            }
            guard !Task.isCancelled, generation == scanGeneration else { return }
            self.scanResult = res
            self.model = FileReviewManagerModel(result: res)
            self.images.removeAll()
            self.selectedItemIDs.removeAll()
            self.removalNotes = [:]
            self.selectedDuplicateGroupID = res.duplicateGroups.first?.id
            self.selectedSimilarGroupID = res.lookalikePhotoGroups.first?.id
            withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                self.stage = .bentoSummary
            }
        }
    }

    /// The selection Auto-Select Duplicate Copies or Keep Best & Select Rest leaves for a group listed as `ids`, the
    /// copy to keep first: every other copy ticked and the first unticked, whatever was ticked before (UF6).
    static func autoSelected(_ ids: [UUID], in selection: Set<UUID>) -> Set<UUID> {
        guard let first = ids.first else { return selection }
        return selection.union(ids.dropFirst()).subtracting([first])
    }

    /// The listed items a removal took away: the ones it moved, and every other row of a file it moved, in whichever
    /// list that row is (UF5).
    static func removedIDs(of items: [FileReviewItem], movedIDs: Set<UUID>, outcomes: [RemovalOutcome]) -> Set<UUID> {
        let movedURLs = Set(
            outcomes.filter {
                if case .moved = $0.status { true } else { false }
            }.map(\.url.standardizedFileURL))
        return movedIDs.union(items.filter { movedURLs.contains($0.url.standardizedFileURL) }.map(\.id))
    }

    /// The entries of `values` whose item is still listed once a removal is done, so no tick or note is left on an
    /// item no list shows (UF7).
    static func stillListed<Value>(_ values: [UUID: Value], listed: Set<UUID>) -> [UUID: Value] {
        values.filter { listed.contains($0.key) }
    }

    /// The groups a removal leaves, in their order: each loses the files in `removed`, its files' bytes are added up
    /// again for `rebuild`, and a group left with fewer than two files is dropped.
    static func remainingGroups<Group>(
        _ groups: [Group], files: (Group) -> [FileReviewItem], removed: Set<UUID>,
        rebuild: (Group, [FileReviewItem], Int64) -> Group
    ) -> [Group] {
        groups.compactMap { group in
            let remaining = files(group).filter { !removed.contains($0.id) }
            guard remaining.count >= 2 else { return nil }
            let remBytes = remaining.reduce(Int64(0)) { $0 + $1.sizeBytes }
            return rebuild(group, remaining, remBytes)
        }
    }

    /// Moves the ticked files to the Trash, unless a removal still runs. Only the files the engine moved leave the
    /// lists and groups; the others stay ticked, each with why, and the completion counts only the bytes moved.
    func removeSelectedReviewFiles() {
        guard !isRemoving else { return }
        let selectedItems = shownSelectedItems
        guard selectedTotalBytes > 0 else { return }
        let urlsToRemove = Array(Set(selectedItems.map(\.url)))

        isRemoving = true
        Task {
            let outcomes = await engine.removeItems(at: urlsToRemove)
            let result = RemovalResult(
                entries: selectedItems.map { ($0.id, $0.url, $0.sizeBytes) }, outcomes: outcomes)
            let removed = Self.removedIDs(of: allItemsFlat, movedIDs: result.movedIDs, outcomes: outcomes)
            cleanedBytes = result.freedBytes
            // A file listed in two lists is one file moved.
            movedCount =
                Set(
                    outcomes.filter {
                        if case .moved = $0.status { true } else { false }
                    }.map(\.url.standardizedFileURL)
                ).count
            removalNotes = result.notes
            keptBytes = result.keptBytes
            scanResult.largeUnopenedItems.removeAll { removed.contains($0.id) }
            scanResult.downloadItems.removeAll { removed.contains($0.id) }
            scanResult.duplicateGroups = Self.remainingGroups(
                scanResult.duplicateGroups, files: \.copies, removed: removed
            ) { group, remaining, remBytes in
                DuplicateGroup(
                    title: group.title,
                    totalSizeBytes: remBytes,
                    badgeCount: remaining.count,
                    iconType: group.iconType,
                    copies: remaining
                )
            }
            scanResult.lookalikePhotoGroups = Self.remainingGroups(
                scanResult.lookalikePhotoGroups, files: \.photos, removed: removed
            ) { group, remaining, remBytes in
                LookalikePhotoGroup(
                    title: group.title,
                    dateLabel: group.dateLabel,
                    totalSizeBytes: remBytes,
                    photos: remaining
                )
            }
            model = FileReviewManagerModel(result: scanResult)
            images.removeAll()
            let listed = Set(allItemsFlat.map(\.id))
            selectedItemIDs = selectedItemIDs.subtracting(removed).intersection(listed)
            removalNotes = Self.stillListed(removalNotes, listed: listed)
            isRemoving = false
            withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                stage = .completed
            }
        }
    }
}
