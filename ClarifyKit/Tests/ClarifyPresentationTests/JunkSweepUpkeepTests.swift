import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Cleanup and Performance work their totals out once per drawing, list only the rows shown, and keep their decisions
/// in pure functions. These compare them with copies of the code they replaced, as the screens had it on 2026-10-28.
@Suite("Cleanup and Performance rules")
@MainActor
struct JunkSweepUpkeepRules {
    private typealias Leaf = JunkSweepScreen.CleanupLeafItem
    private typealias SubCategory = JunkSweepScreen.SubCategory

    // MARK: - The code these replace

    private static func oldTotalBytes(_ leafItems: [Leaf], for subs: [SubCategory]) -> Int64 {
        let set = Set(subs)
        return leafItems.filter { set.contains($0.subCategory) }.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    private static func oldSelectedBytes(_ leafItems: [Leaf], for subs: [SubCategory]) -> Int64 {
        let set = Set(subs)
        return leafItems.filter { set.contains($0.subCategory) && $0.isSelected }.reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    private static func oldSelectedItemCount(_ leafItems: [Leaf], for subs: [SubCategory]) -> Int {
        let set = Set(subs)
        return leafItems.filter { set.contains($0.subCategory) && $0.isSelected }.reduce(0) { $0 + $1.itemCount }
    }

    private static func oldShownLeafIDs(_ leafItems: [Leaf], sub: SubCategory, searchText: String) -> [UUID] {
        leafItems.filter { item in
            item.subCategory == sub && (searchText.isEmpty || item.title.localizedCaseInsensitiveContains(searchText))
        }.map(\.id)
    }

    private static func oldSelectedStartupCount(_ startupItems: [StartupItem], tab: UpkeepScreen.SectionTab) -> Int {
        let kind: StartupItem.StartupKind = tab == .loginItems ? .loginItem : .backgroundAgent
        return startupItems.filter { $0.kind == kind && $0.isSelectedForRemoval }.count
    }

    /// The rows as they were filtered, now by name (spec 025, R3).
    private static func oldShownStartupIDs(
        _ startupItems: [StartupItem], tab: UpkeepScreen.SectionTab, searchText: String
    ) -> [UUID] {
        let targetKind: StartupItem.StartupKind = tab == .loginItems ? .loginItem : .backgroundAgent
        return startupItems.filter { item in
            item.kind == targetKind && (searchText.isEmpty || item.name.localizedCaseInsensitiveContains(searchText))
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.id)
    }

    // MARK: - Fixtures

    private static let leaves = JunkSweepScreen.mapJunkResultToLeaves(
        JunkScanResult(items: JunkSweepUpkeepFixtures.junk))
    private static let core: [SubCategory] = [
        .systemCache, .userCache, .systemLogs, .userLogs, .brokenLoginItems,
    ]

    private static func leaf(
        _ title: String, _ sub: SubCategory, bytes: Int64 = 10, selected: Bool = true, count: Int = 1
    ) -> Leaf {
        Leaf(
            subCategory: sub, title: title, path: "/tmp/clarify-tests-cleanup/\(title)", iconKind: .blueFolder,
            sizeBytes: bytes, itemCount: count, isSelected: selected, hasChevron: false, hasSparkleButton: false,
            sourceJunkItem: nil)
    }

    private static func kindName(_ kind: Leaf.IconKind) -> String {
        switch kind {
        case .blueFolder: return "folder"
        case .appBundle(let path): return "app \(URL(fileURLWithPath: path).lastPathComponent)"
        case .terminalCLI: return "terminal"
        case .pkgInstaller: return "package"
        }
    }

    // MARK: - Cleanup

    @Test func everyJunkCategoryMapsAsBefore() {
        let expected: [JunkItem.Category: SubCategory] = [
            .userCache: .userCache, .systemCache: .systemCache, .userLogs: .userLogs, .systemLogs: .systemLogs,
            .brokenPreferences: .brokenLoginItems, .brokenDownloads: .brokenLoginItems,
            .xcodeDerivedData: .xcodeData, .xcodeArchives: .xcodeData,
            .xcodeSimulators: .xcodeData, .aiFiles: .aiJunkFiles, .trashFolders: .macintoshHDTrash,
            .universalBinaries: .universalBinaries,
        ]
        #expect(Set(expected.keys) == Set(JunkItem.Category.allCases))
        for category in JunkItem.Category.allCases {
            let leaves = JunkSweepScreen.mapJunkResultToLeaves(
                JunkScanResult(items: [JunkSweepUpkeepFixtures.junk("x", bytes: 1, category, safe: false)]))
            #expect(leaves.map(\.subCategory) == [expected[category]], "\(category)")
        }
        let leaves = Self.leaves
        #expect(leaves.map(\.path) == JunkSweepUpkeepFixtures.junk.map(\.url.path))
        // A leaf starts ticked when its item is safe to select, except in the Trash, which Clarify never ticks
        // (ADR-CLARIFY-2026-10-29-004, spec 027).
        #expect(
            leaves.map(\.isSelected)
                == JunkSweepUpkeepFixtures.junk.map { $0.isSafeToAutoSelect && $0.category != .trashFolders })
        #expect(leaves.map(\.title)[6] == "Project")
        #expect(leaves.map(\.title)[0] == "com.apple.Safari")
        #expect(
            leaves.map { Self.kindName($0.iconKind) } == [
                "folder", "folder", "folder", "folder", "folder", "folder", "folder", "folder", "terminal", "folder",
                "package", "folder",
            ])
        let others = JunkSweepScreen.mapJunkResultToLeaves(
            JunkScanResult(items: [
                JunkItem(
                    url: URL(fileURLWithPath: "/Applications/Old.app"), sizeBytes: 1, category: .trashFolders,
                    isSafeToAutoSelect: true),
                JunkItem(
                    url: URL(fileURLWithPath: "/tmp/Setup.DMG"), sizeBytes: 1, category: .aiFiles,
                    isSafeToAutoSelect: true),
            ]))
        #expect(others.map { Self.kindName($0.iconKind) } == ["app Old.app", "package"])
    }

    /// Junk Sweep's groups are the ones a scan fills and Clean can act on: Universal Binaries, whose code Clean cuts out
    /// of apps, but no Language Files, which Clean would remove from inside apps (spec 30-012, R3.b; spec 30-010, R3.a).
    @Test func cleanupsGroupsAreTheOnesItCanClean() {
        #expect(
            SubCategory.allCases.map(\.rawValue) == [
                "User Cache Files", "System Cache Files", "User Log Files", "System Log Files", "Broken Login Items",
                "Universal Binaries", "Xcode Data", "AI Caches & Models", "Trash",
            ])
    }

    /// The scanning screen names the step that runs: the junk scan reports each fraction just before its next step
    /// starts (`JunkScanner.scanAllJunk`), so the text after a report is that next step's.
    @Test func theScanSubtitleNamesTheStepThatRuns() {
        let caches = "Scanning ~/Library/Caches..."
        let systemCaches = "Scanning /Library/Caches..."
        let logs = "Scanning System & User Logs..."
        let xcode = "Scanning Xcode DerivedData & Archives..."
        let ai = "Scanning AI Files..."
        let universal = "Scanning Universal Binaries..."
        let items = "Scanning Broken Login Items & Preferences..."
        let trash = "Scanning Trash Folders & Incomplete Downloads..."
        let expected: [(Double, String)] = [
            (0.0, caches), (0.06, caches), (0.22, systemCaches), (0.34, logs), (0.48, xcode), (0.64, ai),
            (0.72, universal), (0.80, items), (0.88, trash), (1.0, trash),
        ]
        for (fraction, text) in expected {
            #expect(JunkSweepScreen.scanSubtitle(for: fraction) == text, "\(fraction)")
        }
    }

    /// Cleaning takes only the ticked leaves of its scope, and nothing when none is ticked.
    @Test func cleaningTakesOnlyTheSelection() {
        let leaves = [
            Self.leaf("a", .userCache, selected: false), Self.leaf("b", .userCache, selected: true),
            Self.leaf("c", .systemLogs, selected: true), Self.leaf("d", .userCache, bytes: 0, selected: false),
        ]
        #expect(JunkSweepScreen.cleanTargets(leaves, for: [.userCache]).map(\.title) == ["b"])
        #expect(JunkSweepScreen.cleanTargets(leaves, for: [.xcodeData]).isEmpty)
        let none = leaves.map { leaf -> Leaf in
            var leaf = leaf
            leaf.isSelected = false
            return leaf
        }
        #expect(JunkSweepScreen.cleanTargets(none, for: [.userCache]).isEmpty)

        var selected = leaves
        JunkSweepScreen.setSelection(&selected, for: [.userCache], selected: true)
        #expect(selected.map(\.isSelected) == [true, true, true, false], "a leaf of 0 bytes stays unselected")
        JunkSweepScreen.setSelection(&selected, for: [.userCache, .systemLogs], selected: false)
        #expect(selected.map(\.isSelected) == [false, false, false, false])
    }

    /// A Clean counts only what went to the Trash: a leaf that stayed keeps its row with its reason and its bytes, and
    /// nothing is counted when nothing moved, never what the leaves were expected to free (spec 007, R2).
    @Test func aCleanCountsOnlyWhatWentToTheTrash() {
        let junk = [
            JunkSweepUpkeepFixtures.junk("Library/Caches/a", bytes: 9_000, .userCache, safe: true),
            JunkSweepUpkeepFixtures.junk(".Trash/b", bytes: 5_000, .trashFolders, safe: true),
            JunkSweepUpkeepFixtures.junk("Library/Caches/c", bytes: 2_000, .userCache, safe: true),
        ]
        let leaves = JunkSweepScreen.mapJunkResultToLeaves(JunkScanResult(items: junk))
        let inTrash = "Already in the Trash. Empty the Trash in Finder to free its space."

        let some = JunkSweepScreen.cleanResult(
            of: leaves,
            outcomes: [
                RemovalOutcome(url: junk[0].url, status: .moved(bytes: 7_000)),
                RemovalOutcome(url: junk[1].url, status: .refused(.inTrash)),
            ])
        let none = JunkSweepScreen.cleanResult(
            of: Array(leaves.prefix(2)),
            outcomes: [
                RemovalOutcome(url: junk[0].url, status: .failed(.noPermission)),
                RemovalOutcome(url: junk[1].url, status: .refused(.inTrash)),
            ])

        #expect(some.movedIDs == [leaves[0].id])
        #expect(some.freedBytes == 7_000)
        #expect(
            some.notes == [leaves[1].id: inTrash, leaves[2].id: "It could not be moved to the Trash."],
            "a leaf the engine says nothing about stays")
        #expect(some.keptBytes == 7_000)
        #expect(none.movedIDs.isEmpty)
        #expect(none.freedBytes == 0)
        #expect(
            none.notes == [
                leaves[0].id: "macOS did not let Clarify move it. Move it to the Trash in Finder.",
                leaves[1].id: inTrash,
            ])
        #expect(none.keptBytes == 14_000)
    }

    /// Two hundred lists of random leaves, every scope of one subcategory, the whole list, the core five, and scopes
    /// that list a subcategory twice.
    @Test func theTotalsAreTheOldSums() {
        var random = SplitMix64(seed: 2026_10_28)
        let subs = SubCategory.allCases
        let scopes: [[SubCategory]] =
            subs.map { [$0] } + [
                subs, Self.core, [], [.userCache, .userCache], [.xcodeData, .aiJunkFiles, .xcodeData],
            ]
        for _ in 0..<200 {
            let leaves = (0..<Int(random.next() % 40)).map { index in
                Self.leaf(
                    "\(index)", subs[Int(random.next() % UInt64(subs.count))], bytes: Int64(random.next() % 1_000_000),
                    selected: random.next() % 2 == 0, count: Int(random.next() % 50) + 1)
            }
            let totals = JunkSweepTotals(leaves)
            for scope in scopes {
                #expect(totals.total(for: scope) == Self.oldTotalBytes(leaves, for: scope))
                #expect(totals.selected(for: scope) == Self.oldSelectedBytes(leaves, for: scope))
                #expect(totals.selectedCount(for: scope) == Self.oldSelectedItemCount(leaves, for: scope))
            }
        }
    }

    @Test func theListShowsTheLeavesTheSearchMatches() {
        let leaves = [
            Self.leaf("Caches", .userCache), Self.leaf("Café", .userCache), Self.leaf("cache", .systemCache),
            Self.leaf("Logs", .userCache),
        ]
        for sub in SubCategory.allCases {
            for search in ["", "CACHE", "cafe", "Café", "s"] {
                #expect(
                    JunkSweepScreen.visibleLeaves(leaves, in: sub, searchText: search).map(\.element.id)
                        == Self.oldShownLeafIDs(leaves, sub: sub, searchText: search))
            }
        }
        #expect(JunkSweepScreen.visibleLeaves(leaves, in: .userCache, searchText: "CACHE").map(\.index) == [0])
        #expect(JunkSweepScreen.visibleLeaves(leaves, in: .userCache, searchText: "cafe").isEmpty)
        #expect(JunkSweepScreen.visibleLeaves(leaves, in: .userCache, searchText: "").map(\.index) == [0, 1, 3])
    }

    /// In the manager, Select All and None, the Select summary, the footer and Clean Up take the leaves the search
    /// shows: a leaf it hides keeps its tick and is never cleaned, and the bento's buttons pass no search (T11 review).
    @Test func cleanUpTakesOnlyTheLeavesTheSearchShows() throws {
        var leaves = [
            Self.leaf("Chrome", .userCache, selected: false), Self.leaf("Slack", .userCache, selected: true),
            Self.leaf("Chrome Helper", .userCache, selected: false),
        ]
        let screen = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Features/JunkSweep/JunkSweepScreen.swift"),
            encoding: .utf8)

        JunkSweepScreen.setSelection(&leaves, for: [.userCache], selected: true, searchText: "chrome")

        #expect(leaves.map(\.isSelected) == [true, true, true])
        #expect(
            JunkSweepScreen.cleanTargets(leaves, for: [.userCache], searchText: "chrome").map(\.title) == [
                "Chrome", "Chrome Helper",
            ])
        #expect(JunkSweepScreen.cleanTargets(leaves, for: [.userCache]).count == 3)
        #expect(JunkSweepScreen.selectionSummary(leaves, for: .userCache, searchText: "slack") == .all)
        #expect(JunkSweepScreen.selectionSummary(leaves, for: .userCache, searchText: "chrome") == .all)
        JunkSweepScreen.setSelection(&leaves, for: [.userCache], selected: false, searchText: "chrome")
        #expect(leaves.map(\.isSelected) == [false, true, false])
        #expect(screen.contains("setSelection(for: [sub], selected: true, searchText: searchText)"))
        #expect(screen.contains("Self.selectionSummary(leafItems, for: sub, searchText: searchText).text"))
        #expect(screen.contains("cleanSubCategories(footerScope, searchText: searchText)"))
        #expect(screen.contains("JunkSweepTotals(leafItems.filter { Self.matches($0, searchText) })"))
    }

    /// A leaf a Clean left in a staging folder keeps where it waits: its row shows the whole note with Show in Finder,
    /// and the completion lists it (SPEC-CLARIFY-2026-11-30-001, R2.c).
    @Test func aLeafLeftInStagingShowsWhereItWaits() throws {
        let leaf = try #require(
            JunkSweepScreen.mapJunkResultToLeaves(JunkScanResult(items: JunkSweepUpkeepFixtures.junk)).first)
        let place = URL(fileURLWithPath: "/private/var/tmp/clarify-symbols.AB12/com.apple.coresymbolicationd")
        let url = try #require(leaf.sourceJunkItem?.url)
        let result = JunkSweepScreen.cleanResult(
            of: [leaf], outcomes: [RemovalOutcome(url: url, status: .failed(.leftInStaging(place)))])
        let screen = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Features/JunkSweep/JunkSweepScreen.swift"),
            encoding: .utf8)

        #expect(result.locations == [leaf.id: place])
        #expect(result.waiting == [leaf.id: .failed(.leftInStaging(place))])
        #expect(screen.contains("cleanupLocations = result.locations"))
        #expect(screen.contains("cleanupWaiting = result.waiting"))
        #expect(screen.contains("StagedPlaceButton(place: place, accent: clarifyMagenta)"))
        #expect(screen.contains("waiting: leafItems.compactMap { cleanupWaiting[$0.id] }"))
        // Every note keeps up to three lines, so one naming a folder only an administrator can open keeps its path
        // too (T11 review F5).
        let note = try #require(screen.range(of: "Text(verbatim: note)"))
        #expect(screen[note.upperBound...].prefix { $0 != "}" }.contains(".lineLimit(3)"))
    }

    // MARK: - Performance

    /// After a startup removal that left items, the completion says how many stayed and names them after those it
    /// moved; with none left it names only those (spec 009, R2; spec 025, R2.c).
    @Test func theCompletionNamesTheStartupItemsThatStayed() {
        let left = UpkeepScreen.removalCompletion(removed: ["a.plist"], notRemoved: ["b.plist", "c.plist"]).details
        let none = UpkeepScreen.removalCompletion(removed: ["a.plist"], notRemoved: []).details

        #expect(left.last.map { "\($0.label)|\($0.value)" } == "2 items could not be removed|b.plist, c.plist")
        #expect(none.map { "\($0.label)|\($0.value)" } == ["Removed|a.plist"])
    }

    @Test func theStartupListsAreTheOldOnes() {
        let items = JunkSweepUpkeepFixtures.startupItems
        for tab in UpkeepScreen.SectionTab.allCases where tab != .extensions {
            #expect(
                UpkeepScreen.selectedStartupCount(items, tab: tab) == Self.oldSelectedStartupCount(items, tab: tab)
            )
            for search in ["", "DROP", "com.", "nothing"] {
                #expect(
                    UpkeepScreen.visibleStartupItems(items, tab: tab, searchText: search).map(\.element.id)
                        == Self.oldShownStartupIDs(items, tab: tab, searchText: search))
            }
            let targets = UpkeepScreen.startupRemovalTargets(items, tab: tab)
            #expect(
                targets.allSatisfy { $0.isSelectedForRemoval && $0.kind == UpkeepScreen.startupKind(for: tab) })
        }
        #expect(UpkeepScreen.selectedStartupCount(items, tab: .loginItems) == 1)
        #expect(UpkeepScreen.selectedStartupCount(items, tab: .backgroundItems) == 2)
        #expect(UpkeepScreen.startupRemovalTargets(items, tab: .loginItems).map(\.name) == ["Dropbox"])

        var all = items
        UpkeepScreen.setAllStartupSelection(&all, tab: .backgroundItems, selected: true)
        #expect(all.map(\.isSelectedForRemoval) == [true, false, false, true, true, true, true])
        UpkeepScreen.setAllStartupSelection(&all, tab: .loginItems, selected: false)
        #expect(all.map(\.isSelectedForRemoval) == [false, false, false, true, true, true, true])

        let tasks = JunkSweepUpkeepFixtures.tasks
        #expect(UpkeepScreen.visibleTasks(tasks, searchText: "").map(\.index) == [2, 0, 1])
        #expect(
            UpkeepScreen.visibleTasks(tasks, searchText: "SPOTLIGHT").map(\.element.kind) == [.rebuildSpotlight])
    }
}

/// A seeded generator, so the random lists are the same on every run.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension HostedViewTests {
    /// Junk Sweep's Clean Up and Upkeep's Run and Remove, clicked as the owner would, with engines that record what
    /// they are asked and clean, run and remove nothing; and a scan letting go of the icons of the last one.
    @Suite("Cleanup and Performance flows")
    @MainActor
    struct JunkSweepUpkeepFlows {
        private final class ResultStates {
            var states: [Bool] = []

            func record(_ showsResults: Bool) {
                states.append(showsResults)
            }
        }

        private static let size = NSSize(width: 947, height: 720)
        private static let done = NSPoint(x: 473.5, y: 720 - 669)

        private static func blankIcons() -> FileIconCache {
            FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
        }

        /// Every results stage says once, as it appears, that the screen shows its results; the intro and the scan say
        /// it does not, and the completed stage says nothing.
        @Test func eachStageSaysWhetherItShowsResults() async throws {
            try await preservingDefaults {
                let leaves = JunkSweepScreen.mapJunkResultToLeaves(JunkScanResult(items: JunkSweepUpkeepFixtures.junk))
                let cleanupStages: [JunkSweepScreen.Stage] = [
                    .intro, .scanning, .bentoSummary, .focusedJunkFiles, .focusedAIFiles, .focusedUniversalBinaries,
                    .focusedTrashFolders, .focusedXcodeData, .fullManager(.junkFiles), .fullManager(.trashFolders),
                    .completed,
                ]
                let performanceStages: [UpkeepScreen.Stage] = [
                    .intro, .scanning, .bentoSummary, .focusedReview(.maintenance), .focusedReview(.backgroundItems),
                    .fullManager(.loginItems), .completed,
                ]
                var cleanup: [[Bool]] = []
                var performance: [[Bool]] = []

                for stage in cleanupStages {
                    let results = ResultStates()
                    let window = HostedView(
                        JunkSweepScreen(
                            engine: RecordingJunkScanner(), initialStage: stage, leafItems: leaves,
                            icons: Self.blankIcons(), onResultsStateChanged: results.record),
                        size: Self.size)
                    await window.settle()
                    cleanup.append(results.states)
                    window.close()
                }
                for stage in performanceStages {
                    let results = ResultStates()
                    let window = HostedView(
                        UpkeepScreen(
                            engine: RecordingPerformanceMaintainer(), helperClient: FakeCommandRunner(),
                            appQuitter: FakeAppQuitter(),
                            initialStage: stage, tasks: JunkSweepUpkeepFixtures.tasks,
                            startupItems: JunkSweepUpkeepFixtures.startupItems, icons: Self.blankIcons(),
                            onResultsStateChanged: results.record),
                        size: Self.size)
                    await window.settle()
                    performance.append(results.states)
                    window.close()
                }

                let cleanupExpected: [[Bool]] = [
                    [false], [false], [true], [true], [true], [true], [true], [true], [true], [true], [],
                ]
                let performanceExpected: [[Bool]] = [[false], [false], [true], [true], [true], [true], []]
                #expect(cleanup == cleanupExpected)
                #expect(performance == performanceExpected)
            }
        }

        /// With no Junk Files leaf ticked, the bento's Clean asks to clean nothing.
        @Test func theBentosCleanCleansNothingWhenNothingIsTicked() async throws {
            try await preservingDefaults {
                let leaves = JunkSweepScreen.mapJunkResultToLeaves(JunkScanResult(items: JunkSweepUpkeepFixtures.junk))
                    .map { leaf -> JunkSweepScreen.CleanupLeafItem in
                        var leaf = leaf
                        leaf.isSelected = false
                        return leaf
                    }
                let engine = RecordingJunkScanner()
                let window = HostedView(
                    JunkSweepScreen(
                        engine: engine, initialStage: .bentoSummary, leafItems: leaves, icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // The Junk Files card's Clean.
                window.click(at: NSPoint(x: 276, y: 720 - 642))
                try await window.wait { !engine.cleanings.isEmpty }

                #expect(engine.cleanings.isEmpty)
            }
        }

        /// A leaf the Clean could not move stays in the list and on the cards, while the leaves it moved leave
        /// (spec 007, R2).
        @Test func aLeafTheCleanCouldNotMoveStays() async throws {
            try await preservingDefaults {
                let leaves = JunkSweepScreen.mapJunkResultToLeaves(JunkScanResult(items: JunkSweepUpkeepFixtures.junk))
                let refused = JunkSweepUpkeepFixtures.root.appendingPathComponent("Library/Logs/DiagnosticReports")
                let engine = RecordingJunkScanner(statuses: [refused.path: .refused(.inTrash)])
                let results = ResultStates()
                let window = HostedView(
                    JunkSweepScreen(
                        engine: engine, initialStage: .focusedJunkFiles, leafItems: leaves, icons: Self.blankIcons(),
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // Clean Up, then Done.
                window.click(at: NSPoint(x: 871.5, y: 720 - 684))
                try await window.wait { !engine.cleanings.isEmpty }
                await window.settle()
                window.click(at: Self.done)
                try await window.wait { results.states.count == 2 }
                let shown = try await window.settledPixels()

                let asked = engine.cleanings.first?.map(\.url) ?? []
                let moved = Set(asked).subtracting([refused])
                let left = leaves.filter { !moved.contains(URL(fileURLWithPath: $0.path)) }
                let expected = HostedView(
                    JunkSweepScreen(
                        engine: RecordingJunkScanner(), initialStage: .bentoSummary, leafItems: left,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { expected.close() }
                await expected.settle()
                #expect(asked.contains(refused))
                #expect(left.count == leaves.count - asked.count + 1)
                #expect(shown == (try await expected.settledPixels()), "the cards still count the leaf that stayed")
            }
        }

        @Test func cleanUpCleansTheJunkFilesLeftSelected() async throws {
            try await preservingDefaults {
                let leaves = JunkSweepScreen.mapJunkResultToLeaves(JunkScanResult(items: JunkSweepUpkeepFixtures.junk))
                let engine = RecordingJunkScanner()
                let results = ResultStates()
                let window = HostedView(
                    JunkSweepScreen(
                        engine: engine, initialStage: .focusedJunkFiles, leafItems: leaves, icons: Self.blankIcons(),
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // Untick System Cache Files' only leaf, then Clean Up.
                window.click(at: NSPoint(x: 334.5, y: 720 - 196))
                await window.settle()
                window.click(at: NSPoint(x: 871.5, y: 720 - 684))
                try await window.wait { !engine.cleanings.isEmpty }
                await window.settle()
                window.click(at: Self.done)
                try await window.wait { results.states.count == 2 }
                let shown = try await window.settledPixels()

                // The selected leaves of the six Junk Files subcategories, the one of 0 bytes too, in order, and not
                // the one unticked.
                #expect(
                    engine.cleanings.first?.map(\.url.lastPathComponent) == [
                        "com.google.Chrome", "Electron", "DiagnosticReports", "old.plist", "movie.mp4.download",
                    ])
                let cleaned = Set(engine.cleanings.first?.map(\.url) ?? [])
                // What is left, with System Cache Files' leaf unticked as the click left it.
                let left = leaves.filter { !cleaned.contains(URL(fileURLWithPath: $0.path)) }.map { leaf in
                    var leaf = leaf
                    leaf.isSelected = leaf.isSelected && leaf.subCategory != .systemCache
                    return leaf
                }
                let expected = HostedView(
                    JunkSweepScreen(
                        engine: RecordingJunkScanner(), initialStage: .bentoSummary, leafItems: left,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { expected.close() }
                await expected.settle()
                #expect(shown == (try await expected.settledPixels()), "the cards still count what was cleaned")
            }
        }

        @Test func runRunsTheSelectedTasksInOrderEvenWhenOneFails() async throws {
            try await preservingDefaults {
                let engine = RecordingPerformanceMaintainer(failing: .rebuildSpotlight)
                // Every task ticked, so the one that fails has one before it and one after.
                let tasks = JunkSweepUpkeepFixtures.tasks.map { task in
                    var task = task
                    task.isSelected = true
                    return task
                }
                let window = HostedView(
                    UpkeepScreen(
                        engine: engine, helperClient: FakeCommandRunner(), appQuitter: FakeAppQuitter(),
                        initialStage: .focusedReview(.maintenance),
                        tasks: tasks, startupItems: [], icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: NSPoint(x: 888, y: 720 - 684))
                try await window.wait { engine.tasksRun.count == 3 }

                #expect(engine.tasksRun == [.flushDNS, .rebuildSpotlight, .vacuumMailDatabase])
            }
        }

        @Test func removeRemovesTheSelectedBackgroundItems() async throws {
            try await preservingDefaults {
                let items = JunkSweepUpkeepFixtures.startupItems
                let engine = RecordingPerformanceMaintainer()
                let results = ResultStates()
                let window = HostedView(
                    UpkeepScreen(
                        engine: engine, helperClient: FakeCommandRunner(), appQuitter: FakeAppQuitter(),
                        initialStage: .focusedReview(.backgroundItems),
                        tasks: JunkSweepUpkeepFixtures.tasks, startupItems: items, icons: Self.blankIcons(),
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: NSPoint(x: 875, y: 720 - 684))
                try await window.wait { !engine.removals.isEmpty }
                await window.settle()
                window.click(at: Self.done)
                try await window.wait { results.states.count == 2 }
                let shown = try await window.settledPixels()

                let ticked = ["com.example.updater", "com.vendor.sync"]
                #expect(engine.removals.map { $0.map(\.name) } == [ticked])
                let expected = HostedView(
                    UpkeepScreen(
                        engine: RecordingPerformanceMaintainer(), helperClient: FakeCommandRunner(),
                        appQuitter: FakeAppQuitter(),
                        initialStage: .bentoSummary, tasks: JunkSweepUpkeepFixtures.tasks,
                        startupItems: items.filter { !ticked.contains($0.name) }, icons: Self.blankIcons()),
                    size: Self.size)
                defer { expected.close() }
                await expected.settle()
                #expect(shown == (try await expected.settledPixels()), "the cards still count what was removed")
            }
        }

        /// A startup item the removal could not move stays in the list, ticked, and the completion counts only the
        /// items moved, names them and those that stayed, under a part-done title; a Run afterwards names none (spec
        /// 009, R2; spec 025, R2).
        @Test func aStartupItemTheRemovalCouldNotMoveStays() async throws {
            try await preservingDefaults {
                let items = JunkSweepUpkeepFixtures.startupItems
                let sync = try #require(items.first { $0.name == "com.vendor.sync" })
                let engine = RecordingPerformanceMaintainer(statuses: [sync.path.path: .refused(.forAllUsers)])
                let results = ResultStates()
                let window = HostedView(
                    UpkeepScreen(
                        engine: engine, helperClient: FakeCommandRunner(), appQuitter: FakeAppQuitter(),
                        initialStage: .focusedReview(.backgroundItems),
                        tasks: JunkSweepUpkeepFixtures.tasks, startupItems: items, icons: Self.blankIcons(),
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // Remove, then Done.
                window.click(at: NSPoint(x: 875, y: 720 - 684))
                try await window.wait { !engine.removals.isEmpty }
                let completion = try await window.settledPixels()
                window.click(at: Self.done)
                try await window.wait { results.states.count == 2 }
                let bento = try await window.settledPixels()
                // The Background Items card's Review, then Remove again: com.vendor.sync is still ticked.
                window.click(at: NSPoint(x: 847, y: 720 - 642))
                await window.settle()
                window.click(at: NSPoint(x: 875, y: 720 - 684))
                try await window.wait { engine.removals.count == 2 }
                let again = try await window.settledPixels()
                // Done, then the bento's Run Tasks.
                window.click(at: Self.done)
                let bentoAgain = try await window.settledPixels(after: again)
                window.click(at: NSPoint(x: 290.5, y: 720 - 642))
                try await window.wait { engine.tasksRun.count == 2 }
                let run = try await window.settledPixels(after: bentoAgain)

                @MainActor func completionPixels(_ completion: UpkeepScreen.Completion) async throws -> Data {
                    let expected = HostedView(
                        VStack(spacing: 0) {
                            JunkSweepCompleteView(
                                title: completion.title, cleanedMetric: completion.metric,
                                subtitle: completion.subtitle, details: completion.details,
                                accentColor: ModuleTheme.upkeep.primaryAccent
                            ) {}
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity),
                        size: Self.size)
                    defer { expected.close() }
                    await expected.settle()
                    return try await expected.settledPixels()
                }
                let expectedBento = HostedView(
                    UpkeepScreen(
                        engine: RecordingPerformanceMaintainer(), helperClient: FakeCommandRunner(),
                        appQuitter: FakeAppQuitter(),
                        initialStage: .bentoSummary, tasks: JunkSweepUpkeepFixtures.tasks,
                        startupItems: items.filter { $0.name != "com.example.updater" }, icons: Self.blankIcons()),
                    size: Self.size)
                defer { expectedBento.close() }
                await expectedBento.settle()
                #expect(
                    engine.removals.map { $0.map(\.name) } == [
                        ["com.example.updater", "com.vendor.sync"], ["com.vendor.sync"],
                    ])
                let partly = UpkeepScreen.Completion(
                    title: "Background items partly removed", metric: "1 Item", subtitle: "moved to the Trash",
                    details: [("Removed", "com.example.updater"), ("One item could not be removed", "com.vendor.sync")])
                #expect(completion == (try await completionPixels(partly)))
                let expectedBentoPixels = try await expectedBento.settledPixels()
                #expect(bento == expectedBentoPixels, "the cards still count the item that stayed")
                let ran = UpkeepScreen.Completion(
                    title: "All tasks done!", metric: "2 Tasks", subtitle: "completed successfully",
                    details: [])
                #expect(run == (try await completionPixels(ran)), "a Run names no startup item")
            }
        }

        /// A scan lets go of the icons fetched for the last one, so an icon changed on disk shows from the next scan on.
        @Test func aScanLetsGoOfTheLastScansIcons() async throws {
            try await preservingDefaults {
                var fetched: [String] = []
                @MainActor func counting() -> FileIconCache {
                    FileIconCache(fetch: { path in
                        fetched.append(path)
                        return NSImage(size: NSSize(width: 16, height: 16))
                    })
                }
                let cleanupIcons = counting()
                let performanceIcons = counting()
                _ = cleanupIcons.icon(forFile: "/tmp/clarify-tests-cleanup/cleanup")
                _ = performanceIcons.icon(forFile: "/tmp/clarify-tests-cleanup/performance")
                let results = ResultStates()
                let cleanup = HostedView(
                    JunkSweepScreen(
                        engine: RecordingJunkScanner(), initialStage: .intro, leafItems: [], icons: cleanupIcons,
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { cleanup.close() }
                let performance = HostedView(
                    UpkeepScreen(
                        engine: RecordingPerformanceMaintainer(), helperClient: FakeCommandRunner(),
                        appQuitter: FakeAppQuitter(),
                        initialStage: .intro,
                        tasks: [], startupItems: [], icons: performanceIcons, onResultsStateChanged: results.record),
                    size: Self.size)
                defer { performance.close() }
                await cleanup.settle()
                await performance.settle()
                let scans = [cleanup.scanButtons.first?.action, performance.scanButtons.first?.action].compactMap { $0 }
                #expect(scans.count == 2)

                for scan in scans {
                    scan()
                }
                try await cleanup.wait { results.states.filter { $0 }.count == 2 }
                _ = cleanupIcons.icon(forFile: "/tmp/clarify-tests-cleanup/cleanup")
                _ = performanceIcons.icon(forFile: "/tmp/clarify-tests-cleanup/performance")

                #expect(fetched.filter { $0.hasSuffix("/cleanup") }.count == 2)
                #expect(fetched.filter { $0.hasSuffix("/performance") }.count == 2)
            }
        }
    }
}
