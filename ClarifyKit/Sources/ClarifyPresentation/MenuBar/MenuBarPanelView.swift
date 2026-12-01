import AppKit
import ClarifyDomain
import Combine
import SwiftUI

// The panel's parts are views nested in it, in MenuBarPanelView+*.swift. Each reads the numbers it shows from the
// panel's telemetry model, so a refresh redraws only the parts whose numbers changed, and gets the panel's actions as
// closures; the panel keeps its own state.

// MARK: - Menu Bar Dual-Panel UI

struct MenuBarPanelView: View {
    enum DetailSection: Equatable {
        case storage
        case memory
        case battery
        case cpu
        case network
    }

    struct ConsumerProcess: Identifiable, Equatable {
        let pid: Int32
        let name: String
        let bundlePath: String
        /// The share of one CPU core the process used since the last sample, nil when it was not measured.
        var cpuPercent: Double?
        var memoryMB: Double
        /// Whether the process is an app, which Quit can ask to quit.
        var isApp: Bool

        /// The process, so a row stays the same row from one refresh to the next.
        var id: Int32 { pid }
    }

    let onClose: () -> Void
    let onDetailSelectionChanged: (Bool) -> Void
    let settings: any SettingsRepository
    var telemetrySampler: (any TelemetrySampling)? = nil
    /// What the buttons do outside the panel: open Clarify's windows and quit apps.
    let actions: MenuBarPanelActions

    @State private var selectedDetail: DetailSection?
    /// The numbers the panel shows, one model per panel.
    @State private var telemetry = MenuBarTelemetryModel()
    @State private var consumerIcons = FileIconCache()

    /// Whether a walk of the Trash is running. Shared by every panel view: a panel opened again while the last one's
    /// walk still runs waits for it instead of starting another.
    private(set) static var isMeasuringTrash = false

    private let telemetryTimer: Publishers.Autoconnect<Timer.TimerPublisher>

    /// `initialDetail` opens the panel on a detail, as the tests do; the status item always opens it on none. The panel
    /// refreshes its numbers every `refreshInterval` seconds, 2 but in the tests that keep it from refreshing.
    init(
        onClose: @escaping () -> Void,
        onDetailSelectionChanged: @escaping (Bool) -> Void,
        settings: any SettingsRepository,
        telemetrySampler: (any TelemetrySampling)? = nil,
        initialDetail: DetailSection? = nil,
        actions: MenuBarPanelActions = .live,
        refreshInterval: TimeInterval = 2.0
    ) {
        self.onClose = onClose
        self.onDetailSelectionChanged = onDetailSelectionChanged
        self.settings = settings
        self.telemetrySampler = telemetrySampler
        self.actions = actions
        telemetryTimer = Timer.publish(every: refreshInterval, on: .main, in: .common).autoconnect()
        _selectedDetail = State(initialValue: initialDetail)
    }

    /// A panel that fetches the icons of its consumers through `consumerIcons`, for the tests.
    init(
        settings: any SettingsRepository, telemetrySampler: any TelemetrySampling, initialDetail: DetailSection?,
        consumerIcons: FileIconCache
    ) {
        self.init(
            onClose: {}, onDetailSelectionChanged: { _ in }, settings: settings, telemetrySampler: telemetrySampler,
            initialDetail: initialDetail)
        _consumerIcons = State(initialValue: consumerIcons)
    }

    /// A panel that writes its numbers into `telemetry`, so the tests can read them.
    init(
        onClose: @escaping () -> Void, settings: any SettingsRepository, telemetrySampler: any TelemetrySampling,
        actions: MenuBarPanelActions, telemetry: MenuBarTelemetryModel, initialDetail: DetailSection? = nil
    ) {
        self.init(
            onClose: onClose, onDetailSelectionChanged: { _ in }, settings: settings,
            telemetrySampler: telemetrySampler,
            initialDetail: initialDetail, actions: actions)
        _telemetry = State(initialValue: telemetry)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // Left Secondary Detail Panel (448 x 692)
            if let detail = selectedDetail {
                leftDetailPanel(for: detail)
                    .frame(
                        width: MenuBarPanelMetrics.detailPanelSize.width,
                        height: MenuBarPanelMetrics.detailPanelSize.height
                    )
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            }

            // Right Main Menu Bar Panel (416 x 538) — anchored right below the macOS Status Item
            rightMainHealthPanel
                .frame(width: MenuBarPanelMetrics.mainPanelSize.width, height: MenuBarPanelMetrics.mainPanelSize.height)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(
            width: selectedDetail != nil ? MenuBarPanelMetrics.expandedWidth : MenuBarPanelMetrics.collapsedWidth,
            height: MenuBarPanelMetrics.height, alignment: .topTrailing
        )
        .preferredColorScheme(.dark)
        .onAppear {
            refreshLiveTelemetry(samplingAtOnce: true)
        }
        .onReceive(telemetryTimer) { _ in
            refreshLiveTelemetry()
        }
    }

    // MARK: - Right Main Panel

    private var rightMainHealthPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HeaderView(telemetry: telemetry)

            // Full-width card: Security, which opens Clarify's Security
            SecurityCardView(open: { openSection(.security) })

            // Row 1: Macintosh HD + Memory
            HStack(spacing: 10) {
                StorageCardView(
                    telemetry: telemetry, isSelected: selectedDetail == .storage,
                    toggleDetail: { toggleDetail(.storage) }, openJunkSweep: { openSection(.junkSweep) })
                MemoryCardView(
                    telemetry: telemetry, isSelected: selectedDetail == .memory,
                    toggleDetail: { toggleDetail(.memory) },
                    openUpkeep: { openSection(.upkeep) })
            }

            // Row 2: Battery, on a Mac that has one, + CPU
            HStack(spacing: 10) {
                if !telemetry.hasSample || telemetry.batteryPercent != nil {
                    BatteryCardView(
                        telemetry: telemetry, isSelected: selectedDetail == .battery,
                        toggleDetail: { toggleDetail(.battery) })
                }
                CPUCardView(
                    telemetry: telemetry, isSelected: selectedDetail == .cpu, toggleDetail: { toggleDetail(.cpu) })
            }

            // Row 3: the network
            NetworkCardView(
                telemetry: telemetry, isSelected: selectedDetail == .network, toggleDetail: { toggleDetail(.network) })

            Spacer(minLength: 2)

            FooterBarView(onClose: onClose, actions: actions, openMainClarifyWindow: openMainClarifyWindow)
        }
        .padding(16)
        .background(Self.menuPanelWindowBackground)
    }

    // MARK: - Left Secondary Detail Panels (448 x 692)

    @ViewBuilder
    private func leftDetailPanel(for section: DetailSection) -> some View {
        switch section {
        case .storage:
            StorageDetailView(
                telemetry: telemetry, openCheckup: { openSection(.checkup) }, openTrash: openTrash)
        case .battery:
            BatteryDetailView(telemetry: telemetry)
        case .memory:
            MemoryDetailView(
                telemetry: telemetry, consumerIcons: consumerIcons, openUpkeep: { openSection(.upkeep) },
                quit: quit)
        case .cpu:
            CPUDetailView(telemetry: telemetry, consumerIcons: consumerIcons, quit: quit)
        case .network:
            NetworkDetailView(telemetry: telemetry)
        }
    }

    private func toggleDetail(_ section: DetailSection) {
        let nextDetail: DetailSection? = (selectedDetail == section) ? nil : section
        onDetailSelectionChanged(nextDetail != nil)
        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
            selectedDetail = nextDetail
        }
        if nextDetail == .storage {
            refreshLiveTelemetry()
        }
        SoundPlayer.play(.toggle)
    }

    private func openMainClarifyWindow() {
        onClose()
        NSApp.activate(ignoringOtherApps: true)
        actions.showMainWindow()
    }

    /// Closes the panel, then shows Clarify's main window on `section`, the screen that does what the button says.
    private func openSection(_ section: NavigationSection) {
        onClose()
        actions.showSection(section)
    }

    /// Closes the panel, then opens the Trash in Finder: Clarify never empties it (ADR-CLARIFY-2026-10-29-004).
    private func openTrash() {
        onClose()
        actions.openTrash()
    }

    /// Asks `proc`'s app to quit, unless it is no app, no process or Clarify itself, and takes its row away whether or
    /// not the app quits.
    private func quit(_ proc: ConsumerProcess) {
        if proc.isApp, proc.pid > 0, proc.pid != ProcessInfo.processInfo.processIdentifier {
            actions.quitProcess(proc.pid)
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            telemetry.memoryConsumers.removeAll { $0.id == proc.id }
            telemetry.cpuConsumers.removeAll { $0.id == proc.id }
        }
        SoundPlayer.play(.toggle)
    }

    /// Reads the free disk space, starts a walk of the Trash on Storage, and samples the telemetry: at once on the main
    /// thread as the panel opens, so it shows its numbers right away, and off it every other time.
    private func refreshLiveTelemetry(samplingAtOnce: Bool = false) {
        let disk = settings.currentDiskSpace()
        telemetry.availableStorageGB = disk.map { Double($0.freeBytes) / 1_000_000_000.0 }
        telemetry.totalStorageGB = disk.map { Double($0.totalBytes) / 1_000_000_000.0 }

        // A big Trash can take longer to walk than the 2 s between refreshes, and a walk outlives a closed panel: one
        // walk at a time across the app. The task ends on the main actor, where the model it updates lives.
        if selectedDetail == .storage && !Self.isMeasuringTrash {
            Self.isMeasuringTrash = true
            let settingsRef = settings
            let model = telemetry
            Task(priority: .utility) { @MainActor in
                let trashBytes = await Self.measureTrash(settingsRef)
                model.trashUsedGB = trashBytes.map { Double($0) / 1_000_000_000.0 }
                model.trashUnreadable = trashBytes == nil
                Self.isMeasuringTrash = false
            }
        }

        guard let sampler = telemetrySampler else { return }
        if samplingAtOnce {
            telemetry.show(sampler.sampleCurrentTelemetry())
        } else {
            Task {
                telemetry.show(await sampler.sample())
            }
        }
    }

    /// Walks the Trash off the main thread; nil when it cannot be read.
    @concurrent
    nonisolated private static func measureTrash(_ settings: any SettingsRepository) async -> Int64? {
        settings.currentTrashSizeBytes()
    }
}
