import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// Stop and Start Over end the work they stop (spec 015): a stopped scan's task is cancelled and nothing it reports
    /// later reaches the screen, Stop leaves a Checkup cleaning alone, and Start Over waits for a running removal.
    /// The fakes hold their scans and removals at shut gates; they scan, clean and remove nothing.
    @Suite("Stop and Start Over")
    @MainActor
    struct StopAndStartOver {
        private final class ResultStates {
            var states: [Bool] = []

            func record(_ showsResults: Bool) {
                states.append(showsResults)
            }
        }

        /// What Checkup told the shell, in order.
        private final class ShellReports {
            var reports: [(inResults: Bool, progress: Double?)] = []

            func record(_ inResults: Bool, _ progress: Double?) {
                reports.append((inResults, progress))
            }

            /// Whether the screen said it shows its results.
            var showedResults: Bool {
                reports.contains { $0.inResults && $0.progress == nil }
            }
        }

        private static let size = NSSize(width: 947, height: 720)
        /// The bento's Start Over, Storage Map's, and File Review's manager's Back, in the 947 x 720 window's points from
        /// the bottom left.
        private static let startOver = NSPoint(x: 60, y: 720 - 18)
        private static let storageMapStartOver = NSPoint(x: 58, y: 720 - 19)
        private static let fileReviewBack = NSPoint(x: 54, y: 720 - 31)

        private static func blankIcons() -> FileIconCache {
            FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
        }

        private static func isScanning(_ button: UbiquitousAnchorNSView) -> Bool {
            if case .scanning = button.mode { true } else { false }
        }

        /// The progress the Scan button shows while a scan runs; nil while none runs.
        private static func scanProgress(_ window: HostedView) -> Double? {
            for button in window.scanButtons {
                if case .scanning(let progress) = button.mode { return progress }
            }
            return nil
        }

        /// What a screen did with the scans it stopped.
        private struct StoppedScans {
            /// Whether the screen showed results once the first stopped scan ended, and how many scans had seen their
            /// task cancelled by then.
            var showedResultsAfterStop: Bool
            var cancelledAfterStop: Int
            /// The progress the Scan button showed before the second stopped scan ended, a new scan running, and after.
            var before: Double?
            var after: Double?
        }

        /// Scans and stops, then lets the stopped scan end with its last report; then scans, stops, scans again, and
        /// lets the second stopped scan end the same way while the new one runs. `gate` holds every scan, and
        /// `showsResults` says whether the screen has shown results.
        private static func endStoppedScans(
            _ window: HostedView, gate: CallGate, showsResults: () -> Bool
        ) async throws -> StoppedScans {
            /// Presses the Scan button, or Stop while a scan runs.
            func press(stop: Bool) throws {
                let button = window.scanButtons.first { !stop || isScanning($0) }
                let action = try #require(button?.action)
                action()
            }

            await window.settle()
            try press(stop: false)
            try await window.wait { gate.heldCount == 1 }
            await window.settle()
            try press(stop: true)
            try await window.wait { scanProgress(window) == nil }
            gate.releaseOldest()
            try await window.wait { showsResults() }
            let showedResultsAfterStop = showsResults()
            let cancelledAfterStop = gate.cancelledCount
            await window.settle()

            try press(stop: false)
            try await window.wait { gate.heldCount == 1 }
            await window.settle()
            try press(stop: true)
            try await window.wait { scanProgress(window) == nil }
            await window.settle()
            try press(stop: false)
            try await window.wait { gate.heldCount == 2 }
            await window.settle()
            let before = scanProgress(window)
            gate.releaseOldest()
            try await window.wait { scanProgress(window) != before }
            await window.settle()
            return StoppedScans(
                showedResultsAfterStop: showedResultsAfterStop, cancelledAfterStop: cancelledAfterStop, before: before,
                after: scanProgress(window))
        }

        // MARK: - Stop during a scan (R1.a)

        /// Cleanup: a stopped scan's task is cancelled, and its last report reaches neither the screen nor a new scan's
        /// progress.
        @Test func cleanupDropsAStoppedScan() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let window = HostedView(
                    JunkSweepScreen(
                        engine: RecordingJunkScanner(scanGate: gate), initialStage: .intro, leafItems: [],
                        icons: Self.blankIcons(), onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }

                let run = try await Self.endStoppedScans(window, gate: gate) { results.states.contains(true) }
                let cancelled = gate.cancelledCount
                gate.open()

                #expect(!run.showedResultsAfterStop)
                #expect(run.cancelledAfterStop == 1)
                #expect(run.before != nil)
                #expect(run.after == run.before)
                #expect(cancelled == 2)
            }
        }

        /// Checkup: a stopped scan's task is cancelled, and its last report reaches neither the screen nor a new
        /// scan's progress.
        @Test func checkupDropsAStoppedScan() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let shell = ShellReports()
                let window = HostedView(
                    CheckupScreen(
                        orchestrator: CheckupUseCase(
                            junkScanner: RecordingJunkScanner(scanGate: gate),
                            performanceEngine: FakePerformanceMaintainer(), fileReviewEngine: FakeFileReviewScanner(),
                            protectionScanner: FakePersistenceScanner(), applicationsEngine: FakeApplicationsManager(),
                            settings: FakeSettings(enabledNodes: ["junkSweep"]), sounds: RecordingSoundFeedback()),
                        onStateChanged: shell.record),
                    size: Self.size)
                defer { window.close() }

                let run = try await Self.endStoppedScans(window, gate: gate) { shell.showedResults }
                let cancelled = gate.cancelledCount
                gate.open()

                #expect(!run.showedResultsAfterStop)
                #expect(run.cancelledAfterStop == 1)
                #expect(run.before != nil)
                #expect(run.after == run.before)
                #expect(cancelled == 2)
            }
        }

        /// File Review: a stopped scan's task is cancelled, and its last report reaches neither the screen nor a new
        /// scan's progress.
        @Test func fileReviewDropsAStoppedScan() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let empty = FileReviewScanResult(
                    largeUnopenedItems: [], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [])
                let window = HostedView(
                    FileReviewScreen(
                        engine: FakeFileReviewScanner(result: empty, scanGate: gate), initialStage: .intro,
                        initialResult: empty, onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }

                let run = try await Self.endStoppedScans(window, gate: gate) { results.states.contains(true) }
                let cancelled = gate.cancelledCount
                gate.open()

                #expect(!run.showedResultsAfterStop)
                #expect(run.cancelledAfterStop == 1)
                #expect(run.before != nil)
                #expect(run.after == run.before)
                #expect(cancelled == 2)
            }
        }

        /// Storage Map: a stopped scan's task is cancelled, and its last report reaches neither the screen nor a new
        /// scan's progress.
        @Test func storageMapDropsAStoppedScan() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let window = HostedView(
                    StorageMapScreen(
                        engine: FakeStorageMapScanner(scanGate: gate), initialStage: .intro, rootNode: nil,
                        layoutSeed: 7, onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }

                let run = try await Self.endStoppedScans(window, gate: gate) { results.states.contains(true) }
                let cancelled = gate.cancelledCount
                gate.open()

                #expect(!run.showedResultsAfterStop)
                #expect(run.cancelledAfterStop == 1)
                #expect(run.before != nil)
                #expect(run.after == run.before)
                #expect(cancelled == 2)
            }
        }

        /// Performance: a stopped evaluation's task is cancelled, and its last report reaches neither the screen nor a
        /// new evaluation's progress.
        @Test func performanceDropsAStoppedScan() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let window = HostedView(
                    UpkeepScreen(
                        engine: RecordingPerformanceMaintainer(scanGate: gate), helperClient: FakeCommandRunner(),
                        appQuitter: FakeAppQuitter(),
                        initialStage: .intro, tasks: [], startupItems: [], icons: Self.blankIcons(),
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }

                let run = try await Self.endStoppedScans(window, gate: gate) { results.states.contains(true) }
                let cancelled = gate.cancelledCount
                gate.open()

                #expect(!run.showedResultsAfterStop)
                #expect(run.cancelledAfterStop == 1)
                #expect(run.before != nil)
                #expect(run.after == run.before)
                #expect(cancelled == 2)
            }
        }

        /// Applications: a stopped scan's task is cancelled, and its last report reaches neither the screen nor a new
        /// scan's progress.
        @Test func applicationsDropsAStoppedScan() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let window = HostedView(
                    AppsScreen(
                        engine: RecordingApplicationsManager(scanGate: gate), initialStage: .intro, apps: [],
                        icons: Self.blankIcons(), onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }

                let run = try await Self.endStoppedScans(window, gate: gate) { results.states.contains(true) }
                let cancelled = gate.cancelledCount
                gate.open()

                #expect(!run.showedResultsAfterStop)
                #expect(run.cancelledAfterStop == 1)
                #expect(run.before != nil)
                #expect(run.after == run.before)
                #expect(cancelled == 2)
            }
        }

        /// Protection: a stopped scan's task is cancelled, and its last report reaches neither the screen nor a new
        /// scan's progress.
        @Test func protectionDropsAStoppedScan() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let window = HostedView(
                    SecurityScreen(
                        scanner: GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot, scanGate: gate),
                        fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                        appQuitter: FakeAppQuitter(), onResultsStateChanged: results.record),
                    size: SecurityFixtures.size)
                defer { window.close() }

                let run = try await Self.endStoppedScans(window, gate: gate) { results.states.contains(true) }
                let cancelled = gate.cancelledCount
                gate.open()

                #expect(!run.showedResultsAfterStop)
                #expect(run.cancelledAfterStop == 1)
                #expect(run.before != nil)
                #expect(run.after == run.before)
                #expect(cancelled == 2)
            }
        }

        // MARK: - Security's deep scan (R2.a)

        /// Stop on the bento cancels the deep scan: its threats, arriving after, leave the cards as they were.
        @Test func theBentosStopCancelsTheDeepScan() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot)
                let window = HostedView(
                    SecurityScreen(
                        scanner: scanner, fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                        appQuitter: FakeAppQuitter()),
                    size: SecurityFixtures.size)
                defer { window.close() }
                try await window.startProtectionScan(with: scanner)
                let running = try await window.settledPixels()

                window.click(at: SecurityFixtures.stop)
                let stopped = try await window.settledPixels(after: running)
                scanner.finishDeepScan(scannedFilesCount: 400_000, threats: SecurityFixtures.threats)
                let shown = try await window.settledPixels(after: stopped)

                #expect(shown == stopped, "the stopped deep scan's threats reached the cards")
                #expect(scanner.deepScanWasCancelled == true)
            }
        }

        // MARK: - Stop while Checkup cleans (R3.a)

        /// Stop while Run cleans leaves the cleaning running: the screen never goes back to the results before it ends.
        @Test func stopWhileCheckupCleansDoesNothing() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let scanner = RecordingJunkScanner(
                    result: JunkScanResult(items: [
                        JunkItem(
                            url: URL(fileURLWithPath: "/tmp/keep"), sizeBytes: 100, category: .userCache,
                            isSafeToAutoSelect: true)
                    ]), gate: gate)
                let shell = ShellReports()
                let window = HostedView(
                    CheckupScreen(
                        orchestrator: CheckupUseCase(
                            junkScanner: scanner, performanceEngine: FakePerformanceMaintainer(),
                            fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
                            applicationsEngine: FakeApplicationsManager(),
                            settings: FakeSettings(enabledNodes: ["junkSweep"]), sounds: RecordingSoundFeedback()),
                        onStateChanged: shell.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                for _ in 0..<300 where !shell.showedResults {
                    try await Task.sleep(for: .milliseconds(50))
                }
                await window.settle()

                let run = try #require(window.scanButtons.first { $0.mode == .action(title: "Run") }?.action)
                run()
                try await window.wait { gate.heldCount == 1 }
                await window.settle()
                let stop = try #require(window.scanButtons.first { Self.isScanning($0) }?.action)
                let reportsBeforeStop = shell.reports.count
                stop()
                try await window.wait { shell.reports.dropFirst(reportsBeforeStop).contains { $0.progress == nil } }
                let leftTheCleaning = shell.reports.dropFirst(reportsBeforeStop).contains { $0.progress == nil }
                gate.open()

                #expect(!leftTheCleaning)
                #expect(scanner.cleanings.count == 1)
            }
        }

        // MARK: - Start Over while a removal runs (R4.a)

        /// Cleanup: Start Over while the bento's Clean runs leaves the screen where it is.
        @Test func cleanupStartOverWaitsForTheClean() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let window = HostedView(
                    JunkSweepScreen(
                        engine: RecordingJunkScanner(gate: gate), initialStage: .bentoSummary,
                        leafItems: JunkSweepScreen.mapJunkResultToLeaves(
                            JunkScanResult(items: JunkSweepUpkeepFixtures.junk)),
                        icons: Self.blankIcons(), onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: NSPoint(x: 276, y: 720 - 642))
                try await window.wait { gate.heldCount == 1 }
                window.click(at: Self.startOver)
                try await window.wait { results.states.contains(false) }
                let wentToIntro = results.states.contains(false)
                gate.open()

                #expect(!wentToIntro)
            }
        }

        /// Performance: Start Over while the bento's Run Tasks runs leaves the screen where it is.
        @Test func performanceStartOverWaitsForTheRun() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let window = HostedView(
                    UpkeepScreen(
                        engine: RecordingPerformanceMaintainer(gate: gate), helperClient: FakeCommandRunner(),
                        appQuitter: FakeAppQuitter(),
                        initialStage: .bentoSummary, tasks: JunkSweepUpkeepFixtures.tasks, startupItems: [],
                        icons: Self.blankIcons(), onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: NSPoint(x: 290.5, y: 720 - 642))
                try await window.wait { gate.heldCount == 1 }
                window.click(at: Self.startOver)
                try await window.wait { results.states.contains(false) }
                let wentToIntro = results.states.contains(false)
                gate.open()

                #expect(!wentToIntro)
            }
        }

        /// Applications: Start Over while the bento's Remove runs leaves the screen where it is.
        @Test func applicationsStartOverWaitsForTheRemoval() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let window = HostedView(
                    AppsScreen(
                        engine: RecordingApplicationsManager(gate: gate), initialStage: .bentoSummary,
                        apps: AppsFixtures.apps, leftovers: AppsFixtures.leftovers,
                        installers: AppsFixtures.installers,
                        selectedLeftoverIDs: Set(AppsFixtures.leftovers.map(\.id)), icons: Self.blankIcons(),
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: NSPoint(x: 571, y: 720 - 642))
                try await window.wait { gate.heldCount == 1 }
                window.click(at: Self.startOver)
                try await window.wait { results.states.contains(false) }
                let wentToIntro = results.states.contains(false)
                gate.open()

                #expect(!wentToIntro)
            }
        }

        /// Protection: Start Over while the bento's Remove runs leaves the screen where it is.
        @Test func protectionStartOverWaitsForTheRemoval() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot, holdsRemovals: true)
                let results = ResultStates()
                let window = HostedView(
                    SecurityScreen(
                        scanner: scanner, fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                        appQuitter: FakeAppQuitter(), onResultsStateChanged: results.record),
                    size: SecurityFixtures.size)
                defer { window.close() }
                try await window.startProtectionScan(with: scanner)
                let running = try await window.settledPixels()
                scanner.finishDeepScan(scannedFilesCount: 400_000, threats: SecurityFixtures.threats)
                _ = try await window.settledPixels(after: running)
                let shownSoFar = results.states.count

                window.click(at: SecurityFixtures.malwareRemove)
                try await window.wait { scanner.isHoldingRemoval }
                window.click(at: Self.startOver)
                try await window.wait { results.states.dropFirst(shownSoFar).contains(false) }
                let wentToIntro = results.states.dropFirst(shownSoFar).contains(false)
                scanner.finishRemoval()

                #expect(!wentToIntro)
            }
        }

        /// Storage Map: Start Over while Review and Remove runs leaves the map where it is.
        @Test func storageMapStartOverWaitsForTheRemoval() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let root = URL(fileURLWithPath: "/tmp/clarify-tests-storage-map")
                let tree = StorageMapNode(
                    url: root, isDirectory: true, sizeBytes: 8_000_000,
                    children: [
                        StorageMapNode(
                            url: root.appendingPathComponent("Archive.zip"), isDirectory: false, sizeBytes: 5_000_000,
                            subtitleKind: "File"),
                        StorageMapNode(
                            url: root.appendingPathComponent("Backup.dmg"), isDirectory: false, sizeBytes: 3_000_000,
                            subtitleKind: "File"),
                    ])
                let window = HostedView(
                    StorageMapScreen(
                        engine: FakeStorageMapScanner(gate: gate), initialStage: .map, rootNode: tree, layoutSeed: 7,
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // The first row's box, Review and Remove, then Start Over.
                window.click(at: NSPoint(x: 43.5, y: 720 - 191.5))
                await window.settle()
                window.click(at: NSPoint(x: 848.5, y: 720 - 686))
                try await window.wait { gate.heldCount == 1 }
                window.click(at: Self.storageMapStartOver)
                try await window.wait { results.states.contains(false) }
                let wentToIntro = results.states.contains(false)
                gate.open()

                #expect(!wentToIntro)
            }
        }

        /// File Review: Back, then Start Over, while Remove runs leaves the screen on its cards.
        @Test func fileReviewStartOverWaitsForTheRemoval() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let results = ResultStates()
                let file = FileReviewItem(
                    name: "Archive.zip", url: URL(fileURLWithPath: "/tmp/clarify-tests-file-review/Archive.zip"),
                    breadcrumbPath: "Users › tester › Desktop › Archive.zip", sizeBytes: 5_000_000,
                    category: .largeUnopened, kindFilter: .archives, sizeFilter: .huge,
                    lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000), iconType: .genericDoc)
                let window = HostedView(
                    FileReviewScreen(
                        engine: FakeFileReviewScanner(gate: gate), initialStage: .manager(.largeUnopenedFocused),
                        initialResult: FileReviewScanResult(
                            largeUnopenedItems: [file], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: []
                        ),
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // The file's row, Remove, Back, then Start Over.
                window.click(at: NSPoint(x: 787, y: 720 - 139.5))
                await window.settle()
                window.click(at: NSPoint(x: 873.5, y: 720 - 681))
                try await window.wait { gate.heldCount == 1 }
                let shownSoFar = results.states.count
                window.click(at: Self.fileReviewBack)
                try await window.wait { results.states.count > shownSoFar }
                await window.settle()
                window.click(at: Self.startOver)
                try await window.wait { results.states.contains(false) }
                let wentToIntro = results.states.contains(false)
                gate.open()

                #expect(results.states.count > shownSoFar, "Back did not reach the cards")
                #expect(!wentToIntro)
            }
        }
    }
}
