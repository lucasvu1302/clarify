import AppKit
import ClarifyDomain
import SwiftUI

// The screen's stages are drawn by extensions in StorageMapScreen+*.swift, so its state and helpers are internal
// rather than private (ADR-CLARIFY-2026-10-28-003); nothing outside these files uses them.

/// Exact 1:1 Clarify ClarifyStorageMapUI & ClarifyStorageMap:
/// Collapses sidebar to 68pt icon-only on Map results, 362pt Left Inspector Card, 10 Non-Overlapping Packed Bubbles,
/// Synchronized Sidebar <-> Bubble Hover & Click, and Frosted Speech-Bubble Hover Tooltip Card.
public struct StorageMapScreen: View {
    public var onResultsStateChanged: ((Bool) -> Void)?

    public enum Stage: Equatable {
        case intro
        case scanning
        case map
        case completed
    }

    @State var stage: Stage = .intro
    @State var customFolderURL: URL? = nil
    @State var isTargetDropdownOpen: Bool = false
    @State var hoveredDropdownRow: String? = nil
    @State var currentScanPath: String = ""
    @State var scannedItemCount: Int = 0
    @State var scanProgress: Double = 0.0
    @State var rootNode: StorageMapNode?
    @State var volumeMetrics: VolumeMetrics?
    @State var navigation = StorageMapNavigation()
    @State var hoveredNodeID: UUID?
    @State var selectedNodeIDs: Set<UUID> = []
    @State var showingSelectMenu: Bool = false
    @State var cleanedBytes: Int64 = 0
    /// How many items the last removal moved, for the completion's title.
    @State var movedCount = 0
    /// Why each item the last removal left stayed, shown under its name.
    @State var removalNotes: [UUID: String] = [:]
    /// The bytes of the items the last removal left.
    @State var keptBytes: Int64 = 0
    /// Whether a removal runs; Review and Remove does nothing until it ends.
    @State var isRemoving = false
    @State var scanTask: Task<Void, Never>?
    /// The number of the last scan started; what an older scan reports is dropped.
    @State var scanGeneration = 0
    /// The load of a folder's children that runs, one at a time; going elsewhere stops it.
    @State var folderLoad: Task<Void, Never>?
    /// Bumped by every change to the tree's nodes, which SwiftUI does not see; the map reads it, so it draws again.
    @State var treeRevision = 0
    @State var scanLayoutSeed: UInt64 = UInt64.random(in: 1...UInt64.max)
    @State var clusterAnimProgress: CGFloat = 1.0
    @State var clusterZoomOrigin: CGPoint? = nil

    let engine: any StorageMapScanning
    let theme: ModuleTheme = .storageMap

    public init(engine: any StorageMapScanning, onResultsStateChanged: ((Bool) -> Void)? = nil) {
        self.engine = engine
        self.onResultsStateChanged = onResultsStateChanged
    }

    /// A screen that opens on `initialStage` with this tree already scanned and its bubbles laid out from
    /// `layoutSeed`, in the folders `initialStack` entered (the root alone unless given) with `initialForward` to go
    /// Forward to, for the tests.
    init(
        engine: any StorageMapScanning, initialStage: Stage, rootNode: StorageMapNode?, layoutSeed: UInt64,
        initialStack: [StorageMapNode]? = nil, initialForward: [StorageMapNode] = [],
        onResultsStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.engine = engine
        self.onResultsStateChanged = onResultsStateChanged
        _stage = State(initialValue: initialStage)
        _rootNode = State(initialValue: rootNode)
        _navigation = State(
            initialValue: StorageMapNavigation(
                stack: initialStack ?? rootNode.map { [$0] } ?? [], forward: initialForward))
        _scanLayoutSeed = State(initialValue: layoutSeed)
        _volumeMetrics = State(initialValue: engine.queryVolumeMetrics())
    }

    var activeNode: StorageMapNode? {
        navigation.stack.last ?? rootNode
    }

    var selectedTotalBytes: Int64 {
        guard let current = activeNode else { return 0 }
        return current.children.filter { selectedNodeIDs.contains($0.id) }.reduce(0) { $0 + $1.sizeBytes }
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
            case .map:
                mapSplitContent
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
                    withAnimation { stage = .map }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Stage 2: Deep Scanning Screen

    var scanningContent: some View {
        StandardScanningView(
            theme: theme,
            title: "Measuring folders...",
            subtitle: currentScanPath.isEmpty
                ? String(localized: "Indexing \(resolvedTargetDisplayName) directory hierarchy...")
                : scannedItemCount == 1
                    ? String(localized: "\(currentScanPath)  •  1 item indexed")
                    : String(localized: "\(currentScanPath)  •  \(formatItemCount(scannedItemCount)) items indexed"),
            progress: scanProgress,
            fallbackSymbol: IconCatalog.sectionSymbol(.storageMap)
        ) {
            stopScan()
            withAnimation { stage = .intro }
        }
    }

    // MARK: - Helpers

    /// Changes the tree's nodes in `change`, the one place the screen does, and has the map drawn again.
    func changeTree<Result>(_ change: () -> Result) -> Result {
        defer { treeRevision += 1 }
        return change()
    }

    /// What removing `nodes` from `folder` did, from the engine's `outcomes`: only the nodes it moved leave `folder`,
    /// and `folder` and the folders above it, `ancestors`, lose their bytes and items as listed; the others stay.
    static func applyRemoval(
        of nodes: [StorageMapNode], outcomes: [RemovalOutcome], to folder: StorageMapNode,
        under ancestors: [StorageMapNode] = []
    ) -> RemovalResult<UUID> {
        let result = RemovalResult(entries: nodes.map { ($0.id, $0.url, $0.sizeBytes) }, outcomes: outcomes)
        let moved = nodes.filter { result.movedIDs.contains($0.id) }
        let movedBytes = moved.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let movedItems = moved.reduce(0) { $0 + max($1.itemCount, 1) }
        folder.children.removeAll { result.movedIDs.contains($0.id) }
        for node in ancestors + [folder] {
            node.sizeBytes = max(0, node.sizeBytes - movedBytes)
            node.itemCount = max(0, node.itemCount - movedItems)
        }
        return result
    }

    /// Gives `folder` its `loaded` children: when they weigh more, or hold more items, than `folder` showed, it rises
    /// to theirs, and the folders above it, `ancestors`, rise by as much.
    static func applyLoaded(_ loaded: [StorageMapNode], to folder: StorageMapNode, under ancestors: [StorageMapNode]) {
        folder.children = loaded
        let loadedSize = loaded.reduce(Int64(0)) { $0 + $1.sizeBytes }
        let loadedItems = loaded.reduce(0) { $0 + max($1.itemCount, 1) }
        let addedBytes = max(0, loadedSize - folder.sizeBytes)
        let addedItems = max(0, loadedItems - folder.itemCount)
        for node in ancestors + [folder] {
            node.sizeBytes += addedBytes
            node.itemCount += addedItems
        }
    }

    func triggerClusterTransition(origin: CGPoint?) {
        clusterZoomOrigin = origin
        clusterAnimProgress = 0.0
        withAnimation(.spring(response: 0.44, dampingFraction: 0.78)) {
            clusterAnimProgress = 1.0
        }
    }

    func toggleSelection(for node: StorageMapNode) {
        guard !node.isSmallerCluster && !isSystemProtected(node: node) else { return }
        if selectedNodeIDs.contains(node.id) {
            selectedNodeIDs.remove(node.id)
        } else {
            selectedNodeIDs.insert(node.id)
        }
    }

    func navigateInto(_ child: StorageMapNode, origin: CGPoint?) {
        navigation.enter(child)
        resetForNavigation(origin: origin)
    }

    /// After a move through the tree: nothing selected or hovered, and the bubbles bloom from `origin`.
    func resetForNavigation(origin: CGPoint?) {
        cancelFolderLoad()
        selectedNodeIDs.removeAll()
        hoveredNodeID = nil
        triggerClusterTransition(origin: origin)
    }

    /// Enters a folder, loading its children first when it has none yet. While a folder loads, another folder to load
    /// does nothing; a load the user left by going elsewhere is dropped.
    func handleNodeClick(_ child: StorageMapNode, origin: CGPoint? = nil) {
        if child.isDirectory && !child.children.isEmpty {
            navigateInto(child, origin: origin)
        } else if child.isDirectory && !child.isSmallerCluster {
            guard folderLoad == nil else { return }
            let ancestors = navigation.stack
            folderLoad = Task {
                let loaded = await engine.loadChildren(for: child)
                guard !Task.isCancelled else { return }
                folderLoad = nil
                if !loaded.isEmpty {
                    changeTree { Self.applyLoaded(loaded, to: child, under: ancestors) }
                    navigateInto(child, origin: origin)
                } else {
                    toggleSelection(for: child)
                }
            }
        } else {
            toggleSelection(for: child)
        }
    }

    /// Stops the load of a folder's children that runs, if one does; its children are dropped.
    func cancelFolderLoad() {
        folderLoad?.cancel()
        folderLoad = nil
    }

    /// Stops the scan that runs, if one does: its task is cancelled, and nothing it reports later reaches the screen.
    func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        scanGeneration += 1
    }

    func startScan() {
        stopScan()
        let generation = scanGeneration
        cancelFolderLoad()
        rootNode = nil
        navigation = StorageMapNavigation()
        selectedNodeIDs.removeAll()
        removalNotes = [:]
        hoveredNodeID = nil
        isTargetDropdownOpen = false
        scanLayoutSeed = UInt64.random(in: 1...UInt64.max)

        let metrics = engine.queryVolumeMetrics()
        self.volumeMetrics = metrics
        let targetURL = resolvedTargetURL

        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            stage = .scanning
            scanProgress = 0.06
            scannedItemCount = 0
            currentScanPath = targetURL.path
        }

        let progress = ProgressCoalescer<StorageMapScanProgress> { report in
            guard generation == self.scanGeneration else { return }
            let shown = StorageMapScanProgress(
                path: self.currentScanPath, progress: self.scanProgress, count: self.scannedItemCount
            ).applying(report)
            self.currentScanPath = shown.path
            self.scanProgress = shown.progress
            self.scannedItemCount = shown.count
        }
        scanTask = Task {
            let tree = await engine.buildDiskTree(rootURL: targetURL, maxDepth: 4) { path, fraction, count in
                progress.report(StorageMapScanProgress(path: path, progress: fraction, count: count))
            }
            guard !Task.isCancelled, generation == scanGeneration else { return }
            progress.flush()
            self.rootNode = tree
            self.navigation = StorageMapNavigation(root: tree)
            self.selectedNodeIDs.removeAll()
            self.hoveredNodeID = nil
            self.clusterZoomOrigin = nil
            self.clusterAnimProgress = 0.0
            self.onResultsStateChanged?(true)
            withAnimation(.spring(response: 0.44, dampingFraction: 0.78)) {
                self.stage = .map
                self.clusterAnimProgress = 1.0
            }
        }
    }

    func formatStorageMapBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let gb = Double(bytes) / 1_000_000_000.0
        if gb >= 100.0 {
            return "\(Int(round(gb))) GB"
        } else if gb >= 10.0 {
            let rounded1 = (gb * 10).rounded() / 10
            if rounded1.truncatingRemainder(dividingBy: 1) == 0 {
                return "\(Int(rounded1)) GB"
            }
            return String(format: "%.1f GB", locale: .current, rounded1)
        } else if gb >= 1.0 {
            return String(format: "%.1f GB", locale: .current, gb)
        }
        let mb = Double(bytes) / 1_000_000.0
        if mb >= 1.0 {
            return String(format: "%.1f MB", locale: .current, mb)
        }
        let kb = max(1, Int(Double(bytes) / 1_000.0))
        return "\(kb) KB"
    }

    func formatItemCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            let m = Double(count) / 1_000_000.0
            return "\(Int(round(m)))M"
        } else if count >= 1_000 {
            return "\(count / 1_000)K"
        }
        return "\(count)"
    }

    /// The completion's title and the words after its number, for a removal that moved `movedCount` items and left
    /// `keptCount`: nothing moved never gets a success title (ADR-CLARIFY-2026-10-29-004).
    static func completionText(movedCount: Int, keptCount: Int) -> (title: String, subtitle: String) {
        if movedCount == 0 { return ("Nothing was removed", "moved to the Trash") }
        return (keptCount > 0 ? "Storage partly cleaned" : "Storage cleaned!", "reclaimed via Storage Map")
    }
}
