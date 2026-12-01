import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

@testable import ClarifyPresentation

/// What Background Items and Extensions tick, count and remove while the search filters them, which items ask first,
/// which rows show a switch and when a switch or Remove may run (spec 30-006, R5, UA22, UA23, UA4).
@Suite("Performance selection")
@MainActor
struct UpkeepSelectionTests {
    /// The search filters the rows only while a manager shows it: the overview's cards act on every tick, even after a
    /// search was left typed in a manager (T11 review F1).
    @Test func theSearchFiltersOnlyInAManager() throws {
        #expect(
            UpkeepScreen.effectiveSearch("sync", showing: true, stage: .focusedReview(.backgroundItems)) == "sync")
        #expect(UpkeepScreen.effectiveSearch("sync", showing: true, stage: .bentoSummary) == "")
        #expect(
            UpkeepScreen.effectiveSearch("sync", showing: false, stage: .focusedReview(.backgroundItems)) == "")
        let screen = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Features/Upkeep/UpkeepScreen.swift"),
            encoding: .utf8)
        #expect(screen.contains("Self.effectiveSearch(searchText, showing: showingSearch, stage: stage)"))
    }

    private static func agent(
        _ name: String, domain: StartupDomain = .userAgent, label: String? = nil, ticked: Bool = false
    ) -> StartupItem {
        StartupItem(
            name: name, path: URL(fileURLWithPath: "/Library/LaunchAgents/\(name).plist"), iconPath: "",
            kind: .backgroundAgent, isSelectedForRemoval: ticked, domain: domain, launchdLabel: label)
    }

    @Test func selectAllAndRemoveCoverOnlyTheRowsTheSearchShows() {
        var items = (0..<38).map { Self.agent("com.vendor.agent\($0)") }
        items += [Self.agent("us.zoom.updater"), Self.agent("Zoom Helper")]
        items[3].isSelectedForRemoval = true

        UpkeepScreen.setAllStartupSelection(&items, tab: .backgroundItems, selected: true, searchText: "zoom")
        let targets = UpkeepScreen.startupRemovalTargets(items, tab: .backgroundItems, searchText: "zoom")
        let summary = UpkeepScreen.startupSelectionSummary(items, tab: .backgroundItems, searchText: "zoom")

        #expect(targets.map(\.name) == ["us.zoom.updater", "Zoom Helper"])
        #expect(summary == SelectionSummary(selected: 2, of: 2))
        #expect(UpkeepScreen.selectedStartupCount(items, tab: .backgroundItems, searchText: "zoom") == 2)
        #expect(items.filter(\.isSelectedForRemoval).count == 3)
    }

    @Test func selectAllAndRemoveOfExtensionsCoverOnlyTheRowsTheSearchShows() {
        func plugin(_ name: String) -> PluginItem {
            PluginItem(
                url: URL(fileURLWithPath: "/Library/QuickLook/\(name).qlgenerator"), name: name, kind: .quickLook,
                sizeBytes: 1, isSystemWide: true)
        }
        var plugins = [plugin("Markdown"), plugin("Zoom Preview"), plugin("Fonts")]
        plugins[2].isSelectedForRemoval = true

        UpkeepScreen.setAllPluginSelection(&plugins, selected: true, searchText: "zoom")

        #expect(UpkeepScreen.pluginRemovalTargets(plugins, searchText: "zoom").map(\.name) == ["Zoom Preview"])
        #expect(
            UpkeepScreen.pluginSelectionSummary(plugins, searchText: "zoom")
                == SelectionSummary(selected: 1, of: 1))
        #expect(plugins.map(\.isSelectedForRemoval) == [false, true, true])
    }

    @Test func itemsThatRunForEveryUserAreNamedBeforeAnythingHappens() {
        let targets = [
            Self.agent("Mine"), Self.agent("Shared", domain: .systemAgent), Self.agent("VPN", domain: .systemDaemon),
        ]

        let names = UpkeepScreen.systemItemNames(targets)

        #expect(names == ["Shared", "VPN"])
        #expect(UpkeepScreen.systemRemovalMessage(names).contains("Shared, VPN"))
        #expect(UpkeepScreen.systemItemNames([Self.agent("Mine")]).isEmpty)
        #expect(UpkeepScreen.systemSwitchMessage("VPN").contains("VPN"))
    }

    @Test func removeAndTurningOffAskFirstOnlyForItemsThatRunForEveryUser() {
        let mine = Self.agent("Mine")
        let shared = Self.agent("Shared", domain: .systemAgent)
        let vpn = Self.agent("VPN", domain: .systemDaemon)

        #expect(UpkeepScreen.removalStep(for: [mine, shared, vpn]) == .confirm(names: ["Shared", "VPN"]))
        #expect(UpkeepScreen.removalStep(for: [mine]) == .proceed)
        #expect(UpkeepScreen.switchStep(for: vpn, enabled: false) == .confirm(names: ["VPN"]))
        #expect(UpkeepScreen.switchStep(for: shared, enabled: false) == .confirm(names: ["Shared"]))
        #expect(UpkeepScreen.switchStep(for: vpn, enabled: true) == .proceed)
        #expect(UpkeepScreen.switchStep(for: mine, enabled: false) == .proceed)
    }

    @Test func aRowShowsASwitchOnlyForALabelClarifyMaySwitch() {
        let shows = [
            Self.agent("Postgres", label: "homebrew.mxcl.postgresql@16"),
            Self.agent("Lookalike", label: "com.apple.questd"),
            Self.agent("Daemon", domain: .systemDaemon, label: "org.vendor@2"),
            Self.agent("Jamf", domain: .systemAgent, label: "com.jamf.agent"),
            Self.agent("Unread", label: nil),
            Self.agent("Docker", domain: .systemDaemon, label: "com.docker.vmnetd"),
        ].map(UpkeepScreen.showsSwitch)

        #expect(shows == [true, true, false, false, false, true])
    }

    @Test func aSwitchAndRemoveWaitForEachOther() {
        let id = UUID()

        #expect(UpkeepScreen.canSwitch(isRunning: false, toggling: [], id: id))
        #expect(!UpkeepScreen.canSwitch(isRunning: true, toggling: [], id: id))
        #expect(!UpkeepScreen.canSwitch(isRunning: false, toggling: [id], id: id))
        #expect(UpkeepScreen.canRemove(isRunning: false, toggling: []))
        #expect(!UpkeepScreen.canRemove(isRunning: false, toggling: [id]))
        #expect(!UpkeepScreen.canRemove(isRunning: true, toggling: []))
    }

    @Test func theExtensionsLinkOpensExtensionsOnceItsScanEnds() {
        #expect(UpkeepScreen.stageAfterScan(opensExtensions: true) == .fullManager(.extensions))
        #expect(UpkeepScreen.stageAfterScan(opensExtensions: false) == .bentoSummary)
    }

    @Test func aRemovalOfSystemItemsSaysWhatPuttingThemBackTakes() {
        let system = UpkeepScreen.removalCompletion(removed: ["VPN"], notRemoved: [], removedSystemItems: true)
        let mine = UpkeepScreen.removalCompletion(removed: ["Mine"], notRemoved: [])

        #expect(system.details.map(\.label) == ["Removed", "Put Back"])
        #expect(system.details.last?.value == UpkeepScreen.putBackNote)
        #expect(mine.details.map(\.label) == ["Removed"])
    }

    /// Run and its count take the ticked tasks the search shows, in the list's order; outside a manager the search is
    /// empty, so the bento's Run Tasks takes every ticked task (T11 review).
    @Test func runTakesOnlyTheTickedTasksTheSearchShows() throws {
        let tasks = JunkSweepUpkeepFixtures.tasks.map { task in
            var task = task
            task.isSelected = task.kind != .vacuumMailDatabase
            return task
        }
        let screen = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Features/Upkeep/UpkeepScreen.swift"),
            encoding: .utf8)

        let shown = UpkeepScreen.shownTickedTasks(tasks, searchText: "Spotlight", shownName: { $0.rawValue })
        let all = UpkeepScreen.shownTickedTasks(tasks, searchText: "", shownName: { $0.rawValue })

        #expect(shown.map(\.kind) == [.rebuildSpotlight])
        #expect(all.map(\.kind) == [.flushDNS, .rebuildSpotlight])
        #expect(
            screen.contains("let toRun = Self.shownTickedTasks(tasks, searchText: effectiveSearchText).map(\\.kind)"))
        #expect(screen.contains("Self.shownTickedTasks(tasks, searchText: effectiveSearchText).count"))
        // A Remove's completion lists what it left outside the Trash (T11 review).
        #expect(screen.contains("done.waiting = selectedItems.compactMap { result.waiting[$0.id] }"))
        #expect(screen.contains("done.waiting = selected.compactMap { result.waiting[$0.id] }"))
        #expect(screen.contains("waiting: completion.waiting"))
    }
}
