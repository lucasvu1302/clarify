import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Performance shows what Clarify did and can do (ADR-CLARIFY-2026-10-29-004, spec 025): a completion's title says
/// whether everything, part or nothing was done, a Remove names what it moved, no line shows what nobody measured, and
/// the lists follow the Sort label.
@Suite("Performance results")
@MainActor
struct UpkeepResultsTests {
    private static func lines(_ completion: UpkeepScreen.Completion) -> [String] {
        completion.details.map { "\($0.label)|\($0.value)" }
    }

    /// A Run whose every task failed never says it went well (R2.a).
    @Test func aRunThatFinishedNothingSaysSo() {
        let completion = UpkeepScreen.runCompletion(
            finished: [], failed: [.flushDNS, .rebuildSpotlight], reasons: [:])

        #expect(completion.title == "No task finished")
        #expect(completion.metric == "0 Tasks")
        #expect(completion.subtitle == "completed")
        #expect(Self.lines(completion) == ["2 tasks did not finish|Flush DNS Cache, Reindex Spotlight"])
    }

    /// A Run with a task failed says it was part done and names that task; one with none failed reads as before
    /// (R2.b, U1).
    @Test func aRunThatFinishedPartNamesTheTaskThatDidNot() {
        let part = UpkeepScreen.runCompletion(
            finished: [.flushDNS, .vacuumMailDatabase], failed: [.rebuildSpotlight], reasons: [:])
        let all = UpkeepScreen.runCompletion(finished: [.flushDNS], failed: [], reasons: [:])

        #expect(part.title == "Tasks partly done")
        #expect(part.metric == "2 Tasks")
        #expect(part.subtitle == "completed")
        #expect(Self.lines(part) == ["One task did not finish|Reindex Spotlight"])
        #expect(all.title == "All tasks done!")
        #expect(all.metric == "1 Task")
        #expect(all.subtitle == "completed successfully")
        #expect(all.details.isEmpty)
    }

    /// A Remove names the startup items it moved and those it left and says it was part done (R2.c); one that moved
    /// none never says it went well.
    @Test func aRemovalNamesTheItemsItMovedAndLeft() {
        let part = UpkeepScreen.removalCompletion(
            removed: ["com.example.updater"], notRemoved: ["com.vendor.sync"])
        let nothing = UpkeepScreen.removalCompletion(removed: [], notRemoved: ["com.vendor.sync"])
        let all = UpkeepScreen.removalCompletion(removed: ["a.plist", "b.plist"], notRemoved: [])

        #expect(part.title == "Background items partly removed")
        #expect(part.metric == "1 Item")
        #expect(part.subtitle == "moved to the Trash")
        #expect(
            Self.lines(part) == ["Removed|com.example.updater", "One item could not be removed|com.vendor.sync"])
        #expect(nothing.title == "No item was removed")
        #expect(Self.lines(nothing) == ["One item could not be removed|com.vendor.sync"])
        #expect(all.title == "Background items removed")
        #expect(all.metric == "2 Items")
        #expect(Self.lines(all) == ["Removed|a.plist, b.plist"])
    }

    /// A count of one reads in the singular wherever Performance counts: the Run's and a Remove's completion, the
    /// maintenance, Background Items and login items cards' titles and the manager's footer; any other count reads in
    /// the plural (spec 31-001, R3).
    @Test func aCountOfOneReadsInTheSingular() {
        let none = UpkeepScreen.runCompletion(finished: [], failed: [.flushDNS], reasons: [:])
        let two = UpkeepScreen.runCompletion(finished: [.flushDNS, .rebuildSpotlight], failed: [], reasons: [:])

        #expect(none.metric == "0 Tasks")
        #expect(two.metric == "2 Tasks")
        #expect(UpkeepScreen.loginItemsCardTitle(count: 1) == "You Have 1 Login Item")
        #expect(UpkeepScreen.loginItemsCardTitle(count: 7) == "You Have 7 Login Items")
        #expect(UpkeepScreen.maintenanceCardTitle(taskCount: 1) == "1 Maintenance Task")
        #expect(UpkeepScreen.backgroundItemsCardTitle(count: 1) == "1 Background Item Found")
        #expect(UpkeepScreen.backgroundItemsCardTitle(count: 18) == "18 Background Items Found")
        #expect(UpkeepScreen.tasksSelected(1) == "1 Task Selected")
        #expect(UpkeepScreen.tasksSelected(3) == "3 Tasks Selected")
        #expect(UpkeepScreen.itemsSelected(0) == "No Items Selected")
        #expect(UpkeepScreen.itemsSelected(1) == "1 Item Selected")
        #expect(UpkeepScreen.itemsSelected(2) == "2 Items Selected")
    }

    /// A Run or a Remove that did nothing never says it went well, even handed nothing at all (INV1; review note
    /// P3-B1).
    @Test func anEmptyRunOrRemovalNeverSaysItWentWell() {
        let run = UpkeepScreen.runCompletion(finished: [], failed: [], reasons: [:])
        let removal = UpkeepScreen.removalCompletion(removed: [], notRemoved: [])

        #expect(run.title == "No task finished")
        #expect(run.subtitle == "completed")
        #expect(removal.title == "No item was removed")
    }

    /// No completion has a line Clarify did not measure: no RAM freed, no DNS resolver said flushed, no counts of login
    /// items and agents with a floor (R2.d).
    @Test func noCompletionHasALineClarifyDidNotMeasure() {
        let labels = [
            UpkeepScreen.runCompletion(finished: [.flushDNS], failed: [], reasons: [:]),
            UpkeepScreen.runCompletion(finished: [], failed: [.flushDNS], reasons: [:]),
            UpkeepScreen.removalCompletion(removed: ["a.plist"], notRemoved: ["b.plist"]),
        ].flatMap { $0.details.map(\.label) }

        let madeUp = labels.filter { ["RAM Freed", "DNS Resolver", "Login Items", "Background Agents"].contains($0) }

        #expect(madeUp.isEmpty, "\(madeUp)")
    }

    /// No task shows a size written into the code, as a task once showed "Up to 33.5 GB" (R2.d).
    @Test func noTaskShowsASizeNobodyMeasured() throws {
        let sources = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources")
        let files = [
            "ClarifyDomain/Models/Performance/MaintenanceTaskType.swift",
            "ClarifyPresentation/Features/Upkeep/UpkeepScreen.swift",
        ]

        let written = try files.filter { file in
            let code = try String(contentsOf: sources.appending(path: file), encoding: .utf8)
            return code.contains(/"Up to [0-9.]+ [KMGT]B"/)
        }

        #expect(written.isEmpty, "\(written)")
    }

    /// The task search matches the names the rows show, as they read in Vietnamese, not their English names
    /// (spec 30-002, R5).
    @Test func theSearchMatchesTheNamesShown() {
        let tasks = JunkSweepUpkeepFixtures.tasks
        let vietnamese: (MaintenanceTaskType) -> String = {
            $0 == .flushDNS ? "Làm mới bộ nhớ đệm DNS" : "Tác vụ \($0.rawValue.count)"
        }

        let found = UpkeepScreen.visibleTasks(tasks, searchText: "làm mới", shownName: vietnamese)
        let english = UpkeepScreen.visibleTasks(tasks, searchText: "Flush", shownName: vietnamese)

        #expect(found.map(\.element.kind) == [.flushDNS])
        #expect(english.isEmpty)
    }

    /// Each task's description says what its command does and promises no result, and no name promises one either
    /// (spec 30-005, R2); the two tasks Run asks the administrator's password for say so (spec 30-014, R1.e).
    @Test func eachTaskSaysWhatItsCommandDoes() {
        let shown = Dictionary(
            uniqueKeysWithValues: MaintenanceTaskType.allCases.map { ($0, "\($0.rawValue)|\($0.subtitle)") })
        let promises = MaintenanceTaskType.allCases.filter { task in
            ["fix", "instant", "repair", "Reclaims", "POSIX"].contains {
                task.subtitle.localizedCaseInsensitiveContains($0)
            }
        }

        #expect(
            shown[.flushDNS]
                == "Flush DNS Cache|Asks dscacheutil and mDNSResponder to empty the DNS cache, as the administrator.")
        #expect(
            shown[.rebuildSpotlight]
                == "Reindex Spotlight|Erases the startup disk's Spotlight index with mdutil, as the administrator; "
                + "Spotlight builds it again.")
        #expect(
            shown[.vacuumMailDatabase] == "Compact Mail Index|Compacts Mail's message index with SQLite's VACUUM.")
        #expect(promises.isEmpty, "\(promises)")
        // Free Up Purgeable Space and Repair Disk Permissions ran purge and periodic, which macOS 26 does not have.
        #expect(MaintenanceTaskType.allCases == [.flushDNS, .rebuildSpotlight, .vacuumMailDatabase])
    }

    /// The maintenance card says what its tasks do and promises nothing: no cocktail, no promise to keep the Mac fit, and no
    /// task recommended, as nothing in Clarify recommends one (spec 30-007, R2).
    @Test func theMaintenanceCardSaysWhatTheTasksDo() {
        #expect(UpkeepScreen.maintenanceCardTitle(taskCount: 3) == "3 Maintenance Tasks")
        #expect(
            UpkeepScreen.maintenanceCardText
                == "Flush the DNS cache, reindex Spotlight and compact Mail's message index.")
    }

    /// The lists are in the order the Sort label says, by the name each row shows, whatever order the scan gave
    /// (R3.a).
    @Test func theListsFollowTheirNames() {
        let tasks = JunkSweepUpkeepFixtures.tasks.reversed().map { $0 }
        let items = JunkSweepUpkeepFixtures.startupItems.reversed().map { $0 }

        let shownTasks = UpkeepScreen.visibleTasks(tasks, searchText: "").map(\.element.kind.rawValue)
        let shownAgents = UpkeepScreen.visibleStartupItems(items, tab: .backgroundItems, searchText: "")
            .map(\.element.name)

        #expect(shownTasks == ["Compact Mail Index", "Flush DNS Cache", "Reindex Spotlight"])
        #expect(shownAgents == ["com.example.helper", "com.example.updater", "com.vendor.sync", "org.tool.daemon"])
    }
}

extension HostedViewTests {
    /// Upkeep's Login Items and search through the screen, with an engine that records what it is asked and
    /// removes nothing.
    @Suite("Performance results flows")
    @MainActor
    struct UpkeepResultsFlows {
        private static let size = NSSize(width: 947, height: 720)

        /// How many times System Settings was asked to open.
        private final class Opens {
            var count = 0
        }

        /// Blank icons, so these tests never ask macOS for the icons of the apps on this Mac.
        private static func blankIcons() -> FileIconCache {
            FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
        }

        /// Login Items has Open Login Items Settings in place of Remove, which macOS never let do anything: it opens the
        /// Login Items pane and removes nothing (R1.a).
        @Test func loginItemsOpenTheirSettingsPane() async throws {
            try await preservingDefaults {
                let opens = Opens()
                let engine = RecordingPerformanceMaintainer()
                let window = HostedView(
                    UpkeepScreen(
                        engine: engine, helperClient: FakeCommandRunner(), appQuitter: FakeAppQuitter(),
                        initialStage: .focusedReview(.loginItems),
                        tasks: JunkSweepUpkeepFixtures.tasks, startupItems: JunkSweepUpkeepFixtures.startupItems,
                        icons: Self.blankIcons(), openLoginItemsSettings: { opens.count += 1 }),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                // The footer's button, where Remove was.
                window.click(at: NSPoint(x: 880, y: 720 - 684))
                try await window.wait { opens.count > 0 }

                #expect(opens.count == 1)
                #expect(engine.removals.isEmpty)
            }
        }

        /// A login item has no checkbox: the list looks the same whether the scan ticked its items or not, as nothing
        /// can tick them (R1.b).
        @Test func aLoginItemCannotBeTicked() async throws {
            try await preservingDefaults {
                @MainActor func pixels(ticked: Bool) async throws -> Data {
                    let items = JunkSweepUpkeepFixtures.startupItems.map { item in
                        var item = item
                        if item.kind == .loginItem { item.isSelectedForRemoval = ticked }
                        return item
                    }
                    let window = HostedView(
                        UpkeepScreen(
                            engine: RecordingPerformanceMaintainer(), helperClient: FakeCommandRunner(),
                            appQuitter: FakeAppQuitter(),
                            initialStage: .focusedReview(.loginItems), tasks: JunkSweepUpkeepFixtures.tasks,
                            startupItems: items, icons: Self.blankIcons()),
                        size: Self.size)
                    defer { window.close() }
                    await window.settle()
                    return try await window.settledPixels()
                }

                let ticked = try await pixels(ticked: true)
                let unticked = try await pixels(ticked: false)

                #expect(ticked == unticked, "a login item shows a tick")
            }
        }

        /// A search field that does not show filters nothing: with "zzz" typed and the field hidden, each manager lists
        /// every task (R4.a).
        @Test(arguments: [
            UpkeepScreen.Stage.focusedReview(.maintenance), UpkeepScreen.Stage.fullManager(.maintenance),
        ])
        func aHiddenSearchFieldFiltersNothing(_ stage: UpkeepScreen.Stage) async throws {
            try await preservingDefaults {
                @MainActor func pixels(searchText: String) async throws -> Data {
                    let window = HostedView(
                        UpkeepScreen(
                            engine: RecordingPerformanceMaintainer(), helperClient: FakeCommandRunner(),
                            appQuitter: FakeAppQuitter(),
                            initialStage: stage, tasks: JunkSweepUpkeepFixtures.tasks,
                            startupItems: JunkSweepUpkeepFixtures.startupItems, icons: Self.blankIcons(),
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
