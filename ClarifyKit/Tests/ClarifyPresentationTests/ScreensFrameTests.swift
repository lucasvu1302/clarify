import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// What SwiftUI asked of the content area. Layout calls it outside the main actor.
nonisolated private final class ContentRecord: @unchecked Sendable {
    var proposals: [ProposedViewSize] = []

    /// The times the content was asked about a size at the far ends, zero, unbounded or unspecified: the row's
    /// measuring of how narrow and how wide its content area can get.
    var probes: Int {
        proposals.filter { proposal in
            [proposal.width, proposal.height].contains { length in
                guard let length else { return true }
                return length == 0 || length >= 10_000
            }
        }.count
    }
}

/// Content that fills what it is offered and records each time it is measured.
private struct MeasuredContent: Layout {
    let record: ContentRecord

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        record.proposals.append(proposal)
        return proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}
}

/// The frame around the shell's screens is bounded on both sides and states its own alignment guides (seam W1), so
/// the row that holds the sidebar measures its content area without measuring or placing the ten screens again at its
/// narrowest and widest: on 2026-10-26 that was 87% of the time of the slow frames while scrolling Quick Tools.
@Suite("Screens frame")
@MainActor
struct ScreensFrameTests {
    /// The content stack framed as the shell frames its ten mounted screens, or with the unbounded frame it replaced.
    private func contentArea(_ record: ContentRecord, bounded: Bool) -> some View {
        ZStack(alignment: .topTrailing) {
            if bounded {
                MeasuredContent(record: record) { Color.clear }
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .screenAlignmentGuides()
            } else {
                MeasuredContent(record: record) { Color.clear }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// The shell's row around a content area framed as the shell frames its screens.
    private func row(_ record: ContentRecord, bounded: Bool) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: 252)
            Rectangle().frame(width: 1).padding(.vertical, 36)
            contentArea(record, bounded: bounded)
        }
    }

    /// How often the content was measured at the far ends while the row laid out at the window's size.
    private func rowProbes(bounded: Bool) -> Int {
        let record = ContentRecord()
        // Under the window's root frame (seam P22), which answers the window's own size questions, as in the app.
        let root = row(record, bounded: bounded)
            .frame(
                minWidth: 1120, idealWidth: 1200, maxWidth: .infinity, minHeight: 680, idealHeight: 720,
                maxHeight: .infinity)
        let view = HostedView(root, size: NSSize(width: 1200, height: 720))
        defer { view.close() }
        view.host.layoutSubtreeIfNeeded()
        return record.probes
    }

    /// How often the content area itself reaches its screens when asked for its narrowest and widest sizes
    /// (macOS 27's HStack skips probing a lone flexible sibling, so query the content stack directly as well).
    private func contentBoundaryProbes(bounded: Bool) -> Int {
        let record = ContentRecord()
        let controller = NSHostingController(rootView: contentArea(record, bounded: bounded))
        _ = controller.sizeThatFits(in: .zero)
        _ = controller.sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
        return record.probes
    }

    @Test func theRowsMeasuringNoLongerReachesTheScreens() {
        #expect(rowProbes(bounded: true) == 0)
        #expect(contentBoundaryProbes(bounded: true) == 0)
    }

    @Test func withTheFrameItReplacesItDid() {
        #expect(contentBoundaryProbes(bounded: false) > 0)
    }

    /// The bounded frame takes what it is offered, and the frame it replaces took the larger of that and its content.
    /// Every screen fills the content area at the window's smallest and default sizes, with the sidebar open or
    /// collapsed, so both frames place the screens alike.
    @Test func everyScreenFillsTheContentArea() {
        let useCase = CheckupUseCase(
            junkScanner: FakeJunkScanner(), performanceEngine: FakePerformanceMaintainer(),
            fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
            applicationsEngine: FakeApplicationsManager(), settings: FakeSettings(enabledNodes: []),
            sounds: RecordingSoundFeedback())
        let screens: [(String, AnyView)] = [
            ("Checkup", AnyView(CheckupScreen(orchestrator: useCase))),
            ("Junk Sweep", AnyView(JunkSweepScreen(engine: FakeJunkScanner()) { _ in })),
            (
                "Security",
                AnyView(
                    SecurityScreen(
                        scanner: FakePersistenceScanner(), fileSystem: FakeFileSystem(), appQuitter: FakeAppQuitter()
                    ) { _ in })
            ),
            (
                "Upkeep",
                AnyView(
                    UpkeepScreen(
                        engine: FakePerformanceMaintainer(), helperClient: FakeCommandRunner(),
                        appQuitter: FakeAppQuitter()
                    ) { _ in })
            ),
            ("Apps", AnyView(AppsScreen(engine: FakeApplicationsManager()) { _ in })),
            ("File Review", AnyView(FileReviewScreen(engine: FakeFileReviewScanner()) { _ in })),
            ("Storage Map", AnyView(StorageMapScreen(engine: FakeStorageMapScanner()) { _ in })),
            ("Cloud Files", AnyView(CloudFilesScreen(cloudFiles: FakeCloudFiles()))),
            ("Quick Tools", AnyView(QuickToolsScreen { _ in })),
            ("Live Monitor", AnyView(LiveMonitorScreen(service: FakeTelemetry()) { _ in })),
        ]
        // 1120 x 680 is the window's minimum; 1200 x 720 its default size. The sidebar takes 252 pt open, 84 pt
        // collapsed, and the separator 1 pt.
        let contentAreas = [
            CGSize(width: 867, height: 680), CGSize(width: 1035, height: 680), CGSize(width: 947, height: 720),
            CGSize(width: 1115, height: 720),
        ]
        for (name, screen) in screens {
            let controller = NSHostingController(rootView: screen)
            for area in contentAreas {
                #expect(controller.sizeThatFits(in: area) == area, "\(name) at \(area)")
            }
        }
    }

    @Test func theShellUsesTheBoundedFrame() throws {
        let shell = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyPresentation/Shell/MainShellView.swift")
        let code = try String(contentsOf: shell, encoding: .utf8)
        let bounded = try Regex(
            #"\.frame\(minWidth: 0, maxWidth: \.infinity, minHeight: 0, maxHeight: \.infinity\)\n.*\n\s*\.screenAlignmentGuides\(\)"#
        )
        #expect(code.contains(bounded))
        #expect(!code.contains(".frame(maxWidth: .infinity, maxHeight: .infinity)\n                    .animation"))
    }
}
