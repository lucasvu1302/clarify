import AppKit
import Foundation
import SwiftUI
import Testing

/// What SwiftUI asked of a window's content. Layout calls it outside the main actor.
nonisolated private final class Record: @unchecked Sendable {
    var measured = 0
    var placedIn: CGRect?
}

/// Content that records each time it is measured and where it is placed.
private struct RecordingLayout: Layout {
    let record: Record

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        record.measured += 1
        return proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        record.placedIn = bounds
    }
}

/// The window's root frame (seam P22) is bounded on both sides, so SwiftUI gets the window's minimum and ideal size
/// from the frame alone. The prototype's frame, with no maximum, measured the shell's ten screens for the minimum on
/// every layout pass after a change, which on 2026-10-26 made hover changes while scrolling Quick Tools take 40 to
/// 110 ms. A custom `Layout` in its place was worse: SwiftUI measured the shell on every frame of a scroll.
@Suite("Window root frame")
@MainActor
struct WindowRootFrameTests {
    private let minimum = CGSize(width: 1120, height: 680)

    private func boundedRoot(_ record: Record) -> some View {
        RecordingLayout(record: record) { Color.clear }
            .frame(
                minWidth: 1120, idealWidth: 1200, maxWidth: .infinity, minHeight: 680, idealHeight: 720,
                maxHeight: .infinity)
    }

    @Test func theWindowsSizesComeWithoutMeasuringTheContent() {
        let record = Record()
        let controller = NSHostingController(rootView: boundedRoot(record))
        #expect(controller.sizeThatFits(in: CGSize(width: 1, height: 1)) == minimum)
        #expect(controller.sizeThatFits(in: CGSize(width: 1500, height: 900)) == CGSize(width: 1500, height: 900))
        #expect(controller.sizeThatFits(in: CGSize(width: 1500, height: 300)) == CGSize(width: 1500, height: 680))
        #expect(controller.view.intrinsicContentSize == NSSize(width: 1200, height: 720))
        #expect(record.measured == 0)
    }

    @Test func thePrototypesFrameMeasuredTheContent() {
        let record = Record()
        let controller = NSHostingController(
            rootView: RecordingLayout(record: record) { Color.clear }
                .frame(minWidth: 1120, idealWidth: 1200, minHeight: 680, idealHeight: 720))
        #expect(controller.sizeThatFits(in: CGSize(width: 1, height: 1)) == minimum)
        #expect(record.measured > 0)
    }

    @Test func theContentFillsTheWindow() {
        let record = Record()
        let view = HostedView(boundedRoot(record), size: NSSize(width: 1300, height: 800))
        _ = view
        // The whole window, as the prototype's frame placed it: a shifted origin fails here.
        #expect(record.placedIn == CGRect(x: 0, y: 0, width: 1300, height: 800))
    }

    @Test func theAppsRootUsesTheBoundedFrame() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Clarify/ClarifyApp.swift")
        let text = try String(contentsOf: app, encoding: .utf8)
        #expect(
            text.contains(
                "minWidth: 1120, idealWidth: 1200, maxWidth: .infinity, minHeight: 680, idealHeight: 720,\n"
                    + "                maxHeight: .infinity)"))
        #expect(!text.contains(".frame(minWidth: 1120, idealWidth: 1200, minHeight: 680, idealHeight: 720)"))
    }
}
