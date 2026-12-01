import AppKit
import ClarifyComposition
import ClarifyDomain
import ClarifyPresentation
import ClarifyTestSupport
import Foundation

/// Rich, 100% synthetic in-memory fixtures built on `ClarifyTestSupport` for deterministic showcase video rendering.
/// Zero real user folders, Trash items, TCC databases or maintenance commands are ever touched.
@MainActor
enum ShowcaseFixtures {
    static let root = URL(fileURLWithPath: "/tmp/clarify-showcase-synthetic")
    static let gibibyte: Int64 = 1_073_741_824

    /// A fictional app the clips list: a real bundle under `root` whose icon is drawn from an SF Symbol, so the
    /// published clips carry no other company's name or artwork (ADR-CLARIFY-2026-10-24-002).
    struct SyntheticApp {
        let name: String
        let bundleID: String
        let symbol: String
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat

        var url: URL { ShowcaseFixtures.root.appendingPathComponent("Applications/\(name).app") }
    }

    static let inkwell = SyntheticApp(
        name: "Inkwell Mail", bundleID: "com.example.inkwell", symbol: "envelope.fill", red: 0.18, green: 0.47,
        blue: 0.95)
    static let lumen = SyntheticApp(
        name: "Lumen Photo", bundleID: "com.example.lumen", symbol: "camera.aperture", red: 0.93, green: 0.42,
        blue: 0.20)
    static let tidewave = SyntheticApp(
        name: "Tidewave", bundleID: "com.example.tidewave", symbol: "waveform", red: 0.10, green: 0.70, blue: 0.55)
    static let shellcraft = SyntheticApp(
        name: "Shellcraft", bundleID: "com.example.shellcraft", symbol: "chevron.left.forwardslash.chevron.right",
        red: 0.22, green: 0.24, blue: 0.30)
    static let pagewise = SyntheticApp(
        name: "Pagewise", bundleID: "com.example.pagewise", symbol: "doc.text.fill", red: 0.56, green: 0.36, blue: 0.90)
    static let harbor = SyntheticApp(
        name: "Harbor", bundleID: "com.example.harbor", symbol: "shippingbox.fill", red: 0.12, green: 0.55, blue: 0.85)
    static let sketchpad = SyntheticApp(
        name: "Sketchpad", bundleID: "com.example.sketchpad", symbol: "pencil.and.outline", red: 0.95, green: 0.30,
        blue: 0.45)
    static let syntheticApps = [inkwell, lumen, tidewave, shellcraft, pagewise, harbor, sketchpad]

    /// Writes the fictional apps' bundles and icons under `root`; throws when one cannot be written. The English and
    /// Vietnamese renderers run at once, so each bundle is built in a folder of this process's own and moved into
    /// place; when the other renderer got there first, its finished bundle stays.
    static func prepareSyntheticApps() throws {
        let files = FileManager.default
        // Storage Map's own folders under `root` exist, so they draw folder icons rather than blank documents.
        for node in storageMapRoot.children where !node.isSmallerCluster && node.url.path.hasPrefix(root.path) {
            try files.createDirectory(at: node.url, withIntermediateDirectories: true)
        }
        let staging = root.appendingPathComponent(".staging-\(ProcessInfo.processInfo.processIdentifier)")
        defer { try? files.removeItem(at: staging) }
        for app in syntheticApps {
            if files.fileExists(atPath: app.url.appendingPathComponent("Icon\r").path) { continue }
            let draft = staging.appendingPathComponent("\(app.name).app")
            let contents = draft.appendingPathComponent("Contents")
            try files.createDirectory(at: contents, withIntermediateDirectories: true)
            let info: [String: Any] = [
                "CFBundleIdentifier": app.bundleID, "CFBundleName": app.name, "CFBundlePackageType": "APPL",
            ]
            let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try plist.write(to: contents.appendingPathComponent("Info.plist"))
            guard NSWorkspace.shared.setIcon(icon(for: app), forFile: draft.path, options: []) else {
                throw ShowcaseVideoError.verificationFailed(app.name, "its icon could not be set")
            }
            try files.createDirectory(at: app.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // The other renderer may have finished this bundle while the draft was made: it stays. Only a bundle a
            // crashed run left without its icon is replaced.
            if files.fileExists(atPath: app.url.appendingPathComponent("Icon\r").path) { continue }
            if files.fileExists(atPath: app.url.path) {
                try? files.removeItem(at: app.url)
            }
            do {
                try files.moveItem(at: draft, to: app.url)
            } catch {
                guard files.fileExists(atPath: app.url.appendingPathComponent("Icon\r").path) else { throw error }
            }
        }
    }

    private static func icon(for app: SyntheticApp) -> NSImage {
        NSImage(size: NSSize(width: 512, height: 512), flipped: false) { rect in
            let tile = NSBezierPath(roundedRect: rect.insetBy(dx: 40, dy: 40), xRadius: 96, yRadius: 96)
            NSColor(srgbRed: app.red, green: app.green, blue: app.blue, alpha: 1).setFill()
            tile.fill()
            let configuration = NSImage.SymbolConfiguration(pointSize: 220, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
            if let symbol = NSImage(systemSymbolName: app.symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
            {
                let size = symbol.size
                symbol.draw(
                    in: NSRect(
                        x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                        width: size.width, height: size.height))
            }
            return true
        }
    }

    /// Every bundle or icon path the clips draw from exists, so no row shows a blank document icon.
    static func validatePaths() throws {
        let paths =
            syntheticApps.map(\.url.path) + performanceSummary.startupItems.map(\.iconPath)
            + telemetrySample(cpu: 10).topCPUConsumers.map(\.bundlePath)
            + telemetrySample(cpu: 10).topMemoryConsumers.map(\.bundlePath)
            + Array(allowedPrivacyAppPaths)
        for path in paths where !FileManager.default.fileExists(atPath: path) {
            throw ShowcaseVideoError.verificationFailed("fixtures", "missing bundle or icon \(path)")
        }
    }

    final class GatedShowcaseStorageMapScanner: StorageMapScanning, @unchecked Sendable {
        let scanGate: CallGate
        let tree: StorageMapNode
        let metrics: VolumeMetrics

        init(scanGate: CallGate, tree: StorageMapNode, metrics: VolumeMetrics) {
            self.scanGate = scanGate
            self.tree = tree
            self.metrics = metrics
        }

        func queryVolumeMetrics() -> VolumeMetrics? {
            metrics
        }

        func buildDiskTree(
            rootURL: URL,
            maxDepth: Int,
            onProgress: @Sendable @escaping (String, Double, Int) -> Void
        ) async -> StorageMapNode {
            onProgress("/Users/Studio/Library/Developer/Xcode", 0.42, 48_200)
            await scanGate.pass()
            onProgress(rootURL.path, 1.0, 142_850)
            return tree
        }

        func loadChildren(for node: StorageMapNode) async -> [StorageMapNode] {
            node.children
        }

        func removeItems(at urls: [URL]) async -> [RemovalOutcome] {
            urls.map { RemovalOutcome(url: $0, status: .moved(bytes: 0)) }
        }
    }

    struct Harness {
        let dependencies: ClarifyDependencies
        let junkGate: CallGate
        let persistenceScanner: GatedPersistenceScanner
        let persistenceGate: CallGate
        let performanceGate: CallGate
        let applicationsGate: CallGate
        let fileReviewGate: CallGate
        let storageMapGate: CallGate
        let cloudFiles: FakeCloudFiles
        let settings: FakeSettings
        let telemetry: FakeTelemetry
    }

    static func makeHarness(shutGates: Bool) -> Harness {
        let junkGate = CallGate(shut: shutGates)
        let persistenceGate = CallGate(shut: shutGates)
        let performanceGate = CallGate(shut: shutGates)
        let applicationsGate = CallGate(shut: shutGates)
        let fileReviewGate = CallGate(shut: shutGates)
        let storageMapGate = CallGate(shut: shutGates)

        let junkResult = JunkScanResult(items: junkItems)
        let junkScanner = RecordingJunkScanner(result: junkResult, scanGate: junkGate)

        let persistenceScanner = GatedPersistenceScanner(
            snapshot: protectionSnapshot,
            items: benignPersistenceItems,
            scanGate: persistenceGate
        )
        let performanceMaintainer = RecordingPerformanceMaintainer(
            summary: performanceSummary,
            scanGate: performanceGate
        )
        let appsManager = RecordingApplicationsManager(
            apps: installedApps,
            leftovers: leftoverGroups,
            installers: installerGroups,
            scanGate: applicationsGate
        )
        let fileReviewScanner = FakeFileReviewScanner(
            result: fileReviewResult,
            scanGate: fileReviewGate
        )
        let storageMapScanner = GatedShowcaseStorageMapScanner(
            scanGate: storageMapGate,
            tree: storageMapRoot,
            metrics: VolumeMetrics(
                volumeName: "Macintosh HD",
                totalBytes: 1_000_000_000_000,
                usedBytes: 642_000_000_000,
                freeBytes: 358_000_000_000
            )
        )
        let cloud = FakeCloudFiles(entries: cloudEntries, holdsScans: shutGates)
        let settings = FakeSettings(
            enabledNodes: ["junkSweep", "security", "upkeep", "apps", "fileReview"],
            trashSizeBytes: 3_420_000_000,
            fullDiskAccess: true,
            diskSpace: (freeBytes: 358_000_000_000, totalBytes: 1_000_000_000_000)
        )
        let telemetry = FakeTelemetry(sample: primaryTelemetrySample)
        let fileSystem = FakeFileSystem(existing: allowedPrivacyAppPaths)
        let appQuitter = FakeAppQuitter(running: [])
        let permissions = FakePermissionProbe(
            answers: .init(automation: true, appManagement: true, backgroundHelper: .enabled)
        )
        let languages = FakeInterfaceLanguages(available: ["en", "vi"])
        let relauncher = FakeRelauncher()
        let trashWatcher = FakeTrashWatcher()
        let sounds = RecordingSoundFeedback()

        let deps = ClarifyDependencies(
            makeCheckup: {
                CheckupUseCase(
                    junkScanner: junkScanner,
                    performanceEngine: performanceMaintainer,
                    fileReviewEngine: fileReviewScanner,
                    protectionScanner: persistenceScanner,
                    applicationsEngine: appsManager,
                    settings: settings,
                    sounds: sounds
                )
            },
            makeJunkScanner: { junkScanner },
            makePersistenceScanner: { persistenceScanner },
            makePerformanceMaintainer: { performanceMaintainer },
            makePrivilegedRunner: { FakeCommandRunner() },
            makeApplicationsManager: { appsManager },
            makeFileReviewScanner: { fileReviewScanner },
            makeStorageMapScanner: { storageMapScanner },
            makePrivacyScanner: { FakePrivacyScanner() },
            makeTelemetry: { telemetry },
            cloudFiles: cloud,
            fileSystem: fileSystem,
            appQuitter: appQuitter,
            settings: settings,
            permissions: permissions,
            languages: languages,
            relauncher: relauncher,
            trashWatcher: trashWatcher
        )

        return Harness(
            dependencies: deps,
            junkGate: junkGate,
            persistenceScanner: persistenceScanner,
            persistenceGate: persistenceGate,
            performanceGate: performanceGate,
            applicationsGate: applicationsGate,
            fileReviewGate: fileReviewGate,
            storageMapGate: storageMapGate,
            cloudFiles: cloud,
            settings: settings,
            telemetry: telemetry
        )
    }

    // MARK: - Synthetic Domain Datasets

    static let junkItems: [JunkItem] = [
        JunkItem(
            url: root.appendingPathComponent("Library/Caches/com.apple.Safari"),
            sizeBytes: 1_420_000_000,
            category: .userCache,
            isSafeToAutoSelect: true,
            itemCount: 842
        ),
        JunkItem(
            url: root.appendingPathComponent("Library/Caches/com.apple.coresymbolicationd"),
            sizeBytes: 1_860_000_000,
            category: .systemCache,
            isSafeToAutoSelect: true,
            itemCount: 24
        ),
        JunkItem(
            url: root.appendingPathComponent("Library/Logs/DiagnosticReports"),
            sizeBytes: 340_000_000,
            category: .userLogs,
            isSafeToAutoSelect: true,
            itemCount: 118
        ),
        JunkItem(
            url: root.appendingPathComponent("Library/Developer/Xcode/DerivedData"),
            sizeBytes: 4_850_000_000,
            category: .xcodeDerivedData,
            isSafeToAutoSelect: true,
            itemCount: 19,
            customTitle: "Xcode DerivedData"
        ),
        JunkItem(
            url: root.appendingPathComponent(".cache/huggingface/hub"),
            sizeBytes: 6_240_000_000,
            category: .aiFiles,
            isSafeToAutoSelect: false,
            itemCount: 6,
            customTitle: "Local LLM Cache"
        ),
        JunkItem(
            url: root.appendingPathComponent("Applications/UniversalApp.app"),
            sizeBytes: 790_000_000,
            category: .universalBinaries,
            isSafeToAutoSelect: false,
            itemCount: 5
        ),
        JunkItem(
            url: root.appendingPathComponent(".Trash"),
            sizeBytes: 2_380_000_000,
            category: .trashFolders,
            isSafeToAutoSelect: false,
            itemCount: 44
        ),
    ]

    static let allowedPrivacyAppPaths: Set<String> = [
        "/System/Applications/FaceTime.app",
        "/System/Applications/Photo Booth.app",
        "/System/Applications/VoiceMemos.app",
    ]

    static let protectionSnapshot = ProtectionAuditSnapshot(
        chromeCookiesCount: 184,
        chromeHistoryCount: 420,
        chromeAutofillCount: 19,
        chromeDownloadsCount: 36,
        recentServersCount: 3,
        recentAppsCount: 12,
        recentDocsCount: 18,
        safariHistoryCount: 310,
        openWifiCount: 2,
        secureWifiCount: 14,
        cameraAppPaths: ["/System/Applications/FaceTime.app", "/System/Applications/Photo Booth.app"],
        microphoneAppPaths: ["/System/Applications/FaceTime.app", "/System/Applications/VoiceMemos.app"],
        cameraAllowedAppPaths: ["/System/Applications/FaceTime.app", "/System/Applications/Photo Booth.app"],
        microphoneAllowedAppPaths: ["/System/Applications/FaceTime.app", "/System/Applications/VoiceMemos.app"]
    )

    static let benignPersistenceItems: [PersistenceItem] = [
        PersistenceItem(
            name: "com.example.harbor.vmnetd",
            location: .systemLaunchDaemon,
            executablePath: "/Library/PrivilegedHelperTools/com.example.harbor.vmnetd",
            isSuspicious: false,
            reason: "Verified Developer ID signature"
        ),
        PersistenceItem(
            name: "com.example.quicklaunch.agent",
            location: .userLaunchAgent,
            executablePath: "/Applications/Quicklaunch.app/Contents/MacOS/Quicklaunch",
            isSuspicious: false,
            reason: "Verified Developer ID signature"
        ),
    ]

    static let performanceSummary: PerformanceAuditSummary = {
        let tasks = [
            MaintenanceTaskItem(
                kind: .flushDNS,
                description: "Reset local DNS resolver cache.",
                isSelected: true
            ),
            MaintenanceTaskItem(
                kind: .rebuildSpotlight,
                description: "Rebuild Spotlight metadata index on the Data volume.",
                isSelected: true
            ),
            MaintenanceTaskItem(
                kind: .vacuumMailDatabase,
                description: "Compact Apple Mail SQLite envelope index.",
                isSelected: true
            ),
        ]
        let startup = [
            StartupItem(
                name: "Mail",
                path: root.appendingPathComponent("LaunchAgents/com.apple.mail.plist"),
                iconPath: "/System/Applications/Mail.app",
                kind: .loginItem,
                isSelectedForRemoval: false
            ),
            StartupItem(
                name: "Calendar",
                path: root.appendingPathComponent("LaunchAgents/com.apple.calendar.plist"),
                iconPath: "/System/Applications/Calendar.app",
                kind: .loginItem,
                isSelectedForRemoval: false
            ),
            StartupItem(
                name: "Notes",
                path: root.appendingPathComponent("LaunchAgents/com.apple.notes.plist"),
                iconPath: "/System/Applications/Notes.app",
                kind: .loginItem,
                isSelectedForRemoval: false
            ),
            StartupItem(
                name: "com.example.harbor.helper",
                path: root.appendingPathComponent("LaunchAgents/com.example.harbor.helper.plist"),
                iconPath: harbor.url.path,
                kind: .backgroundAgent,
                isSelectedForRemoval: false,
                launchdLabel: "com.example.harbor.helper",
                isEnabled: true,
                ownership: .developer("Harbor Systems")
            ),
            StartupItem(
                name: "com.example.sketchpad.agent",
                path: root.appendingPathComponent("LaunchAgents/com.example.sketchpad.agent.plist"),
                iconPath: sketchpad.url.path,
                kind: .backgroundAgent,
                isSelectedForRemoval: false,
                launchdLabel: "com.example.sketchpad.agent",
                isEnabled: true,
                ownership: .developer("Sketchpad Studio")
            ),
        ]
        let plugins = [
            PluginItem(
                url: root.appendingPathComponent("Library/QuickLook/MarkdownQuickLook.qlgenerator"),
                name: "MarkdownQuickLook.qlgenerator",
                kind: .quickLook,
                sizeBytes: 14_800_000,
                isSystemWide: false
            ),
            PluginItem(
                url: root.appendingPathComponent("Library/Audio/Plug-Ins/Components/StudioEQ.component"),
                name: "StudioEQ.component",
                kind: .audioPlugin,
                sizeBytes: 48_200_000,
                isSystemWide: false
            ),
        ]
        return PerformanceAuditSummary(
            availableTasks: [.flushDNS, .rebuildSpotlight, .vacuumMailDatabase],
            tasks: tasks,
            startupItems: startup,
            plugins: plugins
        )
    }()

    static let installedApps: [InstalledAppInfo] = [
        InstalledAppInfo(
            bundleURL: inkwell.url,
            bundleIdentifier: inkwell.bundleID,
            displayName: inkwell.name,
            version: "3.16.2",
            vendor: "Inkwell Labs",
            totalSizeBytes: 684_000_000,
            serviceFiles: [
                root.appendingPathComponent("Library/Application Support/Inkwell Mail"),
                root.appendingPathComponent("Library/Caches/com.example.inkwell"),
                root.appendingPathComponent("Library/Preferences/com.example.inkwell.plist"),
            ],
            hasUpdateAvailable: true,
            isAppStore: false,
            lastUsedDate: Date(timeIntervalSince1970: 1_795_000_000),
            updateNewVersion: "3.18.0",
            updateSizeBytes: 94_000_000
        ),
        InstalledAppInfo(
            bundleURL: lumen.url,
            bundleIdentifier: lumen.bundleID,
            displayName: lumen.name,
            version: "3.6.1",
            vendor: "Lumen Studio",
            totalSizeBytes: 1_420_000_000,
            serviceFiles: [
                root.appendingPathComponent("Library/Application Support/Lumen Photo"),
                root.appendingPathComponent("Library/Containers/com.example.lumen"),
            ],
            hasUpdateAvailable: true,
            isAppStore: true,
            lastUsedDate: Date(timeIntervalSince1970: 1_794_800_000),
            updateNewVersion: "3.7.0",
            updateSizeBytes: 180_000_000
        ),
        InstalledAppInfo(
            bundleURL: tidewave.url,
            bundleIdentifier: tidewave.bundleID,
            displayName: tidewave.name,
            version: "1.2.48",
            vendor: "Tidewave Audio",
            totalSizeBytes: 912_000_000,
            serviceFiles: [
                root.appendingPathComponent("Library/Caches/com.example.tidewave"),
                root.appendingPathComponent("Library/Application Support/Tidewave"),
            ],
            hasUpdateAvailable: true,
            isAppStore: false,
            lastUsedDate: Date(timeIntervalSince1970: 1_795_400_000),
            updateNewVersion: "1.2.52",
            updateSizeBytes: 68_000_000
        ),
        InstalledAppInfo(
            bundleURL: shellcraft.url,
            bundleIdentifier: shellcraft.bundleID,
            displayName: shellcraft.name,
            version: "0.2026.10",
            vendor: "Shellcraft",
            totalSizeBytes: 540_000_000,
            serviceFiles: [root.appendingPathComponent("Library/Application Support/com.example.shellcraft")],
            hasUpdateAvailable: true,
            isAppStore: false,
            lastUsedDate: Date(timeIntervalSince1970: 1_770_000_000),
            updateNewVersion: "0.2026.11",
            updateSizeBytes: 52_000_000
        ),
        InstalledAppInfo(
            bundleURL: pagewise.url,
            bundleIdentifier: pagewise.bundleID,
            displayName: pagewise.name,
            version: "4.2.0",
            vendor: "Pagewise",
            totalSizeBytes: 780_000_000,
            serviceFiles: [root.appendingPathComponent("Library/Application Support/Pagewise")],
            hasUpdateAvailable: false,
            isAppStore: false,
            lastUsedDate: Date(timeIntervalSince1970: 1_760_000_000)
        ),
    ]

    static let leftoverGroups: [LeftoverGroup] = [
        LeftoverGroup(
            expectedBundleID: "org.example.polymesh",
            serviceFiles: [
                root.appendingPathComponent("Library/Application Support/Polymesh"),
                root.appendingPathComponent("Library/Caches/org.example.polymesh"),
            ],
            totalSizeBytes: 640_000_000,
            displayName: "Polymesh"
        ),
        LeftoverGroup(
            expectedBundleID: "com.example.courier",
            serviceFiles: [root.appendingPathComponent("Library/Application Support/Courier API")],
            totalSizeBytes: 310_000_000,
            displayName: "Courier API"
        ),
    ]

    static let installerGroups: [LeftoverGroup] = [
        LeftoverGroup(
            expectedBundleID: "Harbor-4.36-arm64.dmg",
            serviceFiles: [root.appendingPathComponent("Downloads/Harbor-4.36-arm64.dmg")],
            totalSizeBytes: 720_000_000,
            displayName: "Harbor-4.36-arm64.dmg"
        ),
        LeftoverGroup(
            expectedBundleID: "Sketchpad-Universal.dmg",
            serviceFiles: [root.appendingPathComponent("Downloads/Sketchpad-Universal.dmg")],
            totalSizeBytes: 245_000_000,
            displayName: "Sketchpad-Universal.dmg"
        ),
    ]

    static let fileReviewResult: FileReviewScanResult = {
        let oldDate = Date(timeIntervalSince1970: 1_755_000_000)
        let large1 = FileReviewItem(
            name: "Keynote_Master_ProRes_4K.mov",
            url: root.appendingPathComponent("Movies/Keynote_Master_ProRes_4K.mov"),
            breadcrumbPath: "Movies › Studio",
            sizeBytes: 8_420_000_000,
            category: .largeUnopened,
            kindFilter: .other,
            sizeFilter: .huge,
            lastAccessDate: oldDate,
            iconType: .video
        )
        let large2 = FileReviewItem(
            name: "macOS_26_SDK_Archive.zip",
            url: root.appendingPathComponent("Documents/macOS_26_SDK_Archive.zip"),
            breadcrumbPath: "Documents › Archives",
            sizeBytes: 3_180_000_000,
            category: .largeUnopened,
            kindFilter: .archives,
            sizeFilter: .huge,
            lastAccessDate: oldDate,
            iconType: .zip
        )
        let dupA = FileReviewItem(
            name: "Design_System_v4.zip",
            url: root.appendingPathComponent("Downloads/Design_System_v4.zip"),
            breadcrumbPath: "Downloads",
            sizeBytes: 960_000_000,
            category: .duplicates,
            kindFilter: .archives,
            sizeFilter: .average,
            lastAccessDate: oldDate,
            iconType: .zip
        )
        let dupB = FileReviewItem(
            name: "Design_System_v4 copy.zip",
            url: root.appendingPathComponent("Desktop/Design_System_v4 copy.zip"),
            breadcrumbPath: "Desktop",
            sizeBytes: 960_000_000,
            category: .duplicates,
            kindFilter: .archives,
            sizeFilter: .average,
            lastAccessDate: oldDate,
            iconType: .zip
        )
        let simA = FileReviewItem(
            name: "IMG_4821_Burst.HEIC",
            url: root.appendingPathComponent("Pictures/IMG_4821_Burst.HEIC"),
            breadcrumbPath: "Pictures › Studio",
            sizeBytes: 24_000_000,
            category: .lookalikePhotos,
            kindFilter: .other,
            sizeFilter: .small,
            lastAccessDate: oldDate,
            iconType: .image
        )
        let simB = FileReviewItem(
            name: "IMG_4822_Burst.HEIC",
            url: root.appendingPathComponent("Pictures/IMG_4822_Burst.HEIC"),
            breadcrumbPath: "Pictures › Studio",
            sizeBytes: 23_500_000,
            category: .lookalikePhotos,
            kindFilter: .other,
            sizeFilter: .small,
            lastAccessDate: oldDate,
            iconType: .image
        )
        let dl = FileReviewItem(
            name: "AndroidStudio-2026.2-mac_arm.dmg",
            url: root.appendingPathComponent("Downloads/AndroidStudio-2026.2-mac_arm.dmg"),
            breadcrumbPath: "Downloads",
            sizeBytes: 1_280_000_000,
            category: .downloads,
            kindFilter: .archives,
            sizeFilter: .huge,
            lastAccessDate: oldDate,
            iconType: .dmg,
            sourceProfile: "Default"
        )
        return FileReviewScanResult(
            largeUnopenedItems: [large1, large2],
            duplicateGroups: [
                DuplicateGroup(
                    title: "Design_System_v4.zip",
                    totalSizeBytes: 1_920_000_000,
                    badgeCount: 2,
                    iconType: .zip,
                    copies: [dupA, dupB]
                )
            ],
            lookalikePhotoGroups: [
                LookalikePhotoGroup(
                    title: "Studio Burst Shots",
                    dateLabel: "Oct 2026",
                    totalSizeBytes: 47_500_000,
                    photos: [simA, simB]
                )
            ],
            downloadItems: [dl]
        )
    }()

    static let storageMapRoot: StorageMapNode = {
        let specs: [(String, Int64, Int)] = [
            ("Users", 284_000_000_000, 64_200),
            ("Applications", 118_000_000_000, 82),
            ("Developer", 86_000_000_000, 31_400),
            ("Library", 62_000_000_000, 24_800),
            ("System", 34_000_000_000, 12_500),
            ("Movies", 28_000_000_000, 46),
            ("Downloads", 19_000_000_000, 138),
            ("Pictures", 8_400_000_000, 2_140),
            ("Music", 3_200_000_000, 490),
        ]
        // The disk's own folders sit at /, as the live scanner reports them, so they show the info badge and stay out
        // of Select All the way the real app shows them; the header draws the disk icon for /.
        let systemFolders: Set<String> = ["Users", "Applications", "Library", "System"]
        var children = specs.map { name, bytes, count in
            StorageMapNode(
                url: systemFolders.contains(name)
                    ? URL(fileURLWithPath: "/\(name)", isDirectory: true) : root.appendingPathComponent(name),
                name: name,
                isDirectory: true,
                sizeBytes: bytes,
                itemCount: count
            )
        }
        children.append(
            StorageMapNode(
                url: root.appendingPathComponent("Smaller items"),
                name: "Smaller items",
                isDirectory: true,
                sizeBytes: 420_000_000,
                itemCount: 48,
                isSmallerCluster: true
            )
        )
        return StorageMapNode(
            url: URL(fileURLWithPath: "/", isDirectory: true),
            name: "Macintosh HD",
            isDirectory: true,
            sizeBytes: 643_020_000_000,
            itemCount: 135_844,
            children: children
        )
    }()

    static let cloudEntries: [CloudFileEntry] = [
        CloudFileEntry(
            name: "Product_Keynote_2026_Master.mov",
            path: "~/Library/Mobile Documents/com~apple~CloudDocs/Keynotes/Product_Keynote_2026_Master.mov",
            provider: "iCloud Drive",
            sizeBytes: 4_820_000_000
        ),
        CloudFileEntry(
            name: "Design_Assets_Bundle_v8.zip",
            path: "~/Library/CloudStorage/GoogleDrive-studio/Shared/Design_Assets_Bundle_v8.zip",
            provider: "Google Drive",
            sizeBytes: 2_640_000_000
        ),
        CloudFileEntry(
            name: "Cinema4D_Optical_Renders.tar",
            path: "~/Library/CloudStorage/Dropbox/Renders/Cinema4D_Optical_Renders.tar",
            provider: "Dropbox",
            sizeBytes: 1_540_000_000
        ),
        CloudFileEntry(
            name: "Quarterly_Training_Dataset.parquet",
            path: "~/Library/CloudStorage/OneDrive/Datasets/Quarterly_Training_Dataset.parquet",
            provider: "OneDrive",
            sizeBytes: 890_000_000
        ),
    ]

    static func telemetrySample(cpu: Double, downKBps: Double = 18_432, upKBps: Double = 3_280) -> SystemTelemetry {
        let consumers = [
            TelemetryProcessConsumer(
                id: 900_101,
                name: "Safari",
                bundlePath: "/Applications/Safari.app",
                memoryMB: 1_840,
                cpuPercent: max(6.0, cpu * 0.42)
            ),
            TelemetryProcessConsumer(
                id: 900_102,
                name: "Mail",
                bundlePath: "/System/Applications/Mail.app",
                memoryMB: 620,
                cpuPercent: max(3.0, cpu * 0.24)
            ),
            TelemetryProcessConsumer(
                id: 900_103,
                name: "Photos",
                bundlePath: "/System/Applications/Photos.app",
                memoryMB: 980,
                cpuPercent: max(2.0, cpu * 0.16)
            ),
        ]
        return SystemTelemetry(
            cpuUsagePercent: cpu,
            memoryUsedBytes: 14 * gibibyte,
            memoryTotalBytes: 24 * gibibyte,
            diskFreeBytes: 358_000_000_000,
            diskTotalBytes: 1_000_000_000_000,
            batteryLevelPercent: 88,
            isCharging: true,
            downloadSpeedKBps: downKBps,
            uploadSpeedKBps: upKBps,
            cpuSystemPercent: cpu * 0.32,
            cpuUserPercent: cpu * 0.68,
            memoryActiveBytes: 8 * gibibyte,
            memoryWiredBytes: 4 * gibibyte,
            memoryCompressedBytes: 2 * gibibyte,
            swapUsedBytes: 0,
            memoryPressure: .normal,
            isPluggedIn: true,
            batteryCycleCount: 74,
            batteryHealthPercent: 99,
            batteryTemperatureCelsius: 32,
            totalDownloadedBytes: 14_800_000_000,
            totalUploadedBytes: 2_600_000_000,
            uptimeSeconds: 4 * 86_400 + 6 * 3_600,
            deviceModelName: "MacBook Pro",
            topMemoryConsumers: consumers,
            topCPUConsumers: consumers
        )
    }

    static let primaryTelemetrySample = telemetrySample(cpu: 28.4)

    static let cpuSparklineHistory: [SystemTelemetry] = [
        21.0, 26.0, 24.0, 35.0, 44.0, 38.0, 29.0, 33.0, 48.0, 41.0, 31.0,
    ].map { telemetrySample(cpu: $0) }
}
