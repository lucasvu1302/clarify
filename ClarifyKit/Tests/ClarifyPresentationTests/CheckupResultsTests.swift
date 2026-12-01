import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Checkup says what Run did and shows only what its scan counted (ADR-CLARIFY-2026-10-29-004, spec 025), in both
/// languages.
@Suite("Checkup results")
@MainActor
struct CheckupResultsTests {
    private static let allPillars: Set<String> = ["junkSweep", "security", "upkeep", "apps", "fileReview"]

    /// A report from a scan with these pillars on, through fakes, these apps installed.
    private static func report(enabled: Set<String>, apps: [InstalledAppInfo] = []) async -> CheckupReport {
        await CheckupUseCase(
            junkScanner: FakeJunkScanner(), performanceEngine: FakePerformanceMaintainer(),
            fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
            applicationsEngine: FakeApplicationsManager(apps: apps), settings: FakeSettings(enabledNodes: enabled),
            sounds: RecordingSoundFeedback()
        ).executeCheckupScan { _, _ in }
    }

    /// A Run that moved nothing never says Checkup is done (R6.b); one that left an item says it was part done; one
    /// that moved everything says Checkup is done (U2). The words after the number say what Run did.
    @Test func theCompletionSaysWhatRunDid() {
        let nothing = CheckupScreen.completionTitles(cleanup: .init(freedBytes: 0, leftCount: 2, movedCount: 0))
        let part = CheckupScreen.completionTitles(cleanup: .init(freedBytes: 100, leftCount: 1, movedCount: 1))
        let all = CheckupScreen.completionTitles(cleanup: .init(freedBytes: 100, leftCount: 0, movedCount: 3))
        let none = CheckupScreen.completionTitles(cleanup: .init())

        #expect(nothing.title == "No junk was cleaned")
        #expect(none.title == "No junk was cleaned")
        #expect(part.title == "Checkup partly done")
        #expect(all.title == "Checkup done")
        #expect([nothing, part, all].allSatisfy { $0.subtitle == "of junk moved to the Trash" })
    }

    /// An item Run's cleanup left in a staging folder, as coresymbolicationd's cache when the Trash refuses it once
    /// staged, keeps where it waits, for the completion's Show in Finder (SPEC-CLARIFY-2026-11-30-001, R2.c).
    @Test func theSummaryKeepsWhereAStagedItemWaits() {
        let cache = JunkItem(
            url: URL(fileURLWithPath: "/System/Library/Caches/com.apple.coresymbolicationd"), sizeBytes: 100_000,
            category: .systemCache, isSafeToAutoSelect: true, customTitle: "com.apple.coresymbolicationd")
        let place = URL(fileURLWithPath: "/private/var/tmp/clarify-symbols.AB12/com.apple.coresymbolicationd")

        let summary = CheckupScreen.cleanupSummary(
            of: [cache], outcomes: [RemovalOutcome(url: cache.url, status: .failed(.leftInStaging(place)))])

        #expect(summary.leftCount == 1)
        #expect(summary.waiting == [.failed(.leftInStaging(place))])
    }

    /// The cache left where only an administrator can open it is listed for the completion too, which names that
    /// folder without Show in Finder (T11 review F5).
    @Test func theSummaryKeepsACacheOnlyAnAdministratorCanReach() {
        let cache = JunkItem(
            url: URL(fileURLWithPath: "/System/Library/Caches/com.apple.coresymbolicationd"), sizeBytes: 100_000,
            category: .systemCache, isSafeToAutoSelect: true, customTitle: "com.apple.coresymbolicationd")
        let place = URL(fileURLWithPath: "/private/var/tmp/clarify-symbols.AB12")

        let summary = CheckupScreen.cleanupSummary(
            of: [cache], outcomes: [RemovalOutcome(url: cache.url, status: .failed(.leftAsRoot(place)))])

        #expect(summary.waiting == [.failed(.leftAsRoot(place))])
    }

    /// While Run cleans, the Cleanup card is the active one: Run cleans junk alone, so no other card says it is
    /// working, even when the cleaning reports its end; with the Cleanup card unticked Run cleans nothing, and no card
    /// is (R6.c; review note P3-B2).
    @Test func onlyTheCleanupCardWorksWhileRunCleans() {
        for progress in [0.08, 0.15, 0.5, 1.0] {
            #expect(
                CheckupScreen.activePillar(stage: .cleaning, progress: progress, cleansJunk: true) == .junkSweep,
                "\(progress)")
            #expect(CheckupScreen.activePillar(stage: .cleaning, progress: progress, cleansJunk: false) == nil)
        }
        #expect(CheckupScreen.activePillar(stage: .scanning, progress: 1.0, cleansJunk: true) == .fileReview)
        #expect(CheckupScreen.activePillar(stage: .results, progress: 1.0, cleansJunk: true) == nil)
    }

    /// The Applications card shows the scan's count of updates; a card whose number has not come yet shows "—"
    /// (spec 025, R5.b).
    @Test func theCardsShowOnlyCountedNumbers() async {
        let on = await Self.report(enabled: Self.allPillars)

        #expect(CheckupScreen.metricTitle(for: .apps, report: on, partial: .init()) == "No vital updates")
        #expect(CheckupScreen.metricTitle(for: .apps, report: nil, partial: .init()) == "—")
        #expect(
            CheckupScreen.metricTitle(for: .apps, report: nil, partial: .init(appUpdatesCount: 3))
                == "3 updates")
        #expect(CheckupScreen.metricTitle(for: .security, report: nil, partial: .init()) == "—")
    }

    /// A pillar turned off in Settings shows that it was skipped, in the results and while the scan runs, with no
    /// number, no Review and no checkbox; one that ran shows its number and its Review (spec 30-002, R2.a).
    @Test func aPillarTurnedOffShowsItWasSkipped() async {
        let off = await Self.report(enabled: [])
        let on = await Self.report(enabled: Self.allPillars)

        for pillar in CheckupScreen.PillarKind.allCases {
            let skipped = CheckupUseCase.PartialMetrics(skipped: [pillar.scanPillar])
            #expect(CheckupScreen.metricTitle(for: pillar, report: off, partial: .init()) == "Skipped", "\(pillar)")
            #expect(CheckupScreen.metricTitle(for: pillar, report: nil, partial: skipped) == "Skipped", "\(pillar)")
            #expect(
                CheckupScreen.metricSubtitle(for: pillar, isEnabled: true, stage: .results, report: off)
                    == "turned off in Settings", "\(pillar)")
            #expect(
                CheckupScreen.metricSubtitle(
                    for: pillar, isEnabled: true, stage: .scanning, report: nil, partial: skipped)
                    == "turned off in Settings", "\(pillar)")
            #expect(!CheckupScreen.canReview(pillar, report: off, partial: .init()), "\(pillar)")
            #expect(!CheckupScreen.canReview(pillar, report: nil, partial: skipped), "\(pillar)")
            #expect(CheckupScreen.canReview(pillar, report: on, partial: .init()), "\(pillar)")
            // Nothing to tick: the scan looked at nothing there.
            #expect(!CheckupScreen.canBeTicked(pillar, report: off, partial: .init()), "\(pillar)")
            #expect(!CheckupScreen.canBeTicked(pillar, report: nil, partial: skipped), "\(pillar)")
        }
    }

    /// Each card says what the scan found, not what Run would do with it, as Run cleans junk alone; only Junk Sweep's
    /// card has a checkbox (spec 30-002, R1.a, R1.b).
    @Test func theCardsSayWhatTheScanFound() async {
        let on = await Self.report(enabled: Self.allPillars)
        let words = CheckupScreen.PillarKind.allCases.map {
            CheckupScreen.metricSubtitle(for: $0, isEnabled: true, stage: .results, report: on)
        }

        #expect(words == ["to clean", "found", "available", "available", "to review"])
        #expect(
            CheckupScreen.PillarKind.allCases.filter { CheckupScreen.canBeTicked($0, report: on, partial: .init()) }
                == [.junkSweep])
    }

    /// Run's badge is the junk Run would clean: the ticked junk rows while Junk Sweep's card is ticked, none otherwise
    /// (spec 30-002, R1.c).
    @Test func runsBadgeIsTheJunkRunCleans() async {
        let report = await Self.report(enabled: Self.allPillars)
        func row(_ path: String, bytes: Int64, ticked: Bool) -> CheckupReviewItem {
            CheckupReviewItem(
                name: "Cache", subtitle: path, sizeBytes: bytes, isSelected: ticked,
                junkItem: JunkItem(
                    url: URL(fileURLWithPath: path), sizeBytes: bytes, category: .userCache, isSafeToAutoSelect: true))
        }
        let rows = [row("/tmp/a", bytes: 300_000_000, ticked: true), row("/tmp/b", bytes: 200_000_000, ticked: false)]

        #expect(CheckupScreen.runBadgeBytes(rows: rows, junkSweepEnabled: true) == 300_000_000)
        #expect(CheckupScreen.runBadgeBytes(rows: rows, junkSweepEnabled: false) == 0)
        #expect(report.junkBytesReclaimable == 0, "the badge reads the rows, not the report's total")
    }

    /// The intro names what a scan looks at, and no tune-up: Checkup checks Upkeep's tasks and runs none
    /// (spec 30-005, R4.a).
    @Test func theIntroSaysWhatCheckupDoes() {
        #expect(CheckupScreen.introCategories.map(\.title) == ["Quick Scan", "Upkeep Check", "Security Check"])
    }

    /// Run can be pressed only with junk to clean: not with every junk row unticked, not with Junk Sweep's card unticked,
    /// and not when the scan found no junk, as when Settings turns Cleanup off (spec 30-005, R5).
    @Test func runIsOffWithNothingToClean() {
        func row(ticked: Bool) -> CheckupReviewItem {
            CheckupReviewItem(
                name: "Cache", subtitle: "/tmp/a", sizeBytes: 1, isSelected: ticked,
                junkItem: JunkItem(
                    url: URL(fileURLWithPath: "/tmp/a"), sizeBytes: 1, category: .userCache, isSafeToAutoSelect: true))
        }

        #expect(CheckupScreen.canRun(rows: [row(ticked: true)], junkSweepEnabled: true))
        #expect(!CheckupScreen.canRun(rows: [row(ticked: false)], junkSweepEnabled: true))
        #expect(!CheckupScreen.canRun(rows: [row(ticked: true)], junkSweepEnabled: false))
        #expect(!CheckupScreen.canRun(rows: [], junkSweepEnabled: true))
    }

    /// Each review Run does not act on says where to act, over its rows, and a row with no size shows none: nothing
    /// says "Ready" (spec 30-002, R1, R3).
    @Test func eachReviewSaysWhereToAct() {
        let notes = CheckupScreen.PillarKind.allCases.map { CheckupReviewSheet.reviewNote(for: $0, rowCount: 1) }

        #expect(
            notes == [
                nil, "Run cleans junk only. Remove these threats in Security.",
                "Run cleans junk only. Run these tasks in Upkeep.",
                "Run cleans junk only. Update these apps in the App Store or from the apps themselves.",
                "Run cleans junk only. Review these files in File Review.",
            ])
        // A review with no row has nothing to act on, so no note (review note P3-4).
        #expect(
            CheckupScreen.PillarKind.allCases.map { CheckupReviewSheet.reviewNote(for: $0, rowCount: 0) }
                == [nil, nil, nil, nil, nil])
        #expect(CheckupReviewSheet.sizeText(for: CheckupReviewItem(name: "evil", subtitle: "/tmp/evil")) == nil)
        #expect(
            CheckupReviewSheet.sizeText(for: CheckupReviewItem(name: "a", subtitle: "/tmp/a", sizeBytes: 1_000_000))
                == "1 MB")
    }

    /// The Applications review lists the apps the Updater lists, in its order by name, numbers in a name included, and
    /// apps of one name by bundle id (spec 30-002, R3, R4).
    @Test func theApplicationsReviewListsTheUpdatersApps() async {
        let apps = ["beta", "App10", "App2", "Alpha"].map { name in
            InstalledAppInfo(
                bundleURL: URL(fileURLWithPath: "/Applications/\(name).app"), bundleIdentifier: "com.example.\(name)",
                displayName: name, version: "1.0", vendor: "Example", totalSizeBytes: 1, serviceFiles: [],
                hasUpdateAvailable: true)
        }

        let report = await Self.report(enabled: Self.allPillars, apps: apps)

        #expect(report.applicationItems.map(\.name) == AppsListing.updatable(apps).map(\.displayName))

        // Apps of one name come by bundle id, in both lists, so neither changes between launches (review note P3-1).
        let twins = (0..<6).reversed().map { index in
            InstalledAppInfo(
                bundleURL: URL(fileURLWithPath: "/Applications/Zoom \(index).app"),
                bundleIdentifier: "com.example.zoom\(index)", displayName: "Zoom", version: "1.\(index)",
                vendor: "Example", totalSizeBytes: 1, serviceFiles: [], hasUpdateAvailable: true)
        }
        let twinsReport = await Self.report(enabled: Self.allPillars, apps: twins)

        #expect(twinsReport.applicationItems.map(\.subtitle) == (0..<6).map { "1.\($0)" })
        #expect(AppsListing.updatable(twins).map(\.bundleIdentifier) == (0..<6).map { "com.example.zoom\($0)" })
    }

    /// Every text Checkup shows through `translated`, and every number of its cards, has its Vietnamese: the cards'
    /// titles while scanning and cleaning, the words under their numbers, the scan's first and Run's line, and each
    /// progress text of the use case (R7.a).
    @Test func everyTextCheckupShowsIsTranslated() async throws {
        let progress = ProgressTexts()
        _ = await CheckupUseCase(
            junkScanner: FakeJunkScanner(), performanceEngine: FakePerformanceMaintainer(),
            fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
            applicationsEngine: FakeApplicationsManager(), settings: FakeSettings(enabledNodes: []),
            sounds: RecordingSoundFeedback()
        ).executeCheckupScan { _, text in progress.append(text) }
        let shown =
            CheckupScreen.PillarKind.allCases.compactMap { CheckupReviewSheet.reviewNote(for: $0, rowCount: 1) }
            + CheckupScreen.PillarKind.allCases.map(\.scanningTitle) + CheckupScreen.introCategories.map(\.title)
            + [CheckupScreen.cleaningTitle, CheckupScreen.scanStartText, CheckupScreen.cleaningText]
            + CheckupScreen.PillarKind.allCases.flatMap { pillar in
                [true, false].map { CheckupScreen.metricSubtitle(for: pillar, isEnabled: $0, stage: .results) }
            }
            + progress.texts
        let numbers = [
            "Nothing", "%@ of\njunk", "No threats", "%lld threats", "No tasks", "%lld tasks", "No vital updates",
            "%lld updates", "No large files", "%@ of\nlarge files", "Checkup partly done", "No junk was cleaned",
            "of junk moved to the Trash", "Skipped", "turned off in Settings", "%lld items found by Checkup",
        ]
        let catalog = try Self.vietnamese()

        let missing = Set(shown + numbers).filter { (catalog[$0] ?? "").isEmpty }.sorted()

        #expect(missing.isEmpty, "\(missing)")
    }

    /// The progress texts a scan sent.
    nonisolated private final class ProgressTexts: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String] = []

        var texts: [String] { lock.withLock { stored } }

        func append(_ text: String) {
            lock.withLock { stored.append(text) }
        }
    }

    /// Each key of the interface catalog and its Vietnamese.
    private static func vietnamese() throws -> [String: String] {
        let catalog = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Clarify/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: catalog)) as? [String: Any]
        let strings = json?["strings"] as? [String: [String: Any]] ?? [:]
        return strings.compactMapValues { entry in
            let localizations = entry["localizations"] as? [String: [String: Any]]
            let unit = localizations?["vi"]?["stringUnit"] as? [String: Any]
            return unit?["value"] as? String
        }
    }
}

extension HostedViewTests {
    /// Checkup's Run through the screen, with a junk scanner that records what it is asked to clean and cleans
    /// nothing.
    @Suite("Checkup results flows")
    @MainActor
    struct CheckupResultsFlows {
        private static let size = NSSize(width: 947, height: 720)

        /// The screen's state as it reports it: whether it shows its results.
        private final class States {
            var showsResults = false
        }

        /// A completion with items waiting in a staging folder shows them, each with Show in Finder, under its lines
        /// (SPEC-CLARIFY-2026-11-30-001, R2.c).
        @Test func theCompletionShowsWhereStagedItemsWait() async throws {
            let place = URL(fileURLWithPath: "/private/var/tmp/clarify-symbols.AB12/com.apple.coresymbolicationd")
            func pixels(_ waiting: [RemovalOutcome.Status]) async throws -> Data {
                let window = HostedView(
                    JunkSweepCompleteView(
                        cleanedMetric: "1 GB", details: [("Junk Files", "1 GB")], waiting: waiting, onDone: {}),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                return try await window.settledPixels()
            }

            let withPlace = try await pixels([.failed(.leftInStaging(place))])
            let rootOnly = try await pixels([.failed(.leftAsRoot(place.deletingLastPathComponent()))])
            let withoutPlace = try await pixels([])

            let view = try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("Sources/ClarifyPresentation/Components/JunkSweepCompleteView.swift"),
                encoding: .utf8)
            let button = try #require(view.range(of: "if let place = RemovalNotes.location(for: status) {"))

            #expect(withPlace != withoutPlace)
            #expect(rootOnly != withoutPlace)
            #expect(rootOnly != withPlace)
            // Show in Finder comes only with a place the user can open, which leftAsRoot never gives (T11 review).
            #expect(view[button.upperBound...].drop(while: \.isWhitespace).hasPrefix("StagedPlaceButton("))
            #expect(RemovalNotes.location(for: .failed(.leftAsRoot(place))) == nil)
        }

        /// However many items wait outside the Trash, their list scrolls on its own, so the completion's Done stays in
        /// the window at its smallest and takes a click (T11 review F6).
        @Test func manyWaitingItemsKeepDoneInTheWindow() async throws {
            let size = NSSize(width: 867, height: 680)
            let waiting = (0..<30).map {
                RemovalOutcome.Status.failed(
                    .leftInStaging(URL(fileURLWithPath: "/private/var/tmp/clarify-stage.ab\($0)/Item \($0).app")))
            }
            var done = 0
            let window = HostedView(
                JunkSweepCompleteView(
                    cleanedMetric: "1 GB", details: [("Junk Files", "1 GB")], waiting: waiting, onDone: { done += 1 }),
                size: size)
            defer { window.close() }
            await window.settle()

            window.click(at: NSPoint(x: size.width / 2, y: 51))
            try await window.wait { done > 0 }

            #expect(done == 1)
        }

        /// Run's completion counts what the cleanup moved and left: with one ticked item moved and one left, it says
        /// Checkup was part done, the bytes moved, and that one item stayed (R6.a; the line in Run that sums the
        /// cleanup up).
        @Test func runsCompletionCountsWhatTheCleanupMovedAndLeft() async throws {
            try await preservingDefaults {
                func junk(_ path: String) -> JunkItem {
                    JunkItem(
                        url: URL(fileURLWithPath: path), sizeBytes: 1_000_000, category: .userCache,
                        isSafeToAutoSelect: true)
                }
                let scanner = RecordingJunkScanner(
                    result: JunkScanResult(items: [junk("/tmp/keep"), junk("/tmp/stay")]),
                    statuses: ["/tmp/keep": .moved(bytes: 1_000_000), "/tmp/stay": .failed(.noPermission)])
                let states = States()
                let window = HostedView(
                    CheckupScreen(
                        orchestrator: CheckupUseCase(
                            junkScanner: scanner, performanceEngine: FakePerformanceMaintainer(),
                            fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
                            applicationsEngine: FakeApplicationsManager(),
                            settings: FakeSettings(enabledNodes: ["junkSweep"]),
                            sounds: RecordingSoundFeedback())
                    ) { inResults, progress in
                        if inResults && progress == nil { states.showsResults = true }
                    },
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                for _ in 0..<300 where !states.showsResults {
                    try await Task.sleep(for: .milliseconds(50))
                }
                await window.settle()
                let run = try #require(window.scanButtons.first { $0.mode == .action(title: "Run") }?.action)
                run()
                for _ in 0..<100 where scanner.cleanings.isEmpty {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let completion = try await window.settledPixels()

                let expected = HostedView(
                    VStack(spacing: 0) {
                        JunkSweepCompleteView(
                            title: "Checkup partly done", cleanedMetric: "1 MB",
                            subtitle: "of junk moved to the Trash",
                            details: [("Junk Files", "1 MB"), ("One item could not be removed", "1 MB")],
                            accentColor: ModuleTheme.checkup.primaryAccent
                        ) {}
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity),
                    size: Self.size)
                defer { expected.close() }
                await expected.settle()
                #expect(scanner.cleanings.map { $0.map(\.url.path) } == [["/tmp/keep", "/tmp/stay"]])
                #expect(completion == (try await expected.settledPixels()))
            }
        }

        /// A review row Run cannot act on has no checkbox: Security's sheet looks the same whether its rows are
        /// ticked or not, while Junk Sweep's sheet, whose ticks Run reads, does not (spec 30-002, R1.b), except for a Trash
        /// row, which is reported and never ticked (spec 30-009, R2).
        @Test func aReviewRowRunCannotActOnHasNoCheckbox() async throws {
            /// Junk Sweep's rows carry their junk, in `category`, as `CheckupReportBuilder` makes them; other pillars'
            /// rows carry none.
            @MainActor func pixels(
                _ pillar: CheckupScreen.PillarKind, ticked: Bool, category: JunkItem.Category = .userCache
            ) async throws -> Data {
                func junk(_ path: String) -> JunkItem? {
                    guard pillar == .junkSweep else { return nil }
                    return JunkItem(
                        url: URL(fileURLWithPath: path), sizeBytes: 100, category: category, isSafeToAutoSelect: true)
                }
                var rows = [
                    CheckupReviewItem(
                        name: "evil", subtitle: "/tmp/evil.plist", isSelected: ticked,
                        junkItem: junk("/tmp/evil.plist")),
                    CheckupReviewItem(
                        name: "odd", subtitle: "/tmp/odd.plist", isSelected: ticked, junkItem: junk("/tmp/odd.plist")),
                ]
                let window = HostedView(
                    CheckupReviewSheet(
                        pillar: pillar, items: Binding(get: { rows }, set: { rows = $0 }), onClose: {}),
                    size: NSSize(width: 680, height: 480))
                defer { window.close() }
                await window.settle()
                return try await window.settledPixels()
            }

            let protectionTicked = try await pixels(.security, ticked: true)
            let protectionUnticked = try await pixels(.security, ticked: false)
            let cleanupTicked = try await pixels(.junkSweep, ticked: true)
            let cleanupUnticked = try await pixels(.junkSweep, ticked: false)
            let trashTicked = try await pixels(.junkSweep, ticked: true, category: .trashFolders)
            let trashUnticked = try await pixels(.junkSweep, ticked: false, category: .trashFolders)

            #expect(protectionTicked == protectionUnticked, "a Protection row shows a checkbox")
            #expect(cleanupTicked != cleanupUnticked, "a Cleanup row shows no checkbox")
            #expect(trashTicked == trashUnticked, "a Trash row shows a checkbox")
        }

        /// A finished card draws a checkbox only when it can be ticked and a Review only when it has one: the screen's
        /// `canBeTicked` and `canReview` decide what it shows (spec 30-002, R1.b, R2; review note P3-2).
        @Test func aCardDrawsOnlyTheControlsItIsGiven() async throws {
            @MainActor func pixels(canBeTicked: Bool, canReview: Bool) async throws -> Data {
                let window = HostedView(
                    CheckupPillarCard(
                        pillar: .security, width: 290, height: 210, stage: .results, isScanning: false,
                        isActivelyScanning: false, isDoneScanning: true, isEnabled: .constant(true),
                        canBeTicked: canBeTicked, canReview: canReview, liveSubtitle: "", metricValue: "No threats",
                        metricSubtitle: "found", onReview: {}),
                    size: NSSize(width: 290, height: 210))
                defer { window.close() }
                await window.settle()
                return try await window.settledPixels()
            }

            let bare = try await pixels(canBeTicked: false, canReview: false)
            let bareAgain = try await pixels(canBeTicked: false, canReview: false)
            let ticked = try await pixels(canBeTicked: true, canReview: false)
            let reviewed = try await pixels(canBeTicked: false, canReview: true)

            #expect(bareAgain == bare, "the card draws differently each time, so a difference proves nothing")
            #expect(ticked != bare, "a card that can be ticked draws no checkbox")
            #expect(reviewed != bare, "a card with a Review draws none")
        }
    }
}
