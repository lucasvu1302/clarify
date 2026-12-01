import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Cleanup shows the Trash without ever ticking it, says what a Clean did, and keeps its list in the order its Sort
/// names (SPEC-CLARIFY-2026-10-29-027, ADR-CLARIFY-2026-10-29-004).
@Suite("Cleanup Trash and completion")
struct JunkSweepTrashAndTitleTests {
    private typealias Leaf = JunkSweepScreen.CleanupLeafItem

    private static func leaf(
        _ title: String, _ sub: JunkSweepScreen.SubCategory, bytes: Int64 = 10, selected: Bool = false,
        url: URL? = nil
    ) -> Leaf {
        Leaf(
            subCategory: sub, title: title, path: "/tmp/clarify-tests-cleanup/\(title)", iconKind: .blueFolder,
            sizeBytes: bytes, itemCount: 1, isSelected: selected, hasChevron: false, hasSparkleButton: false,
            sourceJunkItem: url.map {
                JunkItem(url: $0, sizeBytes: bytes, category: .userCache, isSafeToAutoSelect: true)
            }
        )
    }

    /// No action ticks a row of the Trash, which Clarify never cleans, and no Clean takes one; every other row still
    /// ticks (R1.b, R1.c, INV1).
    @Test func noActionTicksTheTrash() {
        var leaves = [Self.leaf("cache", .userCache), Self.leaf("old.zip", .macintoshHDTrash, bytes: 2_048)]

        JunkSweepScreen.setSelection(&leaves, for: JunkSweepScreen.SubCategory.allCases, selected: true)

        #expect(leaves[0].isSelected)
        #expect(!leaves[1].isSelected, "selecting the Trash's scope ticks none of its rows")
        #expect(!JunkSweepScreen.tapped(leaves[1]).isSelected, "a click on a Trash row does not tick it")
        #expect(JunkSweepScreen.tapped(Self.leaf("log", .userLogs)).isSelected, "a click on any other row ticks it")
        #expect(!leaves[1].canBeTicked)
        #expect(leaves[0].canBeTicked)
        let ticked = Self.leaf("ticked.zip", .macintoshHDTrash, selected: true)
        #expect(JunkSweepScreen.cleanTargets([ticked], for: [.macintoshHDTrash]).isEmpty)
    }

    /// The completion's title and words say whether a Clean moved everything, part or nothing (R3.a, R3.b, U2).
    @Test func theCompletionSaysWhatTheCleanDid() {
        let all = JunkSweepScreen.completionText(movedCount: 3, keptCount: 0)
        let part = JunkSweepScreen.completionText(movedCount: 1, keptCount: 1)
        let none = JunkSweepScreen.completionText(movedCount: 0, keptCount: 2)

        #expect(all.title == "Cleanup complete!")
        #expect(all.subtitle == "of Junk successfully cleaned")
        #expect(part.title == "Cleanup partly done")
        #expect(part.subtitle == "of Junk successfully cleaned")
        #expect(none.title == "Nothing was cleaned")
        #expect(none.subtitle == "of Junk cleaned")
    }

    /// The completion's lines are what each subcategory moved to the Trash, from each leaf's own outcome; a leaf that
    /// stayed adds nothing (R3.c).
    @Test func theCompletionLinesAreWhatEachSubcategoryMoved() {
        let cache = URL(fileURLWithPath: "/tmp/clarify-tests-cleanup/cache")
        let log = URL(fileURLWithPath: "/tmp/clarify-tests-cleanup/log")
        let model = URL(fileURLWithPath: "/tmp/clarify-tests-cleanup/model")
        let leaves = [
            Self.leaf("cache", .userCache, bytes: 9_000, url: cache),
            Self.leaf("log", .userLogs, bytes: 1_000, url: log),
            Self.leaf("model", .aiJunkFiles, bytes: 4_000, url: model),
        ]

        let freed = JunkSweepScreen.freedBytes(
            of: leaves,
            outcomes: [
                RemovalOutcome(url: cache, status: .moved(bytes: 7_000)),
                RemovalOutcome(url: log, status: .refused(.inTrash)),
                RemovalOutcome(url: model, status: .failed(.noPermission)),
            ])

        #expect(freed[.userCache] == 7_000)
        #expect(freed[.userLogs] == nil)
        #expect(freed[.aiJunkFiles] == nil)
    }

    /// A Trash item the scanner marks safe to select still starts unticked, so no row starts ticked that a click
    /// cannot untick (R1, review note of 2026-10-29).
    @Test func aTrashItemMarkedSafeStartsUnticked() {
        let leaves = JunkSweepScreen.mapJunkResultToLeaves(
            JunkScanResult(items: [
                JunkSweepUpkeepFixtures.junk(".Trash/old.zip", bytes: 2_048, .trashFolders, safe: true),
                JunkSweepUpkeepFixtures.junk("Library/Caches/a", bytes: 9_000, .userCache, safe: true),
            ]))

        #expect(!leaves[0].isSelected)
        #expect(leaves[1].isSelected)
    }

    /// The completion has a line for every group a Clean can act on, Universal Binaries after Junk Files, and none for
    /// the Trash, which Clean never moves (R3.c; spec 30-012, R3.d).
    @Test func theCompletionHasALineForEachGroupCleanMoves() {
        let lines = JunkSweepScreen.completionLines(
            [.userCache: 7_000, .aiJunkFiles: 50, .macintoshHDTrash: 9], core: [.systemCache, .userCache])

        #expect(lines.map(\.label) == ["Junk Files", "Universal Binaries", "AI Files", "Xcode Data"])
        #expect(lines[0].bytes == 7_000)
        #expect(lines[1].bytes == 0)
        #expect(lines[2].bytes == 50)
        #expect(lines[3].bytes == 0)
    }

    /// A scan's results arrive in the order the Sort menu names, whatever order the scan found them in (R4.a, R4.b).
    @Test func newResultsArriveInTheSortOrder() {
        let result = JunkScanResult(items: [
            JunkSweepUpkeepFixtures.junk("Library/Caches/b-small", bytes: 10, .userCache, safe: true),
            JunkSweepUpkeepFixtures.junk("Library/Caches/a-big", bytes: 900, .userCache, safe: true),
            JunkSweepUpkeepFixtures.junk("Library/Caches/c-mid", bytes: 300, .userCache, safe: true),
        ])

        #expect(JunkSweepScreen.leaves(from: result, sortedBy: "Size").map(\.title) == ["a-big", "c-mid", "b-small"])
        #expect(JunkSweepScreen.leaves(from: result, sortedBy: "Name").map(\.title) == ["a-big", "b-small", "c-mid"])
    }

    /// The list is in the order the Sort menu names, whatever order the scan found the leaves in (R4.a, R4.b).
    @Test func theListKeepsTheSortOrder() {
        let scanned = [
            Self.leaf("b-small", .userCache, bytes: 10), Self.leaf("a-big", .userCache, bytes: 900),
            Self.leaf("c-mid", .userCache, bytes: 300),
        ]

        #expect(JunkSweepScreen.sorted(scanned, by: "Size").map(\.title) == ["a-big", "c-mid", "b-small"])
        #expect(JunkSweepScreen.sorted(scanned, by: "Name").map(\.title) == ["a-big", "b-small", "c-mid"])
    }

    @Suite("Cleanup Trash card")
    @MainActor
    struct Hosted {
        private final class Opens {
            var count = 0
        }

        private static let size = NSSize(width: 947, height: 720)
        static let openTrash = NSPoint(x: 836, y: 720 - 454)

        /// The Trash card's Open Trash opens the Trash in Finder and cleans nothing (R2.a).
        @Test func openTrashOpensTheTrashAndCleansNothing() async throws {
            try await preservingDefaults {
                let leaves = [
                    JunkSweepTrashAndTitleTests.leaf("cache", .userCache, bytes: 5_000_000, selected: true),
                    JunkSweepTrashAndTitleTests.leaf("old.zip", .macintoshHDTrash, bytes: 6_000_000),
                ]
                let engine = RecordingJunkScanner()
                let opens = Opens()
                let window = HostedView(
                    JunkSweepScreen(
                        engine: engine, initialStage: .bentoSummary, leafItems: leaves,
                        icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) }),
                        openTrash: { opens.count += 1 }),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.openTrash)
                try await window.wait { opens.count > 0 }

                #expect(opens.count == 1)
                #expect(engine.cleanings.isEmpty)
            }
        }
    }
}
