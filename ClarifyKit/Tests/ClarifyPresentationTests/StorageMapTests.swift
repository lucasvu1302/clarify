import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Storage Map's bubble layout, its scan progress and its protected folders, as the screen had them on 2026-10-28.
@Suite("Storage Map rules")
@MainActor
struct StorageMapRules {
    private static let canvas = CGSize(width: 738, height: 545)
    private static let seed: UInt64 = 0x1234_5678_9ABC_DEF0

    /// The bubbles as `computeDynamicCirclePackingLayout` drew them before it moved: the child's index, the center
    /// and the radius, for the root and the seed above on a 738 × 545 canvas.
    private static let goldens: [Int: [(index: Int, x: Double, y: Double, radius: Double)]] = [
        1: [(0, 369.0, 272.5, 151.20000000000002)],
        2: [
            (0, 363.30435870687626, 152.71090461790277, 136.71090461790277),
            (1, 396.8917677625131, 414.48522185148664, 114.51477814851337),
        ],
        10: [
            (0, 249.8385488752829, 135.74940590867857, 119.7494059086786),
            (1, 279.4442516594739, 366.49100969580854, 100.30711660767425),
            (2, 435.8899701063915, 246.5759949694802, 84.23264573889647),
            (3, 450.00349751116005, 404.64803596979027, 61.89157693068016),
            (4, 555.7580608596812, 335.0143394813627, 52.15279617371447),
            (5, 561.1613401337365, 442.5972055437626, 42.98903885067631),
            (6, 372.2425765871757, 481.0560320619509, 34.54987363549406),
            (7, 561.5607935547514, 241.5007900400417, 28.963983139791566),
            (8, 440.8352131251056, 503.84673266696944, 25.153267333030563),
            (9, 503.5408855204379, 499.1253442067381, 25.153267333030563),
        ],
    ]

    @Test(arguments: [(1, false), (2, false), (9, true)])
    func theBubblesSitWhereTheyDid(count: Int, cluster: Bool) throws {
        let current = StorageMapNode(url: URL(fileURLWithPath: "/"), name: "Macintosh HD", isDirectory: true)
        let nodes = StorageMapFixtures.children(count, cluster: cluster)
        let bubbles = StorageMapBubbleLayout.layout(for: current, nodes: nodes, in: Self.canvas, scanSeed: Self.seed)
        let golden = try #require(Self.goldens[nodes.count])
        #expect(bubbles.count == golden.count)
        for (bubble, expected) in zip(bubbles, golden) {
            #expect(bubble.node.id == nodes[expected.index].id)
            #expect(abs(bubble.center.x - expected.x) < 1e-9)
            #expect(abs(bubble.center.y - expected.y) < 1e-9)
            #expect(abs(bubble.radius - expected.radius) < 1e-9)
        }
        #expect(
            StorageMapBubbleLayout.layout(
                for: current, nodes: nodes, in: CGSize(width: 100, height: 100), scanSeed: Self.seed
            ).isEmpty)
    }

    /// The screen applied each report as it came: the path and the count, and the furthest progress.
    @Test func eachReportShowsAsItDidAndTheLastWins() {
        let reports = [
            StorageMapScanProgress(path: "/a", progress: 0.10, count: 100),
            StorageMapScanProgress(path: "/b", progress: 0.08, count: 200),
            StorageMapScanProgress(path: "/c", progress: 0.50, count: 150),
        ]
        var state = StorageMapScanProgress(path: "/", progress: 0.06, count: 0)
        var old = (path: "/", progress: 0.06, count: 0)
        for report in reports {
            state = state.applying(report)
            old = (report.path, max(old.progress, report.progress), report.count)
            #expect(state == StorageMapScanProgress(path: old.path, progress: old.progress, count: old.count))
        }
        #expect(state == StorageMapScanProgress(path: "/c", progress: 0.50, count: 150))
    }

    /// Reports that come before the main actor shows one are shown once, as their last path and count with the
    /// furthest progress; a report after that is shown on its own, and a flush shows only what is waiting.
    @Test func reportsWaitingTogetherAreShownOnce() async throws {
        var shown: [StorageMapScanProgress] = []
        let coalescer = ProgressCoalescer<StorageMapScanProgress> { shown.append($0) }
        coalescer.report(StorageMapScanProgress(path: "/a", progress: 0.10, count: 100))
        coalescer.report(StorageMapScanProgress(path: "/b", progress: 0.60, count: 200))
        coalescer.report(StorageMapScanProgress(path: "/c", progress: 0.50, count: 150))
        for _ in 0..<20 where shown.isEmpty {
            await Task.yield()
        }
        #expect(shown == [StorageMapScanProgress(path: "/c", progress: 0.60, count: 150)])

        coalescer.report(StorageMapScanProgress(path: "/d", progress: 0.70, count: 300))
        for _ in 0..<20 where shown.count < 2 {
            await Task.yield()
        }
        #expect(
            shown.count == 2 && shown.last == StorageMapScanProgress(path: "/d", progress: 0.70, count: 300),
            "a report after a shown one waited for a flush")
        coalescer.flush()
        #expect(shown.count == 2, "flush() showed a shown report again")

        coalescer.report(StorageMapScanProgress(path: "/e", progress: 0.80, count: 400))
        coalescer.flush()
        #expect(shown.count == 3 && shown.last == StorageMapScanProgress(path: "/e", progress: 0.80, count: 400))
        for _ in 0..<5 {
            await Task.yield()
        }
        #expect(shown.count == 3, "a report shown by flush() was shown again")
    }

    /// Reports sent from eight threads at once, while the main actor shows them, lose none of their progress: the
    /// screen ends at the furthest.
    @Test func reportsFromManyThreadsKeepTheFurthestProgress() async {
        var state = StorageMapScanProgress(path: "/", progress: 0.06, count: 0)
        var shows = 0
        let coalescer = ProgressCoalescer<StorageMapScanProgress> { report in
            state = state.applying(report)
            shows += 1
        }
        await withCheckedContinuation { (sent: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                DispatchQueue.concurrentPerform(iterations: 8) { thread in
                    for step in 0..<500 {
                        let index = thread * 500 + step
                        coalescer.report(
                            StorageMapScanProgress(path: "/\(thread)", progress: Double(index) / 4_000, count: index))
                    }
                }
                sent.resume()
            }
        }
        coalescer.flush()
        #expect(state.progress == Double(3_999) / 4_000)
        #expect(shows >= 1 && shows <= 4_000)
    }

    /// One move through the stacks, as the screen made it inline on its two arrays before `StorageMapNavigation`.
    private enum Move {
        case enter(StorageMapNode)
        case back
        case forward
        case jump(Int)
    }

    /// Applies `move` the old way, and says whether it moved.
    private static func oldMove(_ move: Move, stack: inout [StorageMapNode], forward: inout [StorageMapNode]) -> Bool {
        switch move {
        case .enter(let child):
            stack.append(child)
            forward.removeAll()
            return true
        case .back:
            guard stack.count > 1 else { return false }
            let popped = stack.removeLast()
            forward.append(popped)
            return true
        case .forward:
            guard let next = forward.popLast() else { return false }
            stack.append(next)
            return true
        case .jump(let idx):
            guard idx < stack.count - 1 else { return false }
            stack = Array(stack.prefix(idx + 1))
            forward.removeAll()
            return true
        }
    }

    /// Entering, Back, Forward and the breadcrumb's jumps move through the stacks as before, and do nothing where
    /// they did nothing: Back at the root, Forward with nothing left, a jump to the folder shown.
    @Test func theNavigationMovesAsBefore() {
        let root = StorageMapFixtures.tree(children: 3)
        let (a, b, c) = (root.children[0], root.children[1], root.children[2])
        let moves: [Move] = [
            .enter(a), .enter(b), .back, .back, .back, .forward, .forward, .forward, .jump(0), .back, .enter(c),
            .jump(1), .jump(0), .forward, .enter(a), .back, .forward,
        ]
        var stack = [root]
        var forward: [StorageMapNode] = []
        var navigation = StorageMapNavigation(root: root)
        var moved: [Bool] = []
        var oldMoved: [Bool] = []

        for move in moves {
            oldMoved.append(Self.oldMove(move, stack: &stack, forward: &forward))
            switch move {
            case .enter(let child):
                navigation.enter(child)
                moved.append(true)
            case .back:
                moved.append(navigation.canGoBack)
                navigation.goBack()
            case .forward:
                moved.append(navigation.canGoForward)
                navigation.goForward()
            case .jump(let idx):
                moved.append(navigation.canJump(to: idx))
                navigation.jump(to: idx)
            }
            #expect(navigation.stack.map(\.id) == stack.map(\.id))
            #expect(navigation.forward.map(\.id) == forward.map(\.id))
        }

        #expect(moved == oldMoved)
        #expect(
            moved == [
                true, true, true, true, false, true, true, false, true, false, true, false, true, false, true, true,
                true,
            ])
        #expect(navigation.stack.map(\.name) == ["Storage Map Test", "Folder 0"])
    }

    /// A folder removed from the tree while Back left it comes back on Forward, as the arrays it was in kept it.
    @Test func aRemovedFolderComesBackOnForward() {
        let root = StorageMapFixtures.tree(children: 2)
        let removed = root.children[0]
        var navigation = StorageMapNavigation(root: root)

        navigation.enter(removed)
        navigation.goBack()
        root.children.removeAll { $0.id == removed.id }
        let movedForward = navigation.canGoForward
        navigation.goForward()

        #expect(movedForward)
        #expect(navigation.stack.last?.id == removed.id)
        #expect(StorageMapNavigation(root: nil).stack.isEmpty)
        #expect(StorageMapNavigation().stack.isEmpty)
    }

    @Test func theProtectedFoldersAreTheOldOnes() {
        func node(_ path: String) -> StorageMapNode {
            StorageMapNode(url: URL(fileURLWithPath: path), isDirectory: true)
        }
        for name in ["Users", "private", "System", "Applications", "Library", "usr", "opt", "bin", "sbin"] {
            #expect(StorageMapScreen.isSystemProtected(node("/\(name)")), "\(name)")
        }
        #expect(StorageMapScreen.isSystemProtected(node("/Users/x/Library")))
        #expect(!StorageMapScreen.isSystemProtected(node("/tmp/Library")))
        #expect(!StorageMapScreen.isSystemProtected(node("/Users/x/Documents")))
        #expect(!StorageMapScreen.isSystemProtected(node("/Library/Caches")))
        #expect(!StorageMapScreen.isSystemProtected(node("/Volumes")))
    }

    @Test func theFolderIconsComeFromOneCache() {
        #expect(
            StorageMapNativeFolderIcon.cachedIcon(forPath: "/Users")
                === StorageMapNativeFolderIcon.cachedIcon(forPath: "/Users"))
        func path(_ name: String) -> String {
            StorageMapNativeFolderIcon.iconPath(
                for: StorageMapNode(
                    url: URL(fileURLWithPath: "/tmp/clarify-tests-storage-map/\(name)"), isDirectory: true)
            )
        }
        #expect(path("Users") == "/Users")
        #expect(path("System") == "/System")
        #expect(path("Applications") == "/Applications")
        #expect(path("Library") == "/Library")
        #expect(["private", "usr", "opt", "bin", "sbin"].map(path) == Array(repeating: "/usr", count: 5))
        #expect(path("Projects") == "/tmp/clarify-tests-storage-map/Projects")
    }

    /// A removal takes out of the folder only the nodes the engine moved, and lowers the folder's size only by theirs;
    /// a node it left stays, with why, and a removal that moved nothing leaves the folder as it was (spec 008, R3).
    @Test func aRemovalTakesOutOnlyWhatMoved() {
        let root = URL(fileURLWithPath: "/tmp/clarify-tests-storage-map")
        func folder() -> StorageMapNode {
            let files = [("a.bin", Int64(5_000)), ("b.bin", Int64(3_000)), ("c.bin", Int64(1_000))].map {
                StorageMapNode(url: root.appendingPathComponent($0.0), isDirectory: false, sizeBytes: $0.1)
            }
            return StorageMapNode(url: root, isDirectory: true, sizeBytes: 9_000, children: files)
        }
        let some = folder()
        let none = folder()
        let (moved, kept) = (some.children[0], some.children[1])

        let result = StorageMapScreen.applyRemoval(
            of: [moved, kept],
            outcomes: [
                RemovalOutcome(url: moved.url, status: .moved(bytes: 4_096)),
                RemovalOutcome(url: kept.url, status: .refused(.protectedLocation)),
            ], to: some)
        let nothing = StorageMapScreen.applyRemoval(
            of: Array(none.children.prefix(2)),
            outcomes: none.children.prefix(2).map { RemovalOutcome(url: $0.url, status: .failed(.noPermission)) },
            to: none)

        #expect(some.children.map(\.name) == ["b.bin", "c.bin"])
        #expect(some.sizeBytes == 4_000)
        #expect(result.movedIDs == [moved.id])
        #expect(result.freedBytes == 4_096)
        #expect(result.notes == [kept.id: "Clarify never removes files from this location."])
        #expect(result.keptBytes == 3_000)
        #expect(none.children.map(\.name) == ["a.bin", "b.bin", "c.bin"])
        #expect(none.sizeBytes == 9_000)
        #expect(nothing.freedBytes == 0)
    }
}

extension HostedViewTests {
    /// Storage Map's Review and Remove through the screen, with a scanner that removes nothing and says what happened to
    /// each item.
    @Suite("Storage Map removal")
    @MainActor
    struct StorageMapRemoval {
        private static let size = NSSize(width: 947, height: 720)
        private static let root = URL(fileURLWithPath: "/tmp/clarify-tests-storage-map")

        /// A folder holding Archive.zip, of 5 MB, and Backup.dmg, of 3 MB.
        private static func folder() -> StorageMapNode {
            let files = [("Archive.zip", Int64(5_000_000)), ("Backup.dmg", Int64(3_000_000))].map {
                StorageMapNode(
                    url: root.appendingPathComponent($0.0), isDirectory: false, sizeBytes: $0.1, subtitleKind: "File")
            }
            return StorageMapNode(url: root, isDirectory: true, sizeBytes: 8_000_000, children: files)
        }

        /// Selects both files of `tree`, removes them with `statuses`, and hands back the completion's pixels, then how
        /// many removals the engine was asked for once Review and Remove is pressed again after Done: two while a node
        /// stayed selected.
        private static func removeBoth(_ tree: StorageMapNode, statuses: [String: RemovalOutcome.Status])
            async throws -> (completion: Data, removals: Int)
        {
            let log = PortCallLog()
            let window = HostedView(
                StorageMapScreen(
                    engine: FakeStorageMapScanner(log: log, statuses: statuses), initialStage: .map, rootNode: tree,
                    layoutSeed: 7),
                size: size)
            defer { window.close() }
            await window.settle()
            // The two rows' boxes, then Review and Remove, at their places in the 947 x 720 window.
            window.click(at: NSPoint(x: 43.5, y: 720 - 191.5))
            await window.settle()
            window.click(at: NSPoint(x: 43.5, y: 720 - 227.5))
            await window.settle()
            window.click(at: NSPoint(x: 848.5, y: 720 - 686))
            let removals = { log.calls.filter { $0 == "removeItems(at:)" }.count }
            try await window.wait { removals() == 1 }
            let completion = try await window.settledPixels()
            // Done, then Review and Remove again.
            window.click(at: NSPoint(x: 473.5, y: 720 - 669))
            _ = try await window.settledPixels(after: completion)
            window.click(at: NSPoint(x: 848.5, y: 720 - 686))
            try await window.wait { removals() == 2 }
            return (completion, removals())
        }

        /// The completion as Storage Map draws it.
        private static func completion(
            _ metric: String, details: [(String, String)], title: String = "Storage cleaned!",
            subtitle: String = "reclaimed via Storage Map"
        ) async throws -> Data {
            let window = HostedView(
                VStack(spacing: 0) {
                    JunkSweepCompleteView(
                        title: title, cleanedMetric: metric, subtitle: subtitle,
                        details: details, accentColor: ModuleTheme.storageMap.primaryAccent
                    ) {}
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity),
                size: size)
            defer { window.close() }
            await window.settle()
            return try await window.settledPixels()
        }

        /// A node the removal could not move stays in its folder, still selected, the folder loses only the size of
        /// the node moved, and the completion counts only the bytes moved and says how many stayed (spec 008, R3.a).
        @Test func aNodeTheRemovalCouldNotMoveStays() async throws {
            try await preservingDefaults {
                let tree = Self.folder()
                let (archive, backup) = (tree.children[0], tree.children[1])

                let shown = try await Self.removeBoth(
                    tree,
                    statuses: [
                        archive.url.path: .moved(bytes: 5_000_000), backup.url.path: .refused(.protectedLocation),
                    ])

                #expect(tree.children.map(\.name) == ["Backup.dmg"])
                #expect(tree.sizeBytes == 3_000_000)
                #expect(
                    shown.completion
                        == (try await Self.completion(
                            "5 MB", details: [("One item could not be removed", "3 MB")],
                            title: "Storage partly cleaned")))
                #expect(shown.removals == 2, "the node that stayed is still selected")
            }
        }

        /// A removal that moved nothing shows 0 KB freed, never what the nodes were expected to free, and leaves the
        /// folder as it was (spec 008, R3.b).
        @Test func aRemovalThatMovedNothingFreesNothing() async throws {
            try await preservingDefaults {
                let tree = Self.folder()

                let shown = try await Self.removeBoth(
                    tree,
                    statuses: [
                        tree.children[0].url.path: .failed(.noPermission), tree.children[1].url.path: .refused(.link),
                    ])

                #expect(tree.children.map(\.name) == ["Archive.zip", "Backup.dmg"])
                #expect(tree.sizeBytes == 8_000_000)
                #expect(
                    shown.completion
                        == (try await Self.completion(
                            "0 KB", details: [("2 items could not be removed", "8 MB")], title: "Nothing was removed",
                            subtitle: "moved to the Trash")))
                #expect(shown.removals == 2, "both nodes are still selected")
            }
        }
    }
}

extension HostedViewTests {
    @Suite("Storage Map scan")
    @MainActor
    struct StorageMapScan {
        private final class ResultStates {
            var states: [Bool] = []

            func record(_ showsResults: Bool) {
                states.append(showsResults)
            }
        }

        /// The intro and the scanning stage say no results show, then the scan's end and the map both say they do.
        @Test func aScanShowsItsReportsThenTheMap() async throws {
            try await preservingDefaults {
                let root = StorageMapFixtures.root.path
                let engine = ScriptedStorageMapScanner(reports: [(root, 0.5, 10), (root, 1.0, 20)]) {
                    StorageMapFixtures.tree(children: 2)
                }
                let results = ResultStates()
                let window = HostedView(
                    StorageMapScreen(engine: engine, onResultsStateChanged: results.record),
                    size: NSSize(width: 947, height: 720))
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                try await window.wait { results.states.filter { $0 }.count == 2 }

                #expect(results.states == [false, false, true, true])
                #expect(window.drawnColorCount() > HostedView.minimumColors)
            }
        }
    }
}
