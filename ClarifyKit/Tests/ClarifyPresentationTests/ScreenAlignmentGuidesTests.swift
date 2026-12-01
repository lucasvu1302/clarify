import AppKit
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// What SwiftUI asked of a view deep inside a screen. Layout calls it outside the main actor.
nonisolated private final class LayoutRecord: @unchecked Sendable {
    var alignmentQueries = 0
    var placedIn: CGRect?
}

/// A view that records each time a stack above it searches it for an explicit alignment guide, and where it is placed.
private struct RecordingLayout: Layout {
    let record: LayoutRecord

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 10, height: 10))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        record.placedIn = bounds
    }

    func explicitAlignment(
        of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
        cache: inout ()
    ) -> CGFloat? {
        record.alignmentQueries += 1
        return nil
    }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
        cache: inout ()
    ) -> CGFloat? {
        record.alignmentQueries += 1
        return nil
    }
}

/// The shell's stacks read each screen's center, top and trailing guides at the screen's root instead of searching
/// its whole view tree: on 2026-10-26 those searches were 76% of the time of a stuttering scroll in Quick Tools.
@Suite("Screen alignment guides")
@MainActor
struct ScreenAlignmentGuidesTests {
    /// The shell's arrangement around a screen: a sidebar beside a top-trailing stack over a centered stack.
    private func shellAround(_ screen: some View) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 20)
            ZStack(alignment: .topTrailing) {
                ZStack {
                    screen
                    Text("Another screen")
                }
            }
        }
    }

    private func deepScreen(_ record: LayoutRecord) -> some View {
        VStack {
            HStack {
                RecordingLayout(record: record) { Text("Deep in a screen") }
            }
        }
    }

    @Test func theShellsStacksNoLongerSearchTheScreen() {
        let record = LayoutRecord()
        let controller = NSHostingController(rootView: shellAround(deepScreen(record).screenAlignmentGuides()))
        _ = controller.sizeThatFits(in: CGSize(width: 400, height: 300))
        #expect(record.alignmentQueries == 0)
    }

    @Test func withoutTheGuidesTheyDid() {
        let record = LayoutRecord()
        let controller = NSHostingController(rootView: shellAround(deepScreen(record)))
        _ = controller.sizeThatFits(in: CGSize(width: 400, height: 300))
        #expect(record.alignmentQueries > 0)
    }

    /// A 300 x 200 screen beside a 50 x 30 view in each of the shell's stacks, hosted at 400 x 300: the guides sit
    /// where SwiftUI puts them anyway, so the screen lands where it did without them.
    @Test func nothingMoves() {
        let screen = { (record: LayoutRecord) in
            RecordingLayout(record: record) { Color.clear }.frame(width: 300, height: 200).screenAlignmentGuides()
        }
        let size = NSSize(width: 400, height: 300)

        let topTrailing = LayoutRecord()
        _ = HostedView(
            ZStack(alignment: .topTrailing) {
                screen(topTrailing)
                Color.clear.frame(width: 50, height: 30)
            }, size: size)
        #expect(topTrailing.placedIn == CGRect(x: 50, y: 50, width: 300, height: 200))

        let centered = LayoutRecord()
        _ = HostedView(
            ZStack {
                screen(centered)
                Color.clear.frame(width: 50, height: 30)
            }, size: size)
        #expect(centered.placedIn == CGRect(x: 50, y: 50, width: 300, height: 200))

        let beside = LayoutRecord()
        _ = HostedView(
            HStack(spacing: 0) {
                Color.clear.frame(width: 50, height: 30)
                screen(beside)
            }, size: size)
        #expect(beside.placedIn == CGRect(x: 75, y: 50, width: 300, height: 200))
    }

    /// A screen mounted the way the shell mounts all ten answers the guides at its root, shown or not; `ShellTests`
    /// checks that each screen is mounted that way.
    @Test(arguments: [NavigationSection.quickTools, .checkup])
    func aMountedScreenAnswersTheGuides(selected: NavigationSection) {
        let record = LayoutRecord()
        let controller = NSHostingController(
            rootView: shellAround(deepScreen(record).shellScreen(.quickTools, selected: selected)))
        _ = controller.sizeThatFits(in: CGSize(width: 400, height: 300))
        #expect(record.alignmentQueries == 0)
    }
}
