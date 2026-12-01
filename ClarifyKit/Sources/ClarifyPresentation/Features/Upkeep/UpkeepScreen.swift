import AppKit
import ClarifyDomain
import SwiftUI
import UniformTypeIdentifiers

/// Upkeep's screen:
/// Intro -> Scanning -> 3-Card Bento Summary Dashboard
/// -> Single-Pane Focused "Upkeep Manager" on Card Review
/// -> 2-Column Full "Upkeep Manager" on "View All Tasks"
public struct UpkeepScreen: View {
    public var onResultsStateChanged: ((Bool) -> Void)?

    public enum Stage: Equatable {
        case intro
        case scanning
        case bentoSummary
        case focusedReview(SectionTab)
        case fullManager(SectionTab)
        case completed
    }

    public enum SectionTab: String, CaseIterable, Identifiable, Equatable {
        case maintenance = "Maintenance Tasks"
        case loginItems = "Login Items"
        case backgroundItems = "Background Items"
        case extensions = "Extensions"

        public var id: String { rawValue }

        public var fallbackIcon: String {
            switch self {
            case .maintenance: return "wrench.and.screwdriver.fill"
            case .loginItems: return "person.badge.key.fill"
            case .backgroundItems: return "gearshape.2.fill"
            case .extensions: return "puzzlepiece.extension.fill"
            }
        }
    }

    @State private var stage: Stage = .intro
    @State private var scanProgress: Double = 0.0
    @State private var activeTab: SectionTab = .maintenance
    @State private var tasks: [MaintenanceTaskItem] = []
    @State private var startupItems: [StartupItem] = []
    @State private var plugins: [PluginItem] = []
    /// What the last Run or Remove did, as its completion shows it.
    @State private var completion = UpkeepScreen.runCompletion(finished: [], failed: [], reasons: [:])
    /// Why each startup item the last Remove left stayed, shown under its name.
    @State private var startupNotes: [UUID: String] = [:]
    @State private var pluginNotes: [UUID: String] = [:]
    /// Where each item the last Remove left in a staging folder waits, for its row's Show in Finder (spec 30-001 D13).
    @State private var startupLocations: [UUID: URL] = [:]
    @State private var pluginLocations: [UUID: URL] = [:]
    @State private var togglingStartupIDs: Set<UUID> = []
    /// The items a Remove waits to remove until the user confirms, as some run for every user of this Mac.
    @State private var pendingSystemRemoval: [StartupItem]?
    /// The item a switch waits to turn off until the user confirms, as it runs for every user of this Mac.
    @State private var pendingSystemSwitch: StartupItem?
    /// Whether the scan that runs was started by the Extensions link, which opens Extensions once it ends.
    @State private var opensExtensionsAfterScan = false
    /// Whether a Run or a Remove runs; neither does anything until it ends.
    @State private var isRunning = false
    /// The apps the quit prompt lists: Mail, while it is open and a Run would compact its index (spec 30-014, R3).
    @State private var openApps: [RunningApp] = []
    /// Whether a request to quit an app runs; the prompt's buttons are off meanwhile.
    @State private var isQuittingApps = false
    /// The tasks of the Run that waits on the quit prompt.
    @State private var pendingRun: [MaintenanceTaskType] = []
    /// The scan that runs, and the number of the last one started; what an older scan reports is dropped.
    @State private var scanTask: Task<Void, Never>?
    @State private var scanGeneration = 0
    @State private var showingSearch: Bool = false
    @State private var searchText: String = ""
    @State private var infoPopoverTaskID: UUID?
    /// The icons of the startup items shown, fetched once per scan.
    @State private var icons = FileIconCache()

    private let engine: any PerformanceMaintaining
    private let helperClient: any PrivilegedCommandRunning
    /// Tells whether Mail is open and asks it to quit, before Compact Mail Index (spec 30-014, R3).
    private let appQuitter: any AppQuitting
    /// Opens System Settings' Login Items pane.
    private let openLoginItemsSettings: () -> Void
    private let theme: ModuleTheme = .upkeep
    private var clarifyMagenta: Color { theme.primaryAccent }
    private var clarifyDisabledPink: Color { ManagerSurface.disabledActionFill }

    public init(
        engine: any PerformanceMaintaining, helperClient: any PrivilegedCommandRunning, appQuitter: any AppQuitting,
        onResultsStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.engine = engine
        self.helperClient = helperClient
        self.appQuitter = appQuitter
        self.openLoginItemsSettings = { Self.openLoginItemsPane() }
        self.onResultsStateChanged = onResultsStateChanged
    }

    /// A screen that opens on `initialStage` with these tasks and startup items already found, its search field shown
    /// or not and holding `searchText`, and Open Login Items Settings calling `openLoginItemsSettings`, for the tests.
    init(
        engine: any PerformanceMaintaining, helperClient: any PrivilegedCommandRunning, appQuitter: any AppQuitting,
        initialStage: Stage, tasks: [MaintenanceTaskItem], startupItems: [StartupItem],
        plugins: [PluginItem] = [],
        icons: FileIconCache = FileIconCache(), showingSearch: Bool = false, searchText: String = "",
        openLoginItemsSettings: @escaping () -> Void = { UpkeepScreen.openLoginItemsPane() },
        onResultsStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.engine = engine
        self.helperClient = helperClient
        self.appQuitter = appQuitter
        self.openLoginItemsSettings = openLoginItemsSettings
        self.onResultsStateChanged = onResultsStateChanged
        _icons = State(initialValue: icons)
        _searchText = State(initialValue: searchText)
        _stage = State(initialValue: initialStage)
        _tasks = State(initialValue: tasks)
        _startupItems = State(initialValue: startupItems)
        _plugins = State(initialValue: plugins)
        _showingSearch = State(initialValue: showingSearch)
    }

    private var selectedTaskCount: Int {
        Self.shownTickedTasks(tasks, searchText: effectiveSearchText).count
    }

    private var loginItemsList: [StartupItem] {
        startupItems.filter { $0.kind == .loginItem }
    }

    private var backgroundItemsList: [StartupItem] {
        startupItems.filter { $0.kind == .backgroundAgent }
    }

    /// The text the lists filter by: the search field's, only while the field shows.
    private var effectiveSearchText: String {
        Self.effectiveSearch(searchText, showing: showingSearch, stage: stage)
    }

    /// The search a manager filters its rows by: the field's text while it shows in a manager; none on the overview,
    /// the intro or a completion, whose actions take every tick even when a search was left typed (T11 review F1).
    static func effectiveSearch(_ text: String, showing: Bool, stage: Stage) -> String {
        switch stage {
        case .focusedReview, .fullManager: showing ? text : ""
        case .intro, .scanning, .bentoSummary, .completed: ""
        }
    }

    private func selectedStartupCount(for tab: SectionTab) -> Int {
        Self.selectedStartupCount(startupItems, tab: tab, searchText: effectiveSearchText)
    }

    public var body: some View {
        VStack(spacing: 0) {
            switch stage {
            case .intro:
                introContent
                    .onAppear {
                        onResultsStateChanged?(false)
                    }
            case .scanning:
                scanningContent
                    .onAppear {
                        onResultsStateChanged?(false)
                    }
            case .bentoSummary:
                bentoSummaryDashboard
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged)
            case .focusedReview(let tab):
                focusedPerformanceManagerSheet(tab: tab)
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged) {
                        activeTab = tab
                    }
            case .fullManager(let tab):
                fullPerformanceManagerSheet(tab: tab)
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged) {
                        activeTab = tab
                    }
            case .completed:
                JunkSweepCompleteView(
                    title: completion.title, cleanedMetric: completion.metric, subtitle: completion.subtitle,
                    details: completion.details, waiting: completion.waiting, accentColor: theme.primaryAccent
                ) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        stage = .bentoSummary
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if !openApps.isEmpty {
                ZStack {
                    // The tasks, their ticks and Run stay as they are while the prompt waits: the Run waiting on it
                    // runs the tasks ticked when it was pressed.
                    QuitAppsPromptScrim()
                    QuitAppsPrompt(
                        apps: openApps, message: Self.quitMailMessage, ignoreTitle: Text("Skip"),
                        icon: { app in
                            app.path.map { icons.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .applicationBundle)
                        },
                        accent: clarifyMagenta, isQuitting: isQuittingApps, onQuit: { quitApps([$0]) },
                        onQuitAll: { quitApps(openApps) }, onIgnore: skipQuittingApps, onCancel: cancelPendingRun)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: MainShellView.upkeepExtensionsDeepLinkNotification)) {
            _ in
            activeTab = .extensions
            if tasks.isEmpty && startupItems.isEmpty && plugins.isEmpty {
                startScan()
                opensExtensionsAfterScan = true
            } else {
                stage = .fullManager(.extensions)
            }
        }
        .confirmationDialog(
            "Remove items that run for every user?",
            isPresented: Binding(
                get: { pendingSystemRemoval != nil }, set: { if !$0 { pendingSystemRemoval = nil } }),
            titleVisibility: .visible, presenting: pendingSystemRemoval
        ) { items in
            Button("Remove", role: .destructive) {
                pendingSystemRemoval = nil
                removeStartupItems(items)
            }
            Button("Cancel", role: .cancel) { pendingSystemRemoval = nil }
        } message: { items in
            Text(verbatim: Self.systemRemovalMessage(Self.systemItemNames(items)))
        }
        .confirmationDialog(
            "Turn off an item that runs for every user?",
            isPresented: Binding(
                get: { pendingSystemSwitch != nil }, set: { if !$0 { pendingSystemSwitch = nil } }),
            titleVisibility: .visible, presenting: pendingSystemSwitch
        ) { item in
            Button("Turn Off", role: .destructive) {
                pendingSystemSwitch = nil
                switchStartupItem(id: item.id, enabled: false)
            }
            Button("Cancel", role: .cancel) { pendingSystemSwitch = nil }
        } message: { item in
            Text(verbatim: Self.systemSwitchMessage(item.name))
        }
    }

    // MARK: - Stage 1: Intro Screen

    private var introContent: some View {
        StandardIntroView(
            theme: theme,
            title: "Upkeep",
            subtitle: "Run maintenance tasks and review what starts with your Mac.",
            categories: [
                IntroCategoryItem(
                    fallbackSymbol: "wrench.and.screwdriver.fill",
                    title: "Maintenance Tasks"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "person.badge.key.fill",
                    title: "Login Items"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "gearshape.2.fill",
                    title: "Background Items"
                ),
            ],
            fallbackHeroSymbol: IconCatalog.sectionSymbol(.upkeep),
            buttonTitle: "Scan",
            onScan: startScan
        )
    }

    // MARK: - Stage 2: Scanning Screen

    private var scanningContent: some View {
        StandardScanningView(
            theme: theme,
            title: "Preparing Upkeep...",
            subtitle: "Checking maintenance tasks, Login Items, and background LaunchAgents...",
            progress: scanProgress,
            fallbackSymbol: IconCatalog.sectionSymbol(.upkeep)
        ) {
            stopScan()
            withAnimation { stage = .intro }
        }
    }

    // MARK: - Stage 3: Upkeep 3-Card Bento Summary

    private var bentoSummaryDashboard: some View {
        ZStack {
            // Deep Clarify Burnt-Sienna / Terracotta atmospheric wash (#6E1E06 -> #8C2C0C)
            LinearGradient(
                colors: [
                    Color(red: 0.43, green: 0.12, blue: 0.02).opacity(0.72),
                    Color(red: 0.55, green: 0.18, blue: 0.05).opacity(0.64),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Header: "↺ Start Over" on left, "Upkeep" centered (inline with traffic lights at y=10pt)
                StartOverHeader(title: "Upkeep") {
                    guard !isRunning else { return }
                    withAnimation(.easeInOut(duration: 0.22)) {
                        stage = .intro
                    }
                }

                Spacer(minLength: 28)

                // Center Headline + "View All Tasks" Button
                VStack(spacing: 5) {
                    Text("Pick the tasks to run")
                        .font(.system(size: 24, weight: Self.headlineWeight))
                        .foregroundColor(.white)

                    Text("and review what starts with your Mac.")
                        .font(.system(size: 19, weight: Self.headlineWeight))
                        .foregroundColor(Color.white.opacity(0.94))

                    Button {
                        activeTab = .maintenance
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            stage = .fullManager(.maintenance)
                        }
                    } label: {
                        Text("View All Tasks")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.white.opacity(0.14))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 12)
                }

                Spacer(minLength: 24)

                // 3-Card Bento Grid
                HStack(spacing: 12) {
                    // Card 1 (Left Tall Card): "5 Maintenance Tasks Recommended"
                    bentoMaintenanceCard
                        .frame(width: 316, height: 364)

                    // Right Column (2 Wide Horizontal Cards)
                    VStack(spacing: 12) {
                        // Card 2 (Top Wide): "You Have 6 Login Items"
                        bentoLoginItemsCard
                            .frame(maxWidth: .infinity)
                            .frame(height: 176)

                        // Card 3 (Bottom Wide): "23 Background Items Found"
                        bentoBackgroundItemsCard
                            .frame(maxWidth: .infinity)
                            .frame(height: 176)
                    }
                }
                .frame(maxWidth: 960)
                .padding(.horizontal, 42)
                .padding(.bottom, 42)
            }
        }
    }

    /// The weight of the bento's two headline lines: regular (spec 30-014, R5).
    static let headlineWeight: Font.Weight = .regular

    /// The maintenance card's title for `taskCount` tasks, in the singular for one: nothing in Clarify recommends one
    /// (spec 30-007, R2; spec 31-001, R3).
    static func maintenanceCardTitle(taskCount: Int) -> String {
        taskCount == 1
            ? String(localized: "\(taskCount) Maintenance Task") : String(localized: "\(taskCount) Maintenance Tasks")
    }

    /// The Background Items card's title for `count` items, in the singular for one (spec 31-001, R3).
    static func backgroundItemsCardTitle(count: Int) -> String {
        count == 1
            ? String(localized: "\(count) Background Item Found") : String(localized: "\(count) Background Items Found")
    }

    /// The manager's footer for `count` ticked tasks, in the singular for one (spec 31-001, R3).
    static func tasksSelected(_ count: Int) -> String {
        count == 1 ? String(localized: "\(count) Task Selected") : String(localized: "\(count) Tasks Selected")
    }

    /// The manager's footer for `count` ticked startup items: none, one, or more (spec 31-001, R3).
    static func itemsSelected(_ count: Int) -> String {
        switch count {
        case 0: String(localized: "No Items Selected")
        case 1: String(localized: "\(count) Item Selected")
        default: String(localized: "\(count) Items Selected")
        }
    }

    /// The login items card's title for `count` items, in the singular for one (spec 31-001, R3.d).
    static func loginItemsCardTitle(count: Int) -> String {
        count == 1
            ? String(localized: "You Have \(count) Login Item") : String(localized: "You Have \(count) Login Items")
    }

    /// What the maintenance card says of its tasks: what they do, and nothing they may bring about (spec 30-007, R2).
    static let maintenanceCardText = "Flush the DNS cache, reindex Spotlight and compact Mail's message index."

    /// The tasks of `kinds` the maintenance card draws a symbol for, in its order: Compact Mail Index, Flush DNS Cache
    /// in the middle, then Reindex Spotlight.
    static func cardTasks(_ kinds: [MaintenanceTaskType]) -> [MaintenanceTaskType] {
        [.vacuumMailDatabase, .flushDNS, .rebuildSpotlight].filter { kinds.contains($0) }
    }

    /// A task's symbol on the maintenance card, Flush DNS Cache's larger than the others (spec 30-014, R4).
    @ViewBuilder
    private static func cardIcon(for kind: MaintenanceTaskType) -> some View {
        switch kind {
        case .vacuumMailDatabase: UpkeepBentoIcon(systemName: "envelope.fill", size: 46)
        case .flushDNS: UpkeepBentoIcon(systemName: "network", size: 76)
        case .rebuildSpotlight: UpkeepBentoIcon(systemName: "magnifyingglass", size: 46)
        }
    }

    // Card 1: the maintenance tasks
    private var bentoMaintenanceCard: some View {
        let taskCount = tasks.count

        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: Self.maintenanceCardTitle(taskCount: taskCount))
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .lineSpacing(2)

            Text(verbatim: Self.maintenanceCardText.translated)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundColor(Color.white.opacity(0.76))
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)

            Spacer()

            // The symbols of the tasks the scan found, Flush DNS Cache's larger in the middle
            HStack(alignment: .center, spacing: 22) {
                Spacer(minLength: 0)

                ForEach(Self.cardTasks(tasks.map(\.kind)), id: \.self) { kind in
                    Self.cardIcon(for: kind)
                }

                Spacer(minLength: 0)
            }

            Spacer()

            HStack(spacing: 8) {
                Spacer()
                BentoReviewButton {
                    openFocusedReview(tab: .maintenance)
                }
                // Runs the ticked tasks only, and is off while none is ticked.
                Button(action: runSelectedTasks) {
                    Text("Run Tasks")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Color(red: 0.36, green: 0.10, blue: 0.02))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.white)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(selectedTaskCount == 0)
                .opacity(selectedTaskCount == 0 ? 0.5 : 1)
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    // Card 2: "You Have 6 Login Items" (with 3 REAL .app icons on top-right!)
    private var bentoLoginItemsCard: some View {
        let count = loginItemsList.count
        let previewPaths = Array(loginItemsList.prefix(3).map(\.iconPath))

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: Self.loginItemsCardTitle(count: count))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)

                    Text(
                        "See which apps open when you log in, and change them in System Settings."
                    )
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.76))
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 10)

                // The first three login items' icons, and none of another app's when there are fewer
                HStack(spacing: 8) {
                    ForEach(Array(previewPaths.enumerated()), id: \.offset) { _, path in
                        Image(nsImage: icons.icon(forFile: path))
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 40, height: 40)
                            .shadow(color: Color.black.opacity(0.28), radius: 5, x: 0, y: 3)
                    }
                }
            }

            Spacer()

            HStack {
                Spacer()
                BentoReviewButton {
                    openFocusedReview(tab: .loginItems)
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    // Card 3: "23 Background Items Found"
    private var bentoBackgroundItemsCard: some View {
        let count = backgroundItemsList.count

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: Self.backgroundItemsCardTitle(count: count))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)

                    Text(
                        "See the agents and services that start with your Mac, and turn off the ones you don’t need."
                    )
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.76))
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 10)

                UpkeepBentoIcon(systemName: "gearshape.2.fill", size: 52)
            }

            Spacer()

            HStack {
                Spacer()
                BentoReviewButton {
                    openFocusedReview(tab: .backgroundItems)
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    private func openFocusedReview(tab: SectionTab) {
        activeTab = tab
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            stage = .focusedReview(tab)
        }
    }

    // MARK: - Stage 4A: Single-Pane Focused "Upkeep Manager" on Card Review

    private func focusedPerformanceManagerSheet(tab: SectionTab) -> some View {
        VStack(spacing: 0) {
            // Top Bar: "< Back" pill on left, "Upkeep Manager" centered, "🔍 Sort by: Name ⌄" on right
            performanceManagerTopBar(spacing: 14)

            Divider().background(ManagerSurface.divider)

            // Main Single-Pane Content
            performanceCategoryDetailPane(for: tab, horizontalPadding: 28)
        }
        .darkFrostedManagerSheet(cornerRadius: 12)
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    // MARK: - Stage 4B: 2-Column Full "Upkeep Manager" on "View All Tasks"

    private func fullPerformanceManagerSheet(tab: SectionTab) -> some View {
        VStack(spacing: 0) {
            performanceManagerTopBar(spacing: 18)

            Divider().background(ManagerSurface.divider)

            HStack(spacing: 0) {
                // Left Category Column (Maintenance Tasks, Login Items, Background Items)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(SectionTab.allCases) { item in
                        let isSelected = activeTab == item
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                activeTab = item
                            }
                        } label: {
                            HStack(spacing: 10) {
                                IconTileBadge(
                                    symbol: item.fallbackIcon,
                                    primary: ModuleTheme.upkeep.primaryAccent,
                                    secondary: ModuleTheme.upkeep.secondaryAccent,
                                    size: 24
                                )

                                Text(item.rawValue.translated)
                                    .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                                    .foregroundColor(ManagerSurface.primaryText)
                                    .lineLimit(1)

                                Spacer()

                                Text(tabBadgeText(for: item))
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(ManagerSurface.mutedText)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 38)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? ManagerSurface.selectedRow : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()
                }
                .padding(12)
                .frame(width: 225)
                .background(ManagerSurface.sidebarFill)

                Divider().background(ManagerSurface.divider)

                performanceCategoryDetailPane(for: activeTab, horizontalPadding: 24)
            }
        }
        .darkFrostedManagerSheet(cornerRadius: 12)
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    /// The manager's top bar, with the search field while the search button has it shown; the full manager's has more
    /// room between its controls. The lists are always by name: Clarify keeps no status of a task or a startup item to
    /// sort them by.
    private func performanceManagerTopBar(spacing: CGFloat) -> some View {
        ManagerTopBar(
            title: "Upkeep Manager", accent: clarifyMagenta, spacing: spacing, showingSearch: $showingSearch,
            searchText: $searchText, sortOrder: "Name",
            onBack: {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    stage = .bentoSummary
                }
            },
            sortItems: {
                Button("Name") {}
            }
        )
    }

    // MARK: - Shared Category Detail Pane

    private func performanceCategoryDetailPane(for tab: SectionTab, horizontalPadding: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header Title + 2-Line Subtitle + Optional "Select: None ⌄"
            VStack(alignment: .leading, spacing: 8) {
                Text(tab.rawValue.translated)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)

                Text(categoryLongSubtitle(for: tab).translated)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)

                // Background items and Extensions have ticks; macOS turns login items off in System Settings.
                if tab == .backgroundItems || tab == .extensions {
                    Menu {
                        // All and None tick and untick only the rows the search shows (spec 30-001 R5.b).
                        Button("All") {
                            if tab == .extensions {
                                Self.setAllPluginSelection(&plugins, selected: true, searchText: effectiveSearchText)
                            } else {
                                Self.setAllStartupSelection(
                                    &startupItems, tab: tab, selected: true, searchText: effectiveSearchText)
                            }
                        }
                        Button("None") {
                            if tab == .extensions {
                                Self.setAllPluginSelection(&plugins, selected: false, searchText: effectiveSearchText)
                            } else {
                                Self.setAllStartupSelection(
                                    &startupItems, tab: tab, selected: false, searchText: effectiveSearchText)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Select:")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)
                            (tab == .extensions
                                ? Self.pluginSelectionSummary(plugins, searchText: effectiveSearchText).text
                                : Self.startupSelectionSummary(startupItems, tab: tab, searchText: effectiveSearchText)
                                    .text)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(clarifyMagenta)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundColor(clarifyMagenta)
                        }
                        .contentShape(Rectangle())
                    }
                    .plainMenuStyle()
                    .padding(.top, 10)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 24)
            .padding(.bottom, 18)

            // Scrollable Rows
            ScrollView {
                LazyVStack(spacing: 16) {
                    if tab == .maintenance {
                        ForEach(Self.visibleTasks(tasks, searchText: effectiveSearchText)) { entry in
                            maintenanceTaskRow(task: $tasks.element(entry.element, at: entry.index))
                        }
                    } else if tab == .extensions {
                        ForEach(Self.visiblePlugins(plugins, searchText: effectiveSearchText)) { entry in
                            pluginItemRow(plugin: $plugins.element(entry.element, at: entry.index))
                        }
                    } else {
                        ForEach(Self.visibleStartupItems(startupItems, tab: tab, searchText: effectiveSearchText)) {
                            entry in
                            startupItemRow(item: $startupItems.element(entry.element, at: entry.index))
                        }
                    }
                }
                .padding(.horizontal, horizontalPadding)
                .padding(.top, 6)
                .padding(.bottom, 20)
            }

            // Dark-frosted bottom footer bar
            ManagerFooter {
                if tab == .maintenance {
                    Text(verbatim: Self.tasksSelected(selectedTaskCount))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)
                } else if tab == .loginItems {
                    Text("Turn login items off in System Settings.")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)
                } else if tab == .extensions {
                    let selCount = Self.pluginRemovalTargets(plugins, searchText: effectiveSearchText).count
                    Text(verbatim: Self.itemsSelected(selCount))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)
                } else {
                    let selCount = selectedStartupCount(for: tab)
                    Text(verbatim: Self.itemsSelected(selCount))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)
                }
            } action: {
                if tab == .maintenance {
                    ManagerActionButton(
                        title: "Run", isEnabled: selectedTaskCount > 0, accent: clarifyMagenta,
                        disabledFill: clarifyDisabledPink, action: runSelectedTasks)
                } else if tab == .loginItems {
                    // Clarify cannot turn a login item off; this opens where macOS does (ADR-CLARIFY-2026-10-29-004).
                    ManagerActionButton(
                        title: "Open Login Items Settings", isEnabled: true, accent: clarifyMagenta,
                        disabledFill: clarifyDisabledPink, action: openLoginItemsSettings)
                } else if tab == .extensions {
                    let selCount = Self.pluginRemovalTargets(plugins, searchText: effectiveSearchText).count
                    ManagerActionButton(
                        title: "Remove", isEnabled: selCount > 0, accent: clarifyMagenta,
                        disabledFill: clarifyDisabledPink, action: removeSelectedPlugins)
                } else {
                    let selCount = selectedStartupCount(for: tab)
                    ManagerActionButton(
                        title: "Remove",
                        isEnabled: selCount > 0 && Self.canRemove(isRunning: isRunning, toggling: togglingStartupIDs),
                        accent: clarifyMagenta, disabledFill: clarifyDisabledPink
                    ) {
                        removeSelectedStartupItems(for: tab)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Row 1: Maintenance Task Row

    private func maintenanceTaskRow(task: Binding<MaintenanceTaskItem>) -> some View {
        HStack(spacing: 16) {
            SquareCheckbox(isChecked: task.isSelected, accent: clarifyMagenta)

            IconTileBadge(
                symbol: task.wrappedValue.kind.icon,
                primary: ModuleTheme.upkeep.primaryAccent,
                secondary: ModuleTheme.upkeep.secondaryAccent,
                size: 38
            )

            Text(task.wrappedValue.kind.rawValue.translated)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(ManagerSurface.primaryText)

            Spacer()

            // Right-side "i" info badge button
            Button {
                if infoPopoverTaskID == task.wrappedValue.id {
                    infoPopoverTaskID = nil
                } else {
                    infoPopoverTaskID = task.wrappedValue.id
                }
            } label: {
                Text("i")
                    .font(.system(size: 12, weight: .bold, design: .serif))
                    .foregroundColor(ManagerSurface.primaryText)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.12))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(
                isPresented: Binding(
                    get: { infoPopoverTaskID == task.wrappedValue.id },
                    set: { if !$0 { infoPopoverTaskID = nil } }
                ),
                arrowEdge: .leading
            ) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(task.wrappedValue.kind.rawValue.translated)
                        .font(.system(size: 13, weight: .bold))
                    Text(task.wrappedValue.description.translated)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(width: 260)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            task.wrappedValue.isSelected.toggle()
        }
    }

    // MARK: - Row 2: Login Item / Background Item Row

    /// A startup item's row; only a background item has a checkbox, as macOS turns login items off in System Settings.
    private func startupItemRow(item: Binding<StartupItem>) -> some View {
        let canBeTicked = item.wrappedValue.kind == .backgroundAgent
        return HStack(spacing: 16) {
            if canBeTicked {
                SquareCheckbox(isChecked: item.isSelectedForRemoval, accent: clarifyMagenta)
            }

            // Real 36x36 .app Icon or .plist Icon
            Image(nsImage: icons.icon(forFile: item.wrappedValue.iconPath))
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.wrappedValue.name)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)
                        .lineLimit(1)
                    if item.wrappedValue.domain.needsAdministrator {
                        Text("All users")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(ManagerSurface.secondaryText)
                    }
                }
                if let note = startupNotes[item.wrappedValue.id] {
                    Text(verbatim: note)
                        .font(.system(size: 11))
                        .foregroundColor(ManagerSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let place = startupLocations[item.wrappedValue.id] {
                        StagedPlaceButton(place: place, accent: clarifyMagenta)
                    }
                } else if let ownerSubtitle = item.wrappedValue.ownership.subtitle {
                    Text(verbatim: ownerSubtitle)
                        .font(.system(size: 11))
                        .foregroundColor(ManagerSurface.mutedText)
                        .lineLimit(1)
                }
            }

            Spacer()

            if Self.showsSwitch(item.wrappedValue) {
                Toggle(
                    "",
                    isOn: Binding(
                        get: { item.wrappedValue.isEnabled },
                        set: { desired in
                            toggleStartupItem(id: item.wrappedValue.id, enabled: desired)
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(clarifyMagenta)
                .disabled(
                    !Self.canSwitch(isRunning: isRunning, toggling: togglingStartupIDs, id: item.wrappedValue.id))
            }

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([item.wrappedValue.path])
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(clarifyMagenta)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(clarifyMagenta.opacity(0.16))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Reveal in Finder: \(item.wrappedValue.path.path)")
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            if canBeTicked { item.wrappedValue.isSelectedForRemoval.toggle() }
        }
    }

    private func pluginItemRow(plugin: Binding<PluginItem>) -> some View {
        HStack(spacing: 16) {
            SquareCheckbox(isChecked: plugin.isSelectedForRemoval, accent: clarifyMagenta)

            Image(nsImage: icons.icon(forFile: plugin.wrappedValue.url.path))
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(plugin.wrappedValue.name)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)
                        .lineLimit(1)
                    Text(plugin.wrappedValue.kind.rawValue.translated)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(clarifyMagenta)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(clarifyMagenta.opacity(0.18)))
                    if plugin.wrappedValue.isSystemWide {
                        Text("System".translated)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(ManagerSurface.secondaryText)
                    }
                }
                if let note = pluginNotes[plugin.wrappedValue.id] {
                    Text(verbatim: note)
                        .font(.system(size: 11))
                        .foregroundColor(ManagerSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    if let place = pluginLocations[plugin.wrappedValue.id] {
                        StagedPlaceButton(place: place, accent: clarifyMagenta)
                    }
                }
            }

            Spacer()

            Text(ThemeStyle.formatBytes(plugin.wrappedValue.sizeBytes))
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(ManagerSurface.secondaryText)

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([plugin.wrappedValue.url])
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(clarifyMagenta)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(clarifyMagenta.opacity(0.16))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Reveal in Finder: \(plugin.wrappedValue.url.path)")
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            plugin.wrappedValue.isSelectedForRemoval.toggle()
        }
    }

    /// Asks first when the switch would turn off an item that runs for every user; switches it otherwise.
    private func toggleStartupItem(id: UUID, enabled: Bool) {
        guard Self.canSwitch(isRunning: isRunning, toggling: togglingStartupIDs, id: id),
            let item = startupItems.first(where: { $0.id == id })
        else { return }
        switch Self.switchStep(for: item, enabled: enabled) {
        case .confirm: pendingSystemSwitch = item
        case .proceed: switchStartupItem(id: id, enabled: enabled)
        }
    }

    private func switchStartupItem(id: UUID, enabled: Bool) {
        guard Self.canSwitch(isRunning: isRunning, toggling: togglingStartupIDs, id: id),
            let idx = startupItems.firstIndex(where: { $0.id == id })
        else { return }
        let target = startupItems[idx]
        togglingStartupIDs.insert(id)
        Task {
            let outcome = await engine.setStartupItemEnabled(enabled, item: target)
            togglingStartupIDs.remove(id)
            guard let currentIdx = startupItems.firstIndex(where: { $0.id == id }) else { return }
            switch outcome {
            case .toggled(let newState):
                startupItems[currentIdx].isEnabled = newState
                startupNotes[id] = nil
            case .passwordNotGiven:
                startupNotes[id] = String(localized: "The administrator's password was not given.")
            case .refused:
                startupNotes[id] = Self.switchRefusedNote
            case .failed(let message):
                startupNotes[id] = message
            }
        }
    }

    private func removeSelectedPlugins() {
        guard !isRunning else { return }
        let selected = Self.pluginRemovalTargets(plugins, searchText: effectiveSearchText)
        guard !selected.isEmpty else { return }

        isRunning = true
        Task {
            let outcomes = await engine.removePlugins(selected)
            let result = RemovalResult(entries: selected.map { ($0.id, $0.url, $0.sizeBytes) }, outcomes: outcomes)
            plugins.removeAll { result.movedIDs.contains($0.id) }
            pluginNotes = result.notes
            pluginLocations = result.locations
            var done = Self.pluginsCompletion(
                removed: selected.filter { result.movedIDs.contains($0.id) }.map(\.name),
                notRemoved: selected.filter { result.notes[$0.id] != nil }.map(\.name))
            done.waiting = selected.compactMap { result.waiting[$0.id] }
            completion = done
            isRunning = false
            withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                stage = .completed
            }
        }
    }

    /// Removes the ticked startup items of `tab` the search shows, unless a Run, a Remove or a switch still runs;
    /// items that run for every user wait for the user's confirmation first.
    private func removeSelectedStartupItems(for tab: SectionTab) {
        guard Self.canRemove(isRunning: isRunning, toggling: togglingStartupIDs) else { return }
        let selectedItems = Self.startupRemovalTargets(startupItems, tab: tab, searchText: effectiveSearchText)
        guard !selectedItems.isEmpty else { return }
        switch Self.removalStep(for: selectedItems) {
        case .confirm: pendingSystemRemoval = selectedItems
        case .proceed: removeStartupItems(selectedItems)
        }
    }

    /// Removes `selectedItems`. Only the items the engine moved leave the list and count; the others stay ticked,
    /// each with why, and the completion names them.
    private func removeStartupItems(_ selectedItems: [StartupItem]) {
        guard Self.canRemove(isRunning: isRunning, toggling: togglingStartupIDs), !selectedItems.isEmpty else { return }
        isRunning = true
        Task {
            let outcomes = await engine.removeStartupItems(selectedItems)
            let result = RemovalResult(entries: selectedItems.map { ($0.id, $0.path, 0) }, outcomes: outcomes)
            startupItems.removeAll { result.movedIDs.contains($0.id) }
            startupNotes = result.notes
            startupLocations = result.locations
            let moved = selectedItems.filter { result.movedIDs.contains($0.id) }
            var done = Self.removalCompletion(
                removed: moved.map(\.name),
                notRemoved: selectedItems.filter { result.notes[$0.id] != nil }.map(\.name),
                removedSystemItems: moved.contains { $0.domain.needsAdministrator })
            done.waiting = selectedItems.compactMap { result.waiting[$0.id] }
            completion = done
            isRunning = false
            withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                stage = .completed
            }
        }
    }

    /// Opens System Settings at its Login Items pane, where macOS turns login items off.
    static func openLoginItemsPane() {
        PermissionMonitor.openInSystemSettings("x-apple.systempreferences:com.apple.LoginItems-Settings.extension")
    }

    /// What a completion shows: its title, its number and the words after it, and its lines.
    struct Completion {
        let title: String
        let metric: String
        let subtitle: String
        let details: [(label: String, value: String)]
        /// The outcome of each item a Remove left outside the Trash, for the completion's list of where they wait.
        var waiting: [RemovalOutcome.Status] = []
    }

    /// The completion of a Run that finished `finished` and not `failed`: its title says whether every task, some or
    /// none finished, a line names those that did not (ADR-CLARIFY-2026-10-29-004), and for each reason in `reasons`
    /// but a failed command, a line names the tasks it stopped (spec 30-014, R2.e).
    static func runCompletion(
        finished: [MaintenanceTaskType], failed: [MaintenanceTaskType],
        reasons: [MaintenanceTaskType: MaintenanceTaskFailure]
    ) -> Completion {
        let title =
            finished.isEmpty
            ? "No task finished" : (failed.isEmpty ? "All tasks done!" : "Tasks partly done")
        let label =
            failed.count == 1
            ? String(localized: "One task did not finish") : String(localized: "\(failed.count) tasks did not finish")
        var details: [(label: String, value: String)] =
            failed.isEmpty ? [] : [(label, failed.map(\.rawValue.translated).joined(separator: ", "))]
        for reason in MaintenanceTaskFailure.allCases {
            let stopped = failed.filter { reasons[$0] == reason }
            if let line = reasonLine(reason), !stopped.isEmpty {
                details.append((line, stopped.map(\.rawValue.translated).joined(separator: ", ")))
            }
        }
        let metric =
            finished.count == 1
            ? String(localized: "\(finished.count) Task") : String(localized: "\(finished.count) Tasks")
        return Completion(
            title: title, metric: metric,
            subtitle: failed.isEmpty && !finished.isEmpty ? "completed successfully" : "completed", details: details)
    }

    /// The completion's line for the tasks `reason` stopped; none for a failed command, which the line naming the
    /// tasks that did not finish already covers.
    static func reasonLine(_ reason: MaintenanceTaskFailure) -> String? {
        switch reason {
        case .commandFailed: nil
        case .passwordNotGiven: "The administrator's password was not given"
        case .mailOpen: "Mail was open"
        case .mailUnreadable: "Clarify could not read Mail's folder"
        case .noMailIndex: "Mail has no index to compact"
        }
    }

    /// The completion of a Remove that moved the startup items named `removed` and left those named `notRemoved`: its
    /// title says whether every item, some or none moved, and its lines name both (ADR-CLARIFY-2026-10-29-004).
    static func removalCompletion(removed: [String], notRemoved: [String], removedSystemItems: Bool = false)
        -> Completion
    {
        let title =
            removed.isEmpty
            ? "No item was removed"
            : (notRemoved.isEmpty ? "Background items removed" : "Background items partly removed")
        var details: [(label: String, value: String)] = []
        if !removed.isEmpty {
            details.append(("Removed", removed.joined(separator: ", ")))
        }
        if let line = RemovalNotes.notRemovedLine(count: notRemoved.count) {
            details.append((line, notRemoved.joined(separator: ", ")))
        }
        if removedSystemItems {
            details.append(("Put Back", Self.putBackNote))
        }
        let metric =
            removed.count == 1
            ? String(localized: "\(removed.count) Item") : String(localized: "\(removed.count) Items")
        return Completion(title: title, metric: metric, subtitle: "moved to the Trash", details: details)
    }

    /// What a system item put back from the Trash needs: root moved it to the Trash as the user's, so it comes back the
    /// user's, and launchd runs it again only once an administrator gives it back to root (spec 30-006, HXS2).
    static var putBackNote: String {
        String(
            localized:
                "Put back from the Trash, a system item stays yours until an administrator gives it back to root, and launchd does not load it until then."
        )
    }

    /// The note of a switch Clarify refused: the item's job is one Clarify never changes.
    static var switchRefusedNote: String {
        String(localized: "Clarify does not change this background item.")
    }

    /// The names of the items in `targets` that run for every user of this Mac, which Remove asks about first.
    static func systemItemNames(_ targets: [StartupItem]) -> [String] {
        targets.filter { $0.domain.needsAdministrator }.map(\.name)
    }

    /// The next step of a Remove or of a switch: ask first, naming the items that run for every user, or go ahead
    /// (spec 30-006, R5.b).
    enum StartupChangeStep: Equatable {
        case confirm(names: [String])
        case proceed
    }

    /// Remove's next step for `targets`: ask first when any of them runs for every user.
    static func removalStep(for targets: [StartupItem]) -> StartupChangeStep {
        let names = systemItemNames(targets)
        return names.isEmpty ? .proceed : .confirm(names: names)
    }

    /// A switch's next step for `item`: ask first before turning off an item that runs for every user.
    static func switchStep(for item: StartupItem, enabled: Bool) -> StartupChangeStep {
        !enabled && item.domain.needsAdministrator ? .confirm(names: [item.name]) : .proceed
    }

    /// The question before a Remove of items that run for every user, naming them.
    static func systemRemovalMessage(_ names: [String]) -> String {
        String(
            localized:
                "\(names.joined(separator: ", ")) run for every user of this Mac. Clarify stops them and moves them to the Trash."
        )
    }

    /// The question before a switch turns off an item that runs for every user, naming it.
    static func systemSwitchMessage(_ name: String) -> String {
        String(
            localized:
                "\(name) runs for every user of this Mac. Clarify stops it now and keeps it from starting until you turn it on again."
        )
    }

    /// Whether a row shows a switch: a background item with a label Clarify may switch in its domain (spec 30-006,
    /// UA22).
    static func showsSwitch(_ item: StartupItem) -> Bool {
        guard item.canBeToggled, let label = item.launchdLabel else { return false }
        return PrivilegedPathPolicy.allowsTogglingStartupItem(label: label, domain: item.domain)
    }

    /// Whether the switch of the item `id` may run: no Run or Remove runs, and its own switch is not running (UA23).
    static func canSwitch(isRunning: Bool, toggling: Set<UUID>, id: UUID) -> Bool {
        !isRunning && !toggling.contains(id)
    }

    /// Whether Remove may run: no Run or Remove runs, and no switch is running (UA23).
    static func canRemove(isRunning: Bool, toggling: Set<UUID>) -> Bool {
        !isRunning && toggling.isEmpty
    }

    /// The stage a scan ends on: Extensions when the Extensions link started it, the summary otherwise (UA4).
    static func stageAfterScan(opensExtensions: Bool) -> Stage {
        opensExtensions ? .fullManager(.extensions) : .bentoSummary
    }

    /// The kind of startup item `tab` lists.
    static func startupKind(for tab: SectionTab) -> StartupItem.StartupKind {
        tab == .loginItems ? .loginItem : .backgroundAgent
    }

    /// What the Select menu of `tab` says of its items the search shows, the ones its All and None tick and untick for
    /// removal.
    static func startupSelectionSummary(_ items: [StartupItem], tab: SectionTab, searchText: String = "")
        -> SelectionSummary
    {
        let rows = visibleStartupItems(items, tab: tab, searchText: searchText).map(\.element)
        return SelectionSummary(selected: rows.filter(\.isSelectedForRemoval).count, of: rows.count)
    }

    static func selectedStartupCount(_ items: [StartupItem], tab: SectionTab, searchText: String = "") -> Int {
        startupRemovalTargets(items, tab: tab, searchText: searchText).count
    }

    /// Ticks or unticks the items of `tab` the search shows, and only those.
    static func setAllStartupSelection(
        _ items: inout [StartupItem], tab: SectionTab, selected: Bool, searchText: String = ""
    ) {
        for entry in visibleStartupItems(items, tab: tab, searchText: searchText) {
            items[entry.index].isSelectedForRemoval = selected
        }
    }

    /// The startup items Remove removes on `tab`: those of its kind that are ticked and that the search shows.
    static func startupRemovalTargets(_ items: [StartupItem], tab: SectionTab, searchText: String = "")
        -> [StartupItem]
    {
        visibleStartupItems(items, tab: tab, searchText: searchText).map(\.element).filter(\.isSelectedForRemoval)
    }

    /// The ticked tasks the search shows, in the order of `tasks`: Run and its count take only these, never a ticked task
    /// the search hides; outside a manager the search is empty, so the bento's Run Tasks takes every ticked task
    /// (SPEC-CLARIFY-2026-11-30-001, R5; T11 review).
    static func shownTickedTasks(
        _ tasks: [MaintenanceTaskItem], searchText: String,
        shownName: (MaintenanceTaskType) -> String = { $0.rawValue.translated }
    ) -> [MaintenanceTaskItem] {
        let shown = Set(visibleTasks(tasks, searchText: searchText, shownName: shownName).map(\.index))
        return tasks.indices.filter { shown.contains($0) && tasks[$0].isSelected }.map { tasks[$0] }
    }

    /// The tasks whose shown name contains `searchText`, with their places in `tasks`, by that name: `shownName` gives
    /// it, as the rows show it, in the language Clarify runs in.
    static func visibleTasks(
        _ tasks: [MaintenanceTaskItem], searchText: String,
        shownName: (MaintenanceTaskType) -> String = { $0.rawValue.translated }
    ) -> [Indexed<MaintenanceTaskItem>] {
        tasks.indices.compactMap { index in
            let task = tasks[index]
            guard searchText.isEmpty || shownName(task.kind).localizedCaseInsensitiveContains(searchText) else {
                return nil
            }
            return Indexed(index: index, element: task)
        }
        .sorted { shownName($0.element.kind).localizedStandardCompare(shownName($1.element.kind)) == .orderedAscending }
    }

    /// The startup items of `tab`'s kind whose name contains `searchText`, with their places in `items`, by name.
    static func visibleStartupItems(_ items: [StartupItem], tab: SectionTab, searchText: String)
        -> [Indexed<StartupItem>]
    {
        let targetKind = startupKind(for: tab)
        return items.indices.compactMap { index in
            let item = items[index]
            guard
                item.kind == targetKind
                    && (searchText.isEmpty || item.name.localizedCaseInsensitiveContains(searchText))
            else { return nil }
            return Indexed(index: index, element: item)
        }
        .sorted { $0.element.name.localizedStandardCompare($1.element.name) == .orderedAscending }
    }

    private func tabBadgeText(for tab: SectionTab) -> String {
        switch tab {
        case .maintenance: return "\(tasks.count)"
        case .loginItems: return "\(loginItemsList.count)"
        case .backgroundItems: return "\(backgroundItemsList.count)"
        case .extensions: return "\(plugins.count)"
        }
    }

    private func categoryLongSubtitle(for tab: SectionTab) -> String {
        switch tab {
        case .maintenance:
            return
                "macOS looks after itself, and these tasks help it along.\nClarify runs only the ones you tick."
        case .loginItems:
            return
                "See the apps that open every time you log in.\nTurn off the ones you don’t need at login."
        case .backgroundItems:
            return
                "Agents and services that start in the background, by the app they belong to.\nTurn off or remove the ones you don’t need."
        case .extensions:
            return
                "Review preference panes, Quick Look generators, Spotlight importers, screen savers and audio plug-ins installed on your Mac."
        }
    }

    static func visiblePlugins(
        _ plugins: [PluginItem], searchText: String,
        shownKind: (PluginKind) -> String = { $0.rawValue.translated }
    ) -> [Indexed<PluginItem>] {
        plugins.indices.compactMap { index in
            let item = plugins[index]
            guard
                searchText.isEmpty
                    || item.name.localizedCaseInsensitiveContains(searchText)
                    || shownKind(item.kind).localizedCaseInsensitiveContains(searchText)
                    || item.kind.rawValue.localizedCaseInsensitiveContains(searchText)
            else { return nil }
            return Indexed(index: index, element: item)
        }
        .sorted { $0.element.name.localizedStandardCompare($1.element.name) == .orderedAscending }
    }

    /// The plug-ins Remove removes: those ticked that the search shows.
    static func pluginRemovalTargets(_ plugins: [PluginItem], searchText: String = "") -> [PluginItem] {
        visiblePlugins(plugins, searchText: searchText).map(\.element).filter(\.isSelectedForRemoval)
    }

    /// What the Select menu of Extensions says of the plug-ins the search shows.
    static func pluginSelectionSummary(_ plugins: [PluginItem], searchText: String = "") -> SelectionSummary {
        let rows = visiblePlugins(plugins, searchText: searchText).map(\.element)
        return SelectionSummary(selected: rows.filter(\.isSelectedForRemoval).count, of: rows.count)
    }

    /// Ticks or unticks the plug-ins the search shows, and only those.
    static func setAllPluginSelection(_ plugins: inout [PluginItem], selected: Bool, searchText: String = "") {
        for entry in visiblePlugins(plugins, searchText: searchText) {
            plugins[entry.index].isSelectedForRemoval = selected
        }
    }

    static func pluginsCompletion(removed: [String], notRemoved: [String]) -> Completion {
        let title =
            removed.isEmpty
            ? "No item was removed"
            : (notRemoved.isEmpty ? "Extensions removed" : "Extensions partly removed")
        var details: [(label: String, value: String)] = []
        if !removed.isEmpty {
            details.append(("Removed", removed.joined(separator: ", ")))
        }
        if let line = RemovalNotes.notRemovedLine(count: notRemoved.count) {
            details.append((line, notRemoved.joined(separator: ", ")))
        }
        let metric =
            removed.count == 1
            ? String(localized: "\(removed.count) Item") : String(localized: "\(removed.count) Items")
        return Completion(title: title, metric: metric, subtitle: "moved to the Trash", details: details)
    }

    /// Stops the scan that runs, if one does: its task is cancelled, and nothing it reports later reaches the screen.
    private func stopScan() {
        opensExtensionsAfterScan = false
        scanTask?.cancel()
        scanTask = nil
        scanGeneration += 1
    }

    private func startScan() {
        stopScan()
        let generation = scanGeneration
        icons.removeAll()
        withAnimation {
            stage = .scanning
            scanProgress = 0.2
        }
        scanTask = Task {
            let summary = await engine.evaluateSystemOptimizationOpportunities { p in
                Task { @MainActor in
                    guard generation == self.scanGeneration else { return }
                    self.scanProgress = p
                }
            }
            guard !Task.isCancelled, generation == scanGeneration else { return }
            self.tasks = summary.tasks
            self.startupItems = summary.startupItems
            self.plugins = summary.plugins
            self.startupNotes = [:]
            self.pluginNotes = [:]
            self.startupLocations = [:]
            self.pluginLocations = [:]
            let next = Self.stageAfterScan(opensExtensions: self.opensExtensionsAfterScan)
            self.opensExtensionsAfterScan = false
            withAnimation(.spring(response: 0.35, dampingFraction: 0.84)) {
                self.stage = next
            }
        }
    }

    /// Runs the ticked tasks, unless none is ticked or a Run or a Remove still runs. With Compact Mail Index ticked while
    /// Mail is open, it first asks to quit Mail or to skip that task, and runs nothing meanwhile (spec 30-014, R3).
    private func runSelectedTasks() {
        let toRun = Self.shownTickedTasks(tasks, searchText: effectiveSearchText).map(\.kind)
        guard !toRun.isEmpty, !isRunning else { return }
        isRunning = true
        Task {
            if toRun.contains(.vacuumMailDatabase) {
                let open = await appQuitter.runningApps(among: Self.appsToQuit)
                if !open.isEmpty {
                    pendingRun = toRun
                    openApps = open
                    return
                }
            }
            await finishRun(toRun)
        }
    }

    /// The apps a Run asks to quit before Compact Mail Index, which never runs while they are open: Mail.
    static let appsToQuit = ["com.apple.mail"]

    /// Asks `apps` to quit, one after another, then keeps in the prompt those still open; once none is, the Run waiting
    /// on the prompt goes on with every task.
    private func quitApps(_ apps: [RunningApp]) {
        guard !apps.isEmpty, !isQuittingApps else { return }
        let listed = openApps.map(\.bundleID)
        isQuittingApps = true
        Task {
            for app in apps {
                _ = await appQuitter.quit(app.bundleID, timeout: .seconds(10))
            }
            let stillOpen = await appQuitter.runningApps(among: listed)
            openApps = stillOpen
            isQuittingApps = false
            if stillOpen.isEmpty {
                await finishRun(pendingRun)
            }
        }
    }

    /// Skip: the Run waiting on the prompt goes on without Compact Mail Index, which it reports not done as Mail was
    /// open.
    private func skipQuittingApps() {
        guard !isQuittingApps else { return }
        openApps = []
        Task {
            await finishRun(pendingRun, skipping: [.vacuumMailDatabase])
        }
    }

    /// Cancel: the Run waiting on the prompt runs nothing, asks no app anything and leaves every tick as it was
    /// (ADR-CLARIFY-2026-11-30-003).
    private func cancelPendingRun() {
        guard !isQuittingApps else { return }
        openApps = []
        pendingRun = []
        isRunning = false
    }

    /// Runs `tasks` but `skipped`, then shows what the Run did.
    private func finishRun(_ tasks: [MaintenanceTaskType], skipping skipped: Set<MaintenanceTaskType> = []) async {
        pendingRun = []
        let failures = await Self.runTasks(tasks, skipping: skipped, engine: engine, helperClient: helperClient)
        completion = Self.runCompletion(
            finished: tasks.filter { failures[$0] == nil }, failed: tasks.filter { failures[$0] != nil },
            reasons: failures)
        isRunning = false
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
            stage = .completed
        }
    }

    /// Runs `tasks` but those in `skipped` through `engine`, each whatever became of the others, and returns why each
    /// that did not finish did not; a skipped task was left because Mail was open (spec 30-014, R3.b).
    static func runTasks(
        _ tasks: [MaintenanceTaskType], skipping skipped: Set<MaintenanceTaskType> = [],
        engine: any PerformanceMaintaining, helperClient: any PrivilegedCommandRunning
    ) async -> [MaintenanceTaskType: MaintenanceTaskFailure] {
        let toRun = tasks.filter { !skipped.contains($0) }
        var failures = toRun.isEmpty ? [:] : await engine.executeTasks(toRun, helperClient: helperClient)
        for task in tasks where skipped.contains(task) {
            failures[task] = .mailOpen
        }
        return failures
    }

    /// The line under the quit prompt's title, which says why Run asks to quit Mail.
    static var quitMailMessage: Text {
        Text("Clarify compacts Mail's index only while Mail is closed.")
    }

}
