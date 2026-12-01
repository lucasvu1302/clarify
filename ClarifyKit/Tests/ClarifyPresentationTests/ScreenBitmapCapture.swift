import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Whether a screen has said it shows its results, each time it said so.
@MainActor
private final class ShownResults {
    var states: [Bool] = []

    func record(_ showsResults: Bool) {
        states.append(showsResults)
    }
}

/// The folder the capture writes into; without it the capture is skipped.
nonisolated private let bitmapsDirectory = ProcessInfo.processInfo.environment["CLARIFY_BITMAPS_DIR"]

extension HostedViewTests {
    /// The pixels of the screens in the states `make snapshots` does not draw, for checking that a change to how they
    /// are built draws them the same. Run it before and after the change, each time into a folder of its own, and
    /// compare the `.rgba` files byte for byte:
    ///
    ///     CLARIFY_BITMAPS_DIR=$PWD/build/bitmaps-before swift test --package-path ClarifyKit --filter ScreenBitmapCapture
    @Suite("Screen bitmap capture", .enabled(if: bitmapsDirectory != nil))
    @MainActor
    struct ScreenBitmapCapture {
        private static let size = NSSize(width: 947, height: 720)

        private static func write(_ name: String, _ view: AnyView, into folder: URL) async throws {
            let hosted = HostedView(view, size: size)
            defer { hosted.close() }
            await hosted.settle()
            try write(name, hosted, into: folder)
        }

        /// Writes the window's pixels as they are drawn now.
        private static func write(_ name: String, _ hosted: HostedView, into folder: URL) throws {
            hosted.host.layoutSubtreeIfNeeded()
            let rep = try #require(hosted.host.bitmapImageRepForCachingDisplay(in: hosted.host.bounds))
            hosted.host.cacheDisplay(in: hosted.host.bounds, to: rep)
            let bytes = Data(bytes: try #require(rep.bitmapData), count: rep.bytesPerRow * rep.pixelsHigh)
            try bytes.write(to: folder.appendingPathComponent("\(name).rgba"))
            try rep.representation(using: .png, properties: [:])?.write(
                to: folder.appendingPathComponent("\(name).png"))
        }

        @Test func applications() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let apps = AppsFixtures.apps
                let updatable = Set(apps.filter(\.hasUpdateAvailable).map(\.id))
                let leftovers = AppsFixtures.leftovers
                // On a dark background, as in the app, so the completion's white text shows.
                @MainActor func screen(
                    _ stage: AppsScreen.Stage, selectedApps: Set<UUID>, showingSearch: Bool = false
                ) -> AnyView {
                    AnyView(
                        AppsScreen(
                            engine: FakeApplicationsManager(), initialStage: stage, apps: apps, leftovers: leftovers,
                            installers: AppsFixtures.installers, selectedAppIDs: selectedApps,
                            selectedLeftoverIDs: Set(leftovers.map(\.id)), showingSearch: showingSearch
                        )
                        .background(Color(red: 0.04, green: 0.07, blue: 0.22)))
                }
                let scenes: [(String, AnyView)] = [
                    ("applications-bento", screen(.bentoSummary, selectedApps: updatable)),
                    ("applications-uninstaller", screen(.focusedReview(.uninstaller), selectedApps: [apps[7].id])),
                    ("applications-updater", screen(.focusedReview(.updater), selectedApps: updatable)),
                    ("applications-leftovers", screen(.focusedReview(.leftovers), selectedApps: updatable)),
                    ("applications-installers", screen(.focusedReview(.installers), selectedApps: updatable)),
                    (
                        "applications-manager",
                        screen(.fullManager(.uninstaller), selectedApps: [apps[8].id, apps[9].id])
                    ),
                    (
                        "applications-uninstaller-search",
                        screen(.focusedReview(.uninstaller), selectedApps: [apps[7].id], showingSearch: true)
                    ),
                    (
                        "applications-manager-search",
                        screen(.fullManager(.leftovers), selectedApps: updatable, showingSearch: true)
                    ),
                    ("applications-manager-updater", screen(.fullManager(.updater), selectedApps: updatable)),
                    ("applications-completed", screen(.completed, selectedApps: updatable)),
                    (
                        "applications-bento-few-updates",
                        AnyView(
                            AppsScreen(
                                engine: FakeApplicationsManager(), initialStage: .bentoSummary,
                                apps: [apps[4], apps[6]]))
                    ),
                ]
                for (name, view) in scenes {
                    try await Self.write(name, view, into: folder)
                }
            }
        }

        @Test func cleanup() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let leaves = JunkSweepScreen.mapJunkResultToLeaves(JunkScanResult(items: JunkSweepUpkeepFixtures.junk))
                let stages: [(String, JunkSweepScreen.Stage, Bool)] = [
                    ("cleanup-bento", .bentoSummary, false), ("cleanup-junk-sweep", .focusedJunkFiles, false),
                    ("cleanup-trash", .focusedTrashFolders, false), ("cleanup-ai", .focusedAIFiles, false),
                    ("cleanup-xcode", .focusedXcodeData, false),
                    ("cleanup-manager", .fullManager(.junkFiles), false),
                    ("cleanup-manager-ai", .fullManager(.aiFiles), false),
                    ("cleanup-manager-trash", .fullManager(.trashFolders), false),
                    ("cleanup-completed", .completed, false),
                    ("cleanup-trash-search", .focusedTrashFolders, true),
                    ("cleanup-manager-search", .fullManager(.junkFiles), true),
                ]
                for (name, stage, showingSearch) in stages {
                    let screen = JunkSweepScreen(
                        engine: FakeJunkScanner(), initialStage: stage, leafItems: leaves, showingSearch: showingSearch)
                    try await Self.write(name, AnyView(screen), into: folder)
                }
            }
        }

        @Test func performance() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let stages: [(String, UpkeepScreen.Stage, Bool)] = [
                    ("performance-bento", .bentoSummary, false),
                    ("performance-maintenance", .focusedReview(.maintenance), false),
                    ("performance-login", .focusedReview(.loginItems), false),
                    ("performance-background", .focusedReview(.backgroundItems), false),
                    ("performance-manager", .fullManager(.backgroundItems), false),
                    ("performance-manager-maintenance", .fullManager(.maintenance), false),
                    ("performance-manager-login", .fullManager(.loginItems), false),
                    ("performance-completed", .completed, false),
                    ("performance-maintenance-search", .focusedReview(.maintenance), true),
                    ("performance-manager-search", .fullManager(.backgroundItems), true),
                ]
                for (name, stage, showingSearch) in stages {
                    let screen = UpkeepScreen(
                        engine: FakePerformanceMaintainer(), helperClient: FakeCommandRunner(),
                        appQuitter: FakeAppQuitter(), initialStage: stage,
                        tasks: JunkSweepUpkeepFixtures.tasks, startupItems: JunkSweepUpkeepFixtures.startupItems,
                        showingSearch: showingSearch)
                    try await Self.write(name, AnyView(screen), into: folder)
                }
            }
        }

        @Test func storageMap() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let scenes: [(String, StorageMapScreen.Stage, StorageMapNode?)] = [
                    ("storage-map-intro", .intro, nil), ("storage-map-scanning", .scanning, nil),
                    ("storage-map-map", .map, StorageMapFixtures.tree(children: 9, cluster: true)),
                    ("storage-map-map-two", .map, StorageMapFixtures.tree(children: 2)),
                ]
                // On a dark background, as in the app, so the breadcrumb's and the inspector's white text shows.
                let background = Color(red: 0.10, green: 0.05, blue: 0.24)
                for (name, stage, tree) in scenes {
                    let screen = StorageMapScreen(
                        engine: FakeStorageMapScanner(), initialStage: stage, rootNode: tree,
                        layoutSeed: 0x1234_5678_9ABC_DEF0)
                    try await Self.write(name, AnyView(screen.background(background)), into: folder)
                }

                // A folder entered from the root, and the same folder left by Back, to go Forward to.
                let deep = StorageMapFixtures.tree(children: 9, cluster: true)
                deep.children[0].children = StorageMapFixtures.children(4)
                let entered = StorageMapScreen(
                    engine: FakeStorageMapScanner(), initialStage: .map, rootNode: deep,
                    layoutSeed: 0x1234_5678_9ABC_DEF0, initialStack: [deep, deep.children[0]])
                try await Self.write("storage-map-map-entered", AnyView(entered.background(background)), into: folder)
                let backed = StorageMapScreen(
                    engine: FakeStorageMapScanner(), initialStage: .map, rootNode: deep,
                    layoutSeed: 0x1234_5678_9ABC_DEF0, initialStack: [deep], initialForward: [deep.children[0]])
                try await Self.write("storage-map-map-forward", AnyView(backed.background(background)), into: folder)
            }
        }

        /// Security's bento and the managers it opens, reached through a scan whose deep malware scan reports 1,000
        /// files and ends with 400,000; and the bento after a report that comes once the scan ended or was stopped.
        @Test func protection() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                // On a dark background, as in the app, so the completion's white text shows.
                @MainActor func scanned(
                    statuses: [String: ThreatRemovalOutcome.Status] = [:], quitter: FakeAppQuitter = FakeAppQuitter()
                ) async throws -> (HostedView, GatedPersistenceScanner) {
                    let scanner = GatedPersistenceScanner(snapshot: SecurityFixtures.snapshot, statuses: statuses)
                    let window = HostedView(
                        SecurityScreen(
                            scanner: scanner, fileSystem: FakeFileSystem(existing: SecurityFixtures.existing),
                            appQuitter: quitter
                        )
                        .background(Color(red: 0.16, green: 0.03, blue: 0.12)),
                        size: SecurityFixtures.size)
                    try await window.startProtectionScan(with: scanner)
                    return (window, scanner)
                }

                let (window, scanner) = try await scanned()
                let inspected = try #require(scanner.onFileInspected)
                let started = try await window.settledPixels()
                await SecurityFixtures.sendReports(inspected, count: 1_000)
                let running = try await window.settledPixels(after: started)
                try Self.write("protection-bento-running", window, into: folder)
                scanner.finishDeepScan(scannedFilesCount: 400_000)
                _ = try await window.settledPixels(after: running)
                try Self.write("protection-bento", window, into: folder)
                inspected("...file1001", 350_350)
                _ = try await window.settledPixels()
                try Self.write("protection-bento-late", window, into: folder)
                window.close()

                let (stopping, stoppingScanner) = try await scanned()
                let stoppingInspected = try #require(stoppingScanner.onFileInspected)
                let beforeStop = try await stopping.settledPixels()
                stopping.click(at: SecurityFixtures.stop)
                _ = try await stopping.settledPixels(after: beforeStop)
                try Self.write("protection-bento-stopped", stopping, into: folder)
                stoppingInspected("...file1", 350)
                _ = try await stopping.settledPixels()
                try Self.write("protection-bento-stopped-late", stopping, into: folder)
                stoppingScanner.finishDeepScan(scannedFilesCount: 0)
                stopping.close()

                // The prompt to quit Chrome, which the scan shows while Chrome is open (spec 30-015, R2).
                let chrome = RunningApp(
                    bundleID: "com.google.Chrome", name: "Google Chrome", path: "/Applications/Google Chrome.app")
                let (prompting, promptingScanner) = try await scanned(quitter: FakeAppQuitter(running: [chrome]))
                _ = try await prompting.settledPixels()
                try Self.write("protection-quit-prompt", prompting, into: folder)
                promptingScanner.finishDeepScan(scannedFilesCount: 0)
                prompting.close()

                let managers = [
                    ("protection-chrome", SecurityFixtures.chromeReview),
                    ("protection-recent-items", SecurityFixtures.recentItemsReview),
                    ("protection-camera-mic", SecurityFixtures.cameraMicReview),
                ]
                for (name, review) in managers {
                    let (window, scanner) = try await scanned()
                    defer { window.close() }
                    let running = try await window.settledPixels()
                    scanner.finishDeepScan(scannedFilesCount: 400_000)
                    let ended = try await window.settledPixels(after: running)
                    window.click(at: review)
                    _ = try await window.settledPixels(after: ended)
                    try Self.write(name, window, into: folder)
                }

                let (threatened, threatenedScanner) = try await scanned()
                defer { threatened.close() }
                let beforeThreats = try await threatened.settledPixels()
                threatenedScanner.finishDeepScan(scannedFilesCount: 400_000, threats: SecurityFixtures.threats)
                _ = try await threatened.settledPixels(after: beforeThreats)
                try Self.write("protection-bento-threats", threatened, into: folder)
                let threatsShown = try await threatened.settledPixels()
                threatened.click(at: SecurityFixtures.malwareReview)
                let malware = try await threatened.settledPixels(after: threatsShown)
                try Self.write("protection-malware", threatened, into: folder)
                threatened.click(at: SecurityFixtures.thirdThreatCheckbox)
                let unticked = try await threatened.settledPixels(after: malware)
                try Self.write("protection-malware-unticked", threatened, into: folder)
                threatened.click(at: SecurityFixtures.managerSearch)
                let searching = try await threatened.settledPixels(after: unticked)
                try Self.write("protection-malware-search", threatened, into: folder)
                threatened.click(at: SecurityFixtures.managerAction)
                let removed = try await threatened.settledPixels(after: searching)
                try Self.write("protection-removed-selected", threatened, into: folder)
                threatened.click(at: SecurityFixtures.completionDone)
                let bentoAgain = try await threatened.settledPixels(after: removed)
                try Self.write("protection-bento-after-removal", threatened, into: folder)
                threatened.click(at: SecurityFixtures.malwareReview)
                _ = try await threatened.settledPixels(after: bentoAgain)
                try Self.write("protection-malware-after-removal", threatened, into: folder)

                let (removing, removingScanner) = try await scanned()
                defer { removing.close() }
                let beforeRemoving = try await removing.settledPixels()
                removingScanner.finishDeepScan(scannedFilesCount: 400_000, threats: SecurityFixtures.threats)
                let removable = try await removing.settledPixels(after: beforeRemoving)
                removing.click(at: SecurityFixtures.malwareRemove)
                _ = try await removing.settledPixels(after: removable)
                try Self.write("protection-removed-all", removing, into: folder)

                // A removal that left two threats: the completion says so, and the manager lists them with why.
                let (failing, failingScanner) = try await scanned(
                    statuses: ["two": .refused(.noFile), "three": .failed(.noPermission)])
                defer { failing.close() }
                let beforeFailing = try await failing.settledPixels()
                failingScanner.finishDeepScan(scannedFilesCount: 400_000, threats: SecurityFixtures.threats)
                let failable = try await failing.settledPixels(after: beforeFailing)
                failing.click(at: SecurityFixtures.malwareRemove)
                let partly = try await failing.settledPixels(after: failable)
                try Self.write("protection-removed-partly", failing, into: folder)
                failing.click(at: SecurityFixtures.completionDone)
                let bentoLeft = try await failing.settledPixels(after: partly)
                failing.click(at: SecurityFixtures.malwareReview)
                _ = try await failing.settledPixels(after: bentoLeft)
                try Self.write("protection-malware-left", failing, into: folder)

                let (manager, managerScanner) = try await scanned()
                defer { manager.close() }
                let beforeManager = try await manager.settledPixels()
                managerScanner.finishDeepScan(scannedFilesCount: 400_000)
                let bento = try await manager.settledPixels(after: beforeManager)
                manager.click(at: SecurityFixtures.headlineButton)
                let privacy = try await manager.settledPixels(after: bento)
                try Self.write("protection-manager", manager, into: folder)
                manager.click(at: SecurityFixtures.permissionsCategory)
                _ = try await manager.settledPixels(after: privacy)
                try Self.write("protection-manager-permissions", manager, into: folder)
            }
        }

        /// The Privacy screen's results, from a scan that counted Safari's history and Chrome's cookies and history.
        @Test func privacy() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let items = [
                    (PrivacyItem.Source.safari, "Browsing History", "/Users/me/Library/Safari/History.db", 8),
                    (
                        .chrome, "Browsing History",
                        "/Users/me/Library/Application Support/Google/Chrome/Default/History", 2
                    ),
                    (.chrome, "Cookies", "/Users/me/Library/Application Support/Google/Chrome/Default", 3),
                ].map { source, name, path, count in
                    PrivacyItem(
                        source: source, name: name, subtitle: path, path: URL(fileURLWithPath: path), itemCount: count)
                }
                // On a dark background, as in the app, so the screen's white text shows.
                let window = HostedView(
                    PrivacyScreen(engine: FakePrivacyScanner(items: items))
                        .background(Color(red: 0.16, green: 0.03, blue: 0.12)),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)
                scan()
                try await window.wait { window.scanButtons.isEmpty }
                _ = try await window.settledPixels()
                try Self.write("privacy-results", window, into: folder)
            }
        }

        /// Settings' Ignore List with three Updater paths that exist: a folder, a text file and an empty app bundle.
        @Test func settingsIgnoreList() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                defer { IgnoreListFixtures.remove() }
                let settings = FakeSettings(enabledNodes: [], ignored: try IgnoreListFixtures.make())
                let window = HostedView(
                    SettingsScreen(
                        initialTab: .ignoreList, settings: settings,
                        permissionMonitor: PermissionMonitor(settings: settings, probe: FakePermissionProbe())))
                defer { window.close() }
                let listed = try await window.settledPixels()
                try Self.write("settings-ignore-list", window, into: folder)
                window.click(at: SettingsIgnoreListIcons.notesRow)
                _ = try await window.settledPixels(after: listed)
                try Self.write("settings-ignore-list-selected", window, into: folder)
            }
        }

        /// Settings on each tab, drawn from fakes: some scan targets on, two ignored paths, a fixed Trash size, and three
        /// of the six permissions granted. The Permissions tab shows the time of its last check, which changes from one
        /// run to the next.
        @Test func settingsTabs() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let settings = FakeSettings(
                    enabledNodes: [
                        "junkSweep", "junkFiles", "trashFolders", "security", "privacy", "fileReview", "largeUnopened",
                    ],
                    ignored: [
                        "Updater": ["/tmp/clarify-tests-settings/Kept.app"],
                        "Downloads": ["/tmp/clarify-tests-settings/kept.dmg"],
                    ],
                    trashSizeBytes: 1_500_000_000)
                let probe = FakePermissionProbe(answers: FakePermissionProbe.Answers(appManagement: true))
                for tab in SettingsTab.allCases {
                    let window = HostedView(
                        SettingsScreen(
                            initialTab: tab, settings: settings,
                            permissionMonitor: PermissionMonitor(settings: settings, probe: probe)))
                    defer { window.close() }
                    _ = try await window.settledPixels()
                    try Self.write("settings-tab-\(tab)", window, into: folder)
                }

                // The Scanning tab on each module, then on Checkup with Cleanup folded. Only the left pane's rows
                // and the disclosure triangle are clicked: a click on a checkbox would wait for a mouse-up that never
                // comes.
                let scanning = HostedView(
                    SettingsScreen(
                        initialTab: .scanning, settings: settings,
                        permissionMonitor: PermissionMonitor(settings: settings, probe: probe)))
                defer { scanning.close() }
                var drawn = try await scanning.settledPixels()
                let modules: [(String, NSPoint)] = [
                    ("junkSweep", NSPoint(x: 120, y: 596 - 235)), ("security", NSPoint(x: 120, y: 596 - 273)),
                    ("upkeep", NSPoint(x: 120, y: 596 - 311)), ("apps", NSPoint(x: 120, y: 596 - 349)),
                    ("fileReview", NSPoint(x: 120, y: 596 - 387)), ("checkup", NSPoint(x: 120, y: 596 - 166)),
                ]
                for (module, row) in modules {
                    scanning.click(at: row)
                    drawn = try await scanning.settledPixels(after: drawn)
                    try Self.write("settings-scanning-\(module)", scanning, into: folder)
                }
                scanning.click(at: NSPoint(x: 267, y: 596 - 204))
                _ = try await scanning.settledPixels(after: drawn)
                try Self.write("settings-scanning-cleanup-folded", scanning, into: folder)
            }
        }

        /// Quick Tools with no favorites, with two favorites, and searching with and without a favorite among the matches.
        @Test func quickTools() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let scenes: [(String, Set<String>, String)] = [
                    ("quick-tools", [], ""), ("quick-tools-favorites", ["trash_folders", "browser_care"], ""),
                    ("quick-tools-search-favorite", ["xcode_data"], "xcode"), ("quick-tools-search", [], "junk"),
                ]
                for (name, favorites, search) in scenes {
                    let screen = QuickToolsScreen(onSelectSection: { _ in }, favoriteIDs: favorites, searchText: search)
                    // The screen draws on the shell's dark background, which shows its white text.
                    try await Self.write(name, AnyView(screen.background(Color.black)), into: folder)
                }
            }
        }

        /// The menu bar panel and each of its details, drawn from a fixed telemetry sample, and the CPU detail again
        /// after the panel's 2-second refresh.
        @Test func menuBarPanel() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let details: [(String, MenuBarPanelView.DetailSection?)] = [
                    ("menu-bar", nil), ("menu-bar-storage", .storage), ("menu-bar-memory", .memory),
                    ("menu-bar-battery", .battery), ("menu-bar-cpu", .cpu), ("menu-bar-network", .network),
                ]
                for (name, detail) in details {
                    let window = HostedView(
                        MenuBarPanelView(
                            onClose: {}, onDetailSelectionChanged: { _ in }, settings: FakeSettings(enabledNodes: []),
                            telemetrySampler: FakeTelemetry(sample: MenuBarFixtures.sample), initialDetail: detail))
                    defer { window.close() }
                    _ = try await window.settledPixels()
                    try Self.write(name, window, into: folder)
                    if detail == .cpu {
                        let first = try window.pixels()
                        _ = try await window.settledPixels(after: first)
                        try Self.write("menu-bar-cpu-refreshed", window, into: folder)
                    }
                }
            }
        }

        private static func item(
            _ name: String, url: URL, bytes: Int64, kind: FileReviewKindFilter, size: FileReviewSizeFilter,
            icon: FileReviewItem.IconBadgeType, category: FileReviewCategoryKind, days: Double, profile: String? = nil
        ) -> FileReviewItem {
            FileReviewItem(
                name: name, url: url, breadcrumbPath: "Users › tester › " + name, sizeBytes: bytes,
                category: category, kindFilter: kind, sizeFilter: size,
                lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000 - days * 86_400), iconType: icon,
                sourceProfile: profile)
        }

        @Test func fileReview() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                let photos = folder.appendingPathComponent("photos")
                try FileManager.default.createDirectory(at: photos, withIntermediateDirectories: true)
                let red = try TemporaryPhotos.png("red.png", red: 1, green: 0, blue: 0, in: photos)
                let green = try TemporaryPhotos.png("green.png", red: 0, green: 1, blue: 0, in: photos)
                let blue = try TemporaryPhotos.png("blue.png", red: 0, green: 0, blue: 1, in: photos)
                let yellow = try TemporaryPhotos.png("yellow.png", red: 1, green: 1, blue: 0, in: photos)
                let magenta = try TemporaryPhotos.png("magenta.png", red: 1, green: 0, blue: 1, in: photos)
                let cyan = try TemporaryPhotos.png("cyan.png", red: 0, green: 1, blue: 1, in: photos)
                let missing = photos.appendingPathComponent("missing.png")
                let other = photos.appendingPathComponent("other")

                let similar = [
                    LookalikePhotoGroup(
                        title: "Snapshot", dateLabel: "Oct 1", totalSizeBytes: 3_000,
                        photos: [
                            Self.item(
                                "red.png", url: red, bytes: 3_000, kind: .other, size: .huge, icon: .image,
                                category: .lookalikePhotos, days: 3)
                        ]),
                    LookalikePhotoGroup(
                        title: "Beach", dateLabel: "Oct 2", totalSizeBytes: 9_000,
                        photos: [
                            Self.item(
                                "green.png", url: green, bytes: 4_000, kind: .other, size: .huge, icon: .image,
                                category: .lookalikePhotos, days: 4),
                            Self.item(
                                "blue.png", url: blue, bytes: 5_000, kind: .other, size: .huge, icon: .image,
                                category: .lookalikePhotos, days: 5),
                        ]),
                    LookalikePhotoGroup(
                        title: "Garden", dateLabel: "Oct 3", totalSizeBytes: 13_000,
                        photos: [
                            Self.item(
                                "yellow.png", url: yellow, bytes: 6_000, kind: .other, size: .huge, icon: .image,
                                category: .lookalikePhotos, days: 6),
                            Self.item(
                                "missing.png", url: missing, bytes: 7_000, kind: .other, size: .huge, icon: .image,
                                category: .lookalikePhotos, days: 7),
                        ]),
                ]
                let large = [
                    Self.item(
                        "magenta.png", url: magenta, bytes: 120_000_000, kind: .other, size: .small, icon: .image,
                        category: .largeUnopened, days: 400),
                    Self.item(
                        "backup.zip", url: other.appendingPathComponent("backup.zip"), bytes: 900_000_000,
                        kind: .archives, size: .small, icon: .zip, category: .largeUnopened, days: 700),
                    Self.item(
                        "movie.mov", url: other.appendingPathComponent("movie.mov"), bytes: 2_000_000_000,
                        kind: .other, size: .small, icon: .video, category: .largeUnopened, days: 800),
                    Self.item(
                        "notes.csv", url: other.appendingPathComponent("notes.csv"), bytes: 60_000_000,
                        kind: .documents, size: .huge, icon: .csv, category: .largeUnopened, days: 300),
                ]
                let downloads = [
                    Self.item(
                        "cyan.png", url: cyan, bytes: 8_000_000, kind: .other, size: .huge, icon: .image,
                        category: .downloads, days: 20, profile: "Work"),
                    Self.item(
                        "installer.dmg", url: other.appendingPathComponent("installer.dmg"), bytes: 700_000_000,
                        kind: .archives, size: .small, icon: .dmg, category: .downloads, days: 30),
                ]
                let duplicates = [
                    DuplicateGroup(
                        title: "notes.csv", totalSizeBytes: 2_000, badgeCount: 2, iconType: .csv,
                        copies: [
                            Self.item(
                                "notes.csv", url: other.appendingPathComponent("a/notes.csv"), bytes: 1_000,
                                kind: .documents, size: .small, icon: .csv, category: .duplicates, days: 10),
                            Self.item(
                                "notes.csv", url: other.appendingPathComponent("b/notes.csv"), bytes: 1_000,
                                kind: .documents, size: .small, icon: .csv, category: .duplicates, days: 11),
                        ]),
                    DuplicateGroup(
                        title: "archive.zip", totalSizeBytes: 9_000_000, badgeCount: 3, iconType: .zip,
                        copies: [
                            Self.item(
                                "archive.zip", url: other.appendingPathComponent("a/archive.zip"), bytes: 3_000_000,
                                kind: .archives, size: .small, icon: .zip, category: .duplicates, days: 40),
                            Self.item(
                                "archive.zip", url: other.appendingPathComponent("b/archive.zip"), bytes: 3_000_000,
                                kind: .archives, size: .small, icon: .zip, category: .duplicates, days: 41),
                            Self.item(
                                "archive.zip", url: other.appendingPathComponent("c/archive.zip"), bytes: 3_000_000,
                                kind: .archives, size: .small, icon: .zip, category: .duplicates, days: 42),
                        ]),
                ]
                let result = FileReviewScanResult(
                    largeUnopenedItems: large, duplicateGroups: duplicates, lookalikePhotoGroups: similar,
                    downloadItems: downloads)
                let empty = FileReviewScanResult(
                    largeUnopenedItems: [], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [])
                let engine = FakeFileReviewScanner()
                // On a dark background, as in the app, so the completion's white text shows.
                @MainActor func screen(
                    _ stage: FileReviewScreen.Stage, _ result: FileReviewScanResult,
                    category: FileReviewCategoryKind = .largeUnopened, similarGroup: UUID? = nil,
                    duplicateGroup: UUID? = nil, searching: Bool = false
                ) -> AnyView {
                    AnyView(
                        FileReviewScreen(
                            engine: engine, initialStage: stage, initialResult: result, initialCategory: category,
                            initialSimilarGroupID: similarGroup, initialDuplicateGroupID: duplicateGroup,
                            showingSearchField: searching
                        )
                        .background(Color(red: 0.12, green: 0.04, blue: 0.20)))
                }
                let scenes: [(String, AnyView)] = [
                    ("file-review-bento", screen(.bentoSummary, result)),
                    ("file-review-bento-empty", screen(.bentoSummary, empty)),
                    (
                        "file-review-similar",
                        screen(
                            .manager(.lookalikePhotosFocused), result, category: .lookalikePhotos,
                            similarGroup: similar[2].id)
                    ),
                    ("file-review-large", screen(.manager(.largeUnopenedFocused), result)),
                    ("file-review-large-search", screen(.manager(.largeUnopenedFocused), result, searching: true)),
                    ("file-review-downloads", screen(.manager(.downloadsFocused), result, category: .downloads)),
                    (
                        "file-review-duplicates",
                        screen(
                            .manager(.duplicatesFocused), result, category: .duplicates,
                            duplicateGroup: duplicates[1].id)
                    ),
                    ("file-review-all-large", screen(.manager(.allFiles), result)),
                    (
                        "file-review-all-duplicates",
                        screen(.manager(.allFiles), result, category: .duplicates, duplicateGroup: duplicates[0].id)
                    ),
                    (
                        "file-review-all-similar",
                        screen(.manager(.allFiles), result, category: .lookalikePhotos, similarGroup: similar[1].id)
                    ),
                    ("file-review-all-downloads", screen(.manager(.allFiles), result, category: .downloads)),
                    ("file-review-completed", screen(.completed, result)),
                ]
                for (name, view) in scenes {
                    try await Self.write(name, view, into: folder)
                }
            }
        }

        /// Live Monitor with a fixed sample, with the suggestions shown and hidden, on a dark background so
        /// its white text shows.
        @Test func liveMonitor() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                @MainActor func screen() -> AnyView {
                    AnyView(
                        LiveMonitorScreen(service: FakeTelemetry(sample: MenuBarFixtures.sample)) { _ in }
                            .background(Color(red: 0.11, green: 0.08, blue: 0.20)))
                }
                try await Self.write("live-monitor", screen(), into: folder)
                UserDefaults.standard.set(false, forKey: InterfacePreferenceKey.showSuggestions)
                try await Self.write("live-monitor-recs-hidden", screen(), into: folder)
            }
        }

        /// Checkup's results after a whole scan through fakes with every pillar on; the scan takes its five steps of
        /// 850 ms at least.
        @Test func checkupResults() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let junk = JunkScanResult(items: [
                    JunkItem(
                        url: URL(fileURLWithPath: "/tmp/keep"), sizeBytes: 2_400_000_000, category: .userCache,
                        isSafeToAutoSelect: true)
                ])
                let useCase = CheckupUseCase(
                    junkScanner: FakeJunkScanner(result: junk),
                    performanceEngine: FakePerformanceMaintainer(
                        summary: PerformanceAuditSummary(
                            availableTasks: [.flushDNS, .rebuildSpotlight], tasks: [], startupItems: [])),
                    fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
                    applicationsEngine: FakeApplicationsManager(),
                    settings: FakeSettings(
                        enabledNodes: ["junkSweep", "security", "upkeep", "apps", "fileReview"]),
                    sounds: RecordingSoundFeedback())
                let states = ShownResults()
                let window = HostedView(
                    CheckupScreen(orchestrator: useCase) { inResults, progress in
                        states.record(inResults && progress == nil)
                    }, size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                var attempts = 0
                while !states.states.contains(true) && attempts < 300 {
                    attempts += 1
                    try await Task.sleep(for: .milliseconds(50))
                }
                #expect(states.states.contains(true))
                _ = try await window.settledPixels()
                try Self.write("checkup-results", window, into: folder)
            }
        }

        /// Cloud Files's results, then what they show after an Unsync that left two of the four files: the files it
        /// evicted leave, the others stay with their reasons, under a line that says what was freed.
        @Test func cloudFiles() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let entries: [(String, String, Int64)] = [
                    ("Final Cut Library.zip", "iCloud Drive", 4_800_000_000),
                    ("Keynote Talk.key", "iCloud Drive", 1_200_000_000),
                    ("Raw Footage.mov", "Google Drive", 900_000_000),
                    ("Old Backup.dmg", "Dropbox", 650_000_000),
                ]
                let files = FakeCloudFiles(
                    entries: entries.map { name, provider, bytes in
                        CloudFileEntry(name: name, path: "/cloud/\(name)", provider: provider, sizeBytes: bytes)
                    },
                    statuses: ["Keynote Talk.key": .failed(.notEvicted), "Old Backup.dmg": .failed(.protectedLocation)])
                let window = HostedView(
                    CloudFilesScreen(cloudFiles: files).background(Color(red: 0.04, green: 0.10, blue: 0.22)),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                // Waits until the orb alone offers `mode`, so the screen's transition has ended.
                @MainActor func waitForOrb(_ mode: UbiquitousButton.Mode) async throws {
                    for _ in 0..<150 where window.scanButtons.map(\.mode) != [mode] {
                        try await Task.sleep(for: .milliseconds(20))
                    }
                    #expect(window.scanButtons.map(\.mode) == [mode])
                }
                scan()
                try await waitForOrb(.action(title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(7_550_000_000)))
                let results = try await window.settledPixels()
                try Self.write("cloud-results", window, into: folder)
                let unsync = try #require(window.scanButtons.first?.action)
                unsync()
                // The two files that stayed are still ticked, so the orb offers them once the Unsync has ended.
                try await waitForOrb(.action(title: "Unsync", subtitleBadge: ThemeStyle.formatBytes(1_850_000_000)))
                #expect(files.unsyncedNames.count == 1)
                _ = try await window.settledPixels(after: results)
                try Self.write("cloud-unsynced-partly", window, into: folder)
            }
        }

        /// Cleanup after a Clean that left two leaves: the completion with its line for what stayed, then Junk Files's
        /// review with each leaf that stayed showing why under its name.
        @Test func cleanupLeftovers() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let leaves = JunkSweepScreen.mapJunkResultToLeaves(JunkScanResult(items: JunkSweepUpkeepFixtures.junk))
                let root = JunkSweepUpkeepFixtures.root
                let engine = RecordingJunkScanner(statuses: [
                    root.appendingPathComponent("Library/Caches/com.google.Chrome").path: .failed(.noPermission),
                    root.appendingPathComponent("Library/Logs/DiagnosticReports").path: .refused(.inTrash),
                ])
                let window = HostedView(
                    JunkSweepScreen(
                        engine: engine, initialStage: .focusedJunkFiles, leafItems: leaves,
                        icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 32, height: 32)) })
                    ).background(Color(red: 0.04, green: 0.10, blue: 0.22)),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // Clean Up.
                window.click(at: NSPoint(x: 871.5, y: 720 - 684))
                for _ in 0..<150 where engine.cleanings.isEmpty {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let completion = try await window.settledPixels()
                try Self.write("cleanup-completed-partly", window, into: folder)
                // Done, the Junk Files card's Review, then User Cache Files and User Log Files in its sidebar.
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                let bento = try await window.settledPixels(after: completion)
                window.click(at: NSPoint(x: 203, y: 720 - 642))
                let review = try await window.settledPixels(after: bento)
                window.click(at: NSPoint(x: 150, y: 720 - 230))
                let userCache = try await window.settledPixels(after: review)
                try Self.write("cleanup-review-partly", window, into: folder)
                window.click(at: NSPoint(x: 150, y: 720 - 398))
                _ = try await window.settledPixels(after: userCache)
                try Self.write("cleanup-review-partly-logs", window, into: folder)
            }
        }

        /// File Review after a Remove that left one of two files: the completion with its line for what stayed, then the
        /// bento, which still counts the file that stayed.
        @Test func fileReviewLeftovers() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let items = ["Archive.zip", "Backup.dmg"].map { name in
                    FileReviewItem(
                        name: name, url: URL(fileURLWithPath: "/tmp/clarify-tests-file-review/\(name)"),
                        breadcrumbPath: "Users › tester › Desktop › \(name)", sizeBytes: 5_000_000,
                        category: .largeUnopened, kindFilter: .archives, sizeFilter: .huge,
                        lastAccessDate: Date(timeIntervalSince1970: 1_790_000_000), iconType: .genericDoc)
                }
                let log = PortCallLog()
                let window = HostedView(
                    FileReviewScreen(
                        engine: FakeFileReviewScanner(
                            log: log,
                            statuses: [
                                items[0].url.path: .moved(bytes: 5_000_000), items[1].url.path: .failed(.noPermission),
                            ]),
                        initialStage: .manager(.largeUnopenedFocused),
                        initialResult: FileReviewScanResult(
                            largeUnopenedItems: items, duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [])
                    ).background(Color(red: 0.04, green: 0.10, blue: 0.22)),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                // Both rows, then Remove.
                window.click(at: NSPoint(x: 787, y: 720 - 139.5))
                await window.settle()
                window.click(at: NSPoint(x: 787, y: 720 - 197.5))
                await window.settle()
                window.click(at: NSPoint(x: 873.5, y: 720 - 681))
                for _ in 0..<150 where !log.calls.contains("removeItems(at:)") {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let completion = try await window.settledPixels()
                try Self.write("file-review-completed-partly", window, into: folder)
                // Done, then the Large Unopened card's Review.
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                let bento = try await window.settledPixels(after: completion)
                try Self.write("file-review-bento-partly", window, into: folder)
                window.click(at: NSPoint(x: 573.5, y: 720 - 642))
                _ = try await window.settledPixels(after: bento)
                try Self.write("file-review-manager-partly", window, into: folder)
            }
        }

        /// Storage Map after a removal that left one of two files: the completion with its line for what stayed, then
        /// the map, where the file that stayed is still selected and shows why under its name.
        @Test func storageMapLeftovers() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let root = URL(fileURLWithPath: "/tmp/clarify-tests-storage-map")
                let children = [("Archive.zip", Int64(5_000_000)), ("Backup.dmg", Int64(3_000_000))].map {
                    StorageMapNode(
                        url: root.appendingPathComponent($0.0), isDirectory: false, sizeBytes: $0.1,
                        subtitleKind: "File")
                }
                let tree = StorageMapNode(url: root, isDirectory: true, sizeBytes: 8_000_000, children: children)
                let log = PortCallLog()
                let engine = FakeStorageMapScanner(
                    log: log,
                    statuses: [
                        children[0].url.path: .moved(bytes: 5_000_000),
                        children[1].url.path: .refused(.protectedLocation),
                    ])
                let window = HostedView(
                    StorageMapScreen(engine: engine, initialStage: .map, rootNode: tree, layoutSeed: 7)
                        .background(Color(red: 0.16, green: 0.05, blue: 0.30)),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                // Both rows' boxes, then Review and Remove.
                window.click(at: NSPoint(x: 43.5, y: 720 - 191.5))
                await window.settle()
                window.click(at: NSPoint(x: 43.5, y: 720 - 227.5))
                await window.settle()
                window.click(at: NSPoint(x: 848.5, y: 720 - 686))
                for _ in 0..<150 where !log.calls.contains("removeItems(at:)") {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let completion = try await window.settledPixels()
                try Self.write("storage-map-completed-partly", window, into: folder)
                // Done.
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                _ = try await window.settledPixels(after: completion)
                try Self.write("storage-map-map-partly", window, into: folder)
            }
        }

        /// Performance after a Remove that left com.vendor.sync, an agent installed for all users: the completion with
        /// its lines naming what moved and what stayed, the bento, then the Background Items list, where
        /// com.vendor.sync is still ticked and shows why under its name.
        @Test func performanceLeftovers() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let items = JunkSweepUpkeepFixtures.startupItems
                let sync = try #require(items.first { $0.name == "com.vendor.sync" })
                let engine = RecordingPerformanceMaintainer(statuses: [sync.path.path: .refused(.forAllUsers)])
                let window = HostedView(
                    UpkeepScreen(
                        engine: engine, helperClient: FakeCommandRunner(), appQuitter: FakeAppQuitter(),
                        initialStage: .focusedReview(.backgroundItems), tasks: JunkSweepUpkeepFixtures.tasks,
                        startupItems: items,
                        icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 36, height: 36)) })
                    ).background(Color(red: 0.04, green: 0.10, blue: 0.22)),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                // Remove.
                window.click(at: NSPoint(x: 875, y: 720 - 684))
                for _ in 0..<150 where engine.removals.isEmpty {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let completion = try await window.settledPixels()
                try Self.write("performance-completed-partly", window, into: folder)
                // Done, then the Background Items card's Review.
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                let bento = try await window.settledPixels(after: completion)
                try Self.write("performance-bento-partly", window, into: folder)
                window.click(at: NSPoint(x: 847, y: 720 - 642))
                _ = try await window.settledPixels(after: bento)
                try Self.write("performance-background-items-partly", window, into: folder)
            }
        }

        /// Applications after an Uninstall that left one of two apps: the completion, the bento, then the Uninstaller,
        /// where the app that stayed is still ticked and shows why under its name.
        @Test func applicationsLeftovers() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let apps = AppsFixtures.apps
                let engine = RecordingApplicationsManager(statuses: [
                    apps[7].bundleURL.path: .moved(bytes: 1_000_000),
                    apps[9].bundleURL.path: .refused(.protectedLocation),
                ])
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: apps,
                        leftovers: AppsFixtures.leftovers, installers: AppsFixtures.installers,
                        selectedAppIDs: [apps[7].id, apps[9].id],
                        icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 34, height: 34)) })
                    ).background(Color(red: 0.04, green: 0.10, blue: 0.22)),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                // Uninstall.
                window.click(at: NSPoint(x: 872, y: 720 - 684))
                for _ in 0..<150 where engine.removals.isEmpty {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let completion = try await window.settledPixels()
                try Self.write("applications-completed-partly", window, into: folder)
                // Done, then the Uninstaller card's Review.
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                let bento = try await window.settledPixels(after: completion)
                try Self.write("applications-bento-partly", window, into: folder)
                window.click(at: NSPoint(x: 847, y: 720 - 454))
                _ = try await window.settledPixels(after: bento)
                try Self.write("applications-uninstaller-partly", window, into: folder)
            }
        }

        /// Applications after a Remove that left a file of a leftover group: the Leftovers list, where the group stays
        /// with that file, still ticked, and shows why under its name.
        @Test func applicationsLeftoverGroups() async throws {
            try await preservingDefaults {
                let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let leftovers = AppsFixtures.leftovers
                let (gone, big) = (leftovers[0], leftovers[2])
                let engine = RecordingApplicationsManager(statuses: [
                    gone.serviceFiles[0].path: .moved(bytes: 2_000_000),
                    gone.serviceFiles[1].path: .failed(.noPermission),
                    big.serviceFiles[0].path: .moved(bytes: 80_000_000),
                ])
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.leftovers), apps: AppsFixtures.apps,
                        leftovers: leftovers, installers: AppsFixtures.installers,
                        selectedLeftoverIDs: [gone.id, big.id],
                        icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 34, height: 34)) })
                    ).background(Color(red: 0.04, green: 0.10, blue: 0.22)),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                // Remove, Done, then the leftovers card's Review.
                window.click(at: NSPoint(x: 875, y: 720 - 684))
                for _ in 0..<150 where engine.removals.isEmpty {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let completion = try await window.settledPixels()
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                let bento = try await window.settledPixels(after: completion)
                window.click(at: NSPoint(x: 489, y: 720 - 642))
                _ = try await window.settledPixels(after: bento)
                try Self.write("applications-leftovers-partly", window, into: folder)
            }
        }

        /// The scan orb drawn on its own in each mode, with and without a badge, in two themes, and disabled.
        @Test func orb() throws {
            let folder = URL(fileURLWithPath: try #require(bitmapsDirectory))
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let scenes: [(String, UbiquitousButton.Mode, ModuleTheme, String?, Bool)] = [
                ("orb-scan", .action(title: "Scan"), .checkup, nil, true),
                ("orb-clean-badge", .action(title: "Clean", subtitleBadge: "2.4 GB"), .junkSweep, "2.4 GB", true),
                ("orb-disabled", .action(title: "Unsync", subtitleBadge: "0 bytes"), .cloudFiles, "0 bytes", false),
                ("orb-stop", .scanning(progress: 0.4), .storageMap, nil, true),
                ("orb-done", .completed(title: "Done"), .security, nil, true),
            ]
            for (name, mode, theme, badge, isEnabled) in scenes {
                let orb = NativeOrbNSView(frame: NSRect(x: 0, y: 0, width: 264, height: 132))
                orb.mode = mode
                orb.theme = theme
                orb.badgeText = badge
                orb.isEnabled = isEnabled
                let rep = try #require(orb.bitmapImageRepForCachingDisplay(in: orb.bounds))
                orb.cacheDisplay(in: orb.bounds, to: rep)
                let bytes = Data(bytes: try #require(rep.bitmapData), count: rep.bytesPerRow * rep.pixelsHigh)
                try bytes.write(to: folder.appendingPathComponent("\(name).rgba"))
                try rep.representation(using: .png, properties: [:])?.write(
                    to: folder.appendingPathComponent("\(name).png"))
            }
        }
    }
}
