import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// Each screen runs one action at a time: its button pressed again while the action runs does nothing, and the
    /// action's result lands where it was pressed (spec 013). The fakes hold the first call at a shut gate, so the
    /// button can be pressed again while it runs; they clean, remove and run nothing.
    @Suite("One action at a time")
    @MainActor
    struct OneActionAtATime {
        private final class ResultStates {
            var states: [Bool] = []

            func record(_ showsResults: Bool) {
                states.append(showsResults)
            }
        }

        private static let size = NSSize(width: 947, height: 720)
        private static let done = NSPoint(x: 473.5, y: 720 - 669)
        private static let storageMapRoot = URL(fileURLWithPath: "/tmp/clarify-tests-storage-map")

        private static func blankIcons() -> FileIconCache {
            FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
        }

        private static func storageMapFile(_ name: String, in folder: URL = storageMapRoot, bytes: Int64)
            -> StorageMapNode
        {
            StorageMapNode(
                url: folder.appendingPathComponent(name), isDirectory: false, sizeBytes: bytes, subtitleKind: "File")
        }

        /// Junk Sweep's Clean Up pressed again while its cleaning runs asks for no second cleaning (R1.a).
        @Test func cleanUpWhileACleaningRunsDoesNothing() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let engine = RecordingJunkScanner(gate: gate)
                let window = HostedView(
                    JunkSweepScreen(
                        engine: engine, initialStage: .focusedJunkFiles,
                        leafItems: JunkSweepScreen.mapJunkResultToLeaves(
                            JunkScanResult(items: JunkSweepUpkeepFixtures.junk)),
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                let cleanUp = NSPoint(x: 871.5, y: 720 - 684)
                window.click(at: cleanUp)
                try await window.wait { gate.heldCount == 1 }
                window.click(at: cleanUp)
                try await window.wait { engine.cleanings.count == 2 }
                gate.open()

                #expect(engine.cleanings.count == 1)
            }
        }

        /// File Review's Remove pressed again while its removal runs asks for no second removal (R2.a).
        @Test func fileReviewRemoveWhileARemovalRunsDoesNothing() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let log = PortCallLog()
                let file = FileReviewItem(
                    name: "Archive.zip", url: URL(fileURLWithPath: "/tmp/clarify-tests-file-review/Archive.zip"),
                    breadcrumbPath: "Users › tester › Desktop › Archive.zip", sizeBytes: 5_000_000,
                    category: .largeUnopened, kindFilter: .archives, sizeFilter: .huge,
                    lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000), iconType: .genericDoc)
                let window = HostedView(
                    FileReviewScreen(
                        engine: FakeFileReviewScanner(log: log, gate: gate),
                        initialStage: .manager(.largeUnopenedFocused),
                        initialResult: FileReviewScanResult(
                            largeUnopenedItems: [file], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: []
                        )),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // The file's row, then Remove twice.
                window.click(at: NSPoint(x: 787, y: 720 - 139.5))
                await window.settle()
                let remove = NSPoint(x: 873.5, y: 720 - 681)
                window.click(at: remove)
                try await window.wait { gate.heldCount == 1 }
                window.click(at: remove)
                let removals = { log.calls.filter { $0 == "removeItems(at:)" }.count }
                try await window.wait { removals() == 2 }
                gate.open()

                #expect(removals() == 1)
            }
        }

        /// Storage Map's Review and Remove pressed again while its removal runs asks for no second removal (R3.a).
        @Test func storageMapRemoveWhileARemovalRunsDoesNothing() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let log = PortCallLog()
                let tree = StorageMapNode(
                    url: Self.storageMapRoot, isDirectory: true, sizeBytes: 8_000_000,
                    children: [
                        Self.storageMapFile("Archive.zip", bytes: 5_000_000),
                        Self.storageMapFile("Backup.dmg", bytes: 3_000_000),
                    ])
                let window = HostedView(
                    StorageMapScreen(
                        engine: FakeStorageMapScanner(log: log, gate: gate), initialStage: .map, rootNode: tree,
                        layoutSeed: 7),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // The first row's box, then Review and Remove twice.
                window.click(at: NSPoint(x: 43.5, y: 720 - 191.5))
                await window.settle()
                let remove = NSPoint(x: 848.5, y: 720 - 686)
                window.click(at: remove)
                try await window.wait { gate.heldCount == 1 }
                window.click(at: remove)
                let removals = { log.calls.filter { $0 == "removeItems(at:)" }.count }
                try await window.wait { removals() == 2 }
                gate.open()

                #expect(removals() == 1)
            }
        }

        /// A folder whose children are not loaded yet, clicked again while they load, is loaded once (R3.b).
        @Test func aFolderClickedAgainWhileItLoadsLoadsOnce() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let log = PortCallLog()
                let projects = StorageMapNode(
                    url: Self.storageMapRoot.appendingPathComponent("Projects"), isDirectory: true,
                    sizeBytes: 5_000_000)
                let tree = StorageMapNode(
                    url: Self.storageMapRoot, isDirectory: true, sizeBytes: 8_000_000,
                    children: [projects, Self.storageMapFile("Backup.dmg", bytes: 3_000_000)])
                let engine = FakeStorageMapScanner(
                    log: log,
                    loaded: [projects.url.path: [Self.storageMapFile("a.txt", in: projects.url, bytes: 5_000_000)]],
                    gate: gate)
                let window = HostedView(
                    StorageMapScreen(engine: engine, initialStage: .map, rootNode: tree, layoutSeed: 7), size: Self.size
                )
                defer { window.close() }
                await window.settle()

                // Projects' row, twice.
                let projectsRow = NSPoint(x: 150, y: 720 - 191.5)
                window.click(at: projectsRow)
                try await window.wait { gate.heldCount == 1 }
                window.click(at: projectsRow)
                let loads = { log.calls.filter { $0 == "loadChildren(for:)" }.count }
                try await window.wait { loads() == 2 }
                gate.open()

                #expect(loads() == 1)
            }
        }

        /// A folder's children that finish loading after the user went into another folder are dropped: the screen
        /// stays in that folder (R3.c).
        @Test func aLoadThatEndsAfterTheUserMovedOnIsDropped() async throws {
            try await preservingDefaults {
                /// A tree with Projects, whose children are not loaded yet, and Music, whose are.
                @MainActor func tree() -> StorageMapNode {
                    let music = Self.storageMapRoot.appendingPathComponent("Music")
                    return StorageMapNode(
                        url: Self.storageMapRoot, isDirectory: true, sizeBytes: 9_000_000,
                        children: [
                            StorageMapNode(
                                url: Self.storageMapRoot.appendingPathComponent("Projects"), isDirectory: true,
                                sizeBytes: 5_000_000),
                            StorageMapNode(
                                url: music, isDirectory: true, sizeBytes: 4_000_000,
                                children: [Self.storageMapFile("song.mp3", in: music, bytes: 4_000_000)]),
                        ])
                }
                let projects = Self.storageMapRoot.appendingPathComponent("Projects")
                let projectsRow = NSPoint(x: 150, y: 720 - 191.5)
                let musicRow = NSPoint(x: 150, y: 720 - 227.5)
                let gate = CallGate(shut: true)
                let engine = FakeStorageMapScanner(
                    loaded: [projects.path: [Self.storageMapFile("a.txt", in: projects, bytes: 5_000_000)]], gate: gate)
                let window = HostedView(
                    StorageMapScreen(engine: engine, initialStage: .map, rootNode: tree(), layoutSeed: 7),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // Projects, whose children wait, then Music; then Projects' children arrive.
                window.click(at: projectsRow)
                try await window.wait { gate.heldCount == 1 }
                let root = try await window.settledPixels()
                window.click(at: musicRow)
                let music = try await window.settledPixels(after: root)
                gate.open()
                let shown = try await window.settledPixels(after: music)

                let expected = HostedView(
                    StorageMapScreen(
                        engine: FakeStorageMapScanner(), initialStage: .map, rootNode: tree(), layoutSeed: 7),
                    size: Self.size)
                defer { expected.close() }
                await expected.settle()
                let expectedRoot = try await expected.settledPixels()
                expected.click(at: musicRow)
                #expect(shown == (try await expected.settledPixels(after: expectedRoot)), "the screen left Music")
            }
        }

        /// Upkeep's Run pressed again while its tasks run runs each task once (R4.a).
        @Test func runWhileTasksRunRunsEachTaskOnce() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let engine = RecordingPerformanceMaintainer(gate: gate)
                // Every task ticked, so a second run would show among several.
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

                let run = NSPoint(x: 888, y: 720 - 684)
                window.click(at: run)
                try await window.wait { gate.heldCount == 1 }
                window.click(at: run)
                try await window.wait { gate.heldCount == 2 }
                gate.open()
                try await window.wait { engine.tasksRun.count > 3 }

                #expect(engine.tasksRun == [.flushDNS, .rebuildSpotlight, .vacuumMailDatabase])
            }
        }

        /// With no task ticked, the bento's Run Tasks does nothing: the screen stays on its cards (R4.b).
        @Test func theBentosRunTasksDoesNothingWhenNoTaskIsTicked() async throws {
            try await preservingDefaults {
                let unticked = JunkSweepUpkeepFixtures.tasks.map { task -> MaintenanceTaskItem in
                    var task = task
                    task.isSelected = false
                    return task
                }
                let engine = RecordingPerformanceMaintainer()
                let window = HostedView(
                    UpkeepScreen(
                        engine: engine, helperClient: FakeCommandRunner(), appQuitter: FakeAppQuitter(),
                        initialStage: .bentoSummary,
                        tasks: unticked, startupItems: [], icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                let bento = try await window.settledPixels()

                window.click(at: NSPoint(x: 290.5, y: 720 - 642))
                let shown = try await window.settledPixels(after: bento)

                #expect(engine.tasksRun.isEmpty)
                #expect(shown == bento, "the bento's Run Tasks left the cards")
            }
        }

        /// Apps' Uninstall pressed again while its removal runs asks for no second removal (R5.a).
        @Test func uninstallWhileARemovalRunsDoesNothing() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let engine = RecordingApplicationsManager(gate: gate)
                let app = AppsFixtures.apps[7]
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: AppsFixtures.apps,
                        leftovers: AppsFixtures.leftovers, installers: AppsFixtures.installers,
                        selectedAppIDs: [app.id], icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                let uninstall = NSPoint(x: 872, y: 720 - 684)
                window.click(at: uninstall)
                try await window.wait { gate.heldCount == 1 }
                window.click(at: uninstall)
                try await window.wait { engine.removals.count == 2 }
                gate.open()

                #expect(engine.removals.count == 1)
            }
        }

        /// An Uninstall whose removal ends after the user went back and opened the Leftovers review still takes the
        /// app it moved off the Uninstaller: the cards no longer count it (R5.b).
        @Test func anUninstallLandsOnTheUninstallerWhateverTabIsOpen() async throws {
            try await preservingDefaults {
                let gate = CallGate(shut: true)
                let app = AppsFixtures.apps[7]
                let engine = RecordingApplicationsManager(
                    statuses: [app.bundleURL.path: .moved(bytes: 1_000_000)], gate: gate)
                let results = ResultStates()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: AppsFixtures.apps,
                        leftovers: AppsFixtures.leftovers, installers: AppsFixtures.installers,
                        selectedAppIDs: [app.id], icons: Self.blankIcons(), onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // Uninstall; while it runs, Back, then the Leftovers card's Review.
                window.click(at: NSPoint(x: 872, y: 720 - 684))
                try await window.wait { gate.heldCount == 1 }
                window.click(at: NSPoint(x: 57, y: 720 - 33))
                try await window.wait { results.states.count == 2 }
                await window.settle()
                window.click(at: NSPoint(x: 489, y: 720 - 642))
                try await window.wait { results.states.count == 3 }
                let review = try await window.settledPixels()
                // The removal ends; then Done.
                gate.open()
                let completion = try await window.settledPixels(after: review)
                window.click(at: Self.done)
                try await window.wait { results.states.count == 4 }
                let shown = try await window.settledPixels(after: completion)

                let expected = HostedView(
                    AppsScreen(
                        engine: RecordingApplicationsManager(), initialStage: .bentoSummary,
                        apps: AppsFixtures.apps.filter { $0.id != app.id },
                        leftovers: AppsFixtures.leftovers, installers: AppsFixtures.installers,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { expected.close() }
                await expected.settle()
                #expect(shown == (try await expected.settledPixels()), "the cards still count the app uninstalled")
            }
        }

        /// The Recent Items card's Remove pressed again while its clearing runs asks for no second clearing (R6.a).
        @Test func recentItemsRemoveWhileAClearingRunsDoesNothing() async throws {
            try await preservingDefaults {
                let scanner = GatedPersistenceScanner(
                    snapshot: ProtectionAuditSnapshot(recentServersCount: 5, recentAppsCount: 0, recentDocsCount: 7),
                    holdsRemovals: true)
                let window = HostedView(
                    SecurityScreen(
                        scanner: scanner, fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                        appQuitter: FakeAppQuitter()),
                    size: SecurityFixtures.size)
                defer { window.close() }
                try await window.startProtectionScan(with: scanner)
                let running = try await window.settledPixels()
                scanner.finishDeepScan(scannedFilesCount: 400_000)
                _ = try await window.settledPixels(after: running)

                let recentItemsRemove = NSPoint(x: 844.5, y: 720 - 642)
                window.click(at: recentItemsRemove)
                try await window.wait { scanner.isHoldingRemoval }
                window.click(at: recentItemsRemove)
                try await window.wait { scanner.clearedLists.count == 2 }
                scanner.finishRemoval()

                #expect(scanner.clearedLists.count == 1)
            }
        }

        /// Checkup's Run pressed twice before the screen draws again cleans once (R7.a).
        @Test func runPressedTwiceCleansOnce() async throws {
            try await preservingDefaults {
                let scanner = RecordingJunkScanner(
                    result: JunkScanResult(items: [
                        JunkItem(
                            url: URL(fileURLWithPath: "/tmp/keep"), sizeBytes: 100, category: .userCache,
                            isSafeToAutoSelect: true)
                    ]))
                var showsResults = false
                let window = HostedView(
                    CheckupScreen(
                        orchestrator: CheckupUseCase(
                            junkScanner: scanner, performanceEngine: FakePerformanceMaintainer(),
                            fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
                            applicationsEngine: FakeApplicationsManager(),
                            settings: FakeSettings(enabledNodes: ["junkSweep"]), sounds: RecordingSoundFeedback())
                    ) { inResults, progress in
                        if inResults && progress == nil { showsResults = true }
                    },
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                for _ in 0..<300 where !showsResults {
                    try await Task.sleep(for: .milliseconds(50))
                }
                await window.settle()

                let run = try #require(window.scanButtons.first { $0.mode == .action(title: "Run") }?.action)
                run()
                run()
                try await window.wait { scanner.cleanings.count == 2 }

                #expect(showsResults)
                #expect(scanner.cleanings.count == 1)
            }
        }
    }
}
