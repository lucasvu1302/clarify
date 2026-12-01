import AppKit
import ClarifyDomain
import SwiftUI
import UniformTypeIdentifiers

// The screen's stages are drawn by extensions in SecurityScreen+*.swift, so its state and helpers are internal
// rather than private (ADR-CLARIFY-2026-10-28-003); nothing outside these files uses them.

/// Protection: the intro, the scan, a bento of four cards and the managers they open, and the completion of a removal.
/// The malware card follows the background deep scan's last file and count, then shows what it found; the other cards
/// count the apps macOS allows to use the camera or the microphone (or, without its answer, those that can ask),
/// Chrome's traces and Recent Items. Every number is one Clarify counted, and a row Clarify cannot act on says where to
/// (ADR-CLARIFY-2026-10-29-004). While its scan runs, it asks to quit the open apps whose files it cleans
/// (ADR-CLARIFY-2026-11-30-003).
public struct SecurityScreen: View {
    public var onResultsStateChanged: ((Bool) -> Void)?

    public enum Stage: Equatable {
        case intro
        case scanning
        case bentoSummary
        case focusedChromePrivacy
        case focusedRecentItems
        case focusedCameraMic
        case focusedThreatCheck
        case fullManager(TopCategory)
        case completed
    }

    public enum TopCategory: String, CaseIterable, Identifiable, Equatable {
        case threatCheck = "Threat Check"
        case privacy = "Privacy"
        case appPermissions = "Application Permissions"

        public var id: String { rawValue }
    }

    public enum PrivacySource: String, CaseIterable, Identifiable, Equatable, Sendable {
        case chrome = "Google Chrome"
        case recentItems = "Recent Items Lists"
        case safari = "Safari"
        case wifiNetworks = "Wi-Fi Networks"

        public var id: String { rawValue }
    }

    /// The permissions whose apps Clarify can list: macOS's privacy database says which apps it allows to use the camera
    /// or the microphone, and an app's Info.plist says why it would ask for them. No Info.plist key tells which apps can
    /// ask for the others (spec 021, R2; spec 30-015, R4).
    public enum PermissionKind: String, CaseIterable, Identifiable, Equatable, Sendable {
        case camera = "Camera"
        case microphone = "Microphone"

        public var id: String { rawValue }

        public var descriptionText: String {
            switch self {
            case .camera:
                return "Apps that can ask to use your Mac’s camera. You choose which ones may in Privacy & Security."
            case .microphone:
                return
                    "Apps that can ask to use your Mac’s microphone. You choose which ones may in Privacy & Security."
            }
        }

        /// What the manager says of the permission's list: the apps macOS allows when `allowed`, otherwise those that
        /// can ask (spec 30-015, R4).
        func description(allowed: Bool) -> String {
            guard allowed else { return descriptionText }
            switch self {
            case .camera:
                return "Apps macOS allows to use your Mac’s camera. You can turn them off in Privacy & Security."
            case .microphone:
                return "Apps macOS allows to use your Mac’s microphone. You can turn them off in Privacy & Security."
            }
        }

        /// The pane of Privacy & Security that lists the apps allowed this permission.
        var settingsURL: String {
            switch self {
            case .camera: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera"
            case .microphone: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"
            }
        }
    }

    public struct PrivacyTraceItem: Identifiable, Sendable {
        public let id = UUID()
        public let source: PrivacySource
        public let title: String
        public var itemCount: Int
        public var isSelected: Bool
        public let infoDescription: String
        /// The Recent Items list the trace counts, which Remove clears; nil for a trace of another source.
        public var recentList: RecentItemsList? = nil
        /// The kind of Chrome's privacy items the trace counts, which Remove removes; nil for a trace Clarify leaves.
        public var chromeTrace: ChromeTrace? = nil

        /// Whether Clarify can remove the trace: a Recent Items list, or Chrome's cookies or downloads history. Another
        /// trace has no checkbox and says where to clear it (spec 021, R5; spec 30-015, R3).
        var canRemove: Bool { recentList != nil || chromeTrace != nil }
    }

    /// An app listed for a permission: one macOS allows to use it or, without macOS's answer, one that can ask for it.
    public struct AppPermissionEntry: Identifiable, Sendable {
        public let id = UUID()
        public let kind: PermissionKind
        public let appName: String
        public let appPath: String
    }

    @State var stage: Stage = .intro
    @State var scanProgress: Double = 0.0
    /// What the scan has shown: empty until it reports (spec 021, R4).
    @State var readout = SecurityScanReadout.empty
    @State var isBackgroundMalwareScanRunning: Bool = true
    /// Whether the deep scan was stopped from the cards before it ended: the malware card then says so, and cannot say
    /// the Mac is safe (spec 30-007, R1).
    @State var isDeepScanStopped = false
    @State var detectedThreats: [PersistenceItem] = []
    @State var selectedThreatIDs: Set<UUID> = []
    /// Whether the user changed the threats' ticks since the scan began: a threat the deep scan adds later then comes
    /// unticked.
    @State var userChangedThreatTicks = false
    /// Why each threat a removal left in the list stayed, shown in place of its description.
    @State var threatRemovalNotes: [UUID: String] = [:]
    /// Whether a removal of threats or a clearing of privacy traces runs; neither does anything until it ends.
    @State var isRemoving = false
    /// The scan that runs, its deep scan included, and the number of the last one started; what an older scan reports
    /// is dropped.
    @State var scanTask: Task<Void, Never>?
    @State var scanGeneration = 0
    @State var infoPopoverThreatID: UUID?

    // Manager States
    @State var activeTopCategory: TopCategory = .privacy
    @State var activePrivacySource: PrivacySource = .chrome
    @State var activePermissionKind: PermissionKind = .camera
    @State var sortOrder: String = "Items Count"
    @State var showingSearch: Bool = false
    @State var searchText: String = ""
    @State var infoPopoverTraceID: UUID?
    /// Why each Recent Items list the last Remove left stayed, shown under its name.
    @State var privacyNotes: [UUID: String] = [:]
    @State var removedRecentItemsCard: Bool = false
    /// Whether the last Remove of Chrome's traces removed every one it took, so the card says so.
    @State var removedChromeCard = false

    struct RemovedThreatLogItem: Sendable, Identifiable {
        let id = UUID()
        let name: String
        let path: String
        /// Why the threat was not removed; nil when it was.
        var note: String? = nil
    }

    /// What a removal leaves: the threats that leave the list, the reasons that replace the others' descriptions, and
    /// the log's lines in the list's order.
    struct ThreatRemovalResult {
        let removedIDs: Set<UUID>
        let notes: [UUID: String]
        let logItems: [RemovedThreatLogItem]
    }

    enum CompletedKind: Sendable {
        case threatCheck(count: Int, items: [RemovedThreatLogItem])
        case privacy(count: Int, source: String, notRemoved: Int)
    }

    /// What the last removal did, which the completion shows; nil before any.
    @State var completedKind: CompletedKind?
    @State var showingLogSheet: Bool = false

    @State var privacyTraces: [PrivacyTraceItem] = []
    @State var permissionEntries: [AppPermissionEntry] = []
    /// Whether `permissionEntries` are the apps macOS allows to use the camera or the microphone, rather than those
    /// that can ask, as when Clarify could not read macOS's privacy database (spec 30-015, R4).
    @State var permissionsAreAllowed = false
    @State var icons = FileIconCache()
    /// The open apps whose files Protection cleans, which the quit prompt lists while a scan runs: empty when none is
    /// open, once the user chose, and after Stop, Start Over or a new scan (spec 30-015, R2).
    @State var openApps: [RunningApp] = []
    /// Whether a request to quit runs; the prompt's buttons are off until it ends.
    @State var isQuittingApps = false

    let scanner: any PersistenceScanning
    let fileSystem: any FileExistenceChecking
    /// Tells which apps are open and asks them to quit.
    let appQuitter: any AppQuitting
    /// Opens a pane of System Settings.
    let openPane: @MainActor (String) -> Void
    let theme: ModuleTheme = .security
    var clarifyMagenta: Color { theme.primaryAccent }
    let clarifyDisabledPink = ManagerSurface.disabledActionFill
    let clarifySelectedPill = ManagerSurface.selectedRow
    let clarifySelectedRowTint = ManagerSurface.hoverRow

    public init(
        scanner: any PersistenceScanning, fileSystem: any FileExistenceChecking, appQuitter: any AppQuitting,
        onResultsStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.scanner = scanner
        self.fileSystem = fileSystem
        self.appQuitter = appQuitter
        self.openPane = PermissionMonitor.openInSystemSettings
        self.onResultsStateChanged = onResultsStateChanged
    }

    /// A screen that fetches the apps' icons through `icons` and opens System Settings through `openPane`, for the
    /// tests.
    init(
        scanner: any PersistenceScanning, fileSystem: any FileExistenceChecking, appQuitter: any AppQuitting,
        icons: FileIconCache, openPane: @escaping @MainActor (String) -> Void = PermissionMonitor.openInSystemSettings,
        onResultsStateChanged: ((Bool) -> Void)? = nil
    ) {
        self.scanner = scanner
        self.fileSystem = fileSystem
        self.appQuitter = appQuitter
        self.openPane = openPane
        self.onResultsStateChanged = onResultsStateChanged
        _icons = State(initialValue: icons)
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
            case .focusedChromePrivacy:
                focusedPrivacyManagerSheet(lockedSource: .chrome)
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged)
            case .focusedRecentItems:
                focusedPrivacyManagerSheet(lockedSource: .recentItems)
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged)
            case .focusedCameraMic:
                focusedCameraMicManagerSheet
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged)
            case .focusedThreatCheck:
                focusedThreatCheckManagerSheet
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged)
            case .fullManager(let topCat):
                fullProtectionManagerSheet
                    .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged) {
                        activeTopCategory = topCat
                    }
            case .completed:
                if let completedKind {
                    protectionCompletionCard(Self.completionCardDetails(for: completedKind))
                        .resultsStageAppear(theme: theme, onResultsStateChanged: onResultsStateChanged)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if !openApps.isEmpty {
                QuitAppsPrompt(
                    apps: openApps,
                    icon: { app in
                        app.path.map { icons.icon(forFile: $0) } ?? NSWorkspace.shared.icon(for: .applicationBundle)
                    },
                    accent: clarifyMagenta, isQuitting: isQuittingApps, onQuit: { quitApps([$0]) },
                    onQuitAll: { quitApps(openApps) }, onIgnore: { openApps = [] })
            }
        }
    }

    /// The apps whose files Protection cleans, which a scan asks to quit while they are open: Google Chrome, whose
    /// cookies and downloads history its card removes (spec 30-015, R2, R3).
    static let appsToQuit = ["com.google.Chrome"]

    /// Asks `apps` to quit, one after another, then keeps in the prompt those still open, so it closes once none is.
    /// What a request ends with after Stop, Start Over or a new scan is dropped.
    func quitApps(_ apps: [RunningApp]) {
        guard !apps.isEmpty, !isQuittingApps else { return }
        let generation = scanGeneration
        let listed = openApps.map(\.bundleID)
        isQuittingApps = true
        Task {
            for app in apps {
                _ = await appQuitter.quit(app.bundleID, timeout: .seconds(10))
            }
            let stillOpen = await appQuitter.runningApps(among: listed)
            guard generation == scanGeneration else { return }
            openApps = stillOpen
            isQuittingApps = false
        }
    }

    // MARK: - Stage 1: Intro Screen

    var introContent: some View {
        StandardIntroView(
            theme: theme,
            title: "Security",
            subtitle: "Check launch items, app signatures and privacy traces on this Mac.",
            categories: [
                IntroCategoryItem(
                    fallbackSymbol: "shield.lefthalf.filled.badge.checkmark",
                    title: "Threat Check"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "eye.slash.circle.fill",
                    title: "Privacy"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "lock.shield.fill",
                    title: "Application Permissions"
                ),
            ],
            fallbackHeroSymbol: IconCatalog.sectionSymbol(.security),
            buttonTitle: "Scan",
            onScan: startScan
        )
    }

    // MARK: - Stage 2: Scanning Screen

    var scanningContent: some View {
        ZStack(alignment: .top) {
            Text("Security")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.92))
                .padding(.top, 10)
                .zIndex(10)

            StandardScanningView(
                theme: theme,
                title: "Looking for threats...",
                subtitle: readout.scanPath,
                progress: scanProgress,
                fallbackSymbol: IconCatalog.sectionSymbol(.security)
            ) {
                stopScan()
                withAnimation { stage = .intro }
            }
        }
    }

    // MARK: - Helpers & Real Data Discovery

    func privacySourceIcon(_ source: PrivacySource, size: CGFloat) -> some View {
        Group {
            switch source {
            case .chrome:
                Image(nsImage: icons.icon(forFile: "/Applications/Google Chrome.app"))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
            case .recentItems:
                IconTileBadge(
                    symbol: "clock.arrow.circlepath",
                    primary: ModuleTheme.security.primaryAccent,
                    secondary: ModuleTheme.security.secondaryAccent,
                    size: size
                )
            case .safari:
                Image(nsImage: icons.icon(forFile: "/Applications/Safari.app"))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
            case .wifiNetworks:
                IconTileBadge(
                    symbol: "wifi",
                    primary: ModuleTheme.security.primaryAccent,
                    secondary: ModuleTheme.security.secondaryAccent,
                    size: size
                )
            }
        }
    }

    func privacySourceDescription(for source: PrivacySource) -> String {
        switch source {
        case .chrome:
            return "Items Google Chrome keeps on this Mac after you browse."
        case .recentItems:
            return
                "The apps, documents and servers that the Apple menu lists under Recent Items."
        case .safari:
            return "Items Safari keeps on this Mac after you browse."
        case .wifiNetworks:
            return "Wi-Fi networks this Mac remembers."
        }
    }

    /// The sources with a trace Clarify counted, in the managers' order; a source with none shows nowhere.
    var countedSources: [PrivacySource] {
        PrivacySource.allCases.filter { source in privacyTraces.contains { $0.source == source } }
    }

    func totalItems(for source: PrivacySource) -> Int {
        privacyTraces.filter { $0.source == source }.reduce(0) { $0 + $1.itemCount }
    }

    func selectedItemsCount(for source: PrivacySource) -> Int {
        privacyTraces.filter { $0.source == source && $0.isSelected }.reduce(0) { $0 + $1.itemCount }
    }

    /// The items of the ticked traces of `source` that its column shows: the column's count and Remove take only these.
    func shownSelectedItemsCount(for source: PrivacySource) -> Int {
        Self.visiblePrivacyTraces(privacyTraces, source: source, searchText: searchText, sortOrder: sortOrder)
            .filter { $0.element.isSelected }.reduce(0) { $0 + $1.element.itemCount }
    }

    /// The threats and ticks once a deep scan adds `found` to `detected`: each threat new by its program, or its name
    /// when it has none, joins the list; it comes ticked only while the user has not changed the ticks since the scan
    /// began, so a threat the deep scan adds after the user chose None or unticked one is never ticked for them (UF8).
    static func addingDeepScanThreats(
        _ found: [PersistenceItem], to detected: [PersistenceItem], selected: Set<UUID>, userChangedTicks: Bool
    ) -> (threats: [PersistenceItem], selected: Set<UUID>) {
        var threats = detected
        var ticked = selected
        var seen = Set(detected.map { $0.executablePath ?? $0.name })
        for threat in found where seen.insert(threat.executablePath ?? threat.name).inserted {
            threats.append(threat)
            if !userChangedTicks {
                ticked.insert(threat.id)
            }
        }
        return (threats, ticked)
    }

    /// Ticks or unticks every trace of `source` that its column shows, that Clarify can remove and that holds items; a
    /// trace the search hides keeps its tick (SPEC-CLARIFY-2026-11-30-001, R5).
    func selectAllTraces(for source: PrivacySource, selected: Bool) {
        let shown = Self.visiblePrivacyTraces(
            privacyTraces, source: source, searchText: searchText, sortOrder: sortOrder)
        for idx in shown.map(\.index) {
            privacyTraces[idx].isSelected = selected && privacyTraces[idx].canRemove && privacyTraces[idx].itemCount > 0
        }
    }

    /// Removes the ticked traces of `source` that Clarify can clear: the Recent Items lists, which the scanner clears and
    /// counts again, and Chrome's cookies and downloads history, which it removes while Chrome is closed. A trace it
    /// could not remove stays ticked with why, and the completion counts only what was removed. It does nothing while a
    /// removal runs.
    func removeSelectedPrivacyTraces(for source: PrivacySource, searchText: String = "") {
        let ticked = Self.shownRemovableTicked(privacyTraces, source: source, searchText: searchText)
        guard !ticked.isEmpty, !isRemoving else { return }
        isRemoving = true
        Task {
            let lists = ticked.compactMap(\.recentList)
            let cleared = lists.isEmpty ? [:] : await scanner.clearRecentItems(lists)
            // Chrome's files are removed only while Chrome is closed; after Ignore, Remove asks nothing again and
            // leaves them (spec 30-015, R3).
            let chromeTraces = ticked.compactMap(\.chromeTrace)
            var chromeIsOpen = false
            var removed: [ChromeTrace: Int] = [:]
            if !chromeTraces.isEmpty {
                chromeIsOpen = !(await appQuitter.runningApps(among: Self.appsToQuit)).isEmpty
                if !chromeIsOpen {
                    removed = await scanner.removeChromeTraces(chromeTraces)
                    // The scanner leaves Chrome's traces when Chrome opened after the look above; a trace it left
                    // then says so.
                    if chromeTraces.contains(where: { removed[$0] == nil }) {
                        chromeIsOpen = !(await appQuitter.runningApps(among: Self.appsToQuit)).isEmpty
                    }
                }
            }
            await MainActor.run {
                let result = Self.privacyResult(
                    ticked, cleared: cleared, removed: removed, chromeIsOpen: chromeIsOpen)
                for idx in privacyTraces.indices where result.clearedIDs.contains(privacyTraces[idx].id) {
                    privacyTraces[idx].itemCount = 0
                    privacyTraces[idx].isSelected = false
                }
                privacyNotes = result.notes
                if source == .recentItems && result.notes.isEmpty { removedRecentItemsCard = true }
                if source == .chrome && result.notes.isEmpty { removedChromeCard = true }
                completedKind = .privacy(
                    count: result.clearedCount, source: source.rawValue, notRemoved: result.notes.count)
                isRemoving = false
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                    stage = .completed
                }
            }
        }
    }

    /// The traces of `source` a Remove takes: those ticked that Clarify can remove and that hold items. Chrome's autofill
    /// and browsing history, Safari's and the Wi-Fi networks are never among them, however they came to be ticked
    /// (spec 021, R5; spec 30-015, R3).
    static func removableTicked(_ traces: [PrivacyTraceItem], source: PrivacySource) -> [PrivacyTraceItem] {
        traces.filter { $0.source == source && $0.canRemove && $0.isSelected && $0.itemCount > 0 }
    }

    /// The traces of `source` a Remove takes: ticked, removable, holding items, and shown by `searchText` as the column
    /// shows its titles; a bento card's Remove, which shows no search, passes none.
    static func shownRemovableTicked(
        _ traces: [PrivacyTraceItem], source: PrivacySource, searchText: String,
        shown: (String) -> String = { $0.translated }
    ) -> [PrivacyTraceItem] {
        removableTicked(traces, source: source).filter {
            searchText.isEmpty || shown($0.title).localizedCaseInsensitiveContains(searchText)
        }
    }

    /// The ticked threats the manager shows, in the list's order: its count and Remove take only these, never a ticked
    /// threat the search hides (SPEC-CLARIFY-2026-11-30-001, R5).
    static func shownTickedThreats(_ threats: [PersistenceItem], selected: Set<UUID>, searchText: String)
        -> [PersistenceItem]
    {
        threats.filter {
            selected.contains($0.id) && (searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText))
        }
    }

    /// What a trace's row says under its name when no removal left a note: where to clear it when Clarify cannot, and
    /// nothing when Clarify removes it (spec 30-015, R3.f).
    static func rowNote(for trace: PrivacyTraceItem) -> String? {
        trace.canRemove ? nil : sourceNote(for: trace.source)
    }

    /// Where to clear a trace of `source` that Clarify cannot clear; nil for Recent Items, which Clarify clears.
    static func sourceNote(for source: PrivacySource) -> String? {
        switch source {
        case .chrome: String(localized: "Clear it in Chrome’s settings.")
        case .safari: String(localized: "Clear it in Safari › History › Clear History.")
        case .wifiNetworks: String(localized: "Forget networks in System Settings › Wi-Fi.")
        case .recentItems: nil
        }
    }

    /// The camera and microphone card's title: for the apps macOS allows to use either when `allowed`, otherwise for
    /// the apps that can ask for either (spec 30-015, R4).
    static func cameraMicTitle(count: Int, allowed: Bool) -> String {
        if allowed {
            return count == 1
                ? String(localized: "1 App Accesses Your Mic and Camera")
                : String(localized: "\(count) Apps Access Your Mic and Camera")
        }
        return count == 1
            ? String(localized: "1 App Can Ask for Your Mic and Camera")
            : String(localized: "\(count) Apps Can Ask for Your Mic and Camera")
    }

    /// What removing `ticked` traces did, given the Recent Items lists the scanner emptied and the Chrome traces it
    /// removed, each with the items it held before: such a trace counts those items, and any other stays with why,
    /// Chrome's while Chrome was open saying so. A trace Clarify cannot remove is never removed, and keeps its note.
    static func privacyResult(
        _ ticked: [PrivacyTraceItem], cleared: [RecentItemsList: Int], removed: [ChromeTrace: Int] = [:],
        chromeIsOpen: Bool = false
    ) -> (clearedIDs: Set<UUID>, clearedCount: Int, notes: [UUID: String]) {
        var clearedIDs: Set<UUID> = []
        var clearedCount = 0
        var notes: [UUID: String] = [:]
        for trace in ticked {
            let held: Int?
            let note: String
            if let list = trace.recentList {
                held = cleared[list]
                note = String(localized: "macOS did not let Clarify clear this list.")
            } else if let chromeTrace = trace.chromeTrace {
                held = removed[chromeTrace]
                note =
                    chromeIsOpen
                    ? String(localized: "Google Chrome is open. Quit it, then remove this again.")
                    : String(localized: "Clarify could not remove this.")
            } else {
                continue
            }
            if let held {
                clearedIDs.insert(trace.id)
                clearedCount += held
            } else {
                notes[trace.id] = note
            }
        }
        return (clearedIDs, clearedCount, notes)
    }

    /// Opens the pane of Privacy & Security that lists the apps allowed `kind`: allowing or refusing a permission is
    /// macOS's, so Clarify takes none back (spec 021, R6).
    func openPrivacySettings(for kind: PermissionKind) {
        openPane(kind.settingsURL)
    }

    func applyProtectionAuditSnapshot(_ snapshot: ProtectionAuditSnapshot) {
        privacyTraces = Self.privacyTraces(from: snapshot)
        permissionEntries = Self.permissionEntries(from: snapshot) { fileSystem.fileExists(atPath: $0) }
        permissionsAreAllowed = Self.listsAllowedApps(snapshot)
    }

    /// Whether the permission lists are the apps macOS allows, which Clarify read from its privacy database, rather
    /// than the apps that can ask (spec 30-015, R4).
    static func listsAllowedApps(_ snapshot: ProtectionAuditSnapshot) -> Bool {
        snapshot.cameraAllowedAppPaths != nil && snapshot.microphoneAllowedAppPaths != nil
    }

    /// The privacy traces `snapshot` counted, in the order the managers list them, each ticked as a manager first
    /// shows it: a row only for a count Clarify read, and only those Clarify removes ticked, Chrome's cookies and
    /// downloads history ticked by default and Recent Items (spec 021, R3, R5; spec 30-015, R3).
    static func privacyTraces(from snapshot: ProtectionAuditSnapshot) -> [PrivacyTraceItem] {
        let counted: [(PrivacyTraceItem, Int?)] = [
            // Google Chrome
            (
                PrivacyTraceItem(
                    source: .chrome, title: "Autofill Values",
                    itemCount: 0,
                    isSelected: false, infoDescription: "Form autofill entries saved in Google Chrome."),
                snapshot.chromeAutofillCount
            ),
            (
                PrivacyTraceItem(
                    source: .chrome, title: "Browsing History",
                    itemCount: 0, isSelected: false, infoDescription: "Visited web page URLs stored in Chrome History."),
                snapshot.chromeHistoryCount
            ),
            (
                PrivacyTraceItem(
                    source: .chrome, title: "Cookies", itemCount: 0,
                    isSelected: false, infoDescription: "Website tracking cookies and session tokens stored by Chrome.",
                    chromeTrace: .cookies),
                snapshot.chromeCookiesCount
            ),
            (
                PrivacyTraceItem(
                    source: .chrome, title: "Downloads History",
                    itemCount: 0, isSelected: false,
                    infoDescription: "The files Chrome’s Downloads page lists. The files themselves stay.",
                    chromeTrace: .downloadsHistory),
                snapshot.chromeDownloadsCount
            ),

            // Recent Items Lists
            (
                PrivacyTraceItem(
                    source: .recentItems, title: "Recently Accessed Servers",
                    itemCount: 0, isSelected: false,
                    infoDescription: "Network servers recently connected to in Finder.", recentList: .servers),
                snapshot.recentServersCount
            ),
            (
                PrivacyTraceItem(
                    source: .recentItems, title: "Recently Launched Applications",
                    itemCount: 0, isSelected: false,
                    infoDescription: "Applications listed under Apple menu -> Recent Items.", recentList: .applications),
                snapshot.recentAppsCount
            ),
            (
                PrivacyTraceItem(
                    source: .recentItems, title: "Recently Opened Documents",
                    itemCount: 0, isSelected: false,
                    infoDescription: "Documents listed under Apple menu -> Recent Items.", recentList: .documents),
                snapshot.recentDocsCount
            ),

            // Safari
            (
                PrivacyTraceItem(
                    source: .safari, title: "Browsing History",
                    itemCount: 0, isSelected: false, infoDescription: "Visited pages in Safari."),
                snapshot.safariHistoryCount
            ),

            // Wi-Fi Networks
            (
                PrivacyTraceItem(
                    source: .wifiNetworks, title: "Open Wi-Fi Networks",
                    itemCount: 0, isSelected: false,
                    infoDescription: "Unencrypted public Wi-Fi networks remembered by your Mac."),
                snapshot.openWifiCount
            ),
            (
                PrivacyTraceItem(
                    source: .wifiNetworks, title: "Secure Wi-Fi Networks",
                    itemCount: 0, isSelected: false,
                    infoDescription: "WPA2/WPA3 password-protected Wi-Fi networks remembered by your Mac."),
                snapshot.secureWifiCount
            ),
        ]
        return counted.compactMap { trace, count in
            guard let count else { return nil }
            var row = trace
            row.itemCount = count
            row.isSelected = trace.canRemove && count > 0
            return row
        }
    }

    /// The apps `snapshot` lists for each permission, by permission in the managers' order, keeping those `exists`
    /// still finds; it is asked about each path in that order. They are the apps macOS allows when Clarify read them,
    /// otherwise the apps that can ask (spec 30-015, R4).
    static func permissionEntries(
        from snapshot: ProtectionAuditSnapshot, exists: (String) -> Bool
    ) -> [AppPermissionEntry] {
        let allowed = listsAllowedApps(snapshot)
        let appPaths: [(PermissionKind, [String])] = [
            (.camera, allowed ? snapshot.cameraAllowedAppPaths ?? [] : snapshot.cameraAppPaths),
            (.microphone, allowed ? snapshot.microphoneAllowedAppPaths ?? [] : snapshot.microphoneAppPaths),
        ]
        var entries: [AppPermissionEntry] = []
        for (kind, paths) in appPaths {
            for path in paths where exists(path) {
                entries.append(
                    AppPermissionEntry(kind: kind, appName: URL(fileURLWithPath: path).lastPathComponent, appPath: path)
                )
            }
        }
        return entries
    }

    /// How many files a scan has read, as the background scan's card shows it: in thousands with one decimal, the
    /// number written the same in every language.
    static func scannedFilesText(_ count: Int) -> String {
        let thousands = String(format: "%.1f", Double(count) / 1000.0)
        return String(localized: "\(thousands)K files scanned")
    }

    /// Whether `a` comes before `b` in a list sorted by `sortOrder`: by count, larger first, for "Items Count", and by
    /// name, as shown, for "Name"; equal ones keep their places.
    private static func sortsBefore(
        _ a: (place: Int, count: Int, name: String), _ b: (place: Int, count: Int, name: String), sortOrder: String
    ) -> Bool {
        if sortOrder == "Name" {
            let order = a.name.localizedStandardCompare(b.name)
            if order != .orderedSame { return order == .orderedAscending }
        } else if a.count != b.count {
            return a.count > b.count
        }
        return a.place < b.place
    }

    /// The traces of `source` whose title, as shown, contains `searchText`, with their places in `traces`, sorted by
    /// `sortOrder` (spec 021, R9).
    static func visiblePrivacyTraces(
        _ traces: [PrivacyTraceItem], source: PrivacySource, searchText: String, sortOrder: String,
        shown: (String) -> String = { $0.translated }
    ) -> [Indexed<PrivacyTraceItem>] {
        let visible = traces.indices.compactMap { index -> Indexed<PrivacyTraceItem>? in
            let trace = traces[index]
            guard
                trace.source == source
                    && (searchText.isEmpty || shown(trace.title).localizedCaseInsensitiveContains(searchText))
            else { return nil }
            return Indexed(index: index, element: trace)
        }
        return visible.sorted {
            sortsBefore(
                ($0.index, $0.element.itemCount, shown($0.element.title)),
                ($1.index, $1.element.itemCount, shown($1.element.title)), sortOrder: sortOrder)
        }
    }

    /// The apps that can ask for `kind` whose name contains `searchText`, with their places in `entries`, sorted by
    /// `sortOrder`: each app is one item, so "Items Count" keeps their order.
    static func visiblePermissionEntries(
        _ entries: [AppPermissionEntry], kind: PermissionKind, searchText: String, sortOrder: String
    ) -> [Indexed<AppPermissionEntry>] {
        let visible = entries.indices.compactMap { index -> Indexed<AppPermissionEntry>? in
            let entry = entries[index]
            guard
                entry.kind == kind
                    && (searchText.isEmpty || entry.appName.localizedCaseInsensitiveContains(searchText))
            else { return nil }
            return Indexed(index: index, element: entry)
        }
        return visible.sorted {
            sortsBefore(($0.index, 1, $0.element.appName), ($1.index, 1, $1.element.appName), sortOrder: sortOrder)
        }
    }

    /// The threats whose name contains `searchText`, sorted by `sortOrder`: each threat is one item, so "Items Count"
    /// keeps the order they were found in (spec 021, R9).
    static func visibleThreats(_ threats: [PersistenceItem], searchText: String, sortOrder: String)
        -> [PersistenceItem]
    {
        let visible = threats.enumerated().filter {
            searchText.isEmpty || $0.element.name.localizedCaseInsensitiveContains(searchText)
        }
        return visible.sorted {
            sortsBefore(($0.offset, 1, $0.element.name), ($1.offset, 1, $1.element.name), sortOrder: sortOrder)
        }.map(\.element)
    }

    func removeSelectedThreats() {
        removeThreats(detectedThreats.filter { selectedThreatIDs.contains($0.id) })
    }

    /// Removes `toRemove`, threats of the list in its order, unless a removal is still running: the scanner moves their
    /// files to the Trash; then only the removed threats leave the list and the selection, the others stay ticked with
    /// the reason they stayed, and the completion counts the removed ones.
    func removeThreats(_ toRemove: [PersistenceItem]) {
        guard !toRemove.isEmpty, !isRemoving else { return }
        isRemoving = true
        Task {
            let outcomes = await scanner.removeThreats(toRemove)
            let result = Self.removalResult(of: toRemove, outcomes: outcomes)
            await MainActor.run {
                let count = result.removedIDs.count
                detectedThreats.removeAll { result.removedIDs.contains($0.id) }
                selectedThreatIDs.subtract(result.removedIDs)
                threatRemovalNotes.merge(result.notes) { _, new in new }
                completedKind = .threatCheck(count: count, items: result.logItems)
                isRemoving = false
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                    stage = .completed
                }
            }
        }
    }

    /// What removing `threats` left, from the scanner's `outcomes`; a threat with no outcome stays, as one that could
    /// not be moved.
    static func removalResult(of threats: [PersistenceItem], outcomes: [ThreatRemovalOutcome]) -> ThreatRemovalResult {
        let statuses = Dictionary(outcomes.map { ($0.threatID, $0.status) }) { first, _ in first }
        var removedIDs = Set<UUID>()
        var notes: [UUID: String] = [:]
        var logItems: [RemovedThreatLogItem] = []
        for threat in threats {
            let note = note(for: statuses[threat.id] ?? .failed(.other))
            if let note {
                notes[threat.id] = note
            } else {
                removedIDs.insert(threat.id)
            }
            logItems.append(
                RemovedThreatLogItem(
                    name: threat.name, path: threat.removalPath ?? threat.executablePath ?? threat.reason, note: note))
        }
        return ThreatRemovalResult(removedIDs: removedIDs, notes: notes, logItems: logItems)
    }

    /// Why a threat stayed, in the words its row shows; nil when it was removed.
    static func note(for status: ThreatRemovalOutcome.Status) -> String? {
        switch status {
        case .removed: nil
        case .refused(.noFile): String(localized: "No file was found for this threat.")
        case .refused(.application): String(localized: "Part of an app. Uninstall the app in Apps.")
        case .refused(.editByHand): String(localized: "A system file. Remove the line from it by hand.")
        case .refused(.protectedLocation): String(localized: "Clarify never removes files from this location.")
        case .failed(.noPermission):
            String(localized: "macOS did not let Clarify move it. Move it to the Trash in Finder.")
        case .failed(.other): String(localized: "It could not be moved to the Trash.")
        }
    }

    /// What a threat's row says under its name: why a removal left it, otherwise what Clarify's check found; Clarify
    /// tells no kind of malware (spec 020, R6).
    static func threatDetail(_ threat: PersistenceItem, note: String?) -> String {
        note ?? threat.reason
    }

    /// The completion's line for the threats a removal did not remove; nil when it removed them all.
    static func notRemovedLine(count: Int) -> String? {
        RemovalNotes.notRemovedLine(count: count)
    }

    /// Stops the scan that runs, if one does, its deep scan included: its task is cancelled, nothing it reports later
    /// reaches the screen, and its quit prompt closes.
    func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        scanGeneration += 1
        openApps = []
        isQuittingApps = false
    }

    func startScan() {
        stopScan()
        let generation = scanGeneration
        removedRecentItemsCard = false
        removedChromeCard = false
        privacyNotes = [:]
        readout = .empty
        isBackgroundMalwareScanRunning = true
        isDeepScanStopped = false
        detectedThreats = []
        selectedThreatIDs = []
        userChangedThreatTicks = false
        threatRemovalNotes = [:]
        icons.removeAll()
        withAnimation {
            stage = .scanning
            scanProgress = 0.08
        }

        scanTask = Task {
            // The apps whose files Protection cleans are asked to quit while they are open, as the scan starts; the
            // scan goes on while the prompt shows (spec 30-015, R2).
            let open = await appQuitter.runningApps(among: Self.appsToQuit)
            guard !Task.isCancelled, generation == scanGeneration else { return }
            openApps = open

            async let auditTask = scanner.scanProtectionAuditSnapshot()
            let persistenceItems = await scanner.scanAllPersistenceItems { prog in
                Task { @MainActor in
                    guard generation == self.scanGeneration else { return }
                    self.scanProgress = max(0.08, min(0.65, prog * 0.65))
                }
            }
            let snapshot = await auditTask
            guard !Task.isCancelled, generation == scanGeneration else { return }

            // Stream the real audited persistence binaries & running processes on the foreground scan progress bar
            let previewItems = Array(persistenceItems.prefix(18))
            for (idx, item) in previewItems.enumerated() {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    self.readout.scanPath = item.executablePath ?? item.name
                    self.scanProgress = 0.65 + 0.35 * (Double(idx + 1) / Double(max(1, previewItems.count)))
                }
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
            guard !Task.isCancelled, generation == scanGeneration else { return }

            await MainActor.run {
                self.applyProtectionAuditSnapshot(snapshot)
                self.detectedThreats = persistenceItems.filter(\.isSuspicious)
                self.selectedThreatIDs = Set(self.detectedThreats.map(\.id))
                self.scanProgress = 1.0
                withAnimation(.spring(response: 0.35, dampingFraction: 0.84)) {
                    self.stage = .bentoSummary
                }
            }

            // Phase 2: the deep scan's walk of the nine folders, its scripts read for the stealer heuristics
            let deepProgress = ProgressCoalescer<SecurityDeepScanReport> { report in
                guard self.isBackgroundMalwareScanRunning, generation == self.scanGeneration else { return }
                self.readout.inspected = report.inspectedText
                self.readout.filesScanned = report.fileCount
            }
            let (deepScannedCount, deepThreats) = await scanner.scanDeepMalwareFiles {
                inspectedText, currentFileCount in
                deepProgress.report(SecurityDeepScanReport(inspectedText: inspectedText, fileCount: currentFileCount))
            }
            // A deep scan stopped from the cards, by Start Over or by a new scan leaves the list as it is.
            guard !Task.isCancelled, generation == scanGeneration else { return }

            await MainActor.run {
                deepProgress.flush()
                let merged = Self.addingDeepScanThreats(
                    deepThreats, to: self.detectedThreats, selected: self.selectedThreatIDs,
                    userChangedTicks: self.userChangedThreatTicks)
                self.detectedThreats = merged.threats
                self.selectedThreatIDs = merged.selected
                self.readout.filesScanned = deepScannedCount
                withAnimation(.easeInOut(duration: 0.35)) {
                    self.isBackgroundMalwareScanRunning = false
                }
            }
        }
    }
}
