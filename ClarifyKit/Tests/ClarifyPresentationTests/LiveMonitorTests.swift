import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Observation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Live Monitor shows only what it measured (ADR-CLARIFY-2026-10-29-004): the startup disk's use once a sample has read
/// it, nothing made up before.
@Suite("Live Monitor disk")
@MainActor
struct LiveMonitorDiskTests {
    /// Before the first sample, the disk has no numbers, so the card shows "—" rather than 390 of 494 GB.
    @Test func theDiskHasNoNumbersBeforeTheFirstSample() {
        #expect(LiveMonitorScreen.diskUsage(from: nil) == nil)
    }

    /// The bar fills by the share used, however small, with no floor of 15%.
    @Test func theDiskUsageIsTheSampledOne() throws {
        let usage = try #require(LiveMonitorScreen.diskUsage(from: Self.sample(free: 100, total: 500)))
        #expect(usage.usedGB == 400 && usage.totalGB == 500)
        #expect(usage.fill == 0.8)

        let almostEmpty = try #require(LiveMonitorScreen.diskUsage(from: Self.sample(free: 495, total: 500)))
        #expect(almostEmpty.usedGB == 5)
        #expect(almostEmpty.fill == 0.01)
    }

    /// A sample whose disk read gave nothing has no disk numbers either.
    @Test func aDiskThatWasNotReadHasNoNumbers() {
        #expect(LiveMonitorScreen.diskUsage(from: Self.sample(free: 0, total: 0)) == nil)
    }

    /// The ring and its pill show the CPU only from a second sample: a reader's first covers the time since the Mac
    /// started, which a busy Mac would show as idle (SH2).
    @Test func theCPUComesOnlyFromASecondSample() {
        let busy = SystemTelemetry(
            cpuUsagePercent: 95, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1, diskTotalBytes: 2,
            batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: 0, uploadSpeedKBps: 0)

        #expect(LiveMonitorScreen.cpuFraction(from: busy, isCurrent: false) == nil)
        #expect(LiveMonitorScreen.cpuFraction(from: busy, isCurrent: true) == 0.95)
        #expect(LiveMonitorScreen.cpuFraction(from: nil, isCurrent: true) == nil)
    }

    /// In the full card, 304 points wide, the outer ring with its stroke and the pulse halo stay inside the card; in
    /// the compact card too (SH9).
    @Test(arguments: [false, true])
    func theGaugeStaysInsideItsCard(isCompact: Bool) {
        let width: CGFloat = 304
        let gauge = LiveMonitorScreen.gaugeGeometry(cardWidth: width, isCompact: isCompact)
        let stroke: CGFloat = isCompact ? 5.5 : 9.5
        let outerRing = gauge.diameter * 0.5 * MacStatusWaveStrands.radiusRatios[0] + stroke / 2
        let halo = gauge.diameter * 0.48 + 1

        #expect(gauge.centerX + max(outerRing, halo) <= width)
    }

    private static func sample(free: Int64, total: Int64) -> SystemTelemetry {
        SystemTelemetry(
            cpuUsagePercent: 10, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: free * 1_000_000_000,
            diskTotalBytes: total * 1_000_000_000, batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: nil,
            uploadSpeedKBps: nil)
    }
}

/// Whether the hosted Live Monitor is the screen the shell shows, which a test switches.
@MainActor
@Observable
private final class ShownState {
    var isShown = true
}

/// Live Monitor, shown or hidden as the shell shows its screens.
private struct LiveMonitorProbe: View {
    let state: ShownState
    let screen: LiveMonitorScreen

    var body: some View {
        screen.environment(\.isScreenActive, state.isShown)
    }
}

extension HostedViewTests {
    /// Live Monitor's telemetry, sampled from a fixed sample.
    @Suite("Live Monitor sampling")
    @MainActor
    struct LiveMonitorSampling {
        /// Live Monitor samples the telemetry each time it is shown, off the main thread, and not while it is hidden, so
        /// the disk it shows is the disk as it is now rather than as it was when the window opened.
        @Test func liveMonitorSamplesEachTimeItIsShown() async throws {
            let saved = (LiveMonitorScreen.cpuSampleGap, LiveMonitorScreen.refreshInterval)
            LiveMonitorScreen.cpuSampleGap = .milliseconds(20)
            LiveMonitorScreen.refreshInterval = .seconds(30)
            defer { (LiveMonitorScreen.cpuSampleGap, LiveMonitorScreen.refreshInterval) = saved }
            try await preservingDefaults {
                let telemetry = FakeTelemetry(sample: MenuBarFixtures.sample)
                let state = ShownState()
                let screen = HostedView(
                    LiveMonitorProbe(state: state, screen: LiveMonitorScreen(service: telemetry) { _ in }),
                    size: NSSize(width: 947, height: 720))
                defer { screen.close() }
                // A first sample, then the one the CPU comes from, then nothing until the next refresh.
                try await screen.wait { telemetry.samplesOnMainThread.count == 2 }
                #expect(telemetry.samplesOnMainThread == [false, false])

                state.isShown = false
                await screen.settle()
                try await Task.sleep(for: .milliseconds(100))
                #expect(telemetry.samplesOnMainThread.count == 2)

                state.isShown = true
                try await screen.wait { telemetry.samplesOnMainThread.count == 4 }
                #expect(telemetry.samplesOnMainThread == [false, false, false, false])
            }
        }
    }
}

extension HostedViewTests {
    /// Live Monitor's Screen Cleaning recommendation, clicked as the owner would.
    @Suite("Live Monitor Screen Cleaning")
    @MainActor
    struct LiveMonitorScreenCleaning {
        /// The front recommendation card, Screen Cleaning's, in the 947 × 720 window from its bottom left.
        static let frontRecommendation = NSPoint(x: 190, y: 720 - 480)

        /// The recommendation opens Screen Cleaning Mode's own window, which promises nothing it does not do, rather
        /// than a sheet of its own that said the display was darkened.
        @Test func screenCleaningOpensItsWindow() async throws {
            try await preservingDefaults {
                var opened = 0
                let screen = HostedView(
                    LiveMonitorScreen(
                        service: FakeTelemetry(sample: MenuBarFixtures.sample), onSelectSection: { _ in },
                        openScreenCleaning: { opened += 1 }),
                    size: NSSize(width: 947, height: 720))
                defer { screen.close() }
                _ = try await screen.settledPixels()

                screen.click(at: Self.frontRecommendation)
                try await screen.wait { opened == 1 }
                #expect(opened == 1)
                #expect(!screen.showsSheet)
            }
        }
    }
}
