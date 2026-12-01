import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyPresentation

/// The managers' Select menus say None while no row is ticked, All once every row is, and how many rows are ticked in
/// between, counting the rows each menu's All and None tick and untick (SPEC-CLARIFY-2026-10-30-012, R11).
@Suite("Select menu values")
struct SelectionSummaryTests {
    private static func leaf(
        _ subCategory: JunkSweepScreen.SubCategory, selected: Bool, bytes: Int64 = 1_000
    ) -> JunkSweepScreen.CleanupLeafItem {
        JunkSweepScreen.CleanupLeafItem(
            subCategory: subCategory, title: "leaf", path: "/tmp/clarify-tests-select/leaf", iconKind: .blueFolder,
            sizeBytes: bytes, itemCount: 40, isSelected: selected, hasChevron: false, hasSparkleButton: false,
            sourceJunkItem: nil)
    }

    private static func startupItem(_ kind: StartupItem.StartupKind, selected: Bool) -> StartupItem {
        StartupItem(
            name: "item", path: URL(fileURLWithPath: "/tmp/clarify-tests-select/item.plist"), iconPath: "",
            kind: kind, isSelectedForRemoval: selected)
    }

    private static func trace(
        _ source: SecurityScreen.PrivacySource, list: RecentItemsList?, items: Int, selected: Bool
    ) -> SecurityScreen.PrivacyTraceItem {
        SecurityScreen.PrivacyTraceItem(
            source: source, title: "trace", itemCount: items, isSelected: selected,
            infoDescription: "", recentList: list)
    }

    @Test func noneSomeOrAll() {
        #expect(SelectionSummary(selected: 0, of: 4) == .none)
        #expect(SelectionSummary(selected: 1, of: 4) == .some(1))
        #expect(SelectionSummary(selected: 3, of: 4) == .some(3))
        #expect(SelectionSummary(selected: 4, of: 4) == .all)
    }

    /// With no row to tick, the menu says None, not All (R11.c).
    @Test func nothingTickedSaysNone() {
        #expect(SelectionSummary(selected: 0, of: 0) == .none)
        #expect(SelectionSummary(selected: 0, of: 3) == .none)
    }

    /// Cleanup counts the rows of the group the menu ticks, not the files in them, and no other group's (R11.a). An
    /// empty row has nothing to clean, so All leaves it unticked, and it does not count.
    @Test func cleanupCountsTheRowsOfItsGroup() {
        let one = [
            Self.leaf(.userCache, selected: true), Self.leaf(.userCache, selected: false),
            Self.leaf(.userCache, selected: false), Self.leaf(.userCache, selected: false),
            Self.leaf(.systemLogs, selected: true),
        ]
        let every = one.map { leaf in
            var leaf = leaf
            leaf.isSelected = true
            return leaf
        }

        #expect(JunkSweepScreen.selectionSummary(one, for: .userCache) == .some(1))
        #expect(JunkSweepScreen.selectionSummary(every, for: .userCache) == .all)
        #expect(JunkSweepScreen.selectionSummary(one, for: .systemLogs) == .all)
        #expect(
            JunkSweepScreen.selectionSummary(
                [Self.leaf(.userCache, selected: true), Self.leaf(.userCache, selected: false, bytes: 0)],
                for: .userCache) == .all)
    }

    /// Performance counts the items of the tab the menu ticks for removal (R11.b).
    @Test func performanceCountsTheItemsOfItsTab() {
        let items = [
            Self.startupItem(.backgroundAgent, selected: true), Self.startupItem(.backgroundAgent, selected: false),
            Self.startupItem(.backgroundAgent, selected: true), Self.startupItem(.loginItem, selected: true),
        ]

        #expect(UpkeepScreen.startupSelectionSummary(items, tab: .backgroundItems) == .some(2))
        #expect(UpkeepScreen.startupSelectionSummary(Array(items.prefix(1)), tab: .backgroundItems) == .all)
    }

    /// Protection counts the traces of a source that Clarify can remove, and the threats found, ticked (R11.b). An empty
    /// list has nothing to remove, so its All leaves it unticked, and it does not count.
    @Test func protectionCountsItsTracesAndThreats() {
        let traces = [
            Self.trace(.recentItems, list: .applications, items: 12, selected: true),
            Self.trace(.recentItems, list: .documents, items: 30, selected: false),
            Self.trace(.recentItems, list: .servers, items: 0, selected: false),
            Self.trace(.safari, list: nil, items: 9, selected: false),
        ]
        let threats = SecurityFixtures.threats

        #expect(SecurityScreen.traceSelectionSummary(traces, source: .recentItems) == .some(1))
        #expect(SecurityScreen.traceSelectionSummary([traces[0], traces[2]], source: .recentItems) == .all)
        #expect(SecurityScreen.threatSelectionSummary(threats, selected: [threats[1].id]) == .some(1))
        #expect(SecurityScreen.threatSelectionSummary(threats, selected: Set(threats.map(\.id))) == .all)
        #expect(SecurityScreen.threatSelectionSummary(threats, selected: [UUID()]) == .none)
    }
}
