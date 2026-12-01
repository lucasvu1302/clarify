import ClarifyDomain
import SwiftUI

// The screen's cards are drawn by extensions in LiveMonitorScreen+*.swift, so its state and helpers are internal
// rather than private (ADR-CLARIFY-2026-10-28-003); nothing outside these files uses them.

/// Clarify "Live Monitor" Dashboard
public struct LiveMonitorScreen: View {
    public let onSelectSection: ((NavigationSection) -> Void)?

    /// The last sample, taken each time the screen is shown; nil before the first, when the disk shows "—".
    @State var telemetry: SystemTelemetry?
    /// Whether `telemetry`'s CPU is a second sample's, measured over the last `cpuSampleGap`.
    @State var cpuIsCurrent = false
    /// How long after its first sample Live Monitor takes the one its CPU comes from.
    package static var cpuSampleGap: Duration = .seconds(1)
    /// How often Live Monitor samples again while it shows.
    package static var refreshInterval: Duration = .seconds(2)
    @State var currentRecIndex: Int = 0
    @State var isExpandedRecommendations: Bool = false
    @AppStorage(InterfacePreferenceKey.showSuggestions) var showSuggestions: Bool = true
    /// Whether the shell shows this screen: it samples the telemetry each time it is shown.
    @Environment(\.isScreenActive) private var isScreenShown

    let service: any TelemetrySampling

    struct RecommendationItem: Identifiable {
        let id = UUID()
        let fallbackSymbol: String
        let title: String
        let subtitle: String
        let actionTitle: String
        let targetSection: NavigationSection?
    }

    let recommendations: [RecommendationItem] = [
        RecommendationItem(
            fallbackSymbol: "paintbrush.fill",
            title: "Wipe your screen",
            subtitle: "A soft, lint-free cloth takes off smudges and dust.",
            actionTitle: "Open Screen Cleaning Mode",
            targetSection: nil
        ),
        RecommendationItem(
            fallbackSymbol: IconCatalog.sectionSymbol(.checkup),
            title: "Scan in one pass",
            subtitle: "Run a Checkup now and then to see what Clarify can clean.",
            actionTitle: "Open Checkup",
            targetSection: .checkup
        ),
        RecommendationItem(
            fallbackSymbol: IconCatalog.sectionSymbol(.junkSweep),
            title: "Sweep junk files",
            subtitle: "Find the junk files that macOS and your apps leave behind.",
            actionTitle: "Open Junk Sweep",
            targetSection: .junkSweep
        ),
        RecommendationItem(
            fallbackSymbol: IconCatalog.sectionSymbol(.security),
            title: "Detect potential threats",
            subtitle: "Check launch items and app signatures for threats.",
            actionTitle: "Open Security",
            targetSection: .security
        ),
        RecommendationItem(
            fallbackSymbol: IconCatalog.sectionSymbol(.upkeep),
            title: "Run regular maintenance",
            subtitle: "Run the maintenance tasks Clarify offers.",
            actionTitle: "Open Upkeep",
            targetSection: .upkeep
        ),
        RecommendationItem(
            fallbackSymbol: IconCatalog.sectionSymbol(.apps),
            title: "Keep your apps up to date",
            subtitle: "See which of your apps have an update.",
            actionTitle: "Open Apps",
            targetSection: .apps
        ),
        RecommendationItem(
            fallbackSymbol: IconCatalog.sectionSymbol(.fileReview),
            title: "Free up disk space",
            subtitle: "Review large files, old downloads and duplicates.",
            actionTitle: "Open File Review",
            targetSection: .fileReview
        ),
        RecommendationItem(
            fallbackSymbol: IconCatalog.sectionSymbol(.storageMap),
            title: "Explore your storage map",
            subtitle: "Open Storage Map to see which folders take the most space.",
            actionTitle: "Open Storage Map",
            targetSection: .storageMap
        ),
        RecommendationItem(
            fallbackSymbol: "trash.square.fill",
            title: "Uninstall apps you no longer need",
            subtitle: "Review your applications and uninstall the ones you don’t need.",
            actionTitle: "Open Apps",
            targetSection: .apps
        ),
    ]

    /// Opens Screen Cleaning Mode's window.
    let openScreenCleaning: () -> Void

    public init(service: any TelemetrySampling, onSelectSection: ((NavigationSection) -> Void)? = nil) {
        self.init(
            service: service, onSelectSection: onSelectSection,
            openScreenCleaning: { SettingsWindowController.shared.showScreenCleaningModeWindow() })
    }

    /// A screen that opens Screen Cleaning Mode through `openScreenCleaning`, for the tests.
    init(
        service: any TelemetrySampling, onSelectSection: ((NavigationSection) -> Void)?,
        openScreenCleaning: @escaping () -> Void
    ) {
        self.service = service
        self.onSelectSection = onSelectSection
        self.openScreenCleaning = openScreenCleaning
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Top Header Row: "Live Monitor"
            HStack(alignment: .firstTextBaseline) {
                Text("Live Monitor")
                    .font(.system(size: 31, weight: .regular))
                    .foregroundColor(.white)

                Spacer()
            }
            .padding(.horizontal, 40)
            .padding(.top, 26)
            .zIndex(0)

            // Main 2-Area Content Grid (Left: Mac Status + Recommendations, Right: 2x2 Statistics Grid)
            HStack(alignment: .top, spacing: 14) {
                // LEFT COLUMN (Width 304pt)
                VStack(alignment: .leading, spacing: 20) {
                    macStatusCard
                    if showSuggestions {
                        recommendationsSection
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Suggestions Hidden")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Color.white.opacity(0.82))
                            Button("Enable in Settings...") {
                                SettingsWindowController.shared.showSettings(initialTab: .general)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Palette.hex(0x4CA6FF))
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.06)))
                    }
                }
                .frame(width: 304)
                .zIndex(20)

                // RIGHT AREA (blurs out when "View All" is expanded!). Clarify keeps no history of what it cleaned or
                // scanned, so the statistics cards that showed one are gone (ADR-CLARIFY-2026-10-29-004).
                ZStack {
                    VStack(spacing: 14) {
                        cloudFilesCTACard
                            .frame(height: 184)

                        Spacer(minLength: 0)
                    }
                    .blur(radius: isExpandedRecommendations ? 10 : 0)
                    .opacity(isExpandedRecommendations ? 0.78 : 1.0)
                    .allowsHitTesting(!isExpandedRecommendations)

                    // Tap anywhere on blurred right grid to collapse "Hide All" back to normal
                    if isExpandedRecommendations {
                        Color.white.opacity(0.001)
                            .onTapGesture {
                                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                                    isExpandedRecommendations = false
                                }
                            }
                    }
                }
                .frame(maxWidth: .infinity)
                .zIndex(30)
            }
            .padding(.horizontal, 40)
            .zIndex(10)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: isScreenShown) {
            // A reader's first sample covers the time since the Mac started: its memory and disk show at once, and
            // the CPU waits for a second sample from the same reader, then each refresh while the screen shows (SH2).
            guard isScreenShown else { return }
            let reader = service
            let first = await reader.sample()
            guard !Task.isCancelled else { return }
            telemetry = first
            cpuIsCurrent = false
            try? await Task.sleep(for: Self.cpuSampleGap)
            while !Task.isCancelled {
                let next = await reader.sample()
                guard !Task.isCancelled else { return }
                telemetry = next
                cpuIsCurrent = true
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ShowcaseViewPose.liveMonitorShowcaseNotification)) {
            note in
            guard ShowcaseLaunchMode.isActive, let recIndex = note.object as? Int, !recommendations.isEmpty else {
                return
            }
            withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                currentRecIndex = max(0, min(recommendations.count - 1, recIndex))
            }
        }
    }
}

// MARK: - 3-Ring Concentric Hardware Telemetry Gauge (CPU · Memory · Startup Disk)

struct MacStatusWaveRingView: View {
    let diameter: CGFloat
    var isCompact: Bool = false
    var cpuFraction: CGFloat? = nil
    var memoryFraction: CGFloat? = nil
    var diskFraction: CGFloat? = nil
    @Environment(\.isScreenActive) private var isScreenActive

    var body: some View {
        let baseRadius = diameter * 0.5

        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.05, green: 0.14, blue: 0.18).opacity(0.65),
                            Color(red: 0.03, green: 0.08, blue: 0.13).opacity(0.85),
                        ],
                        center: .center,
                        startRadius: baseRadius * 0.15,
                        endRadius: baseRadius * 0.94
                    )
                )
                .frame(width: diameter * 0.94, height: diameter * 0.94)

            MacStatusWaveLayerView(
                diameter: diameter,
                isCompact: isCompact,
                cpuFraction: cpuFraction,
                memoryFraction: memoryFraction,
                diskFraction: diskFraction,
                isActive: isScreenActive,
                snapshot: strands(at:)
            )
        }
        .allowsHitTesting(false)
    }

    /// Off-screen SwiftUI rendering of the 3-ring concentric gauge at `t` for snapshot parity.
    @ViewBuilder
    func strands(at t: Double) -> some View {
        let baseRadius = diameter * 0.5
        Canvas { context, size in
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let spec = MacStatusWaveStrands(
                center: center,
                baseRadius: baseRadius,
                time: t,
                isCompact: isCompact,
                cpuFraction: cpuFraction,
                memoryFraction: memoryFraction,
                diskFraction: diskFraction
            )

            let haloPath = MacStatusWaveStrands.circlePath(center: center, radius: diameter * 0.48)
            context.stroke(
                haloPath,
                with: .color(Palette.hex(0x2DD4BF).opacity(spec.pulseOpacity)),
                style: StrokeStyle(lineWidth: isCompact ? 1.2 : 1.8)
            )

            for ring in spec.rings {
                let trackPath = MacStatusWaveStrands.circlePath(center: center, radius: ring.radius)
                context.stroke(
                    trackPath,
                    with: .color(Color.white.opacity(0.11)),
                    style: StrokeStyle(lineWidth: spec.lineWidth)
                )
                if ring.fraction > 0 {
                    var arcPath = Path()
                    arcPath.addArc(
                        center: center,
                        radius: ring.radius,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(-90 + 360 * Double(ring.fraction)),
                        clockwise: false
                    )
                    context.stroke(
                        arcPath,
                        with: .color(ring.color),
                        style: StrokeStyle(lineWidth: spec.lineWidth, lineCap: .round)
                    )
                }
            }
        }
    }
}
