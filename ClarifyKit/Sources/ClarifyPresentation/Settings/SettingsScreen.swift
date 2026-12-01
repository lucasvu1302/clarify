import AppKit
import ClarifyDomain
import Combine
import SwiftUI

// The tabs are drawn by extensions in SettingsScreen+*.swift, so the screen's state and helpers are internal rather
// than private (ADR-CLARIFY-2026-10-28-003); nothing outside these files uses them.

// MARK: - Main Settings Window View

public struct SettingsScreen: View {
    @State var activeTab: SettingsTab
    @ObservedObject var permissionMonitor: PermissionMonitor

    // Tab 1: General
    @AppStorage(InterfacePreferenceKey.playSounds) var playSounds: Bool = true
    @AppStorage(InterfacePreferenceKey.showSuggestions) var showSuggestions: Bool = true
    @AppStorage(InterfacePreferenceKey.watchTrash) var watchTrash: Bool = true
    @AppStorage("clarify.settings.keepInDock") var keepInDock: Bool = false
    @State var generalStatusFeedback: String? = nil
    /// The apps Don't Ask Again silenced in the Trash prompt, as Settings last read them.
    @State var silencedTrashPromptIDs: [String] = []

    // Tab 2: Scanning (Persisted via SettingsStore)
    @State var enabledScanningNodes: Set<String>

    // Tab 3: Menu
    @AppStorage(InterfacePreferenceKey.enableMenu) var enableMenu: Bool = true

    // Tab 4: Permissions / Policy Management (Live OS TCC State via PermissionMonitor)
    @State var policyBannerFeedback: String? = nil
    let permissionPollTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    // Tab 5: Ignore List (Persisted via SettingsStore)
    @State var selectedIgnoreCategory: IgnoreListCategory = .updater
    @State var ignoredPathsByCategory: [String: [String]]
    @State var selectedIgnoredPath: String?
    @State var ignoreListIcons = FileIconCache()

    let settings: any SettingsRepository
    let language: LanguageCoordinator?
    let windowCanBeSeen: () -> Bool

    /// `windowCanBeSeen` says whether the Settings window is on screen and not covered; the permissions are polled
    /// only then. A screen hosted outside the Settings window, as in the tests, keeps the default.
    public init(
        initialTab: SettingsTab = .general, settings: any SettingsRepository, permissionMonitor: PermissionMonitor,
        language: LanguageCoordinator? = nil, windowCanBeSeen: @escaping () -> Bool = { true }
    ) {
        self.settings = settings
        self.language = language
        self.windowCanBeSeen = windowCanBeSeen
        _permissionMonitor = ObservedObject(wrappedValue: permissionMonitor)
        _enabledScanningNodes = State(initialValue: settings.enabledScanningNodes())
        _ignoredPathsByCategory = State(initialValue: settings.loadIgnoredPaths())
        _activeTab = State(initialValue: initialTab)
    }

    /// A screen that fetches the Ignore List's icons through `ignoreListIcons`, for the tests.
    init(
        initialTab: SettingsTab, settings: any SettingsRepository, permissionMonitor: PermissionMonitor,
        ignoreListIcons: FileIconCache
    ) {
        self.init(initialTab: initialTab, settings: settings, permissionMonitor: permissionMonitor)
        _ignoreListIcons = State(initialValue: ignoreListIcons)
    }

    public var body: some View {
        VStack(spacing: 0) {
            topToolbar

            Divider()
                .background(Color.white.opacity(0.10))

            Group {
                switch activeTab {
                case .general:
                    generalTabContent
                case .scanning:
                    scanningTabContent
                case .menu:
                    menuTabContent
                case .permissions:
                    permissionsTabContent
                case .ignoreList:
                    ignoreListTabContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 684, height: 596)
        .background(Color(red: 0.10, green: 0.12, blue: 0.16))
        .preferredColorScheme(.dark)
        .onAppear {
            enabledScanningNodes = settings.enabledScanningNodes()
            ignoredPathsByCategory = settings.loadIgnoredPaths()
            permissionMonitor.refreshAll(silent: true)
        }
        .onReceive(permissionPollTimer) { _ in
            if (activeTab == .permissions || activeTab == .general) && windowCanBeSeen() {
                permissionMonitor.refreshInBackground()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissionMonitor.refreshInBackground()
        }
    }

    // MARK: - Top 5-Tab Toolbar

    var topToolbar: some View {
        SettingsTabBarView(activeTab: $activeTab)
    }

    private struct SettingsTabBarView: View {
        @Binding var activeTab: SettingsTab
        @State private var hoveredTab: SettingsTab? = nil

        var body: some View {
            VStack(spacing: 6) {
                Text(activeTab.rawValue.translated)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Color.white.opacity(0.88))
                    .padding(.top, 8)

                HStack(spacing: 4) {
                    ForEach(SettingsTab.allCases) { tab in
                        let isSelected = activeTab == tab
                        let isHovered = hoveredTab == tab
                        let activeColor = Palette.hex(0x3898FF)
                        let inactiveColor = isHovered ? Color.white.opacity(0.88) : Color(white: 0.65)

                        Button {
                            activeTab = tab
                            SoundPlayer.play(.toggle)
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: IconCatalog.settingsTabSymbol(tab))
                                    .font(.system(size: 19, weight: .medium))
                                    .frame(width: 24, height: 24)
                                    .foregroundColor(isSelected ? activeColor : inactiveColor)

                                Text(tab.rawValue.translated)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                    .foregroundColor(isSelected ? activeColor : inactiveColor)
                                    .lineLimit(1)
                            }
                            .frame(width: 82, height: 52)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(
                                        isSelected
                                            ? Color.white.opacity(0.10)
                                            : (isHovered ? Color.white.opacity(0.05) : Color.white.opacity(0.001))
                                    )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(isSelected ? Color.white.opacity(0.14) : Color.clear, lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredTab = hovering ? tab : (hoveredTab == tab ? nil : hoveredTab)
                        }
                    }
                }
                .padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity)
            .background(Color(red: 0.13, green: 0.15, blue: 0.20))
        }
    }

    // MARK: - Tab 2: Scanning

    /// The modules Checkup scans, each with the switch the Scanning tab shows for it (ADR-CLARIFY-2026-10-30-002).
    public enum ScanningModuleItem: String, CaseIterable, Identifiable {
        case junkSweep = "Junk Sweep"
        case security = "Security"
        case upkeep = "Upkeep"
        case apps = "Apps"
        case fileReview = "File Review"

        public var id: String { rawValue }

        var theme: ModuleTheme {
            switch self {
            case .junkSweep: return .junkSweep
            case .security: return .security
            case .upkeep: return .upkeep
            case .apps: return .apps
            case .fileReview: return .fileReview
            }
        }

        /// The key Checkup reads for the module in the saved scanning set.
        var nodeKey: String {
            switch self {
            case .junkSweep: return "junkSweep"
            case .security: return "security"
            case .upkeep: return "upkeep"
            case .apps: return "apps"
            case .fileReview: return "fileReview"
            }
        }
    }

    // MARK: - Tab 5: Ignore List

    /// The ignore list's lists, by the key each is saved under: Domain's `IgnoreCategory`, which the checks read too.
    public typealias IgnoreListCategory = IgnoreCategory
}

extension IgnoreCategory {
    /// The module whose colors the list's row shows.
    var theme: ModuleTheme {
        switch self {
        case .junkFiles, .aiFiles: return .junkSweep
        case .threatCheck: return .security
        case .uninstaller, .updater: return .apps
        case .downloads, .lookalikePhotos, .duplicates: return .fileReview
        }
    }
}
