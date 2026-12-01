import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Three ignored Updater paths that exist, in a folder of their own under the temporary directory: a folder, a text
/// file and an empty app bundle, so the Ignore List draws the icon Finder shows for each kind. The folder's name never
/// changes, so the list draws the same paths from one run to the next.
nonisolated enum IgnoreListFixtures {
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clarify-tests-ignore-list")
    static let paths = ["Kept Folder", "notes.txt", "Sample.app"].map { folder.appendingPathComponent($0).path }

    /// Makes the three paths, and returns an ignore list that holds them under Updater.
    static func make() throws -> [String: [String]] {
        let fileManager = FileManager.default
        try fileManager.createDirectory(atPath: paths[0], withIntermediateDirectories: true)
        try Data("notes".utf8).write(to: URL(fileURLWithPath: paths[1]))
        try fileManager.createDirectory(atPath: paths[2], withIntermediateDirectories: true)
        return ["Updater": paths]
    }

    static func remove() {
        try? FileManager.default.removeItem(at: folder)
    }
}

/// Every switch Settings stores, read from its sources: the key, the type and the default stay as they were, wherever
/// the tabs that use them are drawn.
@Suite("Settings stored switches")
@MainActor
struct SettingsStoredSwitchTests {
    static let switches = [
        "InterfacePreferenceKey.playSounds playSounds: Bool = true",
        "InterfacePreferenceKey.showSuggestions showSuggestions: Bool = true",
        "InterfacePreferenceKey.watchTrash watchTrash: Bool = true",
        "\"clarify.settings.keepInDock\" keepInDock: Bool = false",
        "InterfacePreferenceKey.enableMenu enableMenu: Bool = true",
    ]

    @Test func everyStoredSwitchKeepsItsKeyTypeAndDefault() throws {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyPresentation/Settings")
        var found: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".swift") {
            let code = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
            for match in code.matches(of: /@AppStorage\(([^)]+)\) (?:private )?var (\w+): (\w+) = (.+)/) {
                found.append("\(match.1) \(match.2): \(match.3) = \(match.4)")
            }
        }
        #expect(found.sorted() == Self.switches.sorted())
        #expect(found.count == 5)
    }

    /// Every switch Settings stores is read by code outside Settings, where it decides something: the sounds, My
    /// Activity's recommendations, the Dock and the menu bar item (ADR-CLARIFY-2026-10-30-001).
    @Test func everyStoredSwitchIsReadOutsideSettings() throws {
        let package = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let settings = package.appendingPathComponent("Sources/ClarifyPresentation/Settings").standardizedFileURL.path
        var outside = ""
        for root in [
            package.appendingPathComponent("Sources"),
            package.deletingLastPathComponent().appendingPathComponent("Clarify"),
        ] {
            let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
            while let url = files?.nextObject() as? URL {
                guard url.pathExtension == "swift", !url.standardizedFileURL.path.hasPrefix(settings + "/") else {
                    continue
                }
                for line in try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n") {
                    outside += (line.components(separatedBy: "//").first ?? "") + "\n"
                }
            }
        }
        #expect(outside.count > 100_000)
        var keys: [String] = []
        for name in try FileManager.default.contentsOfDirectory(atPath: settings) where name.hasSuffix(".swift") {
            let code = try String(
                contentsOf: URL(fileURLWithPath: settings).appendingPathComponent(name), encoding: .utf8)
            keys += code.matches(of: /@AppStorage\(([^)]+)\)/).map { String($0.1) }
        }
        #expect(!keys.isEmpty)
        for key in keys {
            #expect(outside.contains(key), "\(key) is read only by Settings")
        }
    }

    /// Settings has only the tabs that hold an option some code reads: Notifications and Protection held none.
    @Test func theTabsAreThoseWithOptions() {
        #expect(SettingsTab.allCases.map(\.rawValue) == ["General", "Scanning", "Menu", "Permissions", "Ignore List"])
    }

    @Test func theSharedKeysAreSettingsKeys() {
        let keys = [
            InterfacePreferenceKey.enableMenu, InterfacePreferenceKey.playSounds,
            InterfacePreferenceKey.showSuggestions, InterfacePreferenceKey.watchTrash,
        ]
        #expect(
            keys == [
                "clarify.settings.enableMenu", "clarify.settings.playSounds", "clarify.settings.showSuggestions",
                "clarify.settings.watchTrash",
            ])
    }
}

/// The Scanning tab offers the five module switches Checkup reads, from ScanningModuleItem's table, and nothing below
/// them, which no scan read (ADR-CLARIFY-2026-10-30-002).
@Suite("Settings scanning tree")
@MainActor
struct SettingsScanningTreeTests {
    @Test func eachModuleKeepsItsNode() {
        let table = SettingsScreen.ScanningModuleItem.allCases.map { "\($0.rawValue) | \($0.nodeKey)" }
        let expected: [String] = [
            "Junk Sweep | junkSweep", "Security | security", "Upkeep | upkeep", "Apps | apps",
            "File Review | fileReview",
        ]
        #expect(table == expected)
    }

    /// A module's checkbox turns its own key on or off and nothing else: a sub-item an earlier version saved stays as
    /// it was saved, unread.
    @Test func aModuleTurnsOnlyItsOwnKey() {
        let off = SettingsScreen.togglingModule("junkSweep", on: false, in: ["junkSweep", "junkFiles", "trashFolders"])
        let on = SettingsScreen.togglingModule("security", on: true, in: ["junkSweep"])
        let expectedOff: Set<String> = ["junkFiles", "trashFolders"]
        let expectedOn: Set<String> = ["junkSweep", "security"]
        #expect(off == expectedOff)
        #expect(on == expectedOn)
    }

    /// Reset Defaults turns the modules back to their defaults and keeps every other key an earlier version saved.
    @Test func resetDefaultsKeepsWhatIsNotAModule() {
        let defaults: Set<String> = ["junkSweep", "security", "upkeep", "apps", "fileReview"]
        let reset = SettingsScreen.resettingModules(["trashFolders", "junkSweep"], defaults: defaults)
        #expect(reset == defaults.union(["trashFolders"]))
    }

    /// The count under the switches counts the modules that are on, not the sub-items an earlier version saved.
    @Test func theCountCountsTheModulesOn() {
        #expect(SettingsScreen.enabledModuleCount(["junkSweep", "trashFolders", "privacy", "fileReview"]) == 2)
        #expect(SettingsScreen.enabledModuleCount([]) == 0)
    }
}

/// The Permissions tab's rows come from PolicyKind's table, in the tab's order, with the texts and symbols the tab
/// wrote inline before; each row reads its own permission.
@Suite("Settings permission rows")
@MainActor
struct SettingsPermissionRowTests {
    @Test func theRowsKeepTheirOrderTextsAndSymbols() {
        let rows = SettingsScreen.PolicyKind.allCases.map {
            [$0.title, $0.modulesTag, $0.fallbackSymbol]
        }
        let expected: [[String]] = [
            [
                "1. Full Disk Access",
                "Junk Sweep • Security • Upkeep • Apps • File Review • Storage Map",
                "externaldrive.badge.checkmark",
            ],
            ["2. Automation & System Events", "Upkeep • Checkup", "gearshape.2.fill"],
            [
                "3. App Management", "Apps (Uninstaller)",
                "square.stack.3d.up.badge.a.fill",
            ],
            [
                "4. Background Helper", "Junk Sweep • Checkup • Upkeep • Apps",
                "bolt.shield.fill",
            ],
        ]
        #expect(rows == expected)
        let descriptions = [
            "Lets Clarify read what macOS protects: other apps' containers, Safari's history, Mail's database and the Trash.",
            "Lets Clarify ask System Events for your login items, which Upkeep lists.",
            "Lets the Uninstaller move the apps you remove to the Trash.",
            "Runs as root, so that without asking for a password Clarify moves root-owned apps, their files, startup items and plug-ins to the Trash, clears the symbol cache, turns third-party system background services on or off, and runs maintenance tasks. Turn it off in System Settings › General › Login Items & Extensions.",
        ]
        #expect(SettingsScreen.PolicyKind.allCases.map(\.description) == descriptions)
    }

    /// Each row shows its own permission, as the monitor checked it. Nothing here asks for a permission: asking
    /// opens System Settings.
    @Test func eachRowReadsItsOwnPermission() {
        let settings = FakeSettings(enabledNodes: [], fullDiskAccess: true)
        let probe = FakePermissionProbe(answers: FakePermissionProbe.Answers(automation: true))
        let monitor = PermissionMonitor(settings: settings, probe: probe)
        let screen = SettingsScreen(initialTab: .permissions, settings: settings, permissionMonitor: monitor)

        let granted = SettingsScreen.PolicyKind.allCases.map { screen.isGranted($0) }
        #expect(granted == [true, true, false, false])
        #expect(screen.nextMissingPolicy == .appManagement)
    }

    /// Request Missing asks for nothing once Full Disk Access, Automation, App Management and Background Helper are
    /// granted, the four permissions Clarify uses (ADR-CLARIFY-2026-11-30-001).
    @Test func nothingIsMissingOnceEverythingIsGranted() {
        let settings = FakeSettings(enabledNodes: [], fullDiskAccess: true)
        let probe = FakePermissionProbe(
            answers: FakePermissionProbe.Answers(automation: true, appManagement: true, backgroundHelper: .enabled))
        let monitor = PermissionMonitor(settings: settings, probe: probe)
        let screen = SettingsScreen(initialTab: .permissions, settings: settings, permissionMonitor: monitor)

        #expect(monitor.grantedCount == 4)
        #expect(SettingsScreen.PolicyKind.allCases.count == 4)
        #expect(screen.nextMissingPolicy == nil)
    }

    @Test func requestingBackgroundHelperRegistersAndOpensLoginItemsSettings() {
        let log = PortCallLog()
        let probe = FakePermissionProbe(log: log, answers: .init(backgroundHelper: .notRegistered))
        var openedPanes: [String] = []
        let monitor = PermissionMonitor(
            settings: FakeSettings(enabledNodes: []),
            probe: probe,
            openPane: { openedPanes.append($0) }
        )
        #expect(!monitor.backgroundHelperGranted)

        let message = monitor.requestBackgroundHelper()
        #expect(log.calls.contains("registerBackgroundHelper()"))
        #expect(openedPanes == ["x-apple.systempreferences:com.apple.LoginItems-Settings.extension"])
        #expect(message.contains("Login Items"))

        // F5: When SMAppService.register() throws while setting status to .requiresApproval, still guide to Login Items.
        let throwingProbe = FakePermissionProbe(answers: .init(backgroundHelper: .notRegistered))
        throwingProbe.registerBackgroundHelperError = NSError(domain: "SMAppServiceErrorDomain", code: 1)
        var secondOpenedPanes: [String] = []
        let secondMonitor = PermissionMonitor(
            settings: FakeSettings(enabledNodes: []),
            probe: throwingProbe,
            openPane: { secondOpenedPanes.append($0) }
        )
        let approvalMessage = secondMonitor.requestBackgroundHelper()
        #expect(secondMonitor.backgroundHelperStatus == .requiresApproval)
        #expect(secondOpenedPanes == ["x-apple.systempreferences:com.apple.LoginItems-Settings.extension"])
        #expect(
            approvalMessage == "Opened System Settings → Login Items & Extensions. Allow Clarify in the background.")
    }
}

/// The Settings window's content size is named once: the controller opens the window at it, and the snapshot tool finds
/// the window by it. The screen draws at the same size on every tab (`theWindowStillOpensOnEachTab`).
@Suite("Settings window size")
@MainActor
struct SettingsWindowSizeTests {
    @Test func theSettingsWindowKeepsItsSize() {
        #expect(SettingsWindowController.settingsWindowSize == NSSize(width: 684, height: 596))
    }
}

/// The information windows of the app menu and Settings keep their titles and sizes.
@Suite("Information windows")
@MainActor
struct InfoModalTests {
    @Test func eachWindowKeepsItsTitleAndSize() {
        let windows = SettingsWindowController.InfoModal.allCases.map {
            "\($0.title) \(Int($0.size.width))x\(Int($0.size.height))"
        }
        let expected = [
            "About Clarify 390x320", "What's New in Clarify 470x370", "Terms of Service 480x390",
            "Privacy Policy 480x390", "Screen Cleaning Mode 520x360",
        ]
        #expect(windows == expected)
    }

    /// About keeps the size of its window once its content lays out: its blurb takes the lines it needs from the
    /// window's height, and never asks the window for the height it would take at no width at all.
    @Test func aboutKeepsItsWindowsSize() async {
        let size = SettingsWindowController.InfoModal.about.size
        let window = SettingsWindowController.makeModalWindow(
            title: "About Clarify", width: size.width, height: size.height, content: AboutModalView {})
        defer {
            window.contentView = nil
            window.close()
        }
        for _ in 0..<10 {
            window.contentView?.layoutSubtreeIfNeeded()
            await Task.yield()
        }

        #expect(window.frame.size == size)
        #expect(window.contentMinSize.height <= size.height)
    }

    /// The privacy policy says what leaves the Mac: no analytics, and the update checks of Applications.
    @Test func thePrivacyPolicyNamesWhatLeavesTheMac() {
        let text = LegalDocumentModalView.privacyText
        #expect(text.contains("collects no analytics"))
        #expect(text.contains("App Store"))
    }
}

/// The version Settings and About show is the bundle's own, and nothing when the bundle states none
/// (ADR-CLARIFY-2026-10-30-001).
@Suite("App version")
struct AppVersionTests {
    @Test func theVersionIsTheBundles() {
        #expect(AppVersion.version(in: ["CFBundleShortVersionString": "9.8.7"]) == "9.8.7")
        #expect(AppVersion.build(in: ["CFBundleVersion": "42"]) == "42")
    }

    @Test func aBundleWithoutAVersionShowsNone() {
        #expect(AppVersion.version(in: [:]) == nil)
        #expect(AppVersion.version(in: nil) == nil)
        #expect(AppVersion.build(in: [:]) == nil)
        #expect(AppVersion.aboutLine(in: ["CFBundleVersion": "42"]) == nil)
    }

    @Test func aboutShowsTheVersionWithItsBuild() {
        let both: [String: Any] = ["CFBundleShortVersionString": "9.8.7", "CFBundleVersion": "42"]
        #expect(AppVersion.aboutLine(in: both) == "Version 9.8.7 (Build 42) — By Lucas")
        #expect(AppVersion.aboutLine(in: ["CFBundleShortVersionString": "9.8.7"]) == "Version 9.8.7 — By Lucas")
    }
}

/// The Ignore List's three ways of removing paths, each letting go of the icons of the paths it removes.
@Suite("Ignore list edits")
@MainActor
struct IgnoreListEditTests {
    private final class Fetches {
        var paths: [String] = []
    }

    private static let lists: [String: [String]] = [
        "Updater": ["/tmp/clarify-tests-ignore/a", "/tmp/clarify-tests-ignore/b"],
        "Downloads": ["/tmp/clarify-tests-ignore/c"],
    ]

    /// A cache holding the icons of every listed path, and a record of what it fetches from then on.
    private static func iconsOfEveryPath() -> (FileIconCache, Fetches) {
        let fetches = Fetches()
        let icons = FileIconCache(fetch: { path in
            fetches.paths.append(path)
            return NSImage(size: NSSize(width: 22, height: 22))
        })
        for path in lists.values.flatMap({ $0 }) {
            _ = icons.icon(forFile: path)
        }
        fetches.paths = []
        return (icons, fetches)
    }

    /// The paths whose icons the cache no longer holds, by asking it for each listed path.
    private static func letGo(_ icons: FileIconCache, _ fetches: Fetches) -> Set<String> {
        for path in lists.values.flatMap({ $0 }) {
            _ = icons.icon(forFile: path)
        }
        return Set(fetches.paths)
    }

    /// The tab says what its categories do: Checkup leaves out an item in any of them, and they only group the
    /// list (ADR-CLARIFY-2026-10-30-002).
    @Test func theIntroSaysWhatTheCategoriesDo() {
        let intro =
            "Checkup leaves these items out of its scan results, whatever their category. The categories only group the list."
        #expect(SettingsScreen.ignoreListIntro == intro)
    }

    @Test func removingAPathLetsGoOfItsIconOnly() {
        let (icons, fetches) = Self.iconsOfEveryPath()
        var lists = Self.lists
        SettingsScreen.removeIgnoredPath("/tmp/clarify-tests-ignore/a", from: "Updater", in: &lists, icons: icons)
        #expect(lists == ["Updater": ["/tmp/clarify-tests-ignore/b"], "Downloads": ["/tmp/clarify-tests-ignore/c"]])
        #expect(Self.letGo(icons, fetches) == ["/tmp/clarify-tests-ignore/a"])
    }

    @Test func clearingAListLetsGoOfTheIconsOfItsPaths() {
        let (icons, fetches) = Self.iconsOfEveryPath()
        var lists = Self.lists
        SettingsScreen.clearIgnoreList("Updater", in: &lists, icons: icons)
        #expect(lists == ["Updater": [], "Downloads": ["/tmp/clarify-tests-ignore/c"]])
        #expect(Self.letGo(icons, fetches) == ["/tmp/clarify-tests-ignore/a", "/tmp/clarify-tests-ignore/b"])

        var absent = Self.lists
        SettingsScreen.clearIgnoreList("Look-alike Photos", in: &absent, icons: icons)
        #expect(absent["Look-alike Photos"] == [])
    }

    @Test func clearingAllListsLetsGoOfEveryIcon() {
        let (icons, fetches) = Self.iconsOfEveryPath()
        var lists = Self.lists
        SettingsScreen.clearAllIgnoreLists(&lists, icons: icons)
        #expect(lists.isEmpty)
        #expect(Self.letGo(icons, fetches) == Set(Self.lists.values.flatMap { $0 }))
    }
}

extension HostedViewTests {
    /// The Ignore List keeps each path's icon for as long as its window is open (ST-6).
    @Suite("Settings ignore list icons")
    @MainActor
    struct SettingsIgnoreListIcons {
        /// The `notes.txt` row's name, clear of its Reveal in Finder button, and the − button, in the 684 × 596
        /// window from its bottom left.
        static let notesRow = NSPoint(x: 400, y: 596 - 209)
        static let removeButton = NSPoint(x: 631, y: 596 - 532)

        /// Each path's icon is fetched once however often the list draws, and a path removed lets go of its icon.
        @Test func eachIconIsFetchedOnceAndARemovedPathLetsGoOfIts() async throws {
            try await preservingDefaults {
                defer { IgnoreListFixtures.remove() }
                let settings = FakeSettings(enabledNodes: [], ignored: try IgnoreListFixtures.make())
                var fetched: [String] = []
                let icons = FileIconCache(fetch: { path in
                    fetched.append(path)
                    return NSImage(size: NSSize(width: 22, height: 22))
                })
                let window = HostedView(
                    SettingsScreen(
                        initialTab: .ignoreList, settings: settings,
                        permissionMonitor: PermissionMonitor(settings: settings, probe: FakePermissionProbe()),
                        ignoreListIcons: icons))
                defer { window.close() }
                let paths = IgnoreListFixtures.paths
                let listed = try await window.settledPixels()
                #expect(fetched == paths)

                window.click(at: Self.notesRow)
                let selected = try await window.settledPixels(after: listed)
                #expect(fetched == paths, "drawing the list again fetched the icons again")

                window.click(at: Self.removeButton)
                _ = try await window.settledPixels(after: selected)
                #expect(settings.loadIgnoredPaths()["Updater"] == [paths[0], paths[2]])
                _ = icons.icon(forFile: paths[0])
                _ = icons.icon(forFile: paths[1])
                #expect(fetched == paths + [paths[1]], "the removed path's icon was kept, or another one let go")
            }
        }
    }

    /// The tab bar keeps its own hover state (seam P25): kept at the root of the screen, every pointer move from
    /// one tab to the next drew the whole screen again and measured the open tab's form anew, 40 to 113 ms each on
    /// the Debug build. Hover cannot be driven in these tests, so this reads the source.
    @Suite("Settings tab bar")
    @MainActor
    struct SettingsTabBar {
        @Test func theTabBarKeepsItsOwnHoverState() throws {
            let source = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/ClarifyPresentation/Settings/SettingsScreen.swift")
            let code = try String(contentsOf: source, encoding: .utf8)
            let bar = try #require(code.range(of: "private struct SettingsTabBarView: View {"))
            let screen = code[..<bar.lowerBound]
            #expect(!screen.contains("hoveredTab"))
            #expect(screen.contains("SettingsTabBarView(activeTab: $activeTab)"))
            let barCode = code[bar.lowerBound...]
            #expect(barCode.contains("@Binding var activeTab: SettingsTab"))
            #expect(barCode.contains("@State private var hoveredTab: SettingsTab? = nil"))
        }

        /// The bar draws what the screen drew before: every tab, its symbol and title, the open one highlighted.
        @Test func theWindowStillOpensOnEachTab() async throws {
            try await preservingDefaults {
                let settings = FakeSettings(enabledNodes: [])
                for tab in SettingsTab.allCases {
                    let monitor = PermissionMonitor(settings: settings, probe: FakePermissionProbe())
                    let window = HostedView(
                        SettingsScreen(initialTab: tab, settings: settings, permissionMonitor: monitor))
                    defer { window.close() }
                    await window.settle()
                    #expect(window.host.fittingSize == NSSize(width: 684, height: 596), "\(tab)")
                    #expect(window.drawnColorCount() > HostedView.minimumColors, "\(tab)")
                }
            }
        }
    }

    /// Settings draws optical `IconTileBadge` symbols from `IconCatalog` for its module switches, ignore categories
    /// and Menu tab (ADR-CLARIFY-2026-11-26-002, superseding ADR-CLARIFY-2026-10-26-002).
    @Suite("Settings icon catalog badges")
    @MainActor
    struct SettingsArtworkGlyphs {
        @Test func everySettingsSymbolExistsOnThisMac() {
            for tab in SettingsTab.allCases {
                let symbol = IconCatalog.settingsTabSymbol(tab)
                #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(tab): \(symbol)")
            }
            for item in SettingsScreen.ScanningModuleItem.allCases {
                let symbol = IconCatalog.scanningModuleSymbol(item)
                #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(item): \(symbol)")
            }
            for cat in SettingsScreen.IgnoreListCategory.allCases {
                let symbol = IconCatalog.ignoreCategorySymbol(cat)
                #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil, "\(cat): \(symbol)")
            }
        }

        @Test func scanningModulesMatchSidebarSymbols() {
            #expect(IconCatalog.scanningModuleSymbol(.junkSweep) == NavigationSection.junkSweep.icon)
            #expect(IconCatalog.scanningModuleSymbol(.security) == NavigationSection.security.icon)
            #expect(IconCatalog.scanningModuleSymbol(.upkeep) == NavigationSection.upkeep.icon)
            #expect(IconCatalog.scanningModuleSymbol(.apps) == NavigationSection.apps.icon)
            #expect(IconCatalog.scanningModuleSymbol(.fileReview) == NavigationSection.fileReview.icon)
        }

        /// The badge draws its white glyph over the tile: far more near-white pixels than a badge whose symbol does
        /// not exist, which draws the tile alone (US7).
        @Test func aSettingsModuleBadgeDrawsItsSymbol() throws {
            func whitePixels(_ symbol: String) throws -> Int {
                let hosted = HostedView(
                    IconTileBadge(
                        symbol: symbol,
                        primary: ModuleTheme.junkSweep.primaryAccent,
                        secondary: ModuleTheme.junkSweep.secondaryAccent,
                        size: 52
                    ),
                    size: NSSize(width: 52, height: 52)
                )
                defer { hosted.close() }
                hosted.host.layoutSubtreeIfNeeded()
                let rep = try #require(hosted.host.bitmapImageRepForCachingDisplay(in: hosted.host.bounds))
                hosted.host.cacheDisplay(in: hosted.host.bounds, to: rep)
                var count = 0
                for y in 0..<rep.pixelsHigh {
                    for x in 0..<rep.pixelsWide {
                        guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                        if color.redComponent > 0.85, color.greenComponent > 0.85, color.blueComponent > 0.85,
                            color.alphaComponent > 0.5
                        {
                            count += 1
                        }
                    }
                }
                return count
            }
            #expect(try whitePixels(IconCatalog.scanningModuleSymbol(.junkSweep)) > whitePixels("no.such.symbol") + 20)
        }
    }
}
