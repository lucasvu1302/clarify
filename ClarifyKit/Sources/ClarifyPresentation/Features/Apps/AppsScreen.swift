import AppKit
import ClarifyDomain
import SwiftUI
import UniformTypeIdentifiers

private struct PassiveAppQuitter: AppQuitting {
    func runningApps(among bundleIDs: [String]) async -> [RunningApp] { [] }
    func quit(_ bundleID: String, timeout: Duration) async -> Bool { true }
    func runningApps(matching targets: [AppBundleTarget]) async -> [RunningApp] { [] }
    func quit(_ target: AppBundleTarget, timeout: Duration) async -> Bool { true }
}

// The screen's stages are drawn by extensions in AppsScreen+*.swift, so its state, its helpers and its icon
// views are internal rather than private (ADR-CLARIFY-2026-10-28-003); nothing outside these files uses them.

/// Apps' screen:
/// Intro -> Scanning -> 4-Card Bento Summary Dashboard
/// -> Single-Pane Focused "Apps Manager" on Card Review
/// -> 3-Column Full "Apps Manager" on "Manage Apps"
public struct AppsScreen: View {
    public var onResultsStateChanged: ((Bool) -> Void)?

    public enum Stage: Equatable {
        case intro
        case scanning
        case bentoSummary
        case focusedReview(SubModuleTab)
        case fullManager(SubModuleTab)
        case completed
    }

    public enum SubModuleTab: String, CaseIterable, Identifiable, Equatable {
        case uninstaller = "Uninstaller"
        case updater = "Updater"
        case leftovers = "Leftovers"
        case installers = "Installation Files"
        case defaultApps = "Default Apps"

        public var id: String { rawValue }
    }

    public enum VendorFilter: String, CaseIterable, Identifiable {
        case all = "All Applications"
        case unused = "Unused"
        case selected = "Selected"
        case appStore = "App Store"
        case otherStore = "Other"
        case apple = "Apple"
        case google = "Google"
        case other = "Other Vendors"

        public var id: String { rawValue }
    }

    /// How the lists are sorted; the raw values are what the Sort by menu shows.
    enum AppSortOrder: String, CaseIterable {
        case name = "Name"
        case size = "Size"
    }

    @State var stage: Stage = .intro
    @State var scanProgress: Double = 0.0
    @State var activeTab: SubModuleTab = .uninstaller
    /// Whether a removal runs; the action does nothing until it ends.
    @State var isRemoving = false
    /// The scan that runs, and the number of the last one started; what an older scan reports is dropped.
    @State var scanTask: Task<Void, Never>?
    @State var scanGeneration = 0
    @State var vendorFilter: VendorFilter = .all
    @State var apps: [InstalledAppInfo] = []
    @State var leftovers: [LeftoverGroup] = []
    /// Whether the last scan could look for leftovers: false when Clarify could not list the apps on the Mac.
    @State var leftoversChecked = true
    @State var installers: [LeftoverGroup] = []
    /// The Uninstaller's ticks; the Updater ticks nothing, as Clarify updates nothing.
    @State var selectedAppIDs: Set<UUID> = []
    @State var expandedAppIDs: Set<UUID> = []
    @State var selectedLeftoverIDs: Set<UUID> = []
    @State var expandedLeftoverIDs: Set<UUID> = []
    @State var deselectedSubcategoryIDs: Set<UUID> = []
    @State var selectedInstallerIDs: Set<UUID> = []
    @State var searchText: String = ""
    @State var showingSearch: Bool = false
    @State var sortOrder: AppSortOrder = .name
    @State var removedSummaryText: String = ""
    /// Why each app or group the last removal left stayed, shown under its name.
    @State var removalNotes: [UUID: String] = [:]
    /// Where an app or a group the last removal left in a staging folder waits, for its row's Show in Finder.
    @State var removalLocations: [UUID: URL] = [:]
    /// The bytes of the apps and groups the last removal left.
    @State var keptBytes: Int64 = 0
    /// How many apps or groups the completion says the last removal left; a Reset leaves the rows' notes alone and
    /// counts none.
    @State var notRemovedCount = 0
    /// What the last removal did, item by item.
    @State var removalTally = AppsListing.RemovalTally()
    enum PendingAppAction {
        case uninstall(SubModuleTab, [InstalledAppInfo], [LeftoverGroup])
        case reset(InstalledAppInfo, Bool)
    }

    @State var selectedUpdaterAppID: UUID?
    /// The icons of the apps and installers shown, fetched once per scan.
    @State var icons = FileIconCache()
    @State var expertMode = false
    @State var expertSelections: [UUID: NestedSelection] = [:]
    /// The folders Expert Mode opened and their items, shared by every app that lists them.
    @State var folderLoader = ExpertFolderLoader()
    @State var showingSkippedUpdates = false
    @State var skippedVersionsSnapshot: [String: String] = [:]
    @State var resetTargetApp: InstalledAppInfo?
    @State var keepPreferencesOnReset = false
    @State var openAppsPromptList: [RunningApp] = []
    @State var openAppsTargets: [AppBundleTarget] = []
    @State var isQuittingApps = false
    @State var pendingAppAction: PendingAppAction?
    @State var defaultAppBindings: [DefaultAppBinding] = []
    /// The role whose default app is being changed; the menus wait for it.
    @State var changingDefaultAppRole: DefaultAppRole?
    /// The roles whose last change did not take.
    @State var failedDefaultAppRoles: Set<DefaultAppRole> = []
    /// The app a link, Open With or a drop pointed at: shown, expanded and marked, never ticked.
    @State var highlightedAppID: UUID?
    /// A link that waits for a scan, a removal or a reset to end before it is followed.
    @State var pendingDeepLink: DeepLink?

    let engine: any ApplicationsManaging
    let appQuitter: any AppQuitting
    let settings: (any SettingsRepository)?
    let theme: ModuleTheme = .apps
    var clarifyMagenta: Color { theme.primaryAccent }
    let clarifyDisabledPink = ManagerSurface.disabledActionFill

    public init(
        engine: any ApplicationsManaging,
        appQuitter: (any AppQuitting)? = nil,
        settings: (any SettingsRepository)? = nil,
        onResultsStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.engine = engine
        self.appQuitter = appQuitter ?? PassiveAppQuitter()
        self.settings = settings
        self.onResultsStateChanged = onResultsStateChanged
    }

    /// A screen that opens on `initialStage` with these apps and groups already scanned and this selection, its
    /// search field shown or not and holding `searchText`, for the tests.
    init(
        engine: any ApplicationsManaging, initialStage: Stage, apps: [InstalledAppInfo],
        leftovers: [LeftoverGroup] = [], installers: [LeftoverGroup] = [], selectedAppIDs: Set<UUID> = [],
        selectedLeftoverIDs: Set<UUID> = [], selectedInstallerIDs: Set<UUID> = [],
        icons: FileIconCache = FileIconCache(), showingSearch: Bool = false, searchText: String = "",
        leftoversChecked: Bool = true, expertMode: Bool = false,
        expertSelections: [UUID: NestedSelection] = [:], expandedAppIDs: Set<UUID> = [],
        appQuitter: (any AppQuitting)? = nil, settings: (any SettingsRepository)? = nil,
        defaultAppBindings: [DefaultAppBinding] = [],
        onResultsStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.engine = engine
        self.appQuitter = appQuitter ?? PassiveAppQuitter()
        self.settings = settings
        self.onResultsStateChanged = onResultsStateChanged
        _icons = State(initialValue: icons)
        _searchText = State(initialValue: searchText)
        _stage = State(initialValue: initialStage)
        _apps = State(initialValue: apps)
        _leftovers = State(initialValue: leftovers)
        _leftoversChecked = State(initialValue: leftoversChecked)
        _installers = State(initialValue: installers)
        _selectedAppIDs = State(initialValue: selectedAppIDs)
        _selectedLeftoverIDs = State(initialValue: selectedLeftoverIDs)
        _selectedInstallerIDs = State(initialValue: selectedInstallerIDs)
        _showingSearch = State(initialValue: showingSearch)
        _expertMode = State(initialValue: expertMode)
        _expertSelections = State(initialValue: expertSelections)
        _expandedAppIDs = State(initialValue: expandedAppIDs)
        _skippedVersionsSnapshot = State(initialValue: settings?.loadSkippedAppUpdates() ?? [:])
        _defaultAppBindings = State(initialValue: defaultAppBindings)
    }

    /// The items of each folder Expert Mode loaded.
    var loadedFolderItems: [URL: [FolderItem]] {
        folderLoader.loaded
    }

    /// The Ignore Lists as Settings keeps them; an app on one is never asked to quit.
    var currentIgnoreList: IgnoreList {
        IgnoreList(settings?.loadIgnoredPaths() ?? [:])
    }

    /// The text the lists filter by: the search field's, only while the field shows.
    var effectiveSearchText: String {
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

    /// Whether the Uninstaller's list hides `app` with this filter and search, as the manager applies them: a focus that
    /// starts on the overview or a completion clears a search the manager would apply once it opens (T11 review).
    static func hidesInUninstaller(
        _ app: InstalledAppInfo, apps: [InstalledAppInfo], vendorFilter: VendorFilter, selectedAppIDs: Set<UUID>,
        searchText: String, showingSearch: Bool, sortOrder: AppSortOrder
    ) -> Bool {
        let search = effectiveSearch(searchText, showing: showingSearch, stage: .focusedReview(.uninstaller))
        return !AppsListing.filtered(
            apps, vendorFilter: vendorFilter, selectedAppIDs: selectedAppIDs, searchText: search, sortOrder: sortOrder
        ).contains { $0.id == app.id }
    }

    var filteredApps: [InstalledAppInfo] {
        AppsListing.filtered(
            apps, vendorFilter: vendorFilter, selectedAppIDs: selectedAppIDs, searchText: effectiveSearchText,
            sortOrder: sortOrder)
    }

    var sortedLeftovers: [LeftoverGroup] {
        AppsListing.sortedGroups(leftovers, searchText: effectiveSearchText, sortOrder: sortOrder)
    }

    var sortedInstallers: [LeftoverGroup] {
        AppsListing.sortedGroups(installers, searchText: effectiveSearchText, sortOrder: sortOrder)
    }

    var updatableApps: [InstalledAppInfo] {
        AppsListing.updatable(
            apps, skippedVersions: skippedVersionsSnapshot, includeSkipped: showingSkippedUpdates)
    }

    var installersTotalBytes: Int64 {
        installers.reduce(Int64(0)) { $0 + $1.totalSizeBytes }
    }

    /// The ticked rows the open tab shows: an action, a count and a size take only these, never a ticked row the search
    /// or the vendor filter hides (SPEC-CLARIFY-2026-11-30-001, R5).
    var visibleSelectedAppIDs: Set<UUID> { selectedAppIDs.intersection(filteredApps.map(\.id)) }
    var visibleSelectedLeftoverIDs: Set<UUID> { selectedLeftoverIDs.intersection(sortedLeftovers.map(\.id)) }
    var visibleSelectedInstallerIDs: Set<UUID> { selectedInstallerIDs.intersection(sortedInstallers.map(\.id)) }

    /// The bytes the selection on the open tab would remove.
    var selectedTotalBytes: Int64 {
        AppsListing.selectedBytes(
            tab: activeTab, apps: apps, leftovers: leftovers, installers: installers,
            selectedAppIDs: visibleSelectedAppIDs,
            selectedLeftoverIDs: visibleSelectedLeftoverIDs, deselectedSubcategoryIDs: deselectedSubcategoryIDs,
            selectedInstallerIDs: visibleSelectedInstallerIDs, expertMode: expertMode,
            expertSelections: expertSelections, loadedFolderItems: loadedFolderItems)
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
                focusedApplicationsManagerSheet(tab: tab)
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged) {
                        activeTab = tab
                    }
            case .fullManager(let tab):
                fullApplicationsManagerSheet(tab: tab)
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged) {
                        activeTab = tab
                    }
            case .completed:
                let completion = AppsListing.completion(removalTally)
                JunkSweepCompleteView(
                    title: completion.title,
                    cleanedMetric: removedSummaryText,
                    subtitle: completion.subtitle,
                    details: RemovalNotes.notRemovedDetail(count: notRemovedCount, keptBytes: keptBytes)
                        + removalTally.filesLeft.map { ($0.note, $0.names.joined(separator: ", ")) },
                    waiting: removalTally.waiting,
                    accentColor: theme.primaryAccent
                ) {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        stage = .bentoSummary
                    }
                    followPendingDeepLink()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if let resetApp = resetTargetApp {
                resetConfirmationOverlay(for: resetApp)
            } else if !openAppsPromptList.isEmpty {
                ZStack {
                    // The list, its ticks and its buttons stay as they are while the prompt waits.
                    QuitAppsPromptScrim()
                    QuitAppsPrompt(
                        apps: openAppsPromptList,
                        message: Text("Quit open applications first so their files are not in use.".translated),
                        ignoreTitle: Text("Continue".translated),
                        icon: { app in
                            app.path.map { icons.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .applicationBundle)
                        },
                        accent: clarifyMagenta,
                        isQuitting: isQuittingApps,
                        onQuit: { quitPromptApps([$0]) },
                        onQuitAll: { quitPromptApps(openAppsPromptList) },
                        onIgnore: continuePendingAppActionWithoutQuitting,
                        onCancel: cancelPendingAppAction
                    )
                }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            let appURLs = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "app" }
            guard let first = appURLs.first else { return false }
            openApplicationBundle(first)
            return true
        }
        .onReceive(NotificationCenter.default.publisher(for: MainShellView.appsDeepLinkNotification)) {
            notification in
            guard let link = notification.object as? DeepLink else { return }
            handleDeepLink(link)
        }
    }

    // MARK: - Stage 1: Intro Screen

    var introContent: some View {
        StandardIntroView(
            theme: theme,
            title: "Apps",
            subtitle:
                "See the apps on this Mac, check them for updates, and remove the ones you don’t need with their files.",
            categories: [
                IntroCategoryItem(
                    fallbackSymbol: "trash.square.fill",
                    title: "App Uninstaller"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "arrow.down.app.fill",
                    title: "App Updater"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "shippingbox.and.arrow.backward.fill",
                    title: "File Leftovers"
                ),
            ],
            fallbackHeroSymbol: IconCatalog.sectionSymbol(.apps),
            buttonTitle: "Scan",
            onScan: startScan
        )
    }

    // MARK: - Stage 2: Scanning Screen

    var scanningContent: some View {
        StandardScanningView(
            theme: theme,
            title: "Analyzing applications...",
            subtitle: "Inspecting /Applications bundles, updates, and orphaned support files...",
            progress: scanProgress,
            fallbackSymbol: IconCatalog.sectionSymbol(.apps)
        ) {
            stopScan()
            withAnimation { stage = .intro }
        }
    }

    func activeTabDescription(for tab: SubModuleTab) -> String {
        switch tab {
        case .uninstaller:
            return
                "Remove apps together with the support files and settings they keep.\nTick the apps you no longer need."
        case .updater:
            return
                "Apps with a newer version than the one on this Mac.\nUpdate each one in the App Store or from the app itself."
        case .leftovers:
            return
                "Find the files that apps you already moved to the Trash left behind.\nYou review each one before it goes to the Trash."
        case .installers:
            return
                "Disk images and installer packages found on this Mac.\nTick the ones you have already installed."
        case .defaultApps:
            return
                "Choose which installed application opens web links, email, PDFs, archives and plain text."
        }
    }

    /// Stops the scan that runs, if one does: its task is cancelled, and nothing it reports later reaches the screen.
    func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        scanGeneration += 1
        folderLoader.reset()
        pendingDeepLink = nil
    }

    /// Opens or closes a folder in Expert Mode, loading its items once (`ExpertFolderLoader`).
    func toggleExpertFolder(_ folder: URL) {
        folderLoader.toggle(folder, engine: engine)
    }

    /// Scans again, unless a removal or a reset runs: a new scan would give every app a new identity, and what the
    /// removal moved would stay listed.
    func startScan() {
        guard !isRemoving else { return }
        let waitingLink = pendingDeepLink
        stopScan()
        pendingDeepLink = waitingLink
        let generation = scanGeneration
        withAnimation {
            stage = .scanning
            scanProgress = 0.2
        }
        scanTask = Task {
            let discoveredApps = await engine.scanInstalledApplications { p in
                Task { @MainActor in
                    guard generation == self.scanGeneration else { return }
                    self.scanProgress = p * 0.65
                }
            }
            guard !Task.isCancelled, generation == scanGeneration else { return }
            let bundleIDs = Set(discoveredApps.map(\.bundleIdentifier))
            let orphanGroups = await engine.scanOrphanLeftovers(allInstalledBundleIDs: bundleIDs)
            let installerGroups = await engine.scanInstallationFiles()
            guard !Task.isCancelled, generation == scanGeneration else { return }
            self.apps = discoveredApps
            self.leftovers = orphanGroups ?? []
            self.leftoversChecked = orphanGroups != nil
            self.installers = installerGroups
            self.icons.removeAll()
            self.reloadSkippedVersions()
            self.expertSelections = Dictionary(
                uniqueKeysWithValues: discoveredApps.map {
                    ($0.id, AppsListing.defaultExpertSelection(for: $0))
                }
            )
            self.folderLoader.reset()
            let ticked = AppsListing.selectionAfterScan(leftovers: orphanGroups ?? [])
            self.selectedLeftoverIDs = ticked.leftovers
            self.expandedLeftoverIDs = []
            self.removalNotes = [:]
            self.removalLocations = [:]
            self.expandedAppIDs = []
            self.selectedInstallerIDs = []
            self.selectedAppIDs = ticked.apps
            self.selectedUpdaterAppID = self.updatableApps.first?.id
            self.highlightedAppID = nil
            self.scanProgress = 1.0
            withAnimation(.spring(response: 0.35, dampingFraction: 0.84)) {
                self.stage = .bentoSummary
            }
            // A link that asked for this scan lands where it asked.
            if let link = self.pendingDeepLink {
                self.pendingDeepLink = nil
                self.followDeepLink(link, afterScan: true)
            }
        }
    }

    /// Acts on what the open tab ticked, unless a removal still runs; the Updater has nothing to act on. The result
    /// lands on that tab, whichever tab is open when the removal ends.
    func performAction() {
        guard !isRemoving else { return }
        let tab = activeTab
        guard
            AppsListing.canAct(
                tab: tab, selectedBytes: selectedTotalBytes, leftovers: leftovers,
                selectedLeftoverIDs: visibleSelectedLeftoverIDs, deselectedSubcategoryIDs: deselectedSubcategoryIDs)
        else { return }

        let request = AppsListing.removalRequest(
            tab: tab, apps: apps, leftovers: leftovers, installers: installers,
            selectedAppIDs: visibleSelectedAppIDs, selectedLeftoverIDs: visibleSelectedLeftoverIDs,
            deselectedSubcategoryIDs: deselectedSubcategoryIDs, selectedInstallerIDs: visibleSelectedInstallerIDs,
            expertMode: expertMode,
            expertSelections: expertSelections, loadedFolderItems: loadedFolderItems)

        isRemoving = true
        Task {
            if tab == .uninstaller, !request.apps.isEmpty {
                let targets = AppsListing.quitTargets(of: request.apps, ignoreList: currentIgnoreList)
                let open = targets.isEmpty ? [] : await appQuitter.runningApps(matching: targets)
                if !open.isEmpty {
                    // The removal waits on the prompt: nothing else starts meanwhile.
                    openAppsTargets = targets
                    pendingAppAction = .uninstall(tab, request.apps, request.groups)
                    openAppsPromptList = open
                    return
                }
            }
            await runUninstallOrRemove(tab: tab, requestApps: request.apps, requestGroups: request.groups)
        }
    }

    /// Removes what was asked, but the apps of `stillOpen`, which stay where they are with why
    /// (ADR-CLARIFY-2026-11-30-003).
    func runUninstallOrRemove(
        tab: SubModuleTab,
        requestApps: [InstalledAppInfo],
        requestGroups: [LeftoverGroup],
        stillOpen: [InstalledAppInfo] = []
    ) async {
        let openIDs = Set(stillOpen.map(\.id))
        let removable = requestApps.filter { !openIDs.contains($0.id) }
        var outcomes: [RemovalOutcome] = []
        if !removable.isEmpty || !requestGroups.isEmpty {
            outcomes = await engine.removeApplicationsAndFiles(apps: removable, leftoverGroups: requestGroups)
        }
        outcomes = AppsListing.outcomesKeepingOpenApps(outcomes, stillOpen: stillOpen)
        // Only what moved counts.
        removedSummaryText = ThemeStyle.formatBytes(outcomes.reduce(Int64(0)) { $0 + $1.movedBytes })
        removalTally = AppsListing.removalTally(
            apps: requestApps, groups: requestGroups, outcomes: outcomes)
        switch tab {
        case .uninstaller:
            // An app goes when its bundle went; the others stay ticked, each with why.
            let result = RemovalResult(
                entries: requestApps.map { ($0.id, $0.bundleURL, $0.totalSizeBytes) }, outcomes: outcomes)
            apps.removeAll { result.movedIDs.contains($0.id) }
            selectedAppIDs.subtract(result.movedIDs)
            removalNotes = result.notes
            removalLocations = result.locations
            keptBytes = result.keptBytes
        case .leftovers:
            let left = AppsListing.groupsLeft(leftovers, outcomes: outcomes)
            leftovers = left.groups
            selectedLeftoverIDs.formIntersection(left.groups.map(\.id))
            removalNotes = left.notes
            removalLocations = left.locations
            keptBytes = left.keptBytes
        case .installers:
            let left = AppsListing.groupsLeft(installers, outcomes: outcomes)
            installers = left.groups
            selectedInstallerIDs.formIntersection(left.groups.map(\.id))
            removalNotes = left.notes
            removalLocations = left.locations
            keptBytes = left.keptBytes
        case .updater, .defaultApps:
            break
        }
        notRemovedCount = removalNotes.count
        isRemoving = false
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
            stage = .completed
        }
    }

    func requestResetApplication(_ app: InstalledAppInfo) {
        guard !isRemoving, AppsListing.canReset(app, ignoreList: currentIgnoreList) else { return }
        keepPreferencesOnReset = false
        resetTargetApp = app
    }

    func confirmResetApplication(_ app: InstalledAppInfo, keepPreferences: Bool) {
        guard !isRemoving else { return }
        resetTargetApp = nil
        isRemoving = true
        let targets = AppsListing.quitTargets(of: [app], ignoreList: currentIgnoreList)
        Task {
            let open = targets.isEmpty ? [] : await appQuitter.runningApps(matching: targets)
            if !open.isEmpty {
                // The reset waits on the prompt: nothing else starts meanwhile.
                openAppsTargets = targets
                pendingAppAction = .reset(app, keepPreferences)
                openAppsPromptList = open
                return
            }
            await executeConfirmedReset(app, keepPreferences: keepPreferences)
        }
    }

    /// Resets the files of `app` its Expert Mode selection keeps and the reset policy allows, the ones the confirmation
    /// listed; or, when the app is still open, leaves every file where it is with why (ADR-CLARIFY-2026-11-30-003).
    func executeConfirmedReset(_ app: InstalledAppInfo, keepPreferences: Bool, stillOpen: Bool = false) async {
        let targets = AppsListing.resetURLs(
            for: app, selections: expertSelections, loaded: loadedFolderItems, keepPreferences: keepPreferences)
        let outcomes =
            stillOpen
            ? targets.map { RemovalOutcome(url: $0, status: .refused(.appRunning)) }
            : await engine.resetApplication(app, urls: targets, keepPreferences: keepPreferences)
        if let idx = apps.firstIndex(where: { $0.id == app.id }) {
            let updated = AppsListing.applyingReset(to: apps[idx], outcomes: outcomes)
            apps[idx] = updated
            expertSelections[updated.id] = AppsListing.selectionAfterReset(
                previous: expertSelections[updated.id], of: updated)
        }
        removedSummaryText = ThemeStyle.formatBytes(outcomes.reduce(Int64(0)) { $0 + $1.movedBytes })
        removalTally = AppsListing.resetTally(files: targets, outcomes: outcomes, bundle: app.bundleURL)
        notRemovedCount = 0
        keptBytes = 0
        isRemoving = false
        withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
            stage = .completed
        }
    }

    func quitPromptApps(_ appsToQuit: [RunningApp]) {
        guard !appsToQuit.isEmpty, !isQuittingApps else { return }
        let targets = openAppsTargets
        isQuittingApps = true
        Task {
            for running in appsToQuit {
                if let match = AppsListing.quitTarget(for: running, among: targets) {
                    _ = await appQuitter.quit(match, timeout: .seconds(10))
                } else {
                    _ = await appQuitter.quit(running.bundleID, timeout: .seconds(10))
                }
            }
            let stillOpen = await appQuitter.runningApps(matching: targets)
            openAppsPromptList = stillOpen
            isQuittingApps = false
            if stillOpen.isEmpty {
                await resumePendingAppAction(stillOpen: [])
            }
        }
    }

    /// Continue: the step goes on, and an app still open stays where it is with its files, its row saying so; nothing
    /// asks it to quit (ADR-CLARIFY-2026-11-30-003).
    func continuePendingAppActionWithoutQuitting() {
        guard !isQuittingApps, pendingAppAction != nil else { return }
        let targets = openAppsTargets
        openAppsPromptList = []
        Task {
            let stillOpen = await appQuitter.runningApps(matching: targets)
            await resumePendingAppAction(stillOpen: stillOpen)
        }
    }

    /// Cancel: the waiting Uninstall or Reset is dropped, and every tick stays as it was.
    func cancelPendingAppAction() {
        guard !isQuittingApps else { return }
        pendingAppAction = nil
        openAppsTargets = []
        openAppsPromptList = []
        isRemoving = false
        followPendingDeepLink()
    }

    private func resumePendingAppAction(stillOpen: [RunningApp]) async {
        guard let action = pendingAppAction else { return }
        pendingAppAction = nil
        openAppsTargets = []
        isRemoving = true
        switch action {
        case .uninstall(let tab, let requestApps, let requestGroups):
            await runUninstallOrRemove(
                tab: tab, requestApps: requestApps, requestGroups: requestGroups,
                stillOpen: AppsListing.stillOpenApps(requestApps, open: stillOpen))
        case .reset(let app, let keepPreferences):
            await executeConfirmedReset(
                app, keepPreferences: keepPreferences,
                stillOpen: !AppsListing.stillOpenApps([app], open: stillOpen).isEmpty)
        }
    }

    /// Whether a removal, a reset, its quit prompt, its confirmation or a scan is under way: a link waits for it.
    var isBusyForLinks: Bool {
        isRemoving || isQuittingApps || pendingAppAction != nil || resetTargetApp != nil || stage == .scanning
    }

    /// Shows `app` in the Uninstaller, expanded and marked, with the list's filter and search cleared when they hide it.
    /// The ticks stay as the user left them: a link, Open With or a drop never ticks an app.
    func focus(_ app: InstalledAppInfo) {
        if Self.hidesInUninstaller(
            app, apps: apps, vendorFilter: vendorFilter, selectedAppIDs: selectedAppIDs, searchText: searchText,
            showingSearch: showingSearch, sortOrder: sortOrder)
        {
            vendorFilter = .all
            showingSearch = false
            searchText = ""
        }
        activeTab = .uninstaller
        stage = .focusedReview(.uninstaller)
        expandedAppIDs.insert(app.id)
        highlightedAppID = app.id
    }

    /// An app dropped onto the screen or opened with Clarify: inspected when it is not listed yet, then shown, never
    /// ticked.
    func openApplicationBundle(_ url: URL) {
        guard !isBusyForLinks else {
            pendingDeepLink = .inspectApplicationBundle(url)
            return
        }
        Task {
            let standardized = url.standardizedFileURL
            if let existing = apps.first(where: { $0.bundleURL.standardizedFileURL == standardized }) {
                focus(existing)
                return
            }
            if let inspected = await engine.inspectApplication(at: standardized) {
                apps.insert(inspected, at: 0)
                expertSelections[inspected.id] = AppsListing.defaultExpertSelection(for: inspected)
                focus(inspected)
            }
        }
    }

    /// Follows a link that waited, if one did.
    func followPendingDeepLink() {
        guard let link = pendingDeepLink, !isBusyForLinks else { return }
        pendingDeepLink = nil
        handleDeepLink(link)
    }

    func handleDeepLink(_ link: DeepLink) {
        guard !isBusyForLinks else {
            pendingDeepLink = link
            return
        }
        followDeepLink(link, afterScan: false)
    }

    /// Follows `link`; a link that needs the apps scans first and is followed when the scan ends (`afterScan`), and
    /// then never scans again.
    func followDeepLink(_ link: DeepLink, afterScan: Bool) {
        switch link {
        case .appsTab(let dest):
            let tab: SubModuleTab =
                switch dest {
                case .uninstaller: .uninstaller
                case .updater: .updater
                case .leftovers: .leftovers
                case .installers: .installers
                case .defaultApps: .defaultApps
                }
            activeTab = tab
            if apps.isEmpty && tab != .defaultApps && !afterScan {
                pendingDeepLink = link
                startScan()
            } else {
                stage = .fullManager(tab)
            }
        case .inspectApplicationBundle(let url):
            openApplicationBundle(url)
        case .applicationAction(let bundleID, let reset):
            let folded = bundleID.lowercased()
            if let existing = apps.first(where: { $0.bundleIdentifier.lowercased() == folded }) {
                focus(existing)
                if reset {
                    requestResetApplication(existing)
                }
            } else if !afterScan {
                pendingDeepLink = link
                startScan()
            } else {
                activeTab = .uninstaller
                stage = .fullManager(.uninstaller)
            }
        default:
            break
        }
    }
}

// MARK: - 3D Blue Bento Category Icons for Applications Summary Cards

struct AppsUninstallerIconView: View {
    let size: CGFloat

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                // Blue hexagon/shield body
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.25, green: 0.68, blue: 1.0),
                                Color(red: 0.08, green: 0.35, blue: 0.88),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: size * 0.82, height: size * 0.82)
                    .rotationEffect(.degrees(45))
                    .shadow(color: Color.black.opacity(0.30), radius: 6, x: 0, y: 3)

                // Squircle application stack glyph
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: size * 0.38, weight: .bold))
                    .foregroundColor(Color.white.opacity(0.88))
            }
            .frame(width: size, height: size)

            // Bottom-right light-blue (x) circle badge
            ZStack {
                Circle()
                    .fill(Color(red: 0.48, green: 0.82, blue: 1.0))
                    .frame(width: size * 0.42, height: size * 0.42)
                    .shadow(color: Color.black.opacity(0.25), radius: 3, x: 0, y: 2)
                Image(systemName: "xmark")
                    .font(.system(size: size * 0.20, weight: .bold))
                    .foregroundColor(Color(red: 0.06, green: 0.24, blue: 0.68))
            }
        }
        .frame(width: size, height: size)
    }
}

struct AppsLeftoversIconView: View {
    let size: CGFloat

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.25, green: 0.68, blue: 1.0),
                                Color(red: 0.08, green: 0.35, blue: 0.88),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: size * 0.82, height: size * 0.82)
                    .shadow(color: Color.black.opacity(0.30), radius: 6, x: 0, y: 3)

                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: size * 0.38, weight: .bold))
                    .foregroundColor(Color.white.opacity(0.88))
            }
            .frame(width: size, height: size)

            ZStack {
                Circle()
                    .fill(Color(red: 0.48, green: 0.82, blue: 1.0))
                    .frame(width: size * 0.44, height: size * 0.44)
                    .shadow(color: Color.black.opacity(0.25), radius: 3, x: 0, y: 2)
                Image(systemName: "puzzlepiece.extension.fill")
                    .font(.system(size: size * 0.20, weight: .bold))
                    .foregroundColor(Color(red: 0.06, green: 0.24, blue: 0.68))
            }
        }
        .frame(width: size, height: size)
    }
}

struct AppsInstallersIconView: View {
    let size: CGFloat

    var body: some View {
        ZStack(alignment: .bottom) {
            // Top perspective surface of DMG drive
            RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.16, green: 0.56, blue: 0.98),
                            Color(red: 0.28, green: 0.68, blue: 1.0),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: size * 0.82, height: size * 0.86)
                .shadow(color: Color.black.opacity(0.28), radius: 5, x: 0, y: 3)

            // Front bezel with drive slot
            RoundedRectangle(cornerRadius: size * 0.12, style: .continuous)
                .fill(Color(red: 0.54, green: 0.84, blue: 1.0))
                .frame(width: size * 0.82, height: size * 0.26)
                .overlay(
                    Capsule()
                        .fill(Color(red: 0.08, green: 0.32, blue: 0.78))
                        .frame(width: size * 0.64, height: size * 0.08)
                )
        }
        .frame(width: size, height: size)
    }
}
