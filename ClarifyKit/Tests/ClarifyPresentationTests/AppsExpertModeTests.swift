import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

@testable import ClarifyPresentation

/// Expert Mode's ticks: an untick holds whatever the mode shows and through a Reset, a folder two apps list is one
/// listing for both, and a folder still loading stops when it closes or a scan starts (lane B, UA5, UA14, UA17, UA20;
/// SPEC-CLARIFY-2026-11-30-004 R1, R9).
@Suite("Applications Expert Mode")
@MainActor
struct AppsExpertModeTests {
    private static let bundle = URL(fileURLWithPath: "/Applications/Studio.app")
    private static let support = URL(fileURLWithPath: "/Users/test/Library/Application Support/Studio")
    private static let cache = URL(fileURLWithPath: "/Users/test/Library/Caches/com.example.Studio")
    private static let prefs = URL(fileURLWithPath: "/Users/test/Library/Preferences/com.example.Studio.plist")

    private static func studio() -> InstalledAppInfo {
        InstalledAppInfo(
            bundleURL: bundle, bundleIdentifier: "com.example.Studio", displayName: "Studio", version: "1.0",
            vendor: "Example", totalSizeBytes: 1_700, serviceFiles: [support, cache, prefs],
            fileSizes: [bundle: 1_000, support: 400, cache: 200, prefs: 100],
            detailedServiceFiles: [
                ServiceFile(url: bundle, kind: .bundle, size: 1_000),
                ServiceFile(
                    url: support, kind: .applicationSupport, size: 400, counts: ItemCounts(files: 2, folders: 0)),
                ServiceFile(url: cache, kind: .caches, size: 200),
                ServiceFile(url: prefs, kind: .preferences, size: 100),
            ])
    }

    private static func request(
        _ apps: [InstalledAppInfo], selected: Set<UUID>, expertMode: Bool, selections: [UUID: NestedSelection],
        loaded: [URL: [FolderItem]] = [:]
    ) -> [InstalledAppInfo] {
        AppsListing.removalRequest(
            tab: .uninstaller, apps: apps, leftovers: [], installers: [], selectedAppIDs: selected,
            selectedLeftoverIDs: [], deselectedSubcategoryIDs: [], selectedInstallerIDs: [], expertMode: expertMode,
            expertSelections: selections, loadedFolderItems: loaded
        ).apps
    }

    /// A folder unticked in Expert Mode stays out of Uninstall once Expert Mode is off; an app left as scanned is
    /// taken as scanned (R1.b).
    @Test func anUntickMadeInExpertModeHoldsWithExpertModeOff() {
        let app = Self.studio()
        var selection = AppsListing.defaultExpertSelection(for: app)
        selection.set(Self.support, false)

        let unticked = Self.request([app], selected: [app.id], expertMode: false, selections: [app.id: selection])
        let untouched = Self.request(
            [app], selected: [app.id], expertMode: false,
            selections: [app.id: AppsListing.defaultExpertSelection(for: app)])

        #expect(unticked.first?.serviceFiles == [Self.cache, Self.prefs])
        #expect(unticked.first?.totalSizeBytes == 1_300)
        #expect(untouched.first?.serviceFiles == app.serviceFiles)
        #expect(untouched.first?.totalSizeBytes == app.totalSizeBytes)
    }

    /// A folder two apps list, opened under the first, is the same listing under the second: a child ticked there is
    /// in the second app's Uninstall (R1.e).
    @Test func aChildTickedUnderASecondAppSharingAFolderIsRemoved() {
        let group = URL(fileURLWithPath: "/Users/test/Library/Group Containers/UBF8T346G9.Office")
        let cacheChild = group.appendingPathComponent("Cache")
        let dataChild = group.appendingPathComponent("Data")
        func office(_ name: String) -> InstalledAppInfo {
            let bundle = URL(fileURLWithPath: "/Applications/Microsoft \(name).app")
            return InstalledAppInfo(
                bundleURL: bundle, bundleIdentifier: "com.microsoft.\(name)", displayName: "Microsoft \(name)",
                version: "16", vendor: "Microsoft", totalSizeBytes: 1_000, serviceFiles: [],
                fileSizes: [bundle: 1_000],
                detailedServiceFiles: [
                    ServiceFile(url: bundle, kind: .bundle, size: 1_000),
                    ServiceFile(
                        url: group, kind: .groupContainer, size: 300, counts: ItemCounts(files: 2, folders: 0),
                        selectedByDefault: false, isShared: true),
                ])
        }
        let word = office("Word")
        let excel = office("Excel")
        let loaded = [group: [FolderItem(url: cacheChild, size: 100), FolderItem(url: dataChild, size: 200)]]
        var wordSelection = AppsListing.defaultExpertSelection(for: word)
        wordSelection.record([cacheChild, dataChild], in: group)
        var excelSelection = AppsListing.expertSelection(for: excel, selections: [:], loaded: loaded)
        excelSelection.set(cacheChild, true)

        let removed = Self.request(
            [word, excel], selected: [excel.id], expertMode: true,
            selections: [word.id: wordSelection, excel.id: excelSelection], loaded: loaded)

        #expect(removed.first?.serviceFiles == [cacheChild])
        #expect(removed.first?.totalSizeBytes == 1_100)
    }

    /// The unticks of the files a Reset left stay unticked after it (UA14).
    @Test func unticksSurviveAReset() {
        let app = Self.studio()
        var selection = AppsListing.defaultExpertSelection(for: app)
        selection.set(Self.prefs, false)
        let afterReset = AppsListing.applyingReset(
            to: app, outcomes: [RemovalOutcome(url: Self.cache, status: .moved(bytes: 200))])

        let kept = AppsListing.selectionAfterReset(previous: selection, of: afterReset)

        #expect(!kept.isOn(Self.prefs))
        #expect(kept.isOn(Self.support))
    }

    /// The simple rows of a ticked app show a folder Expert Mode left out: its row is mixed (UA14).
    @Test func simpleRowsShowWhatExpertModeLeftOut() {
        let app = Self.studio()
        var selection = AppsListing.defaultExpertSelection(for: app)
        selection.set(Self.support, false)
        let resolved = AppsListing.resolvedUninstallApp(
            app, expertMode: false, expertSelections: [app.id: selection])

        let states = AppsListing.subrows(of: app).map {
            AppsListing.subrowState($0, app: app, resolved: resolved)
        }

        #expect(states == [.on, .on, .mixed])
    }

    private static func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() {
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Closing a folder that is still loading cancels its load, and what the load finds later is not kept (R9.a).
    @Test func closingAFolderCancelsItsLoad() async throws {
        let folder = URL(fileURLWithPath: "/Users/test/Library/Application Support/Big")
        let engine = RecordingApplicationsManager()
        engine.folderGate = CallGate(shut: true)
        engine.folderItemsByPath[folder.path] = [FolderItem(url: folder.appendingPathComponent("a"), size: 1)]
        let loader = ExpertFolderLoader()

        loader.toggle(folder, engine: engine)
        try await Self.waitUntil { engine.folderGate.heldCount == 1 }
        loader.toggle(folder, engine: engine)
        engine.folderGate.releaseOldest()
        try await Self.waitUntil { engine.folderGate.cancelledCount == 1 }
        await Task.yield()

        #expect(engine.folderGate.cancelledCount == 1)
        #expect(loader.loaded[folder] == nil)
        #expect(!loader.isExpanded(folder))
    }

    /// A new scan cancels every folder still loading and keeps nothing they find (R9.a).
    @Test func aNewScanCancelsEveryLoad() async throws {
        let folder = URL(fileURLWithPath: "/Users/test/Library/Caches/Big")
        let engine = RecordingApplicationsManager()
        engine.folderGate = CallGate(shut: true)
        engine.folderItemsByPath[folder.path] = [FolderItem(url: folder.appendingPathComponent("a"), size: 1)]
        let loader = ExpertFolderLoader()

        loader.toggle(folder, engine: engine)
        try await Self.waitUntil { engine.folderGate.heldCount == 1 }
        loader.reset()
        engine.folderGate.releaseOldest()
        try await Self.waitUntil { engine.folderGate.cancelledCount == 1 }
        await Task.yield()

        #expect(engine.folderGate.cancelledCount == 1)
        #expect(loader.loaded.isEmpty)
    }
}

extension HostedViewTests {
    /// Expert Mode's rows on the screen: ticking a file of an app that is not ticked ticks no app, so Uninstall has
    /// nothing to take (lane B, UA15; SPEC-CLARIFY-2026-11-30-004 R1.d).
    @Suite("Applications Expert Mode rows")
    @MainActor
    struct AppsExpertModeRows {
        /// The first app's first Expert Mode file's checkbox, and the Uninstaller's button, from the bottom left of the
        /// 947 x 720 window, with the first app expanded.
        private static let firstFileCheckbox = NSPoint(x: 302.5, y: 720 - 193.5)
        private static let uninstall = NSPoint(x: 872, y: 720 - 684)

        @Test func tickingAFileTicksNoApp() async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let engine = RecordingApplicationsManager()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: apps,
                        icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) }),
                        expertMode: true, expandedAppIDs: [apps[1].id]),
                    size: NSSize(width: 947, height: 720))
                defer { window.close() }
                let before = try await window.settledPixels()

                // Untick the file, then tick it again.
                window.click(at: Self.firstFileCheckbox)
                let unticked = try await window.settledPixels()
                window.click(at: Self.firstFileCheckbox)
                await window.settle()
                window.click(at: Self.uninstall)
                await window.settle()
                try await Task.sleep(for: .milliseconds(200))

                #expect(unticked != before, "the click reached the file's checkbox")
                #expect(engine.removals.isEmpty)
            }
        }
    }
}
