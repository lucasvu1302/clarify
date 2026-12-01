import AppKit
import ClarifyDomain
import SwiftUI

/// Checkup's screen (Intro -> Sequential 5-Card Scanning -> Results 5 Cards + Review Modal -> Complete)
public struct CheckupScreen: View {
    public enum Stage: Equatable {
        case intro
        case scanning
        case results
        case cleaning
        case completed
    }

    public enum PillarKind: String, CaseIterable, Identifiable {
        case junkSweep = "Junk Sweep"
        case security = "Security"
        case upkeep = "Upkeep"
        case apps = "Apps"
        case fileReview = "File Review"

        public var id: String { rawValue }

        public var icon: String {
            switch self {
            case .junkSweep: return IconCatalog.sectionSymbol(.junkSweep)
            case .security: return IconCatalog.sectionSymbol(.security)
            case .upkeep: return IconCatalog.sectionSymbol(.upkeep)
            case .apps: return IconCatalog.sectionSymbol(.apps)
            case .fileReview: return IconCatalog.sectionSymbol(.fileReview)
            }
        }

        /// The part of the scan this card shows.
        public var scanPillar: CheckupPillar {
            switch self {
            case .junkSweep: .junkSweep
            case .security: .security
            case .upkeep: .upkeep
            case .apps: .apps
            case .fileReview: .fileReview
            }
        }

        public var theme: ModuleTheme {
            switch self {
            case .junkSweep: return .junkSweep
            case .security: return .security
            case .upkeep: return .upkeep
            case .apps: return .apps
            case .fileReview: return .fileReview
            }
        }

        public var isTopRow: Bool {
            switch self {
            case .junkSweep, .security, .upkeep: return true
            case .apps, .fileReview: return false
            }
        }

        public var scanningTitle: String {
            switch self {
            case .junkSweep: return "Looking for junk..."
            case .security: return "Looking for threats..."
            case .upkeep: return "Examining your system..."
            case .apps: return "Checking for updates..."
            case .fileReview: return "Analyzing your storage..."
            }
        }

        /// Bright bottom-to-top gradient when this module's card is actively scanning
        public var activeScanGradient: LinearGradient {
            let hexes = activeScanHexes
            return LinearGradient(
                colors: [
                    Palette.hex(hexes.top).opacity(0.82),
                    Palette.hex(hexes.middle).opacity(0.88),
                    Palette.hex(hexes.bottom),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }

        /// The scanning gradient's three Optical Gem colors, from top to bottom.
        private var activeScanHexes: (top: UInt32, middle: UInt32, bottom: UInt32) {
            switch self {
            case .junkSweep: (0x0D3B2E, 0x168A66, 0x22C78E)
            case .security: (0x3A1128, 0x9B1C42, 0xFF4769)
            case .upkeep: (0x4A1D08, 0xB85312, 0xFF8C3B)
            case .apps: (0x151B4D, 0x374FD9, 0x5B7CFA)
            case .fileReview: (0x083D52, 0x0884A6, 0x22C5DB)
            }
        }

        /// The scan progress from which this pillar's card shows as done, even before its metric arrives.
        var doneAt: Double {
            switch self {
            case .junkSweep: 0.25
            case .security: 0.45
            case .upkeep: 0.65
            case .apps: 0.82
            case .fileReview: 0.99
            }
        }

        /// The pillar whose card scans at `progress`: the first of the four before File Review not yet done at it, else
        /// File Review.
        static func scanning(at progress: Double) -> PillarKind {
            [PillarKind.junkSweep, .security, .upkeep, .apps].first { progress < $0.doneAt } ?? .fileReview
        }
    }

    /// The title of the card that is active while Run cleans.
    static let cleaningTitle = "Cleaning junk..."
    /// The scan's first line, until its first step reports.
    static let scanStartText = "Looking for junk and unneeded files."
    /// Run's line while it cleans: it cleans junk, and nothing else.
    static let cleaningText = "Cleaning junk files..."

    @State private var stage: Stage = .intro
    @State private var scanProgress: Double = 0.0
    @State private var statusSubtitle: String = CheckupScreen.scanStartText
    @State private var partialMetrics = CheckupUseCase.PartialMetrics()
    @State private var report: CheckupReport?
    @State private var enabledPillars: Set<PillarKind> = Set(PillarKind.allCases)
    @State private var reviewingPillar: PillarKind?
    /// Each pillar's review rows for the report shown, with the ticks the review sheet changed.
    @State private var reviewRows: [PillarKind: [CheckupReviewItem]] = [:]
    /// What Run's cleanup moved to the Trash and what it left.
    @State private var cleanup = CleanupSummary()
    @State private var scanTask: Task<Void, Never>?
    /// The number of the last scan started; what an older scan reports is dropped.
    @State private var scanGeneration = 0

    private let orchestrator: CheckupUseCase
    private let startScanRequest: Int
    private let onStateChanged: ((Bool, Double?) -> Void)?

    /// A screen that starts a scan each time `startScanRequest` changes while it shows its intro, as
    /// `clarify://scan` asks; from its results or completion it keeps what it shows.
    public init(
        orchestrator: CheckupUseCase,
        startScanRequest: Int = 0,
        onStateChanged: ((Bool, Double?) -> Void)? = nil
    ) {
        self.orchestrator = orchestrator
        self.startScanRequest = startScanRequest
        self.onStateChanged = onStateChanged
    }

    public var body: some View {
        VStack(spacing: 0) {
            switch stage {
            case .intro:
                introContent
            case .scanning:
                scanningOrResultsContent(isScanning: true)
            case .results:
                scanningOrResultsContent(isScanning: false)
            case .cleaning:
                scanningOrResultsContent(isScanning: true)
            case .completed:
                if report != nil {
                    let lines = Self.completionLines(cleanup: cleanup)
                    let titles = Self.completionTitles(cleanup: cleanup)
                    JunkSweepCompleteView(
                        title: titles.title,
                        cleanedMetric: lines.metric,
                        subtitle: titles.subtitle,
                        details: lines.details,
                        waiting: cleanup.waiting,
                        accentColor: ModuleTheme.checkup.primaryAccent
                    ) {
                        resetToIntro(animation: .spring(response: 0.35, dampingFraction: 0.8))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: startScanRequest) { _, _ in
            // From its results or completion the screen keeps what it shows, the user's ticks included.
            if stage == .intro {
                startScan()
            }
        }
        .sheet(item: $reviewingPillar) { pillar in
            if let rep = report {
                CheckupReviewSheet(
                    pillar: pillar,
                    items: Binding(
                        get: { reviewRows[pillar] ?? reviewItems(for: pillar, in: rep) },
                        set: { reviewRows[pillar] = $0 })
                ) {
                    reviewingPillar = nil
                }
            }
        }
    }

    /// Back to the intro, with no report or partial metrics; the pillars, the progress and the subtitle stay.
    private func resetToIntro(animation: Animation) {
        withAnimation(animation) {
            stage = .intro
            report = nil
            reviewRows = [:]
            partialMetrics = CheckupUseCase.PartialMetrics()
            notifyShellState()
        }
    }

    private func notifyShellState() {
        let inResultsOrScan = stage != .intro
        let activeProgress: Double? = (stage == .scanning || stage == .cleaning) ? scanProgress : nil
        onStateChanged?(inResultsOrScan, activeProgress)
    }

    // MARK: - Stage 1: Intro Screen (CheckupIntroViewModel)

    /// What the intro says a scan looks at.
    static let introCategories = [
        IntroCategoryItem(
            fallbackSymbol: "magnifyingglass",
            title: "Quick Scan"
        ),
        IntroCategoryItem(
            fallbackSymbol: "gearshape.fill",
            title: "Upkeep Check"
        ),
        IntroCategoryItem(
            fallbackSymbol: "checkmark.shield.fill",
            title: "Security Check"
        ),
    ]

    private var introContent: some View {
        StandardIntroView(
            theme: .checkup,
            title: "Checkup",
            subtitle: "Scan junk, security, upkeep, apps and your files in one pass.",
            categories: Self.introCategories,
            fallbackHeroSymbol: IconCatalog.sectionSymbol(.checkup),
            showAuthorBadge: true,
            buttonTitle: "Scan",
            onScan: startScan
        )
    }

    // MARK: - Stage 2 & 3: Sequential 5-Card Bento Grid

    private var activeScanningPillar: PillarKind? {
        Self.activePillar(stage: stage, progress: scanProgress, cleansJunk: enabledPillars.contains(.junkSweep))
    }

    private func isPillarDone(_ pillar: PillarKind, isScanning: Bool) -> Bool {
        if !isScanning { return true }
        let reported: Bool
        switch pillar {
        case .junkSweep: reported = partialMetrics.junkBytesReclaimable != nil
        case .security: reported = partialMetrics.threatsDetectedCount != nil
        case .upkeep: reported = partialMetrics.optimizationTasksCount != nil
        case .apps: reported = partialMetrics.appUpdatesCount != nil
        case .fileReview: reported = partialMetrics.fileReviewBytesFound != nil
        }
        return reported || scanProgress >= pillar.doneAt
    }

    private func scanningOrResultsContent(isScanning: Bool) -> some View {
        let activePillar = activeScanningPillar
        let topRowHasActive = activePillar == .junkSweep || activePillar == .security || activePillar == .upkeep
        let bottomRowHasActive = activePillar == .apps || activePillar == .fileReview

        return ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                // Top Window Title Bar
                ZStack {
                    if !isScanning {
                        HStack {
                            Button {
                                resetToIntro(animation: .spring(response: 0.3, dampingFraction: 0.8))
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "chevron.left")
                                        .font(.system(size: 11.5, weight: .semibold))
                                    Text("Start Over")
                                        .font(.system(size: 13, weight: .medium))
                                }
                                .foregroundColor(Palette.white75)
                            }
                            .buttonStyle(.plain)

                            Spacer()
                        }
                        .padding(.leading, 28)
                    }

                    Text("Checkup")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(Color.white.opacity(0.90))
                }
                .frame(height: 36)
                .padding(.top, 6)

                if !isScanning {
                    Text("What Checkup found")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.top, 2)
                        .padding(.bottom, 12)
                } else {
                    Spacer()
                        .frame(height: 12)
                }

                // 5-Card Sequential Bento Grid (Top Row: 3 cards, Bottom Row: 2 cards)
                GeometryReader { geo in
                    let spacing = CheckupBentoLayout.spacing
                    let layout = CheckupBentoLayout(
                        size: geo.size, isScanning: isScanning, topRowHasActive: topRowHasActive)

                    VStack(spacing: spacing) {
                        HStack(spacing: spacing) {
                            ForEach([PillarKind.junkSweep, .security, .upkeep]) { pillar in
                                let isCurrent = activePillar == pillar
                                let cardW = layout.topWidth(isCurrent: isCurrent, rowHasActive: topRowHasActive)
                                pillarCard(
                                    for: pillar,
                                    width: cardW,
                                    height: layout.topRowHeight,
                                    isScanning: isScanning,
                                    isActivelyScanning: isCurrent,
                                    isDoneScanning: isPillarDone(pillar, isScanning: isScanning)
                                )
                            }
                        }
                        .frame(height: layout.topRowHeight)

                        HStack(spacing: spacing) {
                            ForEach([PillarKind.apps, .fileReview]) { pillar in
                                let isCurrent = activePillar == pillar
                                let cardW = layout.bottomWidth(isCurrent: isCurrent, rowHasActive: bottomRowHasActive)
                                pillarCard(
                                    for: pillar,
                                    width: cardW,
                                    height: layout.bottomRowHeight,
                                    isScanning: isScanning,
                                    isActivelyScanning: isCurrent,
                                    isDoneScanning: isPillarDone(pillar, isScanning: isScanning)
                                )
                            }
                        }
                        .frame(height: layout.bottomRowHeight)
                    }
                    .animation(.spring(response: 0.42, dampingFraction: 0.84), value: activePillar)
                    .animation(.spring(response: 0.42, dampingFraction: 0.84), value: isScanning)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 76)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Bottom Ubiquitous Aurora Button
            if isScanning {
                UbiquitousButton(
                    mode: .progress(fraction: scanProgress),
                    theme: .checkup
                ) {
                    // Stop ends a scan; a cleaning runs to its end and shows what it did.
                    guard stage == .scanning else { return }
                    stopScan()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        stage = report == nil ? .intro : .results
                        notifyShellState()
                    }
                }
            } else {
                UbiquitousButton(
                    mode: .action(title: "Run"),
                    theme: .checkup,
                    badgeText: report.map { _ in
                        ThemeStyle.formatBytes(
                            Self.runBadgeBytes(rows: cleanupRows, junkSweepEnabled: enabledPillars.contains(.junkSweep))
                        )
                    },
                    isEnabled: Self.canRun(rows: cleanupRows, junkSweepEnabled: enabledPillars.contains(.junkSweep)),
                    action: runCheckupCleanup
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Individual Checkup Pillar Card

    private func pillarCard(
        for pillar: PillarKind,
        width: CGFloat,
        height: CGFloat,
        isScanning: Bool,
        isActivelyScanning: Bool,
        isDoneScanning: Bool
    ) -> some View {
        let isEnabled = enabledPillars.contains(pillar)

        return CheckupPillarCard(
            pillar: pillar,
            width: width,
            height: height,
            stage: stage,
            isScanning: isScanning,
            isActivelyScanning: isActivelyScanning,
            isDoneScanning: isDoneScanning,
            isEnabled: Binding(
                get: { enabledPillars.contains(pillar) },
                set: { val in
                    if val { enabledPillars.insert(pillar) } else { enabledPillars.remove(pillar) }
                }
            ),
            canBeTicked: Self.canBeTicked(pillar, report: report, partial: partialMetrics),
            canReview: Self.canReview(pillar, report: report, partial: partialMetrics),
            liveSubtitle: statusSubtitle,
            metricValue: Self.metricTitle(for: pillar, report: report, partial: partialMetrics),
            metricSubtitle: Self.metricSubtitle(
                for: pillar, isEnabled: isEnabled, stage: stage, report: report, partial: partialMetrics)
        ) {
            reviewingPillar = pillar
        }
    }

    /// The number a card shows, from the report or from what the scan sent so far: "Skipped" for a pillar turned off
    /// in Settings, and "—" while its number has not come (ADR-CLARIFY-2026-10-29-004).
    static func metricTitle(
        for pillar: PillarKind, report: CheckupReport?, partial: CheckupUseCase.PartialMetrics
    ) -> String {
        if isSkipped(pillar, report: report, partial: partial) { return String(localized: "Skipped") }
        switch pillar {
        case .junkSweep:
            guard let bytes = report?.junkBytesReclaimable ?? partial.junkBytesReclaimable else { return "—" }
            if bytes <= 0 { return String(localized: "Nothing") }
            return String(localized: "\(ThemeStyle.formatBytes(bytes)) of\njunk")
        case .security:
            guard let count = report?.threatsDetectedCount ?? partial.threatsDetectedCount else { return "—" }
            return count == 0 ? String(localized: "No threats") : String(localized: "\(count) threats")
        case .upkeep:
            guard let tasks = report?.optimizationTasksCount ?? partial.optimizationTasksCount else { return "—" }
            return tasks == 0 ? String(localized: "No tasks") : String(localized: "\(tasks) tasks")
        case .apps:
            guard let updates = report?.appUpdatesCount ?? partial.appUpdatesCount else { return "—" }
            return updates == 0 ? String(localized: "No vital updates") : String(localized: "\(updates) updates")
        case .fileReview:
            guard let bytes = report?.fileReviewBytesFound ?? partial.fileReviewBytesFound else { return "—" }
            if bytes <= 0 { return String(localized: "No large files") }
            return String(localized: "\(ThemeStyle.formatBytes(bytes)) of\nlarge files")
        }
    }

    /// Whether the scan skipped a pillar, as Settings turns it off: the report has no number for it, or, before the
    /// report, the scan said so.
    static func isSkipped(
        _ pillar: PillarKind, report: CheckupReport?, partial: CheckupUseCase.PartialMetrics
    ) -> Bool {
        guard let report else { return partial.skipped.contains(pillar.scanPillar) }
        switch pillar {
        case .junkSweep: return report.junkBytesReclaimable == nil
        case .security: return report.threatsDetectedCount == nil
        case .upkeep: return report.optimizationTasksCount == nil
        case .apps: return report.appUpdatesCount == nil
        case .fileReview: return report.fileReviewBytesFound == nil
        }
    }

    /// Whether a pillar's card has a checkbox: only Junk Sweep's, as Run cleans junk alone, and not when the scan skipped
    /// it, as it found no junk to clean.
    static func canBeTicked(
        _ pillar: PillarKind, report: CheckupReport?, partial: CheckupUseCase.PartialMetrics
    ) -> Bool {
        pillar == .junkSweep && !isSkipped(pillar, report: report, partial: partial)
    }

    /// Whether a pillar's card has a Review: one whose step the scan ran.
    static func canReview(
        _ pillar: PillarKind, report: CheckupReport?, partial: CheckupUseCase.PartialMetrics
    ) -> Bool {
        !isSkipped(pillar, report: report, partial: partial)
    }

    /// Whether Run has junk to clean, and so can be pressed: some junk row ticked while Junk Sweep's card is ticked
    /// (spec 30-005, R5).
    static func canRun(rows: [CheckupReviewItem], junkSweepEnabled: Bool) -> Bool {
        !junkToClean(rows, junkSweepEnabled: junkSweepEnabled).isEmpty
    }

    /// The bytes Run's badge shows: the junk Run would clean, the ticked junk rows while Junk Sweep's card is ticked.
    static func runBadgeBytes(rows: [CheckupReviewItem], junkSweepEnabled: Bool) -> Int64 {
        junkToClean(rows, junkSweepEnabled: junkSweepEnabled).reduce(Int64(0)) { $0 + $1.sizeBytes }
    }

    /// The words under a card's number: what the scan found, as Run acts on Junk Sweep's junk alone; "turned off in
    /// Settings" for a pillar the scan skipped, and "skipped" for Junk Sweep's junk Run leaves while its card is unticked.
    static func metricSubtitle(
        for pillar: PillarKind, isEnabled: Bool, stage: Stage, report: CheckupReport? = nil,
        partial: CheckupUseCase.PartialMetrics = .init()
    ) -> String {
        if isSkipped(pillar, report: report, partial: partial) { return "turned off in Settings" }
        if !isEnabled && stage == .results { return "skipped" }
        switch pillar {
        case .junkSweep: return "to clean"
        case .security: return "found"
        case .upkeep, .apps: return "available"
        case .fileReview: return "to review"
        }
    }

    private func reviewItems(for pillar: PillarKind, in rep: CheckupReport) -> [CheckupReviewItem] {
        switch pillar {
        case .junkSweep: return rep.junkItems
        case .security: return rep.protectionItems
        case .upkeep: return rep.performanceItems
        case .apps: return rep.applicationItems
        case .fileReview: return rep.fileReviewItems
        }
    }

    // MARK: - Actions

    /// Stops the scan that runs, if one does: its task is cancelled, and nothing it reports later reaches the screen.
    private func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        scanGeneration += 1
    }

    /// Optional step duration override used by offscreen `ClarifySnapshots` video generation; `nil` in production.
    package static var showcaseStepDurationNanoseconds: UInt64? = nil

    private func startScan() {
        stopScan()
        let generation = scanGeneration
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
            stage = .scanning
            scanProgress = 0.04
            partialMetrics = CheckupUseCase.PartialMetrics()
            statusSubtitle = Self.scanStartText
            notifyShellState()
        }

        let stepDuration = Self.showcaseStepDurationNanoseconds ?? 850_000_000
        scanTask = Task {
            let res = await orchestrator.executeCheckupScan(
                minimumStepDurationNanoseconds: stepDuration,
                onPartialMetrics: { metrics in
                    Task { @MainActor in
                        guard generation == self.scanGeneration else { return }
                        withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                            self.partialMetrics = metrics
                        }
                    }
                },
                onProgress: { prog, text in
                    Task { @MainActor in
                        guard generation == self.scanGeneration else { return }
                        withAnimation(.easeOut(duration: 0.20)) {
                            self.scanProgress = prog
                            self.statusSubtitle = text
                            self.notifyShellState()
                        }
                    }
                }
            )
            guard !Task.isCancelled, generation == scanGeneration else { return }
            await MainActor.run {
                withAnimation(.spring(response: 0.40, dampingFraction: 0.82)) {
                    self.report = res
                    self.reviewRows = [:]
                    self.stage = .results
                    self.notifyShellState()
                }
            }
        }
    }

    /// The junk Run cleans: the review's ticked junk rows that can be ticked, so never a Trash's, and nothing when
    /// Cleanup is off.
    static func junkToClean(_ rows: [CheckupReviewItem], junkSweepEnabled: Bool) -> [JunkItem] {
        junkSweepEnabled ? rows.filter { $0.isSelected && $0.isTickable }.compactMap(\.junkItem) : []
    }

    /// What Run's cleanup did: how many junk items it moved to the Trash and the bytes they took, and how many it left
    /// with the bytes they take.
    struct CleanupSummary: Equatable {
        var freedBytes: Int64 = 0
        var leftCount = 0
        var keptBytes: Int64 = 0
        var movedCount = 0
        /// The outcome of each item the cleanup left outside the Trash, in the order of the junk, for the completion's
        /// list of where they wait.
        var waiting: [RemovalOutcome.Status] = []
    }

    /// What cleaning `junk` did, from the engine's `outcomes`, matched to each item by its URL: an item the engine
    /// did not move is left, one it says nothing about included, and only the bytes moved count.
    static func cleanupSummary(of junk: [JunkItem], outcomes: [RemovalOutcome]) -> CleanupSummary {
        let result = RemovalResult(entries: junk.map { ($0.id, $0.url, $0.sizeBytes) }, outcomes: outcomes)
        return CleanupSummary(
            freedBytes: result.freedBytes, leftCount: result.notes.count, keptBytes: result.keptBytes,
            movedCount: result.movedIDs.count, waiting: junk.compactMap { result.waiting[$0.id] })
    }

    /// The completion's title and the words after its number, from what Run's cleanup did: everything, part of it, or
    /// nothing (ADR-CLARIFY-2026-10-29-004).
    static func completionTitles(cleanup: CleanupSummary) -> (title: String, subtitle: String) {
        let title =
            cleanup.movedCount == 0
            ? "No junk was cleaned"
            : (cleanup.leftCount > 0 ? "Checkup partly done" : "Checkup done")
        return (title, "of junk moved to the Trash")
    }

    /// The pillar whose card is active at `progress` in `stage`: the one scanning, Cleanup while Run cleans junk, as
    /// it cleans junk alone, and none while it cleans nothing, with the Cleanup card unticked.
    static func activePillar(stage: Stage, progress: Double, cleansJunk: Bool) -> PillarKind? {
        switch stage {
        case .scanning: PillarKind.scanning(at: progress)
        case .cleaning: cleansJunk ? .junkSweep : nil
        case .intro, .results, .completed: nil
        }
    }

    /// The completion's big number and its lines: the junk Run moved to the Trash, and the junk it left with the space
    /// that takes. Run does nothing else, so nothing else is listed.
    static func completionLines(cleanup: CleanupSummary) -> (metric: String, details: [(String, String)]) {
        let freed = ThemeStyle.formatBytes(cleanup.freedBytes)
        return (
            freed,
            [("Junk Files", freed)]
                + RemovalNotes.notRemovedDetail(count: cleanup.leftCount, keptBytes: cleanup.keptBytes)
        )
    }

    /// The junk rows Run, its badge and whether it can be pressed read: the review's, with their ticks, once it has
    /// opened, and the report's before.
    private var cleanupRows: [CheckupReviewItem] {
        reviewRows[.junkSweep] ?? report.map { reviewItems(for: .junkSweep, in: $0) } ?? []
    }

    /// Cleans the junk the review left ticked, when Cleanup is on, handing it to whichever use case the shell built
    /// last; the completion then shows what was cleaned. Run pressed again while it cleans does nothing.
    private func runCheckupCleanup() {
        guard stage != .cleaning else { return }
        let junk = Self.junkToClean(cleanupRows, junkSweepEnabled: enabledPillars.contains(.junkSweep))
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
            stage = .cleaning
            scanProgress = 0.08
            statusSubtitle = Self.cleaningText
            notifyShellState()
        }

        Task {
            let cleaned = await orchestrator.executeCheckupCleanup(junkItems: junk) { fraction in
                Task { @MainActor in
                    withAnimation(.easeOut(duration: 0.15)) {
                        self.scanProgress = max(self.scanProgress, fraction)
                        self.notifyShellState()
                    }
                }
            }
            await MainActor.run {
                cleanup = Self.cleanupSummary(of: junk, outcomes: cleaned)
                withAnimation(.spring(response: 0.4, dampingFraction: 0.78)) {
                    stage = .completed
                    notifyShellState()
                }
            }
        }
    }
}
