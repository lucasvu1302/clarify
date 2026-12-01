import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Junk Sweep's bento: five cards, Extra Binaries among them, whose icons are green until a card's Review opens and
/// frosted glass after, until the next scan (SPEC-CLARIFY-2026-10-30-012, R2, R3).
@Suite("Cleanup bento")
struct JunkSweepBentoTests {
    /// The fixture's junk and an app's code for other processors.
    static let junk =
        JunkSweepUpkeepFixtures.junk + [
            JunkItem(
                url: URL(fileURLWithPath: "/tmp/clarify-tests-cleanup/Applications/Tool.app"), sizeBytes: 320_000_000,
                category: .universalBinaries, isSafeToAutoSelect: false, itemCount: 2, customTitle: "Tool.app")
        ]

    static var leaves: [JunkSweepScreen.CleanupLeafItem] {
        JunkSweepScreen.mapJunkResultToLeaves(JunkScanResult(items: junk))
    }

    /// The headline counts every group, Universal Binaries too; the Junk Files card counts its own five, without
    /// Universal Binaries or Xcode Data, which have cards of their own (R3.c).
    @Test func theHeadlineCountsUniversalBinariesAndTheJunkFilesCardDoesNot() {
        let leaves = Self.leaves
        let totals = JunkSweepTotals(leaves)
        let universal = leaves.filter { $0.subCategory == .universalBinaries }

        #expect(universal.map(\.title) == ["Tool.app"])
        #expect(universal.allSatisfy { !$0.isSelected })
        #expect(totals.total(for: JunkSweepScreen.SubCategory.allCases) == leaves.reduce(0) { $0 + $1.sizeBytes })
        #expect(
            JunkSweepScreen.junkFilesCard == [.systemCache, .userCache, .systemLogs, .userLogs, .brokenLoginItems])
    }
}

extension HostedViewTests {
    /// The bento's icons and its fifth card, clicked as the owner would.
    @Suite("Cleanup bento flows")
    @MainActor
    struct JunkSweepBentoFlows {
        private final class ResultStates {
            var states: [Bool] = []

            func record(_ showsResults: Bool) {
                states.append(showsResults)
            }
        }

        private static let size = NSSize(width: 947, height: 720)
        /// The Trash card's Review, the Extra Binaries card's Review, Show All Items and a manager's Back, in the
        /// window's points from the bottom left.
        private static let trashReview = NSPoint(x: 748, y: 720 - 454)
        private static let extraBinariesReview = NSPoint(x: 559, y: 720 - 642)
        private static let showAllItems = NSPoint(x: 473.5, y: 720 - 193)
        private static let managerBack = NSPoint(x: 57, y: 720 - 33)

        /// Waits until `window` draws `expected`, for ten seconds at most, as other suites running on the main actor
        /// can hold it for seconds.
        private static func waitUntil(_ window: HostedView, draws expected: Data) async throws {
            for _ in 0..<500 {
                if (try? window.pixels()) == expected { return }
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        private static func blankIcons() -> FileIconCache {
            FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
        }

        /// The pixels of a screen that opens on `stage` with `leaves` and `reviewed` cards already reviewed.
        private static func pixels(
            _ stage: JunkSweepScreen.Stage, _ leaves: [JunkSweepScreen.CleanupLeafItem],
            reviewed: Set<JunkSweepScreen.BentoCard>
        ) async throws -> Data {
            let window = HostedView(
                JunkSweepScreen(
                    engine: RecordingJunkScanner(), initialStage: stage, leafItems: leaves, icons: blankIcons(),
                    reviewedCards: reviewed),
                size: size)
            defer { window.close() }
            await window.settle()
            return try await window.settledPixels()
        }

        /// Every card's icons start green; a card's Review turns its own icons to glass, and they stay glass back on
        /// the bento, while the other cards stay green (R2.a, R2.b). Each click waits until the screen draws the next
        /// stage exactly, so its transition has ended before the next click.
        @Test func aCardsIconsTurnToGlassOnceItsReviewHasOpened() async throws {
            try await preservingDefaults {
                let leaves = JunkSweepBentoTests.leaves
                let fresh = try await Self.pixels(.bentoSummary, leaves, reviewed: [])
                let review = try await Self.pixels(.focusedTrashFolders, leaves, reviewed: [.trashFolders])
                let reviewed = try await Self.pixels(.bentoSummary, leaves, reviewed: [.trashFolders])
                let window = HostedView(
                    JunkSweepScreen(
                        engine: RecordingJunkScanner(), initialStage: .bentoSummary, leafItems: leaves,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                let shown = try await window.settledPixels()

                window.click(at: Self.trashReview)
                try await Self.waitUntil(window, draws: review)
                let opened = try window.pixels()
                window.click(at: Self.managerBack)
                try await Self.waitUntil(window, draws: reviewed)

                #expect(shown == fresh)
                #expect(opened == review)
                #expect(try window.pixels() == reviewed)
                #expect(reviewed != fresh)
            }
        }

        /// Show All Items opens no card's Review: back on the bento, every icon is still green (R2.d).
        @Test func showAllItemsTurnsNoIconToGlass() async throws {
            try await preservingDefaults {
                let leaves = JunkSweepBentoTests.leaves
                let fresh = try await Self.pixels(.bentoSummary, leaves, reviewed: [])
                let manager = try await Self.pixels(.fullManager(.junkFiles), leaves, reviewed: [])
                let window = HostedView(
                    JunkSweepScreen(
                        engine: RecordingJunkScanner(), initialStage: .bentoSummary, leafItems: leaves,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                _ = try await window.settledPixels()

                window.click(at: Self.showAllItems)
                try await Self.waitUntil(window, draws: manager)
                let opened = try window.pixels()
                window.click(at: Self.managerBack)
                try await Self.waitUntil(window, draws: fresh)

                #expect(opened == manager)
                #expect(try window.pixels() == fresh)
            }
        }

        /// A new scan turns every icon green again, whatever the last results' Reviews turned to glass (R2.c).
        @Test func aNewScanTurnsEveryIconGreenAgain() async throws {
            try await preservingDefaults {
                let results = ResultStates()
                let window = HostedView(
                    JunkSweepScreen(
                        engine: FakeJunkScanner(result: JunkScanResult(items: JunkSweepBentoTests.junk)),
                        initialStage: .intro, leafItems: [], icons: Self.blankIcons(),
                        reviewedCards: [.junkFiles, .aiFiles, .trashFolders, .extraBinaries, .xcodeData],
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                let scan = try #require(window.scanButtons.first?.action)
                scan()
                try await window.wait { results.states.contains(true) }
                let scanned = try await window.settledPixels()

                #expect(scanned == (try await Self.pixels(.bentoSummary, JunkSweepBentoTests.leaves, reviewed: [])))
            }
        }

        /// The Extra Binaries card's Review opens Junk Files's manager on Universal Binaries, every row unticked, and
        /// turns the card's icon to glass (R3.b).
        @Test func extraBinariesReviewOpensUniversalBinaries() async throws {
            try await preservingDefaults {
                let leaves = JunkSweepBentoTests.leaves
                let review = try await Self.pixels(.focusedUniversalBinaries, leaves, reviewed: [.extraBinaries])
                let reviewed = try await Self.pixels(.bentoSummary, leaves, reviewed: [.extraBinaries])
                let window = HostedView(
                    JunkSweepScreen(
                        engine: RecordingJunkScanner(), initialStage: .bentoSummary, leafItems: leaves,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                _ = try await window.settledPixels()

                window.click(at: Self.extraBinariesReview)
                try await Self.waitUntil(window, draws: review)
                let opened = try window.pixels()
                window.click(at: Self.managerBack)
                try await Self.waitUntil(window, draws: reviewed)

                #expect(opened == review)
                #expect(try window.pixels() == reviewed)
            }
        }
    }
}

extension HostedViewTests {
    /// A card's icon tile on a mid gray: Junk Sweep's green with a white symbol until the card's Review opens, then a
    /// frosted glass, a 14% white over what lies under it with its symbol at 75% (SPEC-CLARIFY-2026-10-30-012, R2.e,
    /// R2.f).
    @Suite("Cleanup bento icons")
    @MainActor
    struct JunkSweepBentoIconFlows {
        /// The tile's fill, read between its top edge and its symbol, and the whitest of its pixels, the symbol's,
        /// as the lowest of its three components, so that a green reads low.
        private static func tile(reviewed: Bool) async throws -> (fill: NSColor, whitest: CGFloat) {
            let window = HostedView(
                JunkSweepBentoIcon(systemName: "trash.fill", size: 44, reviewed: reviewed)
                    .frame(width: 80, height: 80)
                    .background(Color(white: 0.5)),
                size: NSSize(width: 80, height: 80))
            defer { window.close() }
            await window.settle()
            _ = try await window.settledPixels()
            let rep = try #require(window.host.bitmapImageRepForCachingDisplay(in: window.host.bounds))
            window.host.cacheDisplay(in: window.host.bounds, to: rep)
            let scale = CGFloat(rep.pixelsWide) / window.host.bounds.width
            // The 44-point tile spans 18 to 62 points of the 80; its symbol starts about 12 points below its top.
            let fill = try #require(rep.colorAt(x: Int(40 * scale), y: Int(22 * scale))?.usingColorSpace(.sRGB))
            var whitest: CGFloat = 0
            for y in Int(20 * scale)..<Int(60 * scale) {
                for x in Int(20 * scale)..<Int(60 * scale) {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    whitest = max(whitest, min(color.redComponent, color.greenComponent, color.blueComponent))
                }
            }
            return (fill, whitest)
        }

        /// A card not yet reviewed shows Junk Sweep's green with a white symbol (R2.a).
        @Test func aFreshTileIsGreenWithAWhiteSymbol() async throws {
            let fresh = try await Self.tile(reviewed: false)

            #expect(fresh.fill.greenComponent > fresh.fill.redComponent + 0.15)
            #expect(fresh.whitest > 0.97)
        }

        /// A reviewed card's tile is a gray a little lighter than the gray under it, never darker (R2.f), and its
        /// symbol a dimmed white (R2.e).
        @Test func aReviewedTileIsFrostedGlass() async throws {
            let reviewed = try await Self.tile(reviewed: true)

            #expect(abs(reviewed.fill.redComponent - reviewed.fill.greenComponent) < 0.03)
            #expect(abs(reviewed.fill.greenComponent - reviewed.fill.blueComponent) < 0.03)
            #expect(reviewed.fill.greenComponent > 0.53)
            #expect(reviewed.fill.greenComponent < 0.64)
            #expect(reviewed.whitest < 0.95)
        }
    }
}
