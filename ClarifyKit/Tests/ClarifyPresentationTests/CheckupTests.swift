import AppKit
import ClarifyDomain
import ClarifyTestSupport
import CoreGraphics
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Checkup's grid sizes, as the screen worked them out inline before `CheckupBentoLayout`.
@Suite("Checkup bento layout")
struct CheckupBentoLayoutTests {
    /// The sizes as the screen computed them inline, word for word.
    private struct Inline {
        let topRowH: CGFloat
        let bottomRowH: CGFloat
        let activeTopW: CGFloat
        let inactiveTopW: CGFloat
        let equalTopW: CGFloat
        let activeBotW: CGFloat
        let inactiveBotW: CGFloat
        let equalBotW: CGFloat

        init(size: CGSize, isScanning: Bool, topRowHasActive: Bool) {
            let spacing: CGFloat = 14
            let totalH = max(320, size.height)
            topRowH =
                isScanning
                ? (topRowHasActive ? round(totalH * 0.675) : round(totalH * 0.42))
                : round(totalH * 0.54)
            bottomRowH = max(120, totalH - topRowH - spacing)

            let availTopW = max(300, size.width - spacing * 2)
            activeTopW = round(availTopW * 0.545)
            inactiveTopW = floor((availTopW - activeTopW) * 0.5)
            equalTopW = floor(availTopW / 3.0)

            let availBotW = max(300, size.width - spacing)
            activeBotW = round(availBotW * 0.58)
            inactiveBotW = availBotW - activeBotW
            equalBotW = floor(availBotW * 0.5)
        }
    }

    nonisolated private static let sizes: [CGSize] = [
        CGSize(width: 900, height: 500), CGSize(width: 1180, height: 640), CGSize(width: 200, height: 200),
        CGSize(width: 333.3, height: 421.7), CGSize(width: 0, height: 0), CGSize(width: 1601.5, height: 1000.25),
    ]

    @Test(arguments: sizes)
    func theSizesAreTheInlineOnes(size: CGSize) {
        for (isScanning, topRowHasActive) in [(true, true), (true, false), (false, false), (false, true)] {
            let layout = CheckupBentoLayout(size: size, isScanning: isScanning, topRowHasActive: topRowHasActive)
            let inline = Inline(size: size, isScanning: isScanning, topRowHasActive: topRowHasActive)
            let now: [CGFloat] = [
                layout.topRowHeight, layout.bottomRowHeight, layout.activeTopWidth, layout.inactiveTopWidth,
                layout.equalTopWidth, layout.activeBottomWidth, layout.inactiveBottomWidth, layout.equalBottomWidth,
            ]
            let before: [CGFloat] = [
                inline.topRowH, inline.bottomRowH, inline.activeTopW, inline.inactiveTopW, inline.equalTopW,
                inline.activeBotW, inline.inactiveBotW, inline.equalBotW,
            ]
            #expect(now == before, "\(size) scanning \(isScanning), top row active \(topRowHasActive)")
        }
    }

    /// The scanning card's row is the taller; the results share the height 54 to 46.
    @Test func theRowsShareTheHeight() {
        let size = CGSize(width: 900, height: 500)
        let scanningTop = CheckupBentoLayout(size: size, isScanning: true, topRowHasActive: true)
        let scanningBottom = CheckupBentoLayout(size: size, isScanning: true, topRowHasActive: false)
        let results = CheckupBentoLayout(size: size, isScanning: false, topRowHasActive: false)

        let heights: [CGFloat] = [
            scanningTop.topRowHeight, scanningTop.bottomRowHeight, scanningBottom.topRowHeight,
            scanningBottom.bottomRowHeight, results.topRowHeight, results.bottomRowHeight,
        ]

        #expect(heights == [338, 148, 210, 276, 270, 216])
    }

    /// The scanning card is the wider in its row; a row without it shares its width equally.
    @Test func aCardsWidthFollowsItsRow() {
        let layout = CheckupBentoLayout(
            size: CGSize(width: 900, height: 500), isScanning: true, topRowHasActive: true)

        let top: [CGFloat] = [
            layout.topWidth(isCurrent: true, rowHasActive: true), layout.topWidth(isCurrent: false, rowHasActive: true),
            layout.topWidth(isCurrent: true, rowHasActive: false),
            layout.topWidth(isCurrent: false, rowHasActive: false),
        ]
        let bottom: [CGFloat] = [
            layout.bottomWidth(isCurrent: true, rowHasActive: true),
            layout.bottomWidth(isCurrent: false, rowHasActive: true),
            layout.bottomWidth(isCurrent: true, rowHasActive: false),
            layout.bottomWidth(isCurrent: false, rowHasActive: false),
        ]

        #expect(top == [475, 198, 290, 290])
        #expect(bottom == [514, 372, 443, 443])
    }

    /// A small window still gets a grid 320 points high and 300 wide.
    @Test func theGridIsAtLeast320HighAnd300Wide() {
        let layout = CheckupBentoLayout(
            size: CGSize(width: 200, height: 200), isScanning: false, topRowHasActive: false)

        let sizes: [CGFloat] = [
            layout.topRowHeight, layout.bottomRowHeight, layout.activeTopWidth, layout.inactiveTopWidth,
            layout.equalTopWidth, layout.activeBottomWidth, layout.inactiveBottomWidth, layout.equalBottomWidth,
        ]

        #expect(sizes == [173, 133, 164, 68, 100, 174, 126, 150])
    }
}

/// Which card scans at a progress and from when a card shows as done, as the screen worked them out before the table.
@Suite("Checkup pillar thresholds")
struct CheckupPillarThresholdTests {
    private typealias Pillar = CheckupScreen.PillarKind

    /// The scanning card as the screen picked it inline, word for word.
    private static func inlineScanningPillar(at scanProgress: Double) -> Pillar {
        if scanProgress < 0.25 { return .junkSweep }
        if scanProgress < 0.45 { return .security }
        if scanProgress < 0.65 { return .upkeep }
        if scanProgress < 0.82 { return .apps }
        return .fileReview
    }

    nonisolated private static let progresses: [Double] = [
        -1, 0, 0.06, 0.249, 0.25, 0.3, 0.449, 0.45, 0.649, 0.65, 0.819, 0.82, 0.9, 0.98, 0.99, 1, 1.5, .nan, .infinity,
    ]

    @Test(arguments: progresses)
    func theScanningCardIsTheInlineOne(progress: Double) {
        #expect(Pillar.scanning(at: progress) == Self.inlineScanningPillar(at: progress))
    }

    @Test func theCardChangesAtEachThreshold() {
        let pillars: [Pillar] = [0.249, 0.25, 0.649, 0.65, 0.82, 0.995].map { Pillar.scanning(at: $0) }

        #expect(pillars == [.junkSweep, .security, .upkeep, .apps, .fileReview, .fileReview])
    }

    /// A card shows as done from these progresses, the ones the screen wrote inline for each pillar.
    @Test func theCardsAreDoneAtTheirThresholds() {
        let pillars: [Pillar] = Pillar.allCases
        let doneAt: [Double] = pillars.map(\.doneAt)

        #expect(pillars == [.junkSweep, .security, .upkeep, .apps, .fileReview])
        #expect(doneAt == [0.25, 0.45, 0.65, 0.82, 0.99])
    }
}

/// A scanning card's gradient as the screen wrote it inline for each pillar, word for word.
private struct InlineScanGradient: View {
    let pillar: CheckupScreen.PillarKind

    var body: some View {
        Rectangle().fill(gradient)
    }

    private var gradient: LinearGradient {
        switch pillar {
        case .junkSweep:
            return LinearGradient(
                colors: [
                    Palette.hex(0x0D3B2E).opacity(0.82),
                    Palette.hex(0x168A66).opacity(0.88),
                    Palette.hex(0x22C78E),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .security:
            return LinearGradient(
                colors: [
                    Palette.hex(0x3A1128).opacity(0.82),
                    Palette.hex(0x9B1C42).opacity(0.88),
                    Palette.hex(0xFF4769),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .upkeep:
            return LinearGradient(
                colors: [
                    Palette.hex(0x4A1D08).opacity(0.82),
                    Palette.hex(0xB85312).opacity(0.88),
                    Palette.hex(0xFF8C3B),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .apps:
            return LinearGradient(
                colors: [
                    Palette.hex(0x151B4D).opacity(0.82),
                    Palette.hex(0x374FD9).opacity(0.88),
                    Palette.hex(0x5B7CFA),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .fileReview:
            return LinearGradient(
                colors: [
                    Palette.hex(0x083D52).opacity(0.82),
                    Palette.hex(0x0884A6).opacity(0.88),
                    Palette.hex(0x22C5DB),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

extension HostedViewTests {
    /// A scanning card's gradient, built from its pillar's three colors.
    @Suite("Checkup scan gradients")
    @MainActor
    struct CheckupScanGradientTests {
        @Test func eachPillarsGradientDrawsAsBefore() throws {
            for pillar in CheckupScreen.PillarKind.allCases {
                let size = NSSize(width: 120, height: 200)
                let before = HostedView(InlineScanGradient(pillar: pillar), size: size)
                let after = HostedView(Rectangle().fill(pillar.activeScanGradient), size: size)
                defer {
                    before.close()
                    after.close()
                }

                #expect(try before.pixels() == after.pixels(), "\(pillar)")
            }
        }
    }
}

/// What Checkup's Run cleans and what its completion shows.
@Suite("Checkup run rules")
@MainActor
struct CheckupRunRulesTests {
    private static func junk(_ path: String, safe: Bool = true, bytes: Int64 = 100) -> JunkItem {
        JunkItem(url: URL(fileURLWithPath: path), sizeBytes: bytes, category: .userCache, isSafeToAutoSelect: safe)
    }

    /// Run cleans the junk rows the review leaves ticked, and nothing when Cleanup is off.
    @Test func runCleansOnlyTheTickedJunkRows() {
        let rows = [
            CheckupReviewItem(name: "k", subtitle: "/tmp/keep", isSelected: true, junkItem: Self.junk("/tmp/keep")),
            CheckupReviewItem(name: "s", subtitle: "/tmp/skip", isSelected: false, junkItem: Self.junk("/tmp/skip")),
            CheckupReviewItem(name: "x", subtitle: "/tmp/x", isSelected: true),
        ]

        #expect(CheckupScreen.junkToClean(rows, junkSweepEnabled: true).map(\.url.path) == ["/tmp/keep"])
        #expect(CheckupScreen.junkToClean(rows, junkSweepEnabled: false).isEmpty)
    }

    /// A Trash row is reported, never ticked or cleaned: even ticked, Run leaves it (ADR-CLARIFY-2026-10-29-004).
    @Test func runNeverCleansTheTrash() {
        let trash = JunkItem(
            url: URL(fileURLWithPath: "/tmp/.Trash/old.zip"), sizeBytes: 100, category: .trashFolders,
            isSafeToAutoSelect: false)
        let rows = [
            CheckupReviewItem(name: "c", subtitle: "/tmp/cache", isSelected: true, junkItem: Self.junk("/tmp/cache")),
            CheckupReviewItem(name: "t", subtitle: "/tmp/.Trash", isSelected: true, junkItem: trash),
        ]

        #expect(CheckupScreen.junkToClean(rows, junkSweepEnabled: true).map(\.url.path) == ["/tmp/cache"])
        #expect(rows[0].isTickable)
        #expect(!rows[1].isTickable)
    }

    /// The completion shows only what Run did: the junk it moved to the Trash, and how many junk items it left with the
    /// space they take, an item the cleanup says nothing about included (spec 007, R3).
    @Test func theCompletionShowsOnlyWhatRunDid() {
        let junk = [
            Self.junk("/tmp/keep"), Self.junk("/tmp/in-trash", bytes: 3_000), Self.junk("/tmp/locked", bytes: 4_500),
            Self.junk("/tmp/unanswered", bytes: 400),
        ]
        let summary = CheckupScreen.cleanupSummary(
            of: junk,
            outcomes: [
                RemovalOutcome(url: junk[0].url, status: .moved(bytes: 1_200_000_000)),
                RemovalOutcome(url: junk[1].url, status: .refused(.inTrash)),
                RemovalOutcome(url: junk[2].url, status: .failed(.noPermission)),
            ])
        let allMoved = CheckupScreen.cleanupSummary(
            of: [junk[0]], outcomes: [RemovalOutcome(url: junk[0].url, status: .moved(bytes: 1_200_000_000))])

        let lines = CheckupScreen.completionLines(cleanup: summary)

        #expect(
            summary
                == CheckupScreen.CleanupSummary(
                    freedBytes: 1_200_000_000, leftCount: 3, keptBytes: 7_900, movedCount: 1))
        #expect(lines.metric == "1.2 GB")
        #expect(
            lines.details.map { "\($0.0)|\($0.1)" } == ["Junk Files|1.2 GB", "3 items could not be removed|7.9 KB"])
        #expect(
            CheckupScreen.completionLines(cleanup: allMoved).details.map { "\($0.0)|\($0.1)" } == [
                "Junk Files|1.2 GB"
            ])
    }
}

extension HostedViewTests {
    /// Checkup's Run through the screen, with a junk scanner that records what it is asked to clean and cleans
    /// nothing, and its review sheet's ticks.
    @Suite("Checkup run")
    @MainActor
    struct CheckupRunTests {
        /// Counts what the shell and the screen did.
        private final class Log {
            var builds = 0
            var showsResults = false
        }

        /// Builds `CheckupScreen` with a new use case each time it draws, and draws again each time the screen
        /// reports its state, as the shell does.
        private struct RebuildingShell: View {
            let makeUseCase: () -> CheckupUseCase
            let log: Log
            @State private var reports = 0

            var body: some View {
                let _ = reports
                CheckupScreen(orchestrator: makeUseCase()) { inResults, progress in
                    reports += 1
                    if inResults && progress == nil { log.showsResults = true }
                }
            }
        }

        /// Run cleans the safe junk the review leaves ticked, though the shell built the screen again, with a new use
        /// case, while it scanned.
        @Test func runCleansTheTickedJunkAfterTheShellBuiltTheScreenAgain() async throws {
            try await preservingDefaults {
                func junk(_ path: String, safe: Bool) -> JunkItem {
                    JunkItem(
                        url: URL(fileURLWithPath: path), sizeBytes: 100, category: .userCache, isSafeToAutoSelect: safe)
                }
                let scanner = RecordingJunkScanner(
                    result: JunkScanResult(items: [junk("/tmp/keep", safe: true), junk("/tmp/unsafe", safe: false)]),
                    statuses: ["/tmp/keep": .moved(bytes: 100)])
                let log = Log()
                let window = HostedView(
                    RebuildingShell(
                        makeUseCase: {
                            log.builds += 1
                            return CheckupUseCase(
                                junkScanner: scanner, performanceEngine: FakePerformanceMaintainer(),
                                fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
                                applicationsEngine: FakeApplicationsManager(),
                                settings: FakeSettings(
                                    enabledNodes: ["junkSweep", "security", "upkeep", "apps", "fileReview"]
                                ),
                                sounds: RecordingSoundFeedback())
                        }, log: log),
                    size: NSSize(width: 947, height: 720))
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                for _ in 0..<300 where !log.showsResults {
                    try await Task.sleep(for: .milliseconds(50))
                }
                await window.settle()
                let run = try #require(window.scanButtons.first { $0.mode == .action(title: "Run") }?.action)
                run()
                for _ in 0..<100 where scanner.cleanings.isEmpty {
                    try await Task.sleep(for: .milliseconds(20))
                }

                #expect(log.showsResults)
                #expect(log.builds > 1, "the shell did not build the screen again")
                #expect(scanner.cleanings.map { $0.map(\.url.path) } == [["/tmp/keep"]])
            }
        }

        /// Unticking a junk row in Junk Sweep's review keeps Run from cleaning it: the screen keeps the review's ticks, and
        /// Run and its badge read them.
        @Test func runLeavesTheJunkUntickedInTheReview() async throws {
            try await preservingDefaults {
                // Sizes the badge tells apart: it rounds bytes.
                func junk(_ path: String, bytes: Int64) -> JunkItem {
                    JunkItem(
                        url: URL(fileURLWithPath: path), sizeBytes: bytes, category: .userCache,
                        isSafeToAutoSelect: true)
                }
                let scanner = RecordingJunkScanner(
                    result: JunkScanResult(
                        items: [junk("/tmp/keep", bytes: 300_000_000), junk("/tmp/also", bytes: 200_000_000)]))
                // A large file Run never cleans, so never in Run's badge.
                let fileReview = FileReviewScanResult(
                    largeUnopenedItems: [
                        FileReviewItem(
                            name: "big.mov", url: URL(fileURLWithPath: "/tmp/big.mov"), breadcrumbPath: "/tmp/big.mov",
                            sizeBytes: 1_000_000_000, category: .largeUnopened, kindFilter: .other, sizeFilter: .huge,
                            lastAccessDate: Date(timeIntervalSince1970: 0), iconType: .video)
                    ], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [])
                let log = Log()
                let window = HostedView(
                    RebuildingShell(
                        makeUseCase: {
                            log.builds += 1
                            return CheckupUseCase(
                                junkScanner: scanner, performanceEngine: FakePerformanceMaintainer(),
                                fileReviewEngine: FakeFileReviewScanner(result: fileReview),
                                protectionScanner: FakePersistenceScanner(),
                                applicationsEngine: FakeApplicationsManager(),
                                settings: FakeSettings(
                                    enabledNodes: ["junkSweep", "security", "upkeep", "apps", "fileReview"]
                                ),
                                sounds: RecordingSoundFeedback())
                        }, log: log),
                    size: NSSize(width: 947, height: 720))
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                for _ in 0..<300 where !log.showsResults {
                    try await Task.sleep(for: .milliseconds(50))
                }
                await window.settle()
                @MainActor func runBadge() -> String? {
                    window.scanButtons.first { $0.mode == .action(title: "Run") }?.badgeText
                }
                // Run's badge is the junk Run cleans: both rows, not the large file (spec 30-002, R1.c).
                #expect(runBadge() == ThemeStyle.formatBytes(500_000_000))
                #expect(window.scanButtons.first { $0.mode == .action(title: "Run") }?.isEnabled == true)

                // Junk Sweep's Review, then the first row's checkbox in the sheet (/tmp/keep).
                window.click(at: NSPoint(x: 266, y: 720 - 356))
                try await window.wait { window.showsSheet }
                await window.settle()
                try window.clickSheet(at: NSPoint(x: 42, y: 480 - 131))
                await window.settle()
                // The badge reads the review's ticks, as Run does (review note P3-2).
                #expect(runBadge() == ThemeStyle.formatBytes(200_000_000))
                let run = try #require(window.scanButtons.first { $0.mode == .action(title: "Run") }?.action)
                run()
                for _ in 0..<100 where scanner.cleanings.isEmpty {
                    try await Task.sleep(for: .milliseconds(20))
                }

                #expect(scanner.cleanings.map { $0.map(\.url.path) } == [["/tmp/also"]])
            }
        }

        /// With Cleanup turned off in Settings the scan finds no junk, so Run cannot be pressed (spec 30-005, R5.a).
        @Test func runIsOffWhenCleanupIsTurnedOff() async throws {
            try await preservingDefaults {
                let log = Log()
                let window = HostedView(
                    RebuildingShell(
                        makeUseCase: {
                            log.builds += 1
                            return CheckupUseCase(
                                junkScanner: FakeJunkScanner(), performanceEngine: FakePerformanceMaintainer(),
                                fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
                                applicationsEngine: FakeApplicationsManager(),
                                settings: FakeSettings(
                                    enabledNodes: ["security", "upkeep", "apps", "fileReview"]),
                                sounds: RecordingSoundFeedback())
                        }, log: log),
                    size: NSSize(width: 947, height: 720))
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                for _ in 0..<300 where !log.showsResults {
                    try await Task.sleep(for: .milliseconds(50))
                }
                await window.settle()
                let run = try #require(window.scanButtons.first { $0.mode == .action(title: "Run") })

                #expect(log.showsResults)
                #expect(!run.isEnabled, "Run can be pressed with no junk to clean")
            }
        }

        /// What the review sheet's rows hold, kept outside the sheet as the screen keeps it.
        private final class Rows {
            var value: [CheckupReviewItem]

            init(_ value: [CheckupReviewItem]) {
                self.value = value
            }
        }

        /// Unticking a row in the review sheet changes the rows the screen keeps, so the tick is still there when the
        /// sheet opens again and when Run reads it.
        @Test func theReviewKeepsItsTicks() async throws {
            // Junk Sweep's rows carry their junk, as `CheckupReportBuilder` makes them.
            func junk(_ path: String) -> JunkItem {
                JunkItem(url: URL(fileURLWithPath: path), sizeBytes: 1, category: .userCache, isSafeToAutoSelect: true)
            }
            let rows = Rows([
                CheckupReviewItem(
                    name: "a", subtitle: "/tmp/a", sizeBytes: 1, icon: "trash.fill", junkItem: junk("/tmp/a")),
                CheckupReviewItem(
                    name: "b", subtitle: "/tmp/b", sizeBytes: 1, icon: "trash.fill", junkItem: junk("/tmp/b")),
            ])
            let window = HostedView(
                CheckupReviewSheet(
                    pillar: .junkSweep, items: Binding(get: { rows.value }, set: { rows.value = $0 }), onClose: {}),
                size: NSSize(width: 680, height: 480))
            defer { window.close() }
            await window.settle()

            // The first row's checkbox.
            window.click(at: NSPoint(x: 42, y: 480 - 131))
            await window.settle()

            #expect(rows.value.map(\.isSelected) == [false, true])
        }
    }
}
