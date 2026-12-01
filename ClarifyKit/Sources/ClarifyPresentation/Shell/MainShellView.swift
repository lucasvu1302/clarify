import AppKit
import ClarifyDomain
import SwiftUI

public struct MainShellView: View {
    @State private var selectedSection: NavigationSection = .checkup
    @State private var resultsActiveSections: Set<NavigationSection> = []
    @State private var checkupScanProgress: Double?
    @State private var isSidebarCollapsed: Bool = false
    @State private var hoveredSection: NavigationSection?
    /// This shell's identity, which a deep link names to reach this shell alone.
    @State private var shellID = UUID()
    /// Bumped by a `clarify://scan` link; Checkup starts a scan when it changes while its intro shows.
    @State private var checkupScanRequest = 0
    private let dependencies: ClarifyDependencies

    public init(dependencies: ClarifyDependencies) {
        self.dependencies = dependencies
    }

    /// What asks the shell, from outside its window, to show one of its screens: the section's raw value is the
    /// notification's object.
    static let showSectionNotification = Notification.Name("com.lucasvu-labs.clarify.showSection")
    static let deepLinkNotification = Notification.Name("com.lucasvu-labs.clarify.deepLink")
    static let appsDeepLinkNotification = Notification.Name("com.lucasvu-labs.clarify.appsDeepLink")
    static let upkeepExtensionsDeepLinkNotification = Notification.Name(
        "com.lucasvu-labs.clarify.upkeepExtensionsDeepLink")

    /// The `userInfo` key of `deepLinkNotification` that names the one shell the link is for.
    static let shellKey = "shell"

    /// A shell on screen and the window it draws in, once it has one.
    private struct MountedShell {
        let id: UUID
        weak var window: NSWindow?
    }

    /// The shells on screen, in the order they appeared.
    private static var mountedShells: [MountedShell] = []
    /// The links that came before any shell was on screen, each with when it came.
    private static var pendingDeepLinks: [(link: DeepLink, arrival: Date)] = []
    /// How long a link waits for a shell to appear; an older one is dropped, so a stale link never runs much later.
    static let pendingDeepLinkLifetime: TimeInterval = 10
    /// Brings a shell's window forward for a link: out of the Dock if minimized, in front, and Clarify active.
    static var frontWindow: (NSWindow) -> Void = { window in
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    /// Opens Clarify's main window when no shell shows one; the app delegate sets it.
    public static var openMainWindow: (() -> Void)?

    /// Asks the shell to show `section`, as the menu bar panel's Open buttons do.
    static func requestSection(_ section: NavigationSection) {
        NotificationCenter.default.post(name: showSectionNotification, object: section.rawValue)
    }

    /// Routes a `clarify://` URL, a Shortcut or an `.app` document open to one shell: the one whose window is key,
    /// else main, else the last to appear. Its window comes forward first. With no shell on screen, the link waits
    /// `pendingDeepLinkLifetime` seconds for one while the app is asked to open its window.
    public static func requestDeepLink(_ link: DeepLink) {
        requestDeepLink(link, now: Date())
    }

    static func requestDeepLink(_ link: DeepLink, now: Date) {
        guard let target = targetShell() else {
            pendingDeepLinks.append((link, now))
            openMainWindow?()
            return
        }
        if let window = target.window {
            frontWindow(window)
        }
        NotificationCenter.default.post(name: deepLinkNotification, object: link, userInfo: [shellKey: target.id])
    }

    private static func targetShell() -> MountedShell? {
        mountedShells.last { $0.window?.isKeyWindow == true }
            ?? mountedShells.last { $0.window?.isMainWindow == true }
            ?? mountedShells.last
    }

    /// The waiting links that came no more than `pendingDeepLinkLifetime` seconds before `now`; every waiting link
    /// leaves the queue.
    static func takePendingDeepLinks(now: Date) -> [DeepLink] {
        defer { pendingDeepLinks.removeAll() }
        return pendingDeepLinks.filter { now.timeIntervalSince($0.arrival) <= pendingDeepLinkLifetime }.map(\.link)
    }

    private static func register(_ id: UUID, window: NSWindow?) {
        if let index = mountedShells.firstIndex(where: { $0.id == id }) {
            if let window {
                mountedShells[index].window = window
            }
        } else {
            mountedShells.append(MountedShell(id: id, window: window))
        }
    }

    private static func unregister(_ id: UUID) {
        mountedShells.removeAll { $0.id == id }
    }

    public var body: some View {
        ZStack {
            // Full-window rotating radial mesh behind both sidebar & content for every module page
            LiveBackgroundView(theme: selectedSection.theme)
                .ignoresSafeArea()

            HStack(spacing: 0) {
                // Clarify Transparent Sidebar (252pt expanded, 84pt icon-only in Results/Map/Manager)
                sidebarColumn
                    .frame(width: isSidebarCollapsed ? 84 : 252)
                    .animation(.spring(response: 0.30, dampingFraction: 0.84), value: isSidebarCollapsed)

                // ClarifyUI.VerticalSeparatorView (fades softly at top and bottom)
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

                // Active Module Detail View (All modules stay mounted in ZStack so scanned results & open Manager states persist across tab switches!)
                ZStack(alignment: .topTrailing) {
                    ZStack {
                        CheckupScreen(
                            orchestrator: dependencies.makeCheckup(), startScanRequest: checkupScanRequest
                        ) { inResults, scanProgress in
                            checkupScanProgress = scanProgress
                            updateResultsState(for: .checkup, inResults: inResults)
                        }
                        .shellScreen(.checkup, selected: selectedSection)

                        JunkSweepScreen(engine: dependencies.makeJunkScanner()) { inResults in
                            updateResultsState(for: .junkSweep, inResults: inResults)
                        }
                        .shellScreen(.junkSweep, selected: selectedSection)

                        SecurityScreen(
                            scanner: dependencies.makePersistenceScanner(), fileSystem: dependencies.fileSystem,
                            appQuitter: dependencies.appQuitter
                        ) { inResults in
                            updateResultsState(for: .security, inResults: inResults)
                        }
                        .shellScreen(.security, selected: selectedSection)

                        UpkeepScreen(
                            engine: dependencies.makePerformanceMaintainer(),
                            helperClient: dependencies.makePrivilegedRunner(), appQuitter: dependencies.appQuitter
                        ) { inResults in
                            updateResultsState(for: .upkeep, inResults: inResults)
                        }
                        .shellScreen(.upkeep, selected: selectedSection)

                        AppsScreen(
                            engine: dependencies.makeApplicationsManager(),
                            appQuitter: dependencies.appQuitter,
                            settings: dependencies.settings
                        ) { inResults in
                            updateResultsState(for: .apps, inResults: inResults)
                        }
                        .shellScreen(.apps, selected: selectedSection)

                        FileReviewScreen(engine: dependencies.makeFileReviewScanner()) { inResults in
                            updateResultsState(for: .fileReview, inResults: inResults)
                        }
                        .shellScreen(.fileReview, selected: selectedSection)

                        StorageMapScreen(engine: dependencies.makeStorageMapScanner()) { inResults in
                            updateResultsState(for: .storageMap, inResults: inResults)
                        }
                        .shellScreen(.storageMap, selected: selectedSection)

                        CloudFilesScreen(cloudFiles: dependencies.cloudFiles)
                            .shellScreen(.cloudFiles, selected: selectedSection)

                        QuickToolsScreen { target in
                            selectSection(target)
                        }
                        .shellScreen(.quickTools, selected: selectedSection)

                        LiveMonitorScreen(service: dependencies.makeTelemetry()) { target in
                            selectSection(target)
                        }
                        .shellScreen(.liveMonitor, selected: selectedSection)
                    }
                    // Bounded on both sides: the row's measuring at its narrowest and widest never reaches the screens
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    // The frame states its own guides, so the stacks above never place the screens at those sizes
                    .screenAlignmentGuides()
                    .animation(.easeInOut(duration: 0.20), value: selectedSection)
                    // The heroes tilt toward the pointer over the content beside the sidebar as wide as it is now
                    .environment(\.shellSidebarWidth, (isSidebarCollapsed ? 84 : 252) + 1)
                }
            }
            .ignoresSafeArea(.container, edges: .top)
        }
        .preferredColorScheme(.dark)
        .background(
            WindowReader { [shellID] window in
                Self.register(shellID, window: window)
            }
        )
        .onAppear {
            Self.register(shellID, window: nil)
            applyChrome(for: selectedSection, inResults: resultsActiveSections.contains(selectedSection))
            let menuEnabled = InterfacePreferenceKey.isOn(InterfacePreferenceKey.enableMenu)
            StatusBarMenuController.shared.syncStatusBarItem(enabled: menuEnabled)
            let queued = Self.takePendingDeepLinks(now: Date())
            if !queued.isEmpty {
                Task { @MainActor in
                    for link in queued {
                        handleDeepLink(link)
                    }
                }
            }
        }
        .onDisappear {
            Self.unregister(shellID)
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.showSectionNotification)) { notification in
            guard let raw = notification.object as? String, let section = NavigationSection(rawValue: raw) else {
                return
            }
            selectSection(section)
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.deepLinkNotification)) { notification in
            guard let link = notification.object as? DeepLink,
                notification.userInfo?[Self.shellKey] as? UUID == shellID
            else { return }
            handleDeepLink(link)
        }
    }

    private func handleDeepLink(_ link: DeepLink) {
        switch link {
        case .section(let target, let startScan):
            let nav = Self.navigationSection(for: target)
            selectSection(nav)
            if nav == .checkup && startScan {
                checkupScanRequest += 1
            }
        case .upkeepExtensions:
            selectSection(.upkeep)
            NotificationCenter.default.post(name: Self.upkeepExtensionsDeepLinkNotification, object: nil)
        case .appsTab, .applicationAction, .inspectApplicationBundle:
            selectSection(.apps)
            NotificationCenter.default.post(name: Self.appsDeepLinkNotification, object: link)
        }
    }

    private static func navigationSection(for target: DeepLink.Section) -> NavigationSection {
        switch target {
        case .checkup: .checkup
        case .junkSweep: .junkSweep
        case .security: .security
        case .upkeep: .upkeep
        case .apps: .apps
        case .fileReview: .fileReview
        case .storageMap: .storageMap
        case .cloudFiles: .cloudFiles
        case .quickTools: .quickTools
        case .liveMonitor: .liveMonitor
        }
    }

    private func selectSection(_ section: NavigationSection) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            selectedSection = section
            applyChrome(for: section, inResults: resultsActiveSections.contains(section))
        }
    }

    private func updateResultsState(for section: NavigationSection, inResults: Bool) {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
            if inResults {
                resultsActiveSections.insert(section)
            } else {
                resultsActiveSections.remove(section)
            }
            if selectedSection == section {
                applyChrome(for: section, inResults: inResults)
            }
        }
    }

    /// Collapses the sidebar while `section` shows its results, then shows or hides the scan orb for it.
    private func applyChrome(for section: NavigationSection, inResults: Bool) {
        isSidebarCollapsed = inResults
        UbiquitousWindowCoordinator.shared.setActiveTheme(
            section.theme, isHidden: section.hidesScanOrb(inResults: inResults))
    }

    // MARK: - Sidebar Column (Expanded 252pt & Collapsed 84pt Icon-Only)

    private var sidebarColumn: some View {
        VStack(alignment: isSidebarCollapsed ? .center : .leading, spacing: 0) {
            // Top 8 Modules starting at 52.5pt below top edge of window
            VStack(alignment: isSidebarCollapsed ? .center : .leading, spacing: isSidebarCollapsed ? 8 : 4) {
                ForEach(NavigationSection.topSections) { section in
                    sidebarItemButton(for: section)
                }
            }
            .padding(.horizontal, isSidebarCollapsed ? 18 : 12.5)
            .padding(.top, 52.5)

            Spacer()

            // Bottom 2 Modules: Quick Tools (with pink "New" badge) & Live Monitor
            VStack(alignment: isSidebarCollapsed ? .center : .leading, spacing: isSidebarCollapsed ? 8 : 4) {
                ForEach(NavigationSection.bottomSections) { section in
                    sidebarItemButton(for: section)
                }
            }
            .padding(.horizontal, isSidebarCollapsed ? 18 : 12.5)
            .padding(.bottom, 18)
        }
    }

    // MARK: - Sidebar Item Row (ClarifyUI.SidebarTableCellView — Exact 41pt Height, 16pt Inner Leading, 14pt Font)

    private func sidebarItemButton(for section: NavigationSection) -> some View {
        let isSelected = selectedSection == section
        let isHovered = hoveredSection == section

        return Button {
            selectSection(section)
        } label: {
            HStack(spacing: isSidebarCollapsed ? 0 : 12) {
                ZStack(alignment: .topLeading) {
                    Image(systemName: section.icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(isSelected ? section.theme.primaryAccent : Palette.white75)
                        .frame(width: 24, height: 24)

                    // Active scan pie badge or results white halo dot at top-right of icon
                    if section == .checkup, let prog = checkupScanProgress {
                        SidebarPieProgressBadge(progress: prog)
                            .offset(x: 20, y: -10)
                    } else if resultsActiveSections.contains(section) {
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

                    // Module-tinted "New" capsule badge (or dot when sidebar is collapsed)
                    if section == .quickTools {
                        if isSidebarCollapsed {
                            Circle()
                                .fill(section.theme.primaryAccent)
                                .frame(width: 6, height: 6)
                                .offset(x: -4, y: -3)
                        } else {
                            Text("New")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundColor(.white)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: true)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [section.theme.primaryAccent, section.theme.secondaryAccent],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )
                                        )
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(Color.white.opacity(0.45), lineWidth: 0.6)
                                        )
                                )
                                .fixedSize()
                                .offset(x: -11, y: -8)
                        }
                    }
                }
                .frame(width: 24, height: 24)

                if !isSidebarCollapsed {
                    Text(section.rawValue.translated)
                        .font(.system(size: 14.0, weight: isSelected ? .semibold : .regular))
                        .foregroundColor(isSelected ? .white : (isHovered ? .white : Color.white.opacity(0.92)))
                        .lineLimit(1)

                    Spacer()
                }
            }
            .padding(.leading, isSidebarCollapsed ? 10 : 16)
            .padding(.trailing, isSidebarCollapsed ? 10 : 14)
            .frame(width: isSidebarCollapsed ? 44 : nil, height: isSidebarCollapsed ? 44 : 41)
            .background(
                ZStack {
                    if isSelected {
                        // ClarifyUI.SidebarCellViewBackground translucent frosted glass pill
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
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [
                                                Color.white.opacity(0.36),
                                                Color.white.opacity(0.14),
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        ),
                                        lineWidth: 1.0
                                    )
                            )
                    } else if isHovered {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    } else {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Color.white.opacity(0.001))
                    }
                }
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredSection = hovering ? section : nil
        }
    }
}

private struct SidebarPieProgressBadge: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(0.30))
                .frame(width: 14, height: 14)

            PieSliceShape(progress: min(max(progress, 0.04), 1.0))
                .fill(Color.white)
                .frame(width: 14, height: 14)
        }
        .shadow(color: Color.black.opacity(0.25), radius: 2, x: 0, y: 1)
    }
}

nonisolated private struct PieSliceShape: Shape {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) * 0.5
        path.move(to: center)
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(-90 + 360.0 * progress),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// Reports the window its view is in, each time the view moves into one.
private struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    func makeNSView(context: Context) -> WindowReaderView {
        let view = WindowReaderView()
        view.onWindow = onWindow
        return view
    }

    func updateNSView(_ view: WindowReaderView, context: Context) {
        view.onWindow = onWindow
    }
}

private final class WindowReaderView: NSView {
    var onWindow: ((NSWindow) -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window {
            onWindow?(window)
        }
    }
}
