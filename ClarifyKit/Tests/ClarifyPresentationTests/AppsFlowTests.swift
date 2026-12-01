import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// The Applications screen's scan, and its removals as the footer's button asks for them. The recording engine
    /// hands back fixed apps and groups and removes nothing.
    @Suite("Applications flows")
    @MainActor
    struct AppsFlows {
        private final class ResultStates {
            var states: [Bool] = []

            func record(_ showsResults: Bool) {
                states.append(showsResults)
            }
        }

        private static let size = NSSize(width: 947, height: 720)

        /// Blank icons, so these tests never ask macOS for the icons of the apps on this Mac.
        private static func blankIcons() -> FileIconCache {
            FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
        }

        /// Every results stage says once, as it appears, that the screen shows its results; the intro and the scan say
        /// it does not, and the completed stage says nothing.
        @Test func eachStageSaysWhetherItShowsResults() async throws {
            try await preservingDefaults {
                let stages: [AppsScreen.Stage] = [
                    .intro, .scanning, .bentoSummary, .focusedReview(.uninstaller), .focusedReview(.updater),
                    .focusedReview(.leftovers), .focusedReview(.installers), .fullManager(.uninstaller),
                    .fullManager(.updater), .completed,
                ]
                var said: [[Bool]] = []

                for stage in stages {
                    let results = ResultStates()
                    let window = HostedView(
                        AppsScreen(
                            engine: RecordingApplicationsManager(), initialStage: stage,
                            apps: AppsFixtures.apps,
                            leftovers: AppsFixtures.leftovers, installers: AppsFixtures.installers,
                            icons: Self.blankIcons(), onResultsStateChanged: results.record),
                        size: Self.size)
                    await window.settle()
                    said.append(results.states)
                    window.close()
                }

                let expected: [[Bool]] = [[false], [false], [true], [true], [true], [true], [true], [true], [true], []]
                #expect(said == expected)
            }
        }

        @Test func aScanAsksForTheAppsLeftoversAndInstallersInTurn() async throws {
            try await preservingDefaults {
                let engine = RecordingApplicationsManager(
                    apps: AppsFixtures.apps, leftovers: AppsFixtures.leftovers,
                    installers: AppsFixtures.installers)
                let results = ResultStates()
                let window = HostedView(
                    AppsScreen(engine: engine, onResultsStateChanged: results.record), size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                try await window.wait { results.states.contains(true) }

                #expect(results.states == [false, false, true])
                #expect(
                    engine.calls == [
                        "scanInstalledApplications(onProgress:)", "scanOrphanLeftovers(allInstalledBundleIDs:)",
                        "scanInstallationFiles()",
                    ])
            }
        }

        /// A scan that could not list the apps on the Mac shows its leftovers as not checked, as a screen opened so does,
        /// rather than as none found (spec 2026-10-30-013, R8.b).
        @Test func aScanThatCouldNotListTheAppsSaysItsLeftoversWereNotChecked() async throws {
            try await preservingDefaults {
                let engine = RecordingApplicationsManager(
                    apps: AppsFixtures.apps, leftovers: AppsFixtures.leftovers,
                    installers: AppsFixtures.installers, listsApps: false)
                let results = ResultStates()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .intro, apps: [], icons: Self.blankIcons(),
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                try await window.wait { results.states.contains(true) }
                let bento = try await window.settledPixels()
                let notChecked = try await Self.bentoPixels(
                    apps: AppsFixtures.apps, leftovers: [], leftoversChecked: false)
                let noneFound = try await Self.bentoPixels(apps: AppsFixtures.apps, leftovers: [])

                #expect(bento == notChecked)
                #expect(bento != noneFound)
            }
        }

        /// The Leftovers list of a screen opened on the fixtures' apps, its leftovers checked or not.
        private static func leftoversListPixels(checked: Bool) async throws -> Data {
            let window = HostedView(
                AppsScreen(
                    engine: RecordingApplicationsManager(), initialStage: .focusedReview(.leftovers),
                    apps: AppsFixtures.apps, icons: blankIcons(), leftoversChecked: checked),
                size: size)
            defer { window.close() }
            await window.settle()
            return try await window.settledPixels()
        }

        /// The Leftovers list of a scan that could not list the apps says why it lists nothing (spec
        /// 2026-10-30-013, R8.b).
        @Test func theLeftoversListSaysWhyItListsNothing() async throws {
            try await preservingDefaults {
                let notChecked = try await Self.leftoversListPixels(checked: false)
                let checked = try await Self.leftoversListPixels(checked: true)

                #expect(notChecked != checked)
            }
        }

        /// A new scan fetches the apps' icons again, so an icon changed on disk shows from the next scan on.
        @Test func aScanFetchesTheIconsAgain() async throws {
            try await preservingDefaults {
                let ice = AppsFixtures.apps[0].bundleURL.path
                var fetched: [String] = []
                let icons = FileIconCache(fetch: { path in
                    fetched.append(path)
                    return NSImage(size: NSSize(width: 16, height: 16))
                })
                _ = icons.icon(forFile: ice)
                let results = ResultStates()
                let window = HostedView(
                    AppsScreen(
                        engine: RecordingApplicationsManager(apps: AppsFixtures.apps), initialStage: .intro,
                        apps: [], icons: icons, onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()
                let scan = try #require(window.scanButtons.first?.action)

                scan()
                try await window.wait { results.states.contains(true) && fetched.count > 1 }

                // The Updates card shows Ice's icon, fetched again after the scan.
                #expect(fetched.filter { $0 == ice }.count == 2)
            }
        }

        /// The Uninstaller lists the apps by name: ticking its first row and uninstalling asks for the first app by
        /// name, so the list the pane works out for the Uninstaller is there and in order.
        @Test func theUninstallerListsItsAppsByName() async throws {
            try await preservingDefaults {
                let engine = RecordingApplicationsManager()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: AppsFixtures.apps,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // The first row's checkbox, then Uninstall.
                window.click(at: NSPoint(x: 259.5, y: 720 - 125))
                await window.settle()
                window.click(at: NSPoint(x: 872, y: 720 - 684))
                try await window.wait { !engine.removals.isEmpty }

                #expect(engine.removals.first?.apps.map(\.displayName) == ["App Cleaner & Uninstaller"])
            }
        }

        struct Removal: Sendable, CustomTestStringConvertible {
            let tab: AppsScreen.SubModuleTab
            /// The footer's button, in the 947 x 720 window's points from the bottom left.
            let button: CGPoint
            var testDescription: String { tab.rawValue }
        }

        /// Each tab's button asks the engine to remove what that tab selected (the apps, or whole groups), then drops it
        /// from what the cards show. The Updater has no button (spec 024, R4).
        @Test(arguments: [
            Removal(tab: .uninstaller, button: CGPoint(x: 872, y: 720 - 684)),
            Removal(tab: .leftovers, button: CGPoint(x: 875, y: 720 - 684)),
            Removal(tab: .installers, button: CGPoint(x: 875, y: 720 - 684)),
        ])
        func theFootersButtonRemovesWhatTheTabSelected(_ removal: Removal) async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let leftovers = AppsFixtures.leftovers
                let installers = AppsFixtures.installers
                let selectedApps: Set<UUID> = removal.tab == .uninstaller ? [apps[7].id, apps[9].id] : []
                let selectedLeftovers: Set<UUID> = [leftovers[0].id, leftovers[2].id]
                let selectedInstallers: Set<UUID> = [installers[1].id]
                let engine = RecordingApplicationsManager()
                let results = ResultStates()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(removal.tab), apps: apps, leftovers: leftovers,
                        installers: installers, selectedAppIDs: selectedApps,
                        selectedLeftoverIDs: selectedLeftovers, selectedInstallerIDs: selectedInstallers,
                        icons: Self.blankIcons(), onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: removal.button)
                try await window.wait { !engine.removals.isEmpty }
                await window.settle()
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                try await window.wait { results.states.count == 2 }
                let shown = try await window.settledPixels()

                let request = try #require(engine.removals.first)
                #expect(engine.removals.count == 1)
                var left = (apps: apps, leftovers: leftovers, installers: installers)
                var selection = (apps: selectedApps, leftovers: selectedLeftovers, installers: selectedInstallers)
                switch removal.tab {
                case .uninstaller:
                    #expect(request.apps.map(\.id) == [apps[7].id, apps[9].id] && request.groups.isEmpty)
                    left.apps.removeAll { selectedApps.contains($0.id) }
                    selection.apps = []
                case .leftovers:
                    #expect(request.apps.isEmpty && request.groups.map(\.id) == [leftovers[0].id, leftovers[2].id])
                    left.leftovers.removeAll { selectedLeftovers.contains($0.id) }
                    selection.leftovers = []
                case .installers:
                    #expect(request.apps.isEmpty && request.groups.map(\.id) == [installers[1].id])
                    left.installers.removeAll { selectedInstallers.contains($0.id) }
                    selection.installers = []
                case .updater, .defaultApps:
                    Issue.record("the Updater has no button")
                }

                // The cards drawn after Done are those of a screen opened on what is left.
                let expected = HostedView(
                    AppsScreen(
                        engine: RecordingApplicationsManager(), initialStage: .bentoSummary, apps: left.apps,
                        leftovers: left.leftovers, installers: left.installers, selectedAppIDs: selection.apps,
                        selectedLeftoverIDs: selection.leftovers, selectedInstallerIDs: selection.installers,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { expected.close() }
                await expected.settle()
                #expect(shown == (try await expected.settledPixels()), "the cards still count what was removed")
            }
        }

        /// The bento's Remove takes the leftover groups ticked in the manager, not every group.
        @Test func theBentosRemoveTakesOnlyTheTickedLeftovers() async throws {
            try await preservingDefaults {
                let leftovers = AppsFixtures.leftovers
                let engine = RecordingApplicationsManager()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .bentoSummary, apps: AppsFixtures.apps,
                        leftovers: leftovers, installers: AppsFixtures.installers,
                        selectedLeftoverIDs: [leftovers[0].id], icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.bentoRemove)
                try await window.wait { !engine.removals.isEmpty }

                #expect(engine.removals.map { $0.groups.map(\.id) } == [[leftovers[0].id]])
            }
        }

        /// With no leftover group ticked, the bento's Remove asks for nothing.
        @Test func theBentosRemoveAsksForNothingWhenNothingIsTicked() async throws {
            try await preservingDefaults {
                let engine = RecordingApplicationsManager()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .bentoSummary, apps: AppsFixtures.apps,
                        leftovers: AppsFixtures.leftovers, installers: AppsFixtures.installers,
                        selectedLeftoverIDs: [], icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.bentoRemove)
                try await window.wait { !engine.removals.isEmpty }

                #expect(engine.removals.isEmpty)
            }
        }

        /// The Remove button of the bento's leftovers card.
        private static let bentoRemove = NSPoint(x: 571, y: 720 - 642)

        /// The completion as Applications draws it, with this title and these words after its number.
        private static func completionPixels(
            _ metric: String, details: [(String, String)], title: String = "Applications cleaned!",
            subtitle: String = "processed cleanly"
        ) async throws -> Data {
            let window = HostedView(
                VStack(spacing: 0) {
                    JunkSweepCompleteView(
                        title: title, cleanedMetric: metric, subtitle: subtitle, details: details,
                        accentColor: ModuleTheme.apps.primaryAccent
                    ) {}
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity),
                size: size)
            defer { window.close() }
            await window.settle()
            return try await window.settledPixels()
        }

        /// The cards of a screen opened on `apps` and `leftovers`, with these ticked, its leftovers checked or not.
        private static func bentoPixels(
            apps: [InstalledAppInfo], leftovers: [LeftoverGroup], selectedAppIDs: Set<UUID> = [],
            selectedLeftoverIDs: Set<UUID> = [], leftoversChecked: Bool = true
        ) async throws -> Data {
            let window = HostedView(
                AppsScreen(
                    engine: RecordingApplicationsManager(), initialStage: .bentoSummary, apps: apps,
                    leftovers: leftovers, installers: AppsFixtures.installers, selectedAppIDs: selectedAppIDs,
                    selectedLeftoverIDs: selectedLeftoverIDs, icons: blankIcons(), leftoversChecked: leftoversChecked),
                size: size)
            defer { window.close() }
            await window.settle()
            return try await window.settledPixels()
        }

        /// An app whose bundle the Uninstall could not move stays, still ticked, and the completion counts only the
        /// bytes moved and says how many stayed (spec 010, R2).
        @Test func anAppTheUninstallCouldNotMoveStays() async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let (moved, kept) = (apps[7], apps[9])
                let engine = RecordingApplicationsManager(statuses: [
                    moved.bundleURL.path: .moved(bytes: 1_000_000), kept.bundleURL.path: .refused(.protectedLocation),
                ])
                let results = ResultStates()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: apps,
                        leftovers: AppsFixtures.leftovers, installers: AppsFixtures.installers,
                        selectedAppIDs: [moved.id, kept.id], icons: Self.blankIcons(),
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // Uninstall, then Done.
                window.click(at: NSPoint(x: 872, y: 720 - 684))
                try await window.wait { engine.removals.count == 1 }
                let completion = try await window.settledPixels()
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                try await window.wait { results.states.count == 2 }
                let bento = try await window.settledPixels()
                // The Uninstaller card's Review, then Uninstall again: the app that stayed is still ticked.
                window.click(at: NSPoint(x: 847, y: 720 - 454))
                await window.settle()
                window.click(at: NSPoint(x: 872, y: 720 - 684))
                try await window.wait { engine.removals.count == 2 }

                let expectedCompletion = try await Self.completionPixels(
                    "1 MB", details: [("One item could not be removed", ThemeStyle.formatBytes(kept.totalSizeBytes))],
                    title: "Applications partly cleaned", subtitle: "moved to the Trash")
                let expectedBento = try await Self.bentoPixels(
                    apps: apps.filter { $0.id != moved.id }, leftovers: AppsFixtures.leftovers,
                    selectedAppIDs: [kept.id])
                #expect(completion == expectedCompletion)
                #expect(bento == expectedBento, "the cards still count the app that stayed")
                #expect(engine.removals.map { $0.apps.map(\.id) } == [[moved.id, kept.id], [kept.id]])
            }
        }

        /// An Uninstall that moved nothing shows 0 KB freed, never the apps' expected size (spec 010, R2.b), under a title
        /// that says nothing was removed (spec 024, R5.b).
        @Test func anUninstallThatMovedNothingFreesNothing() async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let kept = apps[9]
                let engine = RecordingApplicationsManager(statuses: [kept.bundleURL.path: .failed(.noPermission)])
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: apps,
                        leftovers: AppsFixtures.leftovers, installers: AppsFixtures.installers,
                        selectedAppIDs: [kept.id], icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // Uninstall.
                window.click(at: NSPoint(x: 872, y: 720 - 684))
                try await window.wait { engine.removals.count == 1 }
                let completion = try await window.settledPixels()

                let expected = try await Self.completionPixels(
                    "0 KB", details: [("One item could not be removed", ThemeStyle.formatBytes(kept.totalSizeBytes))],
                    title: "Nothing was removed", subtitle: "moved to the Trash")
                #expect(completion == expected)
            }
        }

        /// A leftover group with a file the removal could not move stays with only that file, still ticked and
        /// smaller by what moved, and the completion counts only the bytes moved (spec 010, R3).
        @Test func aLeftoverGroupWithAFileLeftStays() async throws {
            try await preservingDefaults {
                let leftovers = AppsFixtures.leftovers
                let (gone, big) = (leftovers[0], leftovers[2])
                let (cache, log) = (gone.serviceFiles[0], gone.serviceFiles[1])
                let engine = RecordingApplicationsManager(statuses: [
                    cache.path: .moved(bytes: 2_000_000), log.path: .failed(.noPermission),
                    big.serviceFiles[0].path: .moved(bytes: 80_000_000),
                ])
                let results = ResultStates()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.leftovers), apps: AppsFixtures.apps,
                        leftovers: leftovers, installers: AppsFixtures.installers,
                        selectedLeftoverIDs: [gone.id, big.id], icons: Self.blankIcons(),
                        onResultsStateChanged: results.record),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // Remove, then Done.
                window.click(at: NSPoint(x: 875, y: 720 - 684))
                try await window.wait { engine.removals.count == 1 }
                let completion = try await window.settledPixels()
                window.click(at: NSPoint(x: 473.5, y: 720 - 669))
                try await window.wait { results.states.count == 2 }
                let bento = try await window.settledPixels()
                // The leftovers card's Review, then Remove again: the group that stayed is still ticked.
                window.click(at: NSPoint(x: 489, y: 720 - 642))
                await window.settle()
                window.click(at: NSPoint(x: 875, y: 720 - 684))
                try await window.wait { engine.removals.count == 2 }

                let keptGone = LeftoverGroup(
                    id: gone.id, expectedBundleID: gone.expectedBundleID, serviceFiles: [log],
                    totalSizeBytes: 3_000_000,
                    displayName: gone.displayName, subcategories: gone.subcategories.filter { $0.files == [log] })
                let expectedCompletion = try await Self.completionPixels(
                    "82 MB", details: [("One item could not be removed", "3 MB")],
                    title: "Applications partly cleaned", subtitle: "moved to the Trash")
                let expectedBento = try await Self.bentoPixels(
                    apps: AppsFixtures.apps, leftovers: [keptGone, leftovers[1]], selectedLeftoverIDs: [gone.id]
                )
                #expect(completion == expectedCompletion)
                #expect(bento == expectedBento, "the cards still count the file that stayed")
                #expect(
                    engine.removals.map { $0.groups.map(\.serviceFiles) } == [
                        [gone.serviceFiles, big.serviceFiles], [[log]],
                    ])
            }
        }

        /// An app whose bundle went leaves the list though its preference file stayed, and the completion names that
        /// file with why it stayed, under a part-done title (spec 024, R5.a; spec 010, Q1).
        @Test func anOwnFileThatStayedIsNamedOnTheCompletion() async throws {
            try await preservingDefaults {
                let apps = AppsFixtures.apps
                let ice = apps[0]
                let engine = RecordingApplicationsManager(statuses: [
                    ice.bundleURL.path: .moved(bytes: 40_000_000), ice.serviceFiles[0].path: .failed(.noPermission),
                ])
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .focusedReview(.uninstaller), apps: apps,
                        leftovers: AppsFixtures.leftovers, installers: AppsFixtures.installers,
                        selectedAppIDs: [ice.id], icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // Uninstall.
                window.click(at: NSPoint(x: 872, y: 720 - 684))
                try await window.wait { engine.removals.count == 1 }
                let completion = try await window.settledPixels()

                let expected = try await Self.completionPixels(
                    "40 MB",
                    details: [
                        (
                            "macOS did not let Clarify move it. Move it to the Trash in Finder.",
                            "com.jordanbaird.Ice.plist"
                        )
                    ], title: "Applications partly cleaned", subtitle: "moved to the Trash")
                #expect(completion == expected)
            }
        }

        /// The Updates card offers no Update, which Clarify cannot do: a click where it was asks the engine for nothing
        /// (spec 024, R4.a).
        @Test func theUpdatesCardOffersNoUpdate() async throws {
            try await preservingDefaults {
                let engine = RecordingApplicationsManager()
                let window = HostedView(
                    AppsScreen(
                        engine: engine, initialStage: .bentoSummary, apps: AppsFixtures.apps,
                        leftovers: AppsFixtures.leftovers, installers: AppsFixtures.installers,
                        icons: Self.blankIcons()),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: NSPoint(x: 301, y: 720 - 642))
                try await window.wait { !engine.removals.isEmpty }

                #expect(engine.removals.isEmpty)
            }
        }

        /// The full manager's search button shows its field, as the focused manager's does: the bar drawn with the
        /// field shown differs from the bar with it hidden (spec 024, R6; review note P3-3).
        @Test func theFullManagersSearchButtonShowsItsField() async throws {
            try await preservingDefaults {
                @MainActor func pixels(showingSearch: Bool) async throws -> Data {
                    let window = HostedView(
                        AppsScreen(
                            engine: RecordingApplicationsManager(), initialStage: .fullManager(.uninstaller),
                            apps: AppsFixtures.apps, icons: Self.blankIcons(), showingSearch: showingSearch),
                        size: Self.size)
                    defer { window.close() }
                    await window.settle()
                    return try await window.settledPixels()
                }

                let shown = try await pixels(showingSearch: true)
                let hidden = try await pixels(showingSearch: false)

                #expect(shown != hidden, "the full manager draws no search field")
            }
        }

        /// The Updates card draws the icons of the apps with an update and of no other app: with one update, it fetches
        /// that app's icon alone (spec 024, R4; review note P3-3).
        @Test func theUpdatesCardDrawsOnlyTheIconsOfAppsWithAnUpdate() async throws {
            try await preservingDefaults {
                var fetched: [String] = []
                let icons = FileIconCache(fetch: { path in
                    fetched.append(path)
                    return NSImage(size: NSSize(width: 16, height: 16))
                })
                let keka = AppsFixtures.apps[4]
                let window = HostedView(
                    AppsScreen(
                        engine: RecordingApplicationsManager(), initialStage: .bentoSummary,
                        apps: [keka, AppsFixtures.apps[6]], icons: icons),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                #expect(Set(fetched) == [keka.bundleURL.path])
            }
        }

        /// A search field that does not show filters nothing: with "zzz" typed and the field hidden, each manager lists
        /// every app (spec 024, R6.a).
        @Test(arguments: [
            AppsScreen.Stage.focusedReview(.uninstaller), AppsScreen.Stage.fullManager(.uninstaller),
        ])
        func aHiddenSearchFieldFiltersNothing(_ stage: AppsScreen.Stage) async throws {
            try await preservingDefaults {
                @MainActor func pixels(searchText: String) async throws -> Data {
                    let window = HostedView(
                        AppsScreen(
                            engine: RecordingApplicationsManager(), initialStage: stage,
                            apps: AppsFixtures.apps, leftovers: AppsFixtures.leftovers,
                            installers: AppsFixtures.installers, icons: Self.blankIcons(),
                            showingSearch: false, searchText: searchText),
                        size: Self.size)
                    defer { window.close() }
                    await window.settle()
                    return try await window.settledPixels()
                }

                let typed = try await pixels(searchText: "zzz")
                let empty = try await pixels(searchText: "")

                #expect(typed == empty, "the hidden field still filters the list")
            }
        }
    }
}
