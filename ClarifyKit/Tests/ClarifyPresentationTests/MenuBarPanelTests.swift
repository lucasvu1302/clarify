import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// The sizes the panel and the controller that places it share.
@Suite("Menu bar panel metrics")
@MainActor
struct MenuBarPanelMetricsTests {
    @Test func theSizesAreThePanelsOwn() {
        let widths: [CGFloat] = [
            MenuBarPanelMetrics.collapsedWidth, MenuBarPanelMetrics.expandedWidth, MenuBarPanelMetrics.anchorOffset,
        ]

        #expect(widths == [432, 888, 216])
        #expect(MenuBarPanelMetrics.height == 708)
        #expect(MenuBarPanelMetrics.mainPanelSize == CGSize(width: 416, height: 538))
        #expect(MenuBarPanelMetrics.detailPanelSize == CGSize(width: 448, height: 692))
    }
}

/// The telemetry model shows only what a sample measured (ADR-CLARIFY-2026-10-29-004): nothing before the first sample,
/// whole percentages with no floor, memory in gibibytes, the pressure macOS reports, the battery only when the Mac has
/// one, the CPU history one point on, and each sample's own speeds.
@Suite("Menu bar telemetry model")
@MainActor
struct MenuBarTelemetryModelTests {
    /// Before the first sample nothing is measured, so the panel shows "—" rather than seeded numbers.
    @Test func nothingIsShownBeforeTheFirstSample() {
        let model = MenuBarTelemetryModel()

        let gibibytes: [Double?] = [
            model.availableStorageGB, model.trashUsedGB, model.memoryActiveGB, model.memoryWiredGB,
            model.memoryCompressedGB, model.memoryAvailableGB, model.swapFileGB,
        ]
        #expect(gibibytes.allSatisfy { $0 == nil })
        let whole: [Int?] = [
            model.memoryTotalGB, model.batteryPercent, model.batteryCycleCount, model.batteryHealthPercent,
            model.batteryTempCelsius, model.cpuLoadPercent, model.cpuSystemPercent, model.cpuUserPercent,
        ]
        #expect(whole.allSatisfy { $0 == nil })
        let texts: [String?] = [
            model.uptimeText, model.deviceModelName, model.uploadSpeedText, model.downloadSpeedText,
            model.totalUploadedText, model.totalDownloadedText,
        ]
        #expect(texts.allSatisfy { $0 == nil })
        #expect(model.memoryPressure == nil)
        #expect(model.isChargingBattery == nil && model.isPluggedInPower == nil)
        #expect(model.cpuHistoryPoints.isEmpty)
        #expect(!model.hasSample)
    }

    @Test func aSampleReplacesTheNumbers() {
        let model = MenuBarTelemetryModel()
        model.show(MenuBarFixtures.sample)

        let whole = [model.cpuLoadPercent, model.cpuSystemPercent, model.cpuUserPercent, model.memoryTotalGB]
        #expect(whole == [42, 12, 30, 16])
        #expect(model.memoryPressure == .warning)
        let gibibytes = [
            model.memoryActiveGB, model.memoryWiredGB, model.memoryCompressedGB, model.memoryAvailableGB,
            model.swapFileGB,
        ]
        #expect(gibibytes == [5, 2, 1, 8, 1])
        #expect(model.cpuHistoryPoints == [0.424])
        #expect(model.uptimeText == "5h 7m")
        #expect(model.deviceModelName == "MacBook Pro")
        #expect(model.uploadSpeedText == String(format: "%.1f MB/sec", locale: .current, 2.0))
        #expect(model.downloadSpeedText == "300 KB/sec")
        #expect(model.totalUploadedText == String(format: "Uploaded: %.2f GB", locale: .current, 1.0))
        #expect(model.totalDownloadedText == String(format: "Downloaded: %.2f GB", locale: .current, 3.0))
        #expect(model.memoryConsumers.map(\.pid) == [999_901, 999_902, 999_903])
        #expect(model.cpuConsumers.map(\.pid) == [999_902, 999_903, 999_901])
        #expect(model.cpuConsumers.map(\.cpuPercent) == [40, 20, 5])
        // The sample has no battery: the Mac has none to show.
        let battery = [
            model.batteryPercent, model.batteryCycleCount, model.batteryHealthPercent, model.batteryTempCelsius,
        ]
        #expect(battery == [nil, nil, nil, nil])
        #expect(model.isChargingBattery == nil && model.isPluggedInPower == nil)
        #expect(model.hasSample)
    }

    /// Each sample shows its own speeds, as the panel has no speed test that would keep others in their place.
    @Test func eachSampleShowsItsOwnSpeeds() {
        let model = MenuBarTelemetryModel()
        model.show(MenuBarFixtures.sample)
        model.show(
            SystemTelemetry(
                cpuUsagePercent: 10, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1, diskTotalBytes: 2,
                batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: 12, uploadSpeedKBps: 0))

        #expect(model.uploadSpeedText == "0 KB/sec")
        #expect(model.downloadSpeedText == "12 KB/sec")
    }

    /// A sample with a battery shows it; one without consumers keeps the rows the panel has. Nothing is raised to a
    /// floor: 0.2% of load reads 0%, two bytes of memory 0 GB, and the chart's point sits at 0.2% of its height.
    @Test func aBatteryShowsAndNothingHasAFloor() {
        let model = MenuBarTelemetryModel()
        model.show(MenuBarFixtures.sample)
        model.show(
            SystemTelemetry(
                cpuUsagePercent: 0.2, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1, diskTotalBytes: 2,
                batteryLevelPercent: 15, isCharging: true, downloadSpeedKBps: 0, uploadSpeedKBps: 1_024,
                cpuSystemPercent: 0, cpuUserPercent: 0.2, isPluggedIn: false, batteryCycleCount: 300,
                batteryHealthPercent: 80, batteryTemperatureCelsius: 35))

        let battery = [
            model.batteryPercent, model.batteryCycleCount, model.batteryHealthPercent, model.batteryTempCelsius,
        ]
        #expect(battery == [15, 300, 80, 35])
        #expect(model.isChargingBattery == true)
        #expect(model.isPluggedInPower == false)
        #expect(model.memoryConsumers.map(\.pid) == [999_901, 999_902, 999_903])
        let noFloors = [model.cpuLoadPercent, model.cpuSystemPercent, model.cpuUserPercent, model.memoryTotalGB]
        #expect(noFloors == [0, 0, 0, 0])
        #expect(model.cpuHistoryPoints.last == 0.002)
        #expect(model.uploadSpeedText == String(format: "%.1f MB/sec", locale: .current, 1.0))
        #expect(model.downloadSpeedText == "0 KB/sec")
    }

    /// The uptime is what the Mac reports, with no floor: under a minute reads 0m.
    @Test func theUptimeHasNoFloor() {
        let model = MenuBarTelemetryModel()
        model.show(
            SystemTelemetry(
                cpuUsagePercent: 10, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1, diskTotalBytes: 2,
                batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: nil, uploadSpeedKBps: nil,
                uptimeSeconds: 30))

        #expect(model.uptimeText == "0m")
    }

    /// A sample whose speeds were not measured, as a reader's first one, shows none rather than 0 KB/s.
    @Test func aSampleWithoutSpeedsShowsNone() {
        let model = MenuBarTelemetryModel()
        model.show(
            SystemTelemetry(
                cpuUsagePercent: 10, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1, diskTotalBytes: 2,
                batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: nil, uploadSpeedKBps: nil))

        #expect(model.uploadSpeedText == nil)
        #expect(model.downloadSpeedText == nil)
    }

    /// A sample whose network counters could not be read shows no totals, rather than 0 GB sent and received.
    @Test func aSampleWithoutNetworkTotalsShowsNone() {
        let model = MenuBarTelemetryModel()
        model.show(
            SystemTelemetry(
                cpuUsagePercent: 10, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1, diskTotalBytes: 2,
                batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: nil, uploadSpeedKBps: nil,
                totalDownloadedBytes: nil, totalUploadedBytes: nil))

        #expect(model.totalUploadedText == nil)
        #expect(model.totalDownloadedText == nil)
    }
}

/// The CPU detail reads its history in `body`, not only while its chart draws, so a new point redraws the detail even
/// when every other CPU number stays the same.
@Suite("Menu bar CPU detail")
@MainActor
struct MenuBarCPUDetailTests {
    /// Whether an observed value changed; the change is reported on the thread that made it, here the main one.
    private nonisolated final class ChangeFlag: @unchecked Sendable {
        var changed = false
    }

    @Test func aNewPointRedrawsTheDetail() {
        let model = MenuBarTelemetryModel()
        let detail = MenuBarPanelView.CPUDetailView(telemetry: model, consumerIcons: FileIconCache(), quit: { _ in })
        let flag = ChangeFlag()
        withObservationTracking {
            _ = detail.body
        } onChange: {
            flag.changed = true
        }

        model.cpuHistoryPoints = [0.5]
        #expect(flag.changed)
    }
}

/// A Top Consumers row is its process, so it stays the same row from one refresh to the next.
@Suite("Menu bar consumers")
@MainActor
struct MenuBarConsumerTests {
    @Test func aConsumerIsItsProcess() {
        let consumer = MenuBarPanelView.ConsumerProcess(
            pid: 999_901, name: "A", bundlePath: MenuBarFixtures.consumerPath, cpuPercent: 30, memoryMB: 300,
            isApp: true)
        #expect(consumer.id == 999_901)
    }
}

extension HostedViewTests {
    /// The menu bar panel's telemetry, sampled from a fixed sample whose consumers' processes do not exist.
    @Suite("Menu bar panel sampling")
    @MainActor
    struct MenuBarPanelSampling {
        /// Lets the main actor run until `condition` holds, for about four seconds at most: the panel refreshes every
        /// two seconds.
        private static func waitUntil(_ condition: () -> Bool) async throws {
            var attempts = 0
            while !condition() && attempts < 200 {
                attempts += 1
                try await Task.sleep(for: .milliseconds(20))
            }
        }

        /// The panel asks for 432 × 708 points with the main panel alone and 888 × 708 with a detail beside it, the
        /// sizes its window takes.
        @Test func thePanelAsksForItsWindowsSizes() async throws {
            try await preservingDefaults {
                var sizes: [NSSize] = []
                for detail in [nil, MenuBarPanelView.DetailSection.storage] {
                    let panel = HostedView(
                        MenuBarPanelView(
                            onClose: {}, onDetailSelectionChanged: { _ in }, settings: FakeSettings(enabledNodes: []),
                            telemetrySampler: FakeTelemetry(sample: MenuBarFixtures.sample), initialDetail: detail))
                    sizes.append(panel.host.frame.size)
                    panel.close()
                }

                let expected: [NSSize] = [NSSize(width: 432, height: 708), NSSize(width: 888, height: 708)]
                #expect(sizes == expected)
            }
        }

        /// The panel samples on the main thread as it opens, so it shows its numbers at once, and off the main thread
        /// every two seconds after that.
        @Test func thePanelSamplesOnTheMainThreadOnlyAsItOpens() async throws {
            try await preservingDefaults {
                let telemetry = FakeTelemetry(sample: MenuBarFixtures.sample)
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: {}, onDetailSelectionChanged: { _ in }, settings: FakeSettings(enabledNodes: []),
                        telemetrySampler: telemetry))
                defer { panel.close() }
                await panel.settle()
                #expect(telemetry.samplesOnMainThread == [true])

                try await Self.waitUntil { telemetry.samplesOnMainThread.count >= 2 }
                #expect(telemetry.samplesOnMainThread.first == true)
                #expect(telemetry.samplesOnMainThread.count >= 2)
                #expect(telemetry.samplesOnMainThread.dropFirst().allSatisfy { !$0 })
            }
        }

        /// The panel samples once as it opens and again at each refresh, the first one two seconds after it opens. A
        /// panel that is gone samples no more.
        @Test func thePanelSamplesEveryTwoSecondsWhileItShows() async throws {
            try await preservingDefaults {
                let telemetry = FakeTelemetry(sample: MenuBarFixtures.sample)
                let opened = ContinuousClock.now
                var panel: HostedView? = HostedView(
                    MenuBarPanelView(
                        onClose: {}, onDetailSelectionChanged: { _ in }, settings: FakeSettings(enabledNodes: []),
                        telemetrySampler: telemetry))
                await panel?.settle()
                #expect(telemetry.samplesOnMainThread.count == 1)

                try await Self.waitUntil { telemetry.samplesOnMainThread.count >= 2 }
                let refreshed = ContinuousClock.now - opened
                #expect(telemetry.samplesOnMainThread.count == 2)
                #expect(refreshed >= .milliseconds(1_950), "the panel refreshed \(refreshed) after it opened")

                // The hosting view goes with the last reference to it, as the status item's panel lets its view go.
                panel?.close()
                panel = nil
                try await Task.sleep(for: .milliseconds(2_300))
                #expect(telemetry.samplesOnMainThread.count == 2, "a closed panel sampled telemetry")
            }
        }

        /// A Trash the panel cannot read, as macOS keeps it from an app without Full Disk Access, is left out of the
        /// Storage detail: never "Used: 0.00 GB".
        @Test func anUnreadableTrashIsLeftOut() async throws {
            try await preservingDefaults {
                try await Self.waitUntil { !MenuBarPanelView.isMeasuringTrash }
                #expect(!MenuBarPanelView.isMeasuringTrash, "an earlier test left a walk of the Trash running")
                let model = MenuBarTelemetryModel()
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: {}, settings: FakeSettings(enabledNodes: [], trashSizeBytes: nil),
                        telemetrySampler: FakeTelemetry(sample: MenuBarFixtures.sample),
                        actions: PanelActionLog().actions, telemetry: model, initialDetail: .storage))
                defer { panel.close() }
                try await Self.waitUntil { model.trashUnreadable }
                #expect(model.trashUnreadable)
                #expect(model.trashUsedGB == nil)
            }
        }

        /// The size the walk of the Trash finds shows in the Storage detail, in its text and its bar.
        @Test func theStorageDetailShowsTheTrashsSize() async throws {
            try await preservingDefaults {
                try await Self.waitUntil { !MenuBarPanelView.isMeasuringTrash }
                #expect(!MenuBarPanelView.isMeasuringTrash, "an earlier test left a walk of the Trash running")
                var drawn: [Data] = []
                for bytes: Int64 in [0, 2_500_000_000] {
                    let panel = HostedView(
                        MenuBarPanelView(
                            onClose: {}, onDetailSelectionChanged: { _ in },
                            settings: FakeSettings(enabledNodes: [], trashSizeBytes: bytes),
                            telemetrySampler: FakeTelemetry(sample: MenuBarFixtures.sample), initialDetail: .storage))
                    try await Self.waitUntil { !MenuBarPanelView.isMeasuringTrash }
                    drawn.append(try await panel.settledPixels())
                    panel.close()
                }
                #expect(drawn[0] != drawn[1], "the Trash's size did not reach the Storage detail")
            }
        }

        /// A click where the Network detail's Test speed button was takes no sample: the panel has no speed test, and
        /// its speeds come with each refresh (ADR-CLARIFY-2026-10-30-001).
        @Test func aClickWhereTestSpeedWasTakesNoSample() async throws {
            try await preservingDefaults {
                let telemetry = FakeTelemetry(sample: MenuBarFixtures.sample)
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: {}, onDetailSelectionChanged: { _ in }, settings: FakeSettings(enabledNodes: []),
                        telemetrySampler: telemetry, initialDetail: .network, refreshInterval: 3_600))
                defer { panel.close() }
                await panel.settle()
                let opening = telemetry.samplesOnMainThread.count

                panel.click(at: MenuBarFixtures.formerSpeedTestButton)
                var waits = 0
                while telemetry.samplesOnMainThread.count == opening && waits < 100 {
                    waits += 1
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(opening == 1)
                #expect(telemetry.samplesOnMainThread.count == opening)
            }
        }

        /// The consumers' icons come from a cache that lives with the panel: one fetch per app, however often the rows
        /// are refreshed.
        @Test func eachConsumerIconIsFetchedOncePerApp() async throws {
            try await preservingDefaults {
                var fetched: [String] = []
                let icons = FileIconCache(fetch: { path in
                    fetched.append(path)
                    return NSImage(size: NSSize(width: 20, height: 20))
                })
                let telemetry = FakeTelemetry(sample: MenuBarFixtures.sample)
                let panel = HostedView(
                    MenuBarPanelView(
                        settings: FakeSettings(enabledNodes: []), telemetrySampler: telemetry, initialDetail: .cpu,
                        consumerIcons: icons))
                defer { panel.close() }
                await panel.settle()
                #expect(fetched == [MenuBarFixtures.consumerPath])

                try await Self.waitUntil { telemetry.samplesOnMainThread.count >= 2 }
                _ = try await panel.settledPixels()
                #expect(fetched == [MenuBarFixtures.consumerPath])
            }
        }
    }
}

extension HostedViewTests {
    /// What the panel's buttons do outside it, recorded instead of done. The rows are processes that do not exist.
    @Suite("Menu bar panel actions")
    @MainActor
    struct MenuBarPanelActionTests {
        /// Screen Cleaning Mode and Menu Settings close the panel, then open their window.
        @Test func theFooterClosesThePanelBeforeItOpensAWindow() async throws {
            try await preservingDefaults {
                let log = PanelActionLog()
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: { log.calls.append("close") }, onDetailSelectionChanged: { _ in },
                        settings: FakeSettings(enabledNodes: []), actions: log.actions))
                defer { panel.close() }
                await panel.settle()

                panel.click(at: MenuBarFixtures.menuSettingsButton)
                try await panel.wait { log.calls.count >= 2 }
                #expect(log.calls == ["close", "showMenuSettings"])

                log.calls.removeAll()
                panel.click(at: MenuBarFixtures.screenCleaningButton)
                try await panel.wait { log.calls.count >= 2 }
                #expect(log.calls == ["close", "showScreenCleaningMode"])
            }
        }

        /// Macintosh HD's and Memory's Open buttons close the panel, then open the main window's Cleanup and
        /// Performance; neither changes a number the panel shows (ADR-CLARIFY-2026-10-29-004).
        @Test func theCardsOpenButtonsOpenTheScreenThatDoesTheWork() async throws {
            try await preservingDefaults {
                let log = PanelActionLog()
                let shown = MenuBarTelemetryModel()
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: { log.calls.append("close") },
                        settings: FakeSettings(enabledNodes: [], diskSpace: (150_000_000_000, 500_000_000_000)),
                        telemetrySampler: FakeTelemetry(sample: MenuBarFixtures.sample), actions: log.actions,
                        telemetry: shown))
                defer { panel.close() }
                _ = try await panel.settledPixels()
                let available = shown.availableStorageGB
                let pressure = shown.memoryPressure

                panel.click(at: MenuBarFixtures.storageOpenButton)
                try await panel.wait { log.calls.count >= 2 }
                #expect(log.calls == ["close", "showSection Junk Sweep"])

                log.calls.removeAll()
                panel.click(at: MenuBarFixtures.memoryOpenButton)
                try await panel.wait { log.calls.count >= 2 }
                #expect(log.calls == ["close", "showSection Upkeep"])
                #expect(shown.availableStorageGB == available)
                #expect(shown.memoryPressure == pressure)
            }
        }

        /// The Protection card closes the panel, then opens Protection, where the scans run.
        @Test func theProtectionCardOpensProtection() async throws {
            try await preservingDefaults {
                let log = PanelActionLog()
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: { log.calls.append("close") }, onDetailSelectionChanged: { _ in },
                        settings: FakeSettings(enabledNodes: []),
                        telemetrySampler: FakeTelemetry(sample: MenuBarFixtures.sample), actions: log.actions))
                defer { panel.close() }
                _ = try await panel.settledPixels()

                panel.click(at: MenuBarFixtures.protectionCard)
                try await panel.wait { log.calls.count >= 2 }
                #expect(log.calls == ["close", "showSection Security"])
            }
        }

        /// The Memory detail's Open Performance, the Storage detail's Open Checkup and its Open Trash close the
        /// panel, then open Performance, Checkup and the Trash in Finder.
        @Test func theDetailsOpenButtonsOpenPerformanceAndTheTrash() async throws {
            try await preservingDefaults {
                let log = PanelActionLog()
                for (detail, button, call) in [
                    (
                        MenuBarPanelView.DetailSection.memory, MenuBarFixtures.memoryDetailOpenButton,
                        "showSection Upkeep"
                    ),
                    (.storage, MenuBarFixtures.checkupOpenButton, "showSection Checkup"),
                    (.storage, MenuBarFixtures.trashOpenButton, "openTrash"),
                ] {
                    log.calls.removeAll()
                    let panel = HostedView(
                        MenuBarPanelView(
                            onClose: { log.calls.append("close") }, onDetailSelectionChanged: { _ in },
                            settings: FakeSettings(enabledNodes: []),
                            telemetrySampler: FakeTelemetry(sample: MenuBarFixtures.sample), initialDetail: detail,
                            actions: log.actions))
                    _ = try await panel.settledPixels()
                    panel.click(at: button)
                    try await panel.wait { log.calls.count >= 2 }
                    #expect(log.calls == ["close", call], "\(detail)")
                    panel.close()
                }
            }
        }

        /// Quit asks the row's app to quit and takes the row away, so the next row moves up under the pointer. The CPU
        /// detail lists the processes by the CPU they used, B first. The panel does not refresh during the test: the
        /// fake's next sample still lists B, and on GitHub's runner, where the test took 3.2 s, the refresh at 2 s
        /// brought B back under the second click.
        @Test func quitAsksTheRowsAppToQuitAndTakesTheRowAway() async throws {
            try await preservingDefaults {
                let log = PanelActionLog()
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: { log.calls.append("close") }, onDetailSelectionChanged: { _ in },
                        settings: FakeSettings(enabledNodes: []),
                        telemetrySampler: FakeTelemetry(sample: MenuBarFixtures.sample), initialDetail: .cpu,
                        actions: log.actions, refreshInterval: 3_600))
                defer { panel.close() }
                _ = try await panel.settledPixels()

                panel.click(at: MenuBarFixtures.firstQuitButton)
                try await panel.wait { !log.calls.isEmpty }
                _ = try await panel.settledPixels()
                panel.click(at: MenuBarFixtures.firstQuitButton)
                try await panel.wait { log.calls.count >= 2 }
                #expect(log.calls == ["quit 999902", "quit 999903"])
            }
        }

        /// A row whose process ID is not above zero is no process: Quit takes the row away without asking anything to
        /// quit. As above, no refresh brings the row back before the second click.
        @Test func quitAsksNothingToQuitForARowWithNoProcess() async throws {
            try await preservingDefaults {
                let log = PanelActionLog()
                let consumers = [
                    TelemetryProcessConsumer(
                        id: -1, name: "None", bundlePath: MenuBarFixtures.consumerPath, memoryMB: 1, cpuPercent: 2),
                    TelemetryProcessConsumer(
                        id: 999_904, name: "D", bundlePath: MenuBarFixtures.consumerPath, memoryMB: 1, cpuPercent: 1),
                ]
                let sample = SystemTelemetry(
                    cpuUsagePercent: 10, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1, diskTotalBytes: 2,
                    batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: 0, uploadSpeedKBps: 0,
                    topMemoryConsumers: consumers, topCPUConsumers: consumers)
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: { log.calls.append("close") }, onDetailSelectionChanged: { _ in },
                        settings: FakeSettings(enabledNodes: []), telemetrySampler: FakeTelemetry(sample: sample),
                        initialDetail: .cpu, actions: log.actions, refreshInterval: 3_600))
                defer { panel.close() }
                _ = try await panel.settledPixels()

                panel.click(at: MenuBarFixtures.firstQuitButton)
                _ = try await panel.settledPixels()
                #expect(log.calls.isEmpty)
                panel.click(at: MenuBarFixtures.firstQuitButton)
                try await panel.wait { !log.calls.isEmpty }
                #expect(log.calls == ["quit 999904"])
            }
        }

        /// A process that is no app, such as a daemon, has no Quit: Clarify cannot ask it to quit, so its row stays.
        @Test func aProcessThatIsNoAppHasNoQuit() async throws {
            try await preservingDefaults {
                let log = PanelActionLog()
                let consumers = [
                    TelemetryProcessConsumer(
                        id: 999_905, name: "daemon", bundlePath: "/usr/libexec/daemon", memoryMB: 1, cpuPercent: 9,
                        isApp: false),
                    TelemetryProcessConsumer(
                        id: 999_906, name: "E", bundlePath: MenuBarFixtures.consumerPath, memoryMB: 1, cpuPercent: 1),
                ]
                let model = MenuBarTelemetryModel()
                let panel = HostedView(
                    MenuBarPanelView(
                        onClose: { log.calls.append("close") }, settings: FakeSettings(enabledNodes: []),
                        telemetrySampler: FakeTelemetry(
                            sample: SystemTelemetry(
                                cpuUsagePercent: 10, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1,
                                diskTotalBytes: 2, batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: 0,
                                uploadSpeedKBps: 0, topMemoryConsumers: consumers, topCPUConsumers: consumers)),
                        actions: log.actions, telemetry: model, initialDetail: .cpu))
                defer { panel.close() }
                _ = try await panel.settledPixels()

                panel.click(at: MenuBarFixtures.firstQuitButton)
                _ = try await panel.settledPixels()
                #expect(log.calls.isEmpty)
                #expect(model.cpuConsumers.map(\.pid) == [999_905, 999_906])
            }
        }
    }

    /// Before it appears, the status item asks for a place in the menu bar's always-visible right part, and to show.
    @Suite("Menu bar status item")
    @MainActor
    struct MenuBarStatusItemTests {
        @Test func theStatusItemAsksToStayVisible() async throws {
            try await preservingDefaults {
                let defaults = UserDefaults.standard
                StatusBarMenuController.keepStatusItemVisible(in: defaults)

                #expect(defaults.object(forKey: "NSStatusItem Preferred Position Item-0") as? Double == 225)
                #expect(defaults.object(forKey: "NSStatusItem Visible Item-0") as? Bool == true)
            }
        }
    }
}

/// What the panel's buttons did outside it, in order.
@MainActor
private final class PanelActionLog {
    var calls: [String] = []

    var actions: MenuBarPanelActions {
        MenuBarPanelActions(
            showMainWindow: { self.calls.append("showMainWindow") },
            showScreenCleaningMode: { self.calls.append("showScreenCleaningMode") },
            showMenuSettings: { self.calls.append("showMenuSettings") },
            quitProcess: { self.calls.append("quit \($0)") },
            showSection: { self.calls.append("showSection \($0.rawValue)") },
            openTrash: { self.calls.append("openTrash") })
    }
}
