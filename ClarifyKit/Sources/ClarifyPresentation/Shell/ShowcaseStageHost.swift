import AppKit
import ClarifyDomain
import SwiftUI

@MainActor
package enum ShowcaseViewPose {
    package struct QuickToolsState: Sendable {
        package let favorites: Set<String>
        package let searchText: String

        package init(favorites: Set<String>, searchText: String) {
            self.favorites = favorites
            self.searchText = searchText
        }
    }

    package static let quickToolsShowcaseNotification = Notification.Name(
        "com.lucasvu-labs.clarify.showcase.quickToolsState"
    )
    package static let liveMonitorShowcaseNotification = Notification.Name(
        "com.lucasvu-labs.clarify.showcase.liveMonitorRec"
    )

    package static func step(
        in rootView: NSView,
        time: Double,
        tilt: CGPoint,
        progressOverride: CGFloat? = nil
    ) {
        walk(view: rootView, time: time, tilt: tilt, progressOverride: progressOverride)
    }

    private static func walk(
        view: NSView,
        time: Double,
        tilt: CGPoint,
        progressOverride: CGFloat?
    ) {
        if let bg = view as? LiveBackgroundNSView {
            bg.setShowcaseTime(time)
        } else if let turntable = view as? Hero3DTurntableNSView {
            turntable.setShowcaseTime(time, tilt: tilt)
        } else if let aurora = view as? AuroraGlowNSView {
            aurora.setShowcaseTime(time)
        } else if let orb = view as? NativeOrbNSView {
            if let progressOverride, case .scanning = orb.mode {
                orb.setShowcaseDisplayedProgress(progressOverride)
            }
        } else if let wave = view as? MacStatusWaveNSView {
            wave.setShowcaseTime(time)
        }
        for child in view.subviews {
            walk(view: child, time: time, tilt: tilt, progressOverride: progressOverride)
        }
    }

    @discardableResult
    package static func triggerActiveScan(in rootView: NSView) -> Bool {
        var matched: UbiquitousAnchorNSView?
        findActiveAnchor(in: rootView, result: &matched)
        guard let anchor = matched else { return false }
        anchor.action?()
        return true
    }

    private static func findActiveAnchor(in view: NSView, result: inout UbiquitousAnchorNSView?) {
        if let anchor = view as? UbiquitousAnchorNSView, anchor.isScreenActive, !anchor.isHidden {
            result = anchor
        }
        for child in view.subviews {
            findActiveAnchor(in: child, result: &result)
        }
    }

    package static func selectSection(_ section: NavigationSection) {
        MainShellView.requestSection(section)
    }

    package static func setQuickToolsState(favorites: Set<String>, searchText: String) {
        NotificationCenter.default.post(
            name: quickToolsShowcaseNotification,
            object: QuickToolsState(favorites: favorites, searchText: searchText)
        )
    }

    package static func setLiveMonitorRecommendationIndex(_ index: Int) {
        NotificationCenter.default.post(name: liveMonitorShowcaseNotification, object: index)
    }
}

/// Hosts a single active Clarify module screen inside the exact `MainShellView` chrome (`LiveBackgroundView`,
/// `252pt` / `84pt` sidebar, vertical separator, and macOS traffic lights) so offscreen `cacheDisplay` rasterizes
/// only the visible module rather than 9 hidden background screens.
package struct ShowcaseShellStage: View {
    private let section: NavigationSection
    private let dependencies: ClarifyDependencies
    @State private var inResults: Bool = false
    @State private var checkupProgress: Double? = nil

    package init(section: NavigationSection, dependencies: ClarifyDependencies) {
        self.section = section
        self.dependencies = dependencies
    }

    package var body: some View {
        ShowcaseWindowStage {
            ZStack {
                LiveBackgroundView(theme: section.theme)
                    .ignoresSafeArea()

                HStack(spacing: 0) {
                    sidebarColumn
                        .frame(width: inResults ? 84 : 252)

                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.clear,
                                    Color.white.opacity(0.13),
                                    Color.white.opacity(0.13),
                                    Color.clear,
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(width: 1)
                        .padding(.vertical, 36)

                    activeModuleContent
                        .environment(\.isScreenActive, true)
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .screenAlignmentGuides()
                }
                .ignoresSafeArea(.container, edges: .top)
            }
            .preferredColorScheme(.dark)
            .onAppear {
                UbiquitousWindowCoordinator.shared.setActiveTheme(
                    section.theme,
                    isHidden: section.hidesScanOrb(inResults: inResults)
                )
            }
        }
    }

    @ViewBuilder
    private var activeModuleContent: some View {
        switch section {
        case .checkup:
            CheckupScreen(orchestrator: dependencies.makeCheckup()) { results, progress in
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    checkupProgress = progress
                    setResults(results)
                }
            }
        case .junkSweep:
            JunkSweepScreen(engine: dependencies.makeJunkScanner()) { results in
                setResults(results)
            }
        case .security:
            SecurityScreen(
                scanner: dependencies.makePersistenceScanner(),
                fileSystem: dependencies.fileSystem,
                appQuitter: dependencies.appQuitter
            ) { results in
                setResults(results)
            }
        case .upkeep:
            UpkeepScreen(
                engine: dependencies.makePerformanceMaintainer(),
                helperClient: dependencies.makePrivilegedRunner(),
                appQuitter: dependencies.appQuitter
            ) { results in
                setResults(results)
            }
        case .apps:
            AppsScreen(
                engine: dependencies.makeApplicationsManager(),
                appQuitter: dependencies.appQuitter,
                settings: dependencies.settings
            ) { results in
                setResults(results)
            }
        case .fileReview:
            FileReviewScreen(engine: dependencies.makeFileReviewScanner()) { results in
                setResults(results)
            }
        case .storageMap:
            StorageMapScreen(engine: dependencies.makeStorageMapScanner()) { results in
                setResults(results)
            }
        case .cloudFiles:
            CloudFilesScreen(cloudFiles: dependencies.cloudFiles)
        case .quickTools:
            QuickToolsScreen { _ in }
        case .liveMonitor:
            LiveMonitorScreen(service: dependencies.makeTelemetry()) { _ in }
        }
    }

    private func setResults(_ next: Bool) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            inResults = next
            UbiquitousWindowCoordinator.shared.setActiveTheme(
                section.theme,
                isHidden: section.hidesScanOrb(inResults: next)
            )
        }
    }

    private var sidebarColumn: some View {
        VStack(alignment: inResults ? .center : .leading, spacing: 0) {
            VStack(alignment: inResults ? .center : .leading, spacing: inResults ? 8 : 4) {
                ForEach(NavigationSection.topSections) { item in
                    sidebarRow(for: item)
                }
            }
            .padding(.horizontal, inResults ? 18 : 12.5)
            .padding(.top, 52.5)

            Spacer()

            VStack(alignment: inResults ? .center : .leading, spacing: inResults ? 8 : 4) {
                ForEach(NavigationSection.bottomSections) { item in
                    sidebarRow(for: item)
                }
            }
            .padding(.horizontal, inResults ? 18 : 12.5)
            .padding(.bottom, 18)
        }
    }

    private func sidebarRow(for item: NavigationSection) -> some View {
        let isSelected = item == section
        return HStack(spacing: inResults ? 0 : 12) {
            ZStack(alignment: .topLeading) {
                Image(systemName: item.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isSelected ? item.theme.primaryAccent : Palette.white75)
                    .frame(width: 24, height: 24)

                if item == .checkup, let prog = checkupProgress {
                    Circle()
                        .trim(from: 0, to: min(max(prog, 0.08), 1.0))
                        .stroke(Color.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 12, height: 12)
                        .offset(x: 20, y: -8)
                } else if isSelected && inResults {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.32))
                            .frame(width: 12, height: 12)
                        Circle()
                            .fill(Color.white)
                            .frame(width: 6, height: 6)
                    }
                    .offset(x: 19, y: -4)
                }

                if item == .quickTools && !inResults {
                    Text("New")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [item.theme.primaryAccent, item.theme.secondaryAccent],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                        )
                        .fixedSize()
                        .offset(x: -11, y: -8)
                }
            }
            .frame(width: 24, height: 24)

            if !inResults {
                Text(item.rawValue.translated)
                    .font(.system(size: 14.0, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? .white : Color.white.opacity(0.92))
                    .lineLimit(1)
                Spacer()
            }
        }
        .padding(.leading, inResults ? 10 : 16)
        .padding(.trailing, inResults ? 10 : 14)
        .frame(width: inResults ? 44 : nil, height: inResults ? 44 : 41)
        .background(
            Group {
                if isSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.20),
                                    Color.white.opacity(0.09),
                                    Color.white.opacity(0.12),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.30), lineWidth: 1.0)
                        )
                }
            }
        )
    }
}

/// Wraps content in an authentic borderless macOS window frame with standard traffic-light controls positioned in the
/// 52.5pt top-left titlebar region.
package struct ShowcaseWindowStage<Content: View>: View {
    private let content: Content

    package init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    package var body: some View {
        ZStack(alignment: .topLeading) {
            content

            HStack(spacing: 8) {
                trafficDot(hex: 0xFF5F57)
                trafficDot(hex: 0xFEBC2E)
                trafficDot(hex: 0x28C840)
            }
            .padding(.leading, 20)
            .padding(.top, 18)
            .allowsHitTesting(false)
        }
        .overlay(
            Rectangle()
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private func trafficDot(hex: UInt32) -> some View {
        Circle()
            .fill(Palette.hex(hex))
            .frame(width: 12, height: 12)
            .overlay(
                Circle()
                    .strokeBorder(Color.black.opacity(0.18), lineWidth: 0.6)
            )
    }
}

/// Hosts `MenuBarPanelView` underneath a native macOS status bar strip on a `1280x720` optical backdrop for the
/// `menu-bar-companion` showcase video.
@MainActor
package enum ShowcaseMenuBarStage {
    package final class Driver {
        let telemetryModel = MenuBarTelemetryModel()
        /// What the panel samples: the sample the driver showed last, so the panel's own refresh writes nothing new.
        let echo: EchoSampler

        /// `history` holds at least one sample; its last one is what the panel reads until the first `push`.
        package init(history: [SystemTelemetry], initial: SystemTelemetry) {
            echo = EchoSampler(initial: history.last ?? initial)
            for sample in history {
                telemetryModel.show(sample)
            }
        }

        package func push(_ sample: SystemTelemetry) {
            echo.set(sample)
            telemetryModel.show(sample)
        }
    }

    /// Hands the panel back the driver's latest sample. The panel samples once when it appears and then on its own
    /// 2-second timer; with this sampler both write the sample already shown, so the clip no longer depends on how
    /// fast the host Mac renders it.
    final class EchoSampler: TelemetrySampling, @unchecked Sendable {
        private let lock = NSLock()
        private var latest: SystemTelemetry

        init(initial: SystemTelemetry) {
            latest = initial
        }

        func set(_ sample: SystemTelemetry) {
            lock.withLock { latest = sample }
        }

        func sampleCurrentTelemetry() -> SystemTelemetry {
            lock.withLock { latest }
        }

        func sample() async -> SystemTelemetry {
            sampleCurrentTelemetry()
        }
    }

    /// 9:41 in the run's language: "9:41 AM" in English, "09:41" in Vietnamese.
    package static var showcaseClockText: String {
        showcaseClockText(language: Bundle.main.preferredLocalizations.first ?? "en")
    }

    package static func showcaseClockText(language: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: language)
        formatter.setLocalizedDateFormatFromTemplate("jmm")
        var parts = DateComponents()
        parts.year = 2026
        parts.month = 1
        parts.day = 1
        parts.hour = 9
        parts.minute = 41
        let date = Calendar(identifier: .gregorian).date(from: parts) ?? Date(timeIntervalSince1970: 0)
        return formatter.string(from: date)
    }

    package static func makeView(
        detailSection: Int,
        driver: Driver,
        settings: any SettingsRepository
    ) -> AnyView {
        let resolvedDetail: MenuBarPanelView.DetailSection? =
            switch detailSection {
            case 1: .memory
            case 2: .cpu
            default: nil
            }
        let inertActions = MenuBarPanelActions(
            showMainWindow: {},
            showScreenCleaningMode: {},
            showMenuSettings: {},
            quitProcess: { _ in },
            showSection: { _ in },
            openTrash: {}
        )
        let glyph = IconCatalog.menuGlyphImage(size: 16)
        glyph.isTemplate = true

        let scale: CGFloat = 0.91
        let rawPanelWidth =
            resolvedDetail != nil
            ? MenuBarPanelMetrics.expandedWidth
            : MenuBarPanelMetrics.collapsedWidth

        return AnyView(
            ZStack(alignment: .topTrailing) {
                LiveBackgroundView(theme: .quickTools)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    HStack(spacing: 16) {
                        // The companion opens over whichever app is in front, so the stage draws no app's menus:
                        // Clarify's own menu is Action, never the Scan menu an earlier stage showed.
                        Image(systemName: "apple.logo")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)

                        Spacer()

                        HStack(spacing: 12) {
                            // Clarify's status item is an icon only; an open panel highlights it as macOS does.
                            Image(nsImage: glyph)
                                .renderingMode(.template)
                                .foregroundColor(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(Color.white.opacity(0.22))
                                )

                            Image(systemName: "wifi")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.90))
                            Image(systemName: "battery.100percent")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.90))
                            Text(verbatim: showcaseClockText)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.white.opacity(0.92))
                        }
                    }
                    .padding(.horizontal, 20)
                    .frame(height: 30)
                    .background(Color.black.opacity(0.38))
                    .overlay(
                        Rectangle()
                            .fill(Color.white.opacity(0.12))
                            .frame(height: 0.8),
                        alignment: .bottom
                    )

                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        MenuBarPanelView(
                            onClose: {},
                            settings: settings,
                            telemetrySampler: driver.echo,
                            actions: inertActions,
                            telemetry: driver.telemetryModel,
                            initialDetail: resolvedDetail
                        )
                        .id(detailSection)
                        .scaleEffect(scale, anchor: .topLeading)
                        .frame(
                            width: rawPanelWidth * scale,
                            height: MenuBarPanelMetrics.height * scale,
                            alignment: .topLeading
                        )
                        .padding(.trailing, 18)
                        .padding(.top, 8)
                    }

                    Spacer(minLength: 0)
                }
                .frame(width: 1280, height: 720, alignment: .top)
            }
            .frame(width: 1280, height: 720)
            .preferredColorScheme(.dark)
        )
    }
}
