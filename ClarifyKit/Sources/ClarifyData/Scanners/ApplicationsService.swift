import AppKit
import ClarifyDomain
import CoreServices
import Foundation

/// Engine for Clarify Applications component: Uninstaller, Updater, Orphan Leftovers & Unused Disk Images
public actor ApplicationsService {
    /// The folders the service reads: the user's home, and this Mac's applications, system applications and library
    /// folders.
    struct Roots: Sendable {
        let home: URL
        let applications: URL
        let systemApplications: URL
        let library: URL
        var sharedLibrary: URL? = nil
        var userCache: URL? = nil
        var userTemp: URL? = nil
        var commandLineFolders: [URL] = []
        var receipts: URL? = nil
        /// The folder a receipt's paths start from: `/` on this Mac, a temporary folder in the tests.
        var systemRoot: URL? = nil

        /// This Mac's folders, read as a service is made.
        static var live: Roots {
            Roots(
                home: FileManager.default.homeDirectoryForCurrentUser,
                applications: URL(fileURLWithPath: "/Applications"),
                systemApplications: URL(fileURLWithPath: "/System/Applications"),
                library: URL(fileURLWithPath: "/Library"),
                sharedLibrary: URL(fileURLWithPath: "/Users/Shared/Library"),
                userCache: darwinFolder(_CS_DARWIN_USER_CACHE_DIR),
                userTemp: darwinFolder(_CS_DARWIN_USER_TEMP_DIR),
                commandLineFolders: [URL(fileURLWithPath: "/usr/local/bin")],
                receipts: URL(fileURLWithPath: "/private/var/db/receipts"))
        }

        private static func darwinFolder(_ name: Int32) -> URL? {
            let length = confstr(name, nil, 0)
            guard length > 0 else { return nil }
            var buffer = [CChar](repeating: 0, count: length)
            guard confstr(name, &buffer, length) > 0 else { return nil }
            let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    let roots: Roots
    /// Fetches an update feed or an App Store lookup.
    let fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    /// Clarify's own bundle id: Clarify never looks for an update of itself.
    let selfBundleID: String?
    /// The disk images and installer packages Spotlight finds in a folder.
    let spotlight: @Sendable (URL) async -> [URL]
    /// When Spotlight says an app was last opened, or nil when it has no such date.
    let lastUsed: @Sendable (URL) -> Date?
    /// The app bundles Spotlight knows on this Mac, wherever they are, or nil when Spotlight could not list them.
    let installedApps: @Sendable () async -> [URL]?
    /// The bundle ids of the apps that run now.
    let runningBundleIDs: @Sendable () async -> [String]
    /// Queries `/usr/sbin/pkgutil` for installer package ownership; replaced in tests so unit tests never run pkgutil.
    let pkgutil: @Sendable ([String]) async -> [String]?
    let macEnvironment: MacUpdateEnvironment
    let ignoreList: @Sendable () -> IgnoreList
    let trashMover: TrashMover
    let helperClient: PrivilegedHelperClient
    let administrator: AdministratorShell
    let stagingDirectory: URL
    let additionalPrivilegedPrefixes: [String]
    /// Lists and measures a folder's items for Expert Mode.
    let folderItems: @Sendable (URL) -> [FolderItem]
    /// The copies of an app LaunchServices knows by its bundle id, wherever they are.
    let otherCopies: @Sendable (String) -> [URL]

    public init() {
        self.init(
            roots: .live, fetch: { request in try await ApplicationsService.boundedFetch(request) },
            selfBundleID: Bundle.main.bundleIdentifier,
            spotlight: { root in await ApplicationsService.querySpotlightInstallers(in: root) },
            lastUsed: ApplicationsService.spotlightLastUsedDate,
            installedApps: { await ApplicationsService.querySpotlightApplications() },
            runningBundleIDs: { await ApplicationsService.liveRunningBundleIDs() },
            pkgutil: { await InstallerReceipts.pkgutil($0) },
            macEnvironment: AppBundleInspector.currentMacEnvironment(),
            ignoreList: { IgnoreList(SettingsStore.loadIgnoredPaths()) },
            trashMover: .live,
            helperClient: PrivilegedHelperClient(),
            administrator: .live,
            stagingDirectory: URL(fileURLWithPath: "/private/var/tmp"),
            otherCopies: { NSWorkspace.shared.urlsForApplications(withBundleIdentifier: $0) })
    }

    /// A service that reads `roots`, fetches through `fetch`, asks `spotlight` for installers, `lastUsed` for when
    /// each app was last opened, `installedApps` for the apps on this Mac and `runningBundleIDs` for those that run,
    /// and trashes through `trashMover`, for the tests.
    init(
        roots: Roots, fetch: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse),
        selfBundleID: String?, spotlight: @escaping @Sendable (URL) async -> [URL],
        lastUsed: @escaping @Sendable (URL) -> Date?, installedApps: @escaping @Sendable () async -> [URL]?,
        runningBundleIDs: @escaping @Sendable () async -> [String],
        pkgutil: @escaping @Sendable ([String]) async -> [String]? = { _ in [] },
        macEnvironment: MacUpdateEnvironment = MacUpdateEnvironment(systemVersion: "26.0", isAppleSilicon: true),
        ignoreList: @escaping @Sendable () -> IgnoreList = { IgnoreList([:]) },
        trashMover: TrashMover,
        helperClient: PrivilegedHelperClient = .unavailable,
        administrator: AdministratorShell = .unavailable,
        stagingDirectory: URL = URL(fileURLWithPath: "/private/var/tmp"),
        additionalPrivilegedPrefixes: [String] = [],
        folderItems: @escaping @Sendable (URL) -> [FolderItem] = { DirectoryMetrics.folderItems(in: $0) },
        otherCopies: @escaping @Sendable (String) -> [URL] = { _ in [] }
    ) {
        self.roots = roots
        self.fetch = fetch
        self.selfBundleID = selfBundleID
        self.spotlight = spotlight
        self.lastUsed = lastUsed
        self.installedApps = installedApps
        self.runningBundleIDs = runningBundleIDs
        self.pkgutil = pkgutil
        self.macEnvironment = macEnvironment
        self.ignoreList = ignoreList
        self.trashMover = trashMover
        self.helperClient = helperClient
        self.administrator = administrator
        self.stagingDirectory = stagingDirectory
        self.additionalPrivilegedPrefixes = additionalPrivilegedPrefixes
        self.folderItems = folderItems
        self.otherCopies = otherCopies
    }

    public func scanInstalledApplications(
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async -> [InstalledAppInfo] {
        await scanInstalledApplications(onProgress: onProgress, checkingUpdates: true)
    }

    /// The installed apps; with `checkingUpdates` false no update is checked, so the scan reaches no network.
    public func scanInstalledApplications(
        onProgress: (@Sendable (Double) -> Void)? = nil, checkingUpdates: Bool = true
    ) async -> [InstalledAppInfo] {
        onProgress?(0.15)
        let candidateAppURLs = listedApplications()
        var scanned: [ScannedApp] = []
        let searchRoots = self.searchRoots
        let cachedReceipts = roots.receipts.map(InstallerReceipts.receipts(in:)) ?? []
        let around = installedApplications(around: candidateAppURLs)

        for url in candidateAppURLs {
            if Task.isCancelled { break }
            guard let entry = around.first(where: { $0.url == url }) else { continue }
            let info = entry.info
            let bundleID = entry.bundleID
            let name = entry.name
            let bundleName = entry.bundleName
            let version = (info["CFBundleShortVersionString"] as? String) ?? "1.0"
            let vendor = classifyVendor(bundleID: bundleID, bundleURL: url)
            let executableName = info["CFBundleExecutable"] as? String
            let architectures =
                executableName.flatMap { exec -> Set<CPUArchitecture>? in
                    guard !exec.contains("/") else { return nil }
                    return AppBundleInspector.architectures(
                        ofExecutableAt: url.appendingPathComponent("Contents/MacOS/\(exec)"))
                } ?? []
            let isRestricted = AppBundleInspector.isSystemRestricted(url)

            let neighbours = neighbourhood(of: entry, among: around)
            let detailedFiles = await discoverDetailedServiceFiles(
                for: url, bundleID: bundleID, displayName: name, bundleName: bundleName, others: neighbours.others,
                otherAppNames: neighbours.names, otherIdentifiers: neighbours.identifiers,
                hasOtherCopy: neighbours.hasOtherCopy, cachedReceipts: cachedReceipts, searchRoots: searchRoots)
            let defaultSelectedURLs =
                detailedFiles
                .filter { $0.kind != .bundle && $0.selectedByDefault && !$0.isShared }
                .map(\.url)
            let fileSizes = Dictionary(
                detailedFiles.map { ($0.url, $0.size) },
                uniquingKeysWith: { first, _ in first }
            )
            let bundleBytes = fileSizes[url] ?? calculateItemSize(url: url)
            let selectedBytes = defaultSelectedURLs.reduce(bundleBytes) { $0 + (fileSizes[$1] ?? 0) }
            let hasMASReceipt = FileManager.default.fileExists(
                atPath: url.appendingPathComponent("Contents/_MASReceipt/receipt").path
            )

            scanned.append(
                ScannedApp(
                    url: url, bundleID: bundleID, bundleName: bundleName, name: name, version: version, vendor: vendor,
                    architectures: architectures, isSystemRestricted: isRestricted,
                    serviceFiles: defaultSelectedURLs, detailedServiceFiles: detailedFiles,
                    totalSizeBytes: selectedBytes, fileSizes: fileSizes, hasMASReceipt: hasMASReceipt,
                    lastUsed: lastUsed(url), feedURL: info["SUFeedURL"] as? String,
                    localBuild: (info["CFBundleVersion"] as? String) ?? ""))
        }
        // A cancelled scan asks for no update; the screen that cancelled it drops what it returns.
        guard !Task.isCancelled else { return [] }
        let updates =
            checkingUpdates
            ? await checkUpdates(of: scanned) : [AppUpdateMetadata](repeating: .noUpdate, count: scanned.count)
        let apps = zip(scanned, updates).map { app, updateMeta in
            InstalledAppInfo(
                bundleURL: app.url,
                bundleIdentifier: app.bundleID,
                displayName: app.name,
                version: app.version,
                vendor: app.vendor,
                totalSizeBytes: app.totalSizeBytes,
                serviceFiles: app.serviceFiles,
                hasUpdateAvailable: updateMeta.hasUpdate,
                updateCheckFailed: updateMeta.checkFailed,
                isAppStore: app.hasMASReceipt,
                lastUsedDate: app.lastUsed,
                updateNewVersion: updateMeta.newVersion,
                updateReleaseDate: updateMeta.releaseDate,
                updateSizeBytes: updateMeta.sizeBytes,
                updateReleaseNotes: updateMeta.releaseNotes,
                fileSizes: app.fileSizes,
                bundleName: app.bundleName,
                architectures: app.architectures,
                isSystemRestricted: app.isSystemRestricted,
                detailedServiceFiles: app.detailedServiceFiles
            )
        }
        onProgress?(1.0)
        return apps.sorted { $0.totalSizeBytes > $1.totalSizeBytes }
    }

    /// The folders the service file search looks in.
    private var searchRoots: ServiceFileSearch.SearchRoots {
        ServiceFileSearch.SearchRoots(
            userLibrary: roots.home.appendingPathComponent("Library", isDirectory: true),
            systemLibrary: roots.library,
            sharedLibrary: roots.sharedLibrary,
            userCache: roots.userCache,
            userTemp: roots.userTemp,
            commandLineFolders: roots.commandLineFolders,
            receipts: roots.receipts)
    }

    /// The apps the Uninstaller lists: the apps at the top of `/Applications` and `~/Applications` (Safari's link
    /// included), and the helper apps in `/Library/Application Support`.
    private func listedApplications() -> [URL] {
        var candidateAppURLs: [URL] = []
        var seenPaths: Set<String> = []
        for dir in [roots.applications, roots.home.appendingPathComponent("Applications")] {
            guard
                let contents = try? FileManager.default.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])
            else { continue }
            for url in contents where url.pathExtension == "app" {
                if url.lastPathComponent.hasPrefix(".") { continue }
                let isSymlink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                if isSymlink && url.lastPathComponent != "Safari.app" {
                    continue
                }
                if seenPaths.insert(url.path).inserted {
                    candidateAppURLs.append(url)
                }
            }
        }

        // Ensure Safari.app in /Applications is included if present
        let safariURL = roots.applications.appendingPathComponent("Safari.app")
        if FileManager.default.fileExists(atPath: safariURL.path), seenPaths.insert(safariURL.path).inserted {
            candidateAppURLs.append(safariURL)
        }

        // Also discover top-level helper/utility .app bundles in /Library/Application Support (excluding Script Editor
        // templates)
        let appSupportRoot = roots.library.appendingPathComponent("Application Support")
        if let enumerator = FileManager.default.enumerator(
            at: appSupportRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) {
            while let url = enumerator.nextObject() as? URL {
                if url.path.contains("/Script Editor/Templates") {
                    enumerator.skipDescendants()
                    continue
                }
                if url.pathExtension == "app" {
                    if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                        seenPaths.insert(url.path).inserted
                    {
                        candidateAppURLs.append(url)
                    }
                    enumerator.skipDescendants()
                }
            }
        }
        return candidateAppURLs
    }

    /// An installed app as the scan reads it once: its Info.plist, bundle id and names.
    private struct InstalledBundle {
        let url: URL
        let key: String
        let info: [String: Any]
        let bundleID: String
        let name: String
        let bundleName: String?
        let otherNames: [String]
    }

    /// `listed` and every other app installed in the standard places: the apps one folder down in either applications
    /// folder too, as Purgr counted them. Another app's files are told apart from an app's own by these.
    private func installedApplications(around listed: [URL]) -> [InstalledBundle] {
        var seen = Set(listed.map(ServiceFileSearch.plainKey))
        let nearby = [roots.applications, roots.home.appendingPathComponent("Applications")]
            .flatMap { Self.apps(in: $0, depth: 2) }
            .filter { !Self.isInTrash($0) && seen.insert(ServiceFileSearch.plainKey($0)).inserted }
        return (listed + nearby).map(installedBundle(at:))
    }

    private func installedBundle(at url: URL) -> InstalledBundle {
        let info = AppBundleInspector.infoDictionary(of: url)
        let name = resolveLocalizedAppName(bundleURL: url, info: info)
        let bundleName = AppBundleInspector.bundleName(of: url, info: info)
        let bundleID =
            (info["CFBundleIdentifier"] as? String)
            ?? Bundle(url: url)?.bundleIdentifier
            ?? "com.local.\(url.deletingPathExtension().lastPathComponent.lowercased())"
        return InstalledBundle(
            url: url, key: ServiceFileSearch.plainKey(url), info: info, bundleID: bundleID, name: name,
            bundleName: bundleName,
            otherNames: ServiceFileSearch.otherAppNames(of: url, displayName: name, bundleName: bundleName))
    }

    /// What `entry`'s scan tells its files apart by: the other installed apps, their names and ids, and whether another
    /// copy under its id is installed, here or anywhere LaunchServices knows outside a Trash.
    private func neighbourhood(of entry: InstalledBundle, among installed: [InstalledBundle]) -> (
        others: [URL], names: [String], identifiers: [String], hasOtherCopy: Bool
    ) {
        let others = installed.filter { $0.key != entry.key }
        // A link to the app, as /Applications/Safari.app is, is the app itself, not another copy.
        func realPath(_ url: URL) -> String { RemovalGuard.realPath(of: url.path) ?? url.standardizedFileURL.path }
        let entryReal = realPath(entry.url)
        let sameID = { (id: String) in id.caseInsensitiveCompare(entry.bundleID) == .orderedSame }
        let copyHere = others.contains { sameID($0.bundleID) && realPath($0.url) != entryReal }
        let copyElsewhere = otherCopies(entry.bundleID).contains { url in
            !Self.isInTrash(url) && !AppBundleInspector.isNestedInBundle(url)
                && FileManager.default.fileExists(atPath: url.path) && realPath(url) != entryReal
        }
        return (others.map(\.url), others.flatMap(\.otherNames), others.map(\.bundleID), copyHere || copyElsewhere)
    }

    private func resolveLocalizedAppName(bundleURL: URL, info: [String: Any]) -> String {
        let resourcesURL = bundleURL.appendingPathComponent("Contents/Resources")
        for lproj in ["en.lproj", "Base.lproj", "en_US.lproj"] {
            let stringsURL = resourcesURL.appendingPathComponent(lproj).appendingPathComponent("InfoPlist.strings")
            if let data = try? Data(contentsOf: stringsURL),
                let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                    as? [String: Any]
            {
                if let displayName = Self.named(dict["CFBundleDisplayName"]) {
                    return displayName
                }
                if let bundleName = Self.named(dict["CFBundleName"]) {
                    return bundleName
                }
            }
        }
        // A name left empty or blank is no name: the bundle's file name stands in for it.
        return Self.named(info["CFBundleDisplayName"])
            ?? Self.named(info["CFBundleName"])
            ?? bundleURL.deletingPathExtension().lastPathComponent
    }

    /// `value` as a name, or nil when it is not text or is blank.
    static func named(_ value: Any?) -> String? {
        (value as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    private func classifyVendor(bundleID: String, bundleURL: URL) -> String {
        let low = bundleID.lowercased()
        let pathLow = bundleURL.lastPathComponent.lowercased()
        if low == "com.apple.dt.xcode" {
            return "Apple"
        }
        if low.hasPrefix("com.google.") || pathLow.contains("google") || pathLow.contains("chrome") {
            return "Google"
        }
        let parts = bundleID.split(separator: ".")
        return parts.count >= 2 ? String(parts[1]).capitalized : "Third-Party"
    }

    private struct AppUpdateMetadata: Sendable {
        let hasUpdate: Bool
        let newVersion: String?
        let sizeBytes: Int64?
        let releaseDate: Date?
        let releaseNotes: String?
        /// Whether the check failed, so the app's update is unknown rather than none.
        var checkFailed = false

        static let noUpdate = AppUpdateMetadata(
            hasUpdate: false, newVersion: nil, sizeBytes: nil, releaseDate: nil, releaseNotes: nil)
        static let checkFailed = AppUpdateMetadata(
            hasUpdate: false, newVersion: nil, sizeBytes: nil, releaseDate: nil, releaseNotes: nil, checkFailed: true)
    }

    /// How long an update check waits for its server. Feeds measured on the owner's Mac took up to 1.9 s on their own
    /// (2026-10-30), so the 2 s of before timed some out with six checks at once and a network filter in the way.
    static let updateCheckTimeout: TimeInterval = 10

    /// The most bytes an update feed or an App Store lookup may send.
    static let maximumFeedBytes = 5 * 1024 * 1024

    /// The session update checks go through: it keeps no cookie or cache, and gives a whole answer 20 seconds at most,
    /// so a server that trickles bytes cannot hold a scan (a request's own timeout only bounds the wait between bytes).
    static let feedSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 20
        return URLSession(configuration: configuration)
    }()

    /// Fetches `request` through `feedSession`, reading at most `maximumFeedBytes` of its body.
    @concurrent static func boundedFetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let (bytes, response) = try await feedSession.bytes(for: request)
        return (try await collect(bytes, limit: maximumFeedBytes), response)
    }

    /// The body `bytes` carry, or an error once it passes `limit` bytes.
    static func collect<Bytes: AsyncSequence>(_ bytes: Bytes, limit: Int) async throws -> Data
    where Bytes.Element == UInt8 {
        var data = Data()
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

    /// Whether Clarify fetches the feed at `url`: only over https from a named host, never a local file.
    static func isCheckableFeed(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && !(url.host ?? "").isEmpty
    }

    /// An app as the scan read it, before its update is checked.
    private struct ScannedApp: Sendable {
        let url: URL
        let bundleID: String
        let bundleName: String?
        let name: String
        let version: String
        let vendor: String
        let architectures: Set<CPUArchitecture>
        let isSystemRestricted: Bool
        let serviceFiles: [URL]
        let detailedServiceFiles: [ServiceFile]
        let totalSizeBytes: Int64
        /// The measured size of the bundle and of each own file, by URL.
        let fileSizes: [URL: Int64]
        let hasMASReceipt: Bool
        /// When Spotlight says it was last opened.
        let lastUsed: Date?
        /// The Sparkle feed its Info.plist names.
        let feedURL: String?
        /// Its CFBundleVersion, or an empty string.
        let localBuild: String
    }

    /// How many update checks wait on the network at once.
    private static let updateCheckWidth = 6

    /// Each app's update, in `apps`' order, whichever check ends first: up to `updateCheckWidth` checks run at once.
    private func checkUpdates(of apps: [ScannedApp]) async -> [AppUpdateMetadata] {
        let home = roots.home
        let selfBundleID = self.selfBundleID
        let fetch = self.fetch
        let environment = self.macEnvironment
        let currentIgnoreList = self.ignoreList()
        let check: @Sendable (Int) async -> (Int, AppUpdateMetadata) = { index in
            let app = apps[index]
            if currentIgnoreList.contains(app.url.standardized.path, category: IgnoreList.updaterCategory) {
                return (index, .noUpdate)
            }
            let update = await Self.detectUpdateAvailability(
                of: app, home: home, selfBundleID: selfBundleID, environment: environment, fetch: fetch)
            return (index, update)
        }
        var updates = [AppUpdateMetadata](repeating: .noUpdate, count: apps.count)
        await withTaskGroup(of: (Int, AppUpdateMetadata).self) { group in
            var next = 0
            while next < min(Self.updateCheckWidth, apps.count) {
                let index = next
                group.addTask { await check(index) }
                next += 1
            }
            while let (index, update) = await group.next() {
                updates[index] = update
                if next < apps.count {
                    let index = next
                    group.addTask { await check(index) }
                    next += 1
                }
            }
        }
        return updates
    }

    /// Whether an app has an update: the App Store's lookup for an app with a receipt, otherwise the Sparkle feed its
    /// Info.plist or its preferences name. Apple's apps and Clarify itself are never looked up, and no other app's data
    /// is read (ADR-CLARIFY-2026-10-29-005). A lookup or feed that does not answer, or answers with an error, leaves the
    /// app not checked rather than up to date (ADR-CLARIFY-2026-10-29-004). What the app's own updater skipped is not
    /// read: Clarify lists every newer release and keeps its own skips.
    private static func detectUpdateAvailability(
        of app: ScannedApp,
        home: URL,
        selfBundleID: String?,
        environment: MacUpdateEnvironment,
        fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    ) async -> AppUpdateMetadata {
        let bundleID = app.bundleID
        let localVersion = app.version
        let isAppStore = app.hasMASReceipt
        let lowID = bundleID.lowercased()
        if lowID.hasPrefix("com.apple.") || lowID == selfBundleID?.lowercased() {
            return .noUpdate
        }

        // 1. Mac App Store check via Apple iTunes lookup
        if isAppStore {
            if let lookupURL = URL(string: "https://itunes.apple.com/lookup?bundleId=\(bundleID)") {
                let req = URLRequest(url: lookupURL, timeoutInterval: updateCheckTimeout)
                guard let (data, resp) = try? await fetch(req),
                    let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode)
                else {
                    return .checkFailed
                }
                if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                    let results = json["results"] as? [[String: Any]],
                    let first = results.first,
                    let remoteVer = first["version"] as? String
                {
                    let cleanRemote = remoteVer.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                    let cleanLocal = localVersion.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                    if BundleVersionOrder.isNewer(cleanRemote, than: cleanLocal) {
                        let dateStr = first["currentVersionReleaseDate"] as? String
                        let releaseDate = dateStr.flatMap { ISO8601DateFormatter().date(from: $0) }
                        let sizeBytes = (first["fileSizeBytes"] as? String).flatMap { Int64($0) }
                        let releaseNotes = first["releaseNotes"] as? String
                        return AppUpdateMetadata(
                            hasUpdate: true,
                            newVersion: remoteVer,
                            sizeBytes: sizeBytes,
                            releaseDate: releaseDate,
                            releaseNotes: releaseNotes
                        )
                    }
                }
            }
            return .noUpdate
        }

        // 2. Sparkle feeds via hardened XMLParser (`Appcast` + `BundleVersionOrder`)
        let prefURL = home.appendingPathComponent("Library/Preferences/\(bundleID).plist")
        let prefs: [String: Any] =
            (try? Data(contentsOf: prefURL)).flatMap {
                try? PropertyListSerialization.propertyList(from: $0, options: [], format: nil) as? [String: Any]
            } ?? [:]

        if let feedStr = app.feedURL ?? (prefs["SUFeedURL"] as? String), let feedURL = URL(string: feedStr) {
            return await querySparkleFeed(
                url: feedURL, localBuild: app.localBuild, localShortVersion: localVersion,
                environment: environment, fetch: fetch)
        }

        return .noUpdate
    }

    private static func querySparkleFeed(
        url: URL,
        localBuild: String,
        localShortVersion: String,
        environment: MacUpdateEnvironment,
        fetch: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    ) async -> AppUpdateMetadata {
        // A feed Clarify does not fetch leaves the app not checked (ADR-CLARIFY-2026-10-29-004).
        guard isCheckableFeed(url) else { return .checkFailed }
        var request = URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: updateCheckTimeout)
        request.setValue("Sparkle/2.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await fetch(request),
            let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode)
        else {
            return .checkFailed
        }
        guard let parsedItems = try? Appcast.items(in: data, feedURL: url) else {
            return .checkFailed
        }
        guard
            let offer = Appcast.bestCompatibleOffer(
                from: parsedItems,
                localBuild: localBuild,
                localShortVersion: localShortVersion,
                environment: environment)
        else {
            return .noUpdate
        }
        return AppUpdateMetadata(
            hasUpdate: true,
            newVersion: offer.displayVersion,
            sizeBytes: offer.enclosureLength,
            releaseDate: nil,
            releaseNotes: nil
        )
    }

    /// Whether an item kept under `low`, a lowercased bundle id, belongs to an installed app: it is an id of
    /// `installed`, or starts with one followed by a dot or a dash, or it is a vendor of `vendorPrefixes`, or starts with
    /// one followed by a dot. No part of an id, no id an item's name ends in and no word makes an item an installed
    /// app's (ADR-CLARIFY-2026-10-30-008).
    static func matchesInstalled(_ low: String, installed: Set<String>, vendorPrefixes: Set<String>) -> Bool {
        if installed.contains(low) || vendorPrefixes.contains(low) {
            return true
        }
        for index in low.indices where index > low.startIndex && (low[index] == "." || low[index] == "-") {
            let head = String(low[..<index])
            if installed.contains(head) || (low[index] == "." && vendorPrefixes.contains(head)) {
                return true
            }
        }
        return false
    }

    /// The folders inside an app that hold bundles of their own: extensions, XPC services, login items and helpers.
    static let nestedBundleFolders = [
        "Contents/PlugIns", "Contents/Extensions", "Contents/XPCServices", "Contents/Library/LoginItems",
        "Contents/Library/SystemExtensions", "Contents/Helpers", "Contents/Frameworks",
    ]

    /// The kinds of bundle those folders hold that carry a bundle id of their own.
    static let nestedBundleExtensions: Set<String> = ["app", "appex", "xpc", "systemextension"]

    /// The bundle id the Info.plist of the bundle at `url` gives: in `Contents` for a Mac's bundle, in the bundle an
    /// iPhone or iPad app wraps, or at the top of the bundle.
    static func bundleID(ofBundleAt url: URL) -> String? {
        for path in ["Contents/Info.plist", "WrappedBundle/Info.plist", "Info.plist"] {
            if let data = try? Data(contentsOf: url.appendingPathComponent(path)),
                let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                let id = info["CFBundleIdentifier"] as? String
            {
                return id
            }
        }
        return nil
    }

    /// The bundle ids of the app at `url` and of the bundles one level inside its `nestedBundleFolders`.
    static func bundleIDs(ofAppAndItsBundles url: URL) -> [String] {
        let nested = nestedBundleFolders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(
                at: url.appendingPathComponent(folder), includingPropertiesForKeys: nil)) ?? [])
                .filter { nestedBundleExtensions.contains($0.pathExtension.lowercased()) }
        }
        return ([url] + nested).compactMap(bundleID(ofBundleAt:))
    }

    /// The app bundles in `folder` and in its folders down to `depth` levels, never inside a bundle or a hidden folder.
    static func apps(in folder: URL, depth: Int) -> [URL] {
        guard
            let walk = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }
        var apps: [URL] = []
        while let url = walk.nextObject() as? URL {
            if url.pathExtension.lowercased() == "app" {
                apps.append(url)
            } else if walk.level >= depth {
                walk.skipDescendants()
            }
        }
        return apps
    }

    /// The bundle ids of the apps installed in `folders` and their folders down to `depth` levels, outside a Trash,
    /// links left out: what `ServiceFileSearch.AppIdentity.otherIdentifiers` takes, for a caller with no scan at hand,
    /// such as the Trash watcher.
    static func installedAppIdentifiers(in folders: [URL], depth: Int = 2) -> [String] {
        folders.flatMap { apps(in: $0, depth: depth) }
            .filter { url in
                !isInTrash(url) && (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
            }
            .compactMap(AppBundleInspector.bundleIdentifier(of:))
    }

    /// Whether `url` lies in a Trash: an app moved there is no longer installed.
    static func isInTrash(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
    }

    /// What apps no longer installed left in the user's Library (`LeftoverFinder`), or nil when Spotlight could not list
    /// the apps on this Mac, as no leftover can then be told from a live app's files. An app counts as installed when
    /// its id is in `allInstalledBundleIDs`, it sits in an applications folder or in one of its folders three levels
    /// down, at the top of `/System/Applications` or of either Application Support, Spotlight knows it outside a Trash,
    /// it runs, or it is Clarify; so do the bundles inside each app found (ADR-CLARIFY-2026-10-30-008).
    public func scanOrphanLeftovers(allInstalledBundleIDs: Set<String>) async -> [LeftoverGroup]? {
        // A cancelled scan stops at its next check; the screen that cancelled it drops what it returns.
        guard !Task.isCancelled else { return [] }
        let home = roots.home
        guard let listed = await installedApps() else { return nil }
        let spotlightApps = listed.filter { !Self.isInTrash($0) }
        guard !Task.isCancelled else { return [] }
        let running = await runningBundleIDs()
        guard !Task.isCancelled else { return [] }
        let folderApps =
            [roots.applications, home.appendingPathComponent("Applications")].flatMap { Self.apps(in: $0, depth: 3) }
            + [
                roots.systemApplications,
                roots.library.appendingPathComponent("Application Support"),
                home.appendingPathComponent("Library/Application Support"),
            ].flatMap { Self.apps(in: $0, depth: 1) }

        var installed = Set(
            (Array(allInstalledBundleIDs) + running + [selfBundleID].compactMap { $0 }).map { $0.lowercased() })
        var seenAppKeys = Set<String>()
        for app in folderApps + spotlightApps where seenAppKeys.insert(ServiceFileSearch.plainKey(app)).inserted {
            if Task.isCancelled { return [] }
            installed.formUnion(Self.bundleIDs(ofAppAndItsBundles: app).map { $0.lowercased() })
            let parts = AppBundleInspector.cachedEmbeddedParts(of: app)
            installed.formUnion(parts.identifiers.map { $0.lowercased() })
            let groups = AppBundleInspector.appGroups(of: app) + parts.appGroups
            installed.formUnion(groups.map(LeftoverFinder.normalizedGroupIdentifier))
        }
        installed.remove("")
        let vendorPrefixes = Set(
            installed.compactMap { id -> String? in
                let parts = id.split(separator: ".")
                return parts.count >= 2 ? "\(parts[0]).\(parts[1])" : nil
            })

        let groups = LeftoverFinder.groups(in: home.appendingPathComponent("Library")) {
            Self.matchesInstalled($0, installed: installed, vendorPrefixes: vendorPrefixes)
        }
        return Task.isCancelled ? [] : groups
    }

    /// The folders the installer walk never enters: what package managers and build tools make.
    private static let skippedFolderNames: Set<String> = [
        "node_modules", ".git", "DerivedData", "Pods", ".next", "vendor", "SourcePackages",
    ]

    public func scanInstallationFiles() async -> [LeftoverGroup] {
        let home = roots.home
        let installerExts: Set<String> = ["dmg", "pkg", "iso"]
        var groups: [LeftoverGroup] = []
        var seenPaths: Set<String> = []

        // Primary path: a Spotlight query for disk images in the home folder
        let spotlightURLs = await spotlight(home)
        for fileURL in spotlightURLs {
            let ext = fileURL.pathExtension.lowercased()
            guard installerExts.contains(ext) else { continue }
            if fileURL.path.hasPrefix(home.appendingPathComponent("Library").path + "/")
                || fileURL.path.hasPrefix(roots.applications.path + "/")
                || fileURL.path.hasPrefix(roots.library.path + "/")
            {
                continue
            }
            if (try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                continue
            }
            guard seenPaths.insert(fileURL.path).inserted else { continue }
            let size = calculateItemSize(url: fileURL)
            guard size > 0 else { continue }
            groups.append(
                LeftoverGroup(
                    expectedBundleID: fileURL.lastPathComponent,
                    serviceFiles: [fileURL],
                    totalSizeBytes: size,
                    subcategories: LeftoverGroup.subcategories(of: [fileURL], sizes: [size])
                )
            )
        }

        // A cancelled scan walks no folder; the screen that cancelled it drops what it returns.
        guard !Task.isCancelled else { return [] }

        // Fallback if Spotlight indexing is disabled or returned no items
        if groups.isEmpty {
            let excludedTopDirs: Set<String> = ["Library", "Applications", "Public", "System"]
            let roots =
                (try? FileManager.default.contentsOfDirectory(
                    at: home,
                    includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                ))?.filter { url in
                    guard !excludedTopDirs.contains(url.lastPathComponent) else { return false }
                    let vals = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
                    return vals?.isDirectory == true && vals?.isPackage != true && vals?.isSymbolicLink != true
                } ?? []

            for root in roots {
                guard
                    let enumerator = FileManager.default.enumerator(
                        at: root,
                        includingPropertiesForKeys: [
                            .fileSizeKey, .totalFileAllocatedSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
                            .isDirectoryKey,
                        ],
                        options: [.skipsHiddenFiles, .skipsPackageDescendants]
                    )
                else { continue }

                var count = 0
                while let fileURL = enumerator.nextObject() as? URL {
                    if Task.isCancelled { break }
                    let name = fileURL.lastPathComponent
                    if Self.skippedFolderNames.contains(name) {
                        enumerator.skipDescendants()
                        continue
                    }
                    count += 1
                    if count > 8_000 { break }
                    let ext = fileURL.pathExtension.lowercased()
                    guard installerExts.contains(ext) else { continue }
                    if (try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                        continue
                    }
                    guard seenPaths.insert(fileURL.path).inserted else { continue }
                    let size = calculateItemSize(url: fileURL)
                    guard size > 0 else { continue }
                    groups.append(
                        LeftoverGroup(
                            expectedBundleID: fileURL.lastPathComponent,
                            serviceFiles: [fileURL],
                            totalSizeBytes: size,
                            subcategories: LeftoverGroup.subcategories(of: [fileURL], sizes: [size])
                        )
                    )
                }
            }
        }

        return groups.sorted { $0.totalSizeBytes > $1.totalSizeBytes }
    }

    /// When Spotlight says the app at `url` was last opened, or nil when it has no such date: its index is off, or the
    /// app was never opened.
    static func spotlightLastUsedDate(of url: URL) -> Date? {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
    }

    /// Every app bundle Spotlight knows on this Mac, on any volume.
    @concurrent private static func querySpotlightApplications() async -> [URL]? {
        listedApps(
            from: await CommandRunner().output(
                of: URL(fileURLWithPath: "/usr/bin/mdfind"),
                arguments: [#"kMDItemContentType == "com.apple.application-bundle""#]))
    }

    /// The apps mdfind's `result` lists, one path a line, or nil when it lists none: mdfind could not start, ended with
    /// an error or printed no path, as when Spotlight is off or kept out of the disk. A Mac always has apps, so an empty
    /// answer means Spotlight could not tell which (ADR-CLARIFY-2026-10-30-008).
    static func listedApps(from result: (status: Int32, output: Data)?) -> [URL]? {
        guard let result, result.status == 0, let output = String(data: result.output, encoding: .utf8) else {
            return nil
        }
        let apps = output.split(whereSeparator: \.isNewline).map { URL(fileURLWithPath: String($0)) }
        return apps.isEmpty ? nil : apps
    }

    /// The bundle ids of the apps that run now, read on the main actor.
    private static func liveRunningBundleIDs() async -> [String] {
        await MainActor.run {
            NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
        }
    }

    @concurrent private static func querySpotlightInstallers(in root: URL) async -> [URL] {
        guard
            let (status, data) = await CommandRunner().output(
                of: URL(fileURLWithPath: "/usr/bin/mdfind"),
                arguments: [
                    "-onlyin",
                    root.path,
                    #"kMDItemContentTypeTree == "com.apple.disk-image-udif" || kMDItemContentTypeTree == "com.apple.installer-package-archive""#,
                ]),
            status == 0,
            let output = String(data: data, encoding: .utf8)
        else { return [] }
        return
            output
            .split(whereSeparator: \.isNewline)
            .map { URL(fileURLWithPath: String($0)) }
    }

    /// Moves each app's bundle to the Trash, then, once it went, each of the app's own files, then each group's files,
    /// and says what happened to each. Root-owned items in `/Library`, `/private/var/db/receipts`, `/usr/local/bin` and
    /// `/Applications` are staged through `ClarifyHelper` (or one single batched `AdministratorShell` prompt across all
    /// bundles, service files and leftovers when the helper is off) and then moved into the user's Trash so every
    /// removal stays undoable (ADR-CLARIFY-2026-10-29-001, ADR-CLARIFY-2026-11-30-001).
    public func removeApplicationsAndFiles(
        apps: [InstalledAppInfo],
        leftoverGroups: [LeftoverGroup]
    ) async -> [RemovalOutcome] {
        enum DeferredServiceItem {
            case fixed(url: URL, status: RemovalOutcome.Status)
            case shell(url: URL, stepIndex: Int, bytes: Int64)
            case userAfterBundleMoves(url: URL, standardized: URL, allowLink: Bool)
        }

        enum PlannedEntry {
            case fixed(RemovalOutcome)
            case shell(url: URL, stepIndex: Int, bytes: Int64)
            case deferredRootApp(
                bundleURL: URL,
                bundleStepIndex: Int,
                bundleBytes: Int64,
                serviceItems: [DeferredServiceItem]
            )
        }

        var planned: [PlannedEntry] = []
        var shellSteps: [String] = []
        let currentIgnoreList = self.ignoreList()
        let launchDaemonsURL = roots.library.appendingPathComponent("LaunchDaemons")
        let launchDaemonsFolder =
            RemovalGuard.realPath(of: launchDaemonsURL.path) ?? launchDaemonsURL.standardized.path
        let homeRealPrefix = (RemovalGuard.realPath(of: roots.home.path) ?? roots.home.standardized.path) + "/"
        let userCacheRealPrefix = roots.userCache.map {
            (RemovalGuard.realPath(of: $0.path) ?? $0.standardized.path) + "/"
        }
        let userTempRealPrefix = roots.userTemp.map {
            (RemovalGuard.realPath(of: $0.path) ?? $0.standardized.path) + "/"
        }

        for app in apps {
            let bundleURL = app.bundleURL.standardized
            let restricted = app.isSystemRestricted || AppBundleInspector.isSystemRestricted(bundleURL)
            let bundleProtected =
                RemovalGuard.isSystemOrRootProtected(bundleURL)
                || AppBundleInspector.isNestedInBundle(bundleURL)
                || SafetyExclusionPolicy.isAppProtected(
                    bundleURL: bundleURL,
                    bundleIdentifier: app.bundleIdentifier,
                    isSystemRestricted: restricted,
                    ignoreList: currentIgnoreList)
            if bundleProtected {
                planned.append(.fixed(RemovalOutcome(url: app.bundleURL, status: .refused(.protectedLocation))))
                continue
            }

            let cliLinks = Set(
                app.detailedServiceFiles
                    .filter { $0.kind == .commandLineTool && $0.isSymbolicLink }
                    .map { $0.url.standardized })

            let bundleAttempt = await attemptTrashOrPrivilegedStage(
                standardized: bundleURL,
                allowLink: false,
                isRestrictedApp: restricted,
                bootoutDaemon: false,
                measure: { calculateItemSize(url: bundleURL) }
            )

            if let immediate = bundleAttempt.immediate {
                planned.append(.fixed(RemovalOutcome(url: app.bundleURL, status: immediate)))
                guard case .moved = immediate else { continue }

                for file in app.serviceFiles {
                    let standardized = file.standardized
                    if RemovalGuard.isProtected(standardized) {
                        planned.append(.fixed(RemovalOutcome(url: file, status: .refused(.protectedLocation))))
                        continue
                    }
                    let allowLink = cliLinks.contains(standardized)
                    let parentURL = standardized.deletingLastPathComponent()
                    let parentFolder = RemovalGuard.realPath(of: parentURL.path) ?? parentURL.standardized.path
                    let isLaunchDaemon =
                        !TrashMover.isSymbolicLink(standardized)
                        && standardized.pathExtension.lowercased() == "plist"
                        && parentFolder == launchDaemonsFolder

                    let attempt = await attemptTrashOrPrivilegedStage(
                        standardized: standardized,
                        allowLink: allowLink,
                        isRestrictedApp: false,
                        bootoutDaemon: isLaunchDaemon,
                        measure: { allowLink ? 0 : DirectoryMetrics.measureTree(standardized).allocatedBytes }
                    )
                    if let fileImmediate = attempt.immediate {
                        planned.append(.fixed(RemovalOutcome(url: file, status: fileImmediate)))
                    } else if let step = attempt.rootStep {
                        let stepIndex = shellSteps.count
                        shellSteps.append(step.step)
                        planned.append(.shell(url: file, stepIndex: stepIndex, bytes: step.bytes))
                    }
                }
            } else if let rootBundle = bundleAttempt.rootStep {
                let bundleStepIndex = shellSteps.count
                shellSteps.append(rootBundle.step)
                var deferredItems: [DeferredServiceItem] = []

                for file in app.serviceFiles {
                    let standardized = file.standardized
                    if RemovalGuard.isProtected(standardized) {
                        deferredItems.append(.fixed(url: file, status: .refused(.protectedLocation)))
                        continue
                    }
                    let allowLink = cliLinks.contains(standardized)
                    if !allowLink && TrashMover.isSymbolicLink(standardized) {
                        deferredItems.append(.fixed(url: file, status: .refused(.link)))
                        continue
                    }
                    guard TrashMover.isPresent(standardized) else {
                        deferredItems.append(.fixed(url: file, status: .refused(.gone)))
                        continue
                    }
                    let parentURL = standardized.deletingLastPathComponent()
                    let parentFolder = RemovalGuard.realPath(of: parentURL.path) ?? parentURL.standardized.path
                    let isLaunchDaemon =
                        !TrashMover.isSymbolicLink(standardized)
                        && standardized.pathExtension.lowercased() == "plist"
                        && parentFolder == launchDaemonsFolder
                    let resolvedFile = RemovalGuard.realPath(of: standardized.path) ?? standardized.path
                    let isUserOwnedTree =
                        resolvedFile.hasPrefix(homeRealPrefix)
                        || (userCacheRealPrefix.map { resolvedFile.hasPrefix($0) } ?? false)
                        || (userTempRealPrefix.map { resolvedFile.hasPrefix($0) } ?? false)

                    if !isUserOwnedTree,
                        let target = PrivilegedPathPolicy.target(of: standardized),
                        allowsPrivilegedTarget(target, allowSymlink: allowLink, isRestrictedApp: false)
                    {
                        guard AdministratorShell.isStageableName(target.name) else {
                            deferredItems.append(.fixed(url: file, status: .failed(.other)))
                            continue
                        }
                        let bytes = allowLink ? 0 : DirectoryMetrics.measureTree(standardized).allocatedBytes
                        let step = AdministratorShell.stageEntryStep(
                            targetPath: target.path,
                            targetName: target.name,
                            bootout: isLaunchDaemon,
                            requireGonePath: rootBundle.targetPath,
                            staging: stagingDirectory,
                            owner: Self.currentUser
                        )
                        let stepIndex = shellSteps.count
                        shellSteps.append(step)
                        deferredItems.append(.shell(url: file, stepIndex: stepIndex, bytes: bytes))
                    } else {
                        deferredItems.append(
                            .userAfterBundleMoves(url: file, standardized: standardized, allowLink: allowLink))
                    }
                }

                planned.append(
                    .deferredRootApp(
                        bundleURL: app.bundleURL,
                        bundleStepIndex: bundleStepIndex,
                        bundleBytes: rootBundle.bytes,
                        serviceItems: deferredItems
                    ))
            } else {
                planned.append(.fixed(RemovalOutcome(url: app.bundleURL, status: .failed(.other))))
            }
        }

        for group in leftoverGroups {
            for file in group.serviceFiles {
                let standardized = file.standardized
                if RemovalGuard.isSystemOrRootProtected(standardized) {
                    planned.append(.fixed(RemovalOutcome(url: file, status: .refused(.protectedLocation))))
                    continue
                }
                let isLaunchDaemon =
                    standardized.path.lowercased().hasPrefix("/library/launchdaemons/")
                    && standardized.pathExtension.lowercased() == "plist"
                let attempt = await attemptTrashOrPrivilegedStage(
                    standardized: standardized,
                    allowLink: false,
                    isRestrictedApp: false,
                    bootoutDaemon: isLaunchDaemon,
                    measure: { calculateItemSize(url: standardized) }
                )
                if let immediate = attempt.immediate {
                    planned.append(.fixed(RemovalOutcome(url: file, status: immediate)))
                } else if let step = attempt.rootStep {
                    let stepIndex = shellSteps.count
                    shellSteps.append(step.step)
                    planned.append(.shell(url: file, stepIndex: stepIndex, bytes: step.bytes))
                }
            }
        }

        let shellResults: [AdministratorShell.StepResult] =
            shellSteps.isEmpty
            ? []
            : await administrator.run(shellSteps, prompt: Self.administratorPrompt)

        var outcomes: [RemovalOutcome] = []
        for entry in planned {
            switch entry {
            case .fixed(let outcome):
                outcomes.append(outcome)
            case .shell(let url, let stepIndex, let bytes):
                let result = stepIndex < shellResults.count ? shellResults[stepIndex] : nil
                outcomes.append(RemovalOutcome(url: url, status: finishStagedShellOutcome(result, bytes: bytes)))
            case .deferredRootApp(let bundleURL, let bundleStepIndex, let bundleBytes, let serviceItems):
                let bundleResult = bundleStepIndex < shellResults.count ? shellResults[bundleStepIndex] : nil
                let bundleStatus = finishStagedShellOutcome(bundleResult, bytes: bundleBytes)
                outcomes.append(RemovalOutcome(url: bundleURL, status: bundleStatus))
                let bundleMoved = if case .moved = bundleStatus { true } else { false }

                // Every file gets an outcome. A file root staged follows its own step whatever became of the bundle,
                // so what left its folder reaches the Trash or says where it waits; the user's own files go only
                // once the bundle went, and otherwise stay with it (spec 30-006, PC9).
                for item in serviceItems {
                    switch item {
                    case .fixed(let url, let status):
                        outcomes.append(RemovalOutcome(url: url, status: status))
                    case .shell(let url, let stepIndex, let bytes):
                        let result = stepIndex < shellResults.count ? shellResults[stepIndex] : nil
                        outcomes.append(
                            RemovalOutcome(url: url, status: finishStagedShellOutcome(result, bytes: bytes)))
                    case .userAfterBundleMoves(let url, let standardized, let allowLink) where bundleMoved:
                        let status = trashMover.remove(standardized, skippingLinks: !allowLink) {
                            allowLink ? 0 : DirectoryMetrics.measureTree(standardized).allocatedBytes
                        }
                        outcomes.append(RemovalOutcome(url: url, status: status))
                    case .userAfterBundleMoves(let url, _, _):
                        let kept: RemovalOutcome.Status =
                            if case .refused(let refusal) = bundleStatus { .refused(refusal) } else { .failed(.other) }
                        outcomes.append(RemovalOutcome(url: url, status: kept))
                    }
                }
            }
        }

        return outcomes
    }

    public func resetApplication(
        _ app: InstalledAppInfo,
        urls: [URL]? = nil,
        keepPreferences: Bool = false
    ) async -> [RemovalOutcome] {
        let bundleURL = app.bundleURL.standardized
        let restricted = app.isSystemRestricted || AppBundleInspector.isSystemRestricted(bundleURL)
        let currentIgnoreList = self.ignoreList()
        let appProtected =
            RemovalGuard.isSystemOrRootProtected(bundleURL)
            || AppBundleInspector.isNestedInBundle(bundleURL)
            || SafetyExclusionPolicy.isAppProtected(
                bundleURL: bundleURL,
                bundleIdentifier: app.bundleIdentifier,
                isSystemRestricted: restricted,
                ignoreList: currentIgnoreList)

        // Handed URLs go through the same policy as the default list (`AppResetPolicy`): a Reset never moves a launch
        // item, what a package installed, a receipt, a shared item or, with preferences kept, preferences or a
        // container, and never boots out a daemon.
        let requestedURLs =
            urls ?? AppResetPolicy.resettableFiles(for: app, keepPreferences: keepPreferences).map(\.url)
        if appProtected {
            return requestedURLs.map { RemovalOutcome(url: $0, status: .refused(.protectedLocation)) }
        }
        let permitted = Set(
            AppResetPolicy.resetURLs(for: app, chosen: requestedURLs, keepPreferences: keepPreferences)
                .map { $0.standardized.path })

        enum PlannedResetItem {
            case fixed(RemovalOutcome)
            case shell(url: URL, stepIndex: Int, bytes: Int64)
        }

        var planned: [PlannedResetItem] = []
        var shellSteps: [String] = []

        for file in requestedURLs {
            let standardized = file.standardized
            guard permitted.contains(standardized.path),
                AppResetPolicy.isAllowedResetTarget(standardized, of: app),
                !RemovalGuard.isProtected(standardized)
            else {
                planned.append(.fixed(RemovalOutcome(url: file, status: .refused(.protectedLocation))))
                continue
            }

            let attempt = await attemptTrashOrPrivilegedStage(
                standardized: standardized,
                allowLink: false,
                isRestrictedApp: false,
                bootoutDaemon: false,
                measure: { DirectoryMetrics.measureTree(standardized).allocatedBytes }
            )
            if let immediate = attempt.immediate {
                planned.append(.fixed(RemovalOutcome(url: file, status: immediate)))
            } else if let step = attempt.rootStep {
                let stepIndex = shellSteps.count
                shellSteps.append(step.step)
                planned.append(.shell(url: file, stepIndex: stepIndex, bytes: step.bytes))
            }
        }

        let shellResults: [AdministratorShell.StepResult] =
            shellSteps.isEmpty
            ? []
            : await administrator.run(shellSteps, prompt: Self.administratorPrompt)

        return planned.map { item in
            switch item {
            case .fixed(let outcome):
                return outcome
            case .shell(let url, let stepIndex, let bytes):
                let result = stepIndex < shellResults.count ? shellResults[stepIndex] : nil
                return RemovalOutcome(url: url, status: finishStagedShellOutcome(result, bytes: bytes))
            }
        }
    }

    /// The items of `folder` for Expert Mode, measured off the service's actor, so a removal, a reset or a scan never
    /// waits on a large folder; the measure stops when the caller's task is cancelled.
    public nonisolated func loadFolderItems(in folder: URL) async -> [FolderItem] {
        await Self.measureFolderItems(in: folder, with: folderItems)
    }

    @concurrent private static func measureFolderItems(
        in folder: URL, with measure: @Sendable (URL) -> [FolderItem]
    ) async -> [FolderItem] {
        measure(folder)
    }

    public func inspectApplication(at bundleURL: URL) async -> InstalledAppInfo? {
        let standardized = bundleURL.standardizedFileURL
        guard standardized.pathExtension.lowercased() == "app",
            !AppBundleInspector.isNestedInBundle(standardized),
            FileManager.default.fileExists(atPath: standardized.path)
        else { return nil }

        let entry = installedBundle(at: standardized)
        let info = entry.info
        let name = entry.name
        let bundleName = entry.bundleName
        let bundleID = entry.bundleID
        let version = (info["CFBundleShortVersionString"] as? String) ?? "1.0"
        let vendor = classifyVendor(bundleID: bundleID, bundleURL: standardized)
        let executableName = info["CFBundleExecutable"] as? String
        let architectures =
            executableName.flatMap { exec -> Set<CPUArchitecture>? in
                guard !exec.contains("/") else { return nil }
                return AppBundleInspector.architectures(
                    ofExecutableAt: standardized.appendingPathComponent("Contents/MacOS/\(exec)"))
            } ?? []
        let isRestricted = AppBundleInspector.isSystemRestricted(standardized)

        let cachedReceipts = roots.receipts.map(InstallerReceipts.receipts(in:)) ?? []
        // An app opened before any scan is told apart from the other installed apps as a scan would tell it.
        let neighbours = neighbourhood(of: entry, among: installedApplications(around: listedApplications()))
        let detailedFiles = await discoverDetailedServiceFiles(
            for: standardized, bundleID: bundleID, displayName: name, bundleName: bundleName,
            others: neighbours.others, otherAppNames: neighbours.names, otherIdentifiers: neighbours.identifiers,
            hasOtherCopy: neighbours.hasOtherCopy, cachedReceipts: cachedReceipts, searchRoots: searchRoots)
        let defaultSelectedURLs =
            detailedFiles
            .filter { $0.kind != .bundle && $0.selectedByDefault && !$0.isShared }
            .map(\.url)
        let fileSizes = Dictionary(
            detailedFiles.map { ($0.url, $0.size) },
            uniquingKeysWith: { first, _ in first }
        )
        let bundleBytes = fileSizes[standardized] ?? calculateItemSize(url: standardized)
        let selectedBytes = defaultSelectedURLs.reduce(bundleBytes) { $0 + (fileSizes[$1] ?? 0) }
        let hasMASReceipt = FileManager.default.fileExists(
            atPath: standardized.appendingPathComponent("Contents/_MASReceipt/receipt").path)

        return InstalledAppInfo(
            bundleURL: standardized,
            bundleIdentifier: bundleID,
            displayName: name,
            version: version,
            vendor: vendor,
            totalSizeBytes: selectedBytes,
            serviceFiles: defaultSelectedURLs,
            isAppStore: hasMASReceipt,
            lastUsedDate: lastUsed(standardized),
            fileSizes: fileSizes,
            bundleName: bundleName,
            architectures: architectures,
            isSystemRestricted: isRestricted,
            detailedServiceFiles: detailedFiles
        )
    }

    public func loadDefaultAppBindings() async -> [DefaultAppBinding] {
        await WorkspaceDefaultApps.loadBindings()
    }

    public func setDefaultApplication(_ bundleURL: URL, for role: DefaultAppRole) async -> Bool {
        await WorkspaceDefaultApps.setDefaultApplication(bundleURL, for: role)
    }

    private static var administratorPrompt: String {
        String(
            localized: "Clarify needs an administrator's password to move root-owned application files to the Trash.")
    }

    private static let currentUser = AdministratorShell.Owner(user: getuid(), group: getgid())

    private struct RootStageStep {
        let bytes: Int64
        let targetPath: String
        let step: String
    }

    /// Moves `standardized` to the Trash as the user when it can, else stages it as root: through `ClarifyHelper`,
    /// which puts it in the Trash or says where it waits, or, when the helper is unavailable, through a step of the
    /// administrator's script that the caller runs with the others. Links, gone items and items the policy refuses
    /// stay, and nothing is unloaded for them (spec 30-006, PS6, UL20).
    private func attemptTrashOrPrivilegedStage(
        standardized: URL,
        allowLink: Bool,
        isRestrictedApp: Bool,
        bootoutDaemon: Bool,
        measure: () -> Int64
    ) async -> (immediate: RemovalOutcome.Status?, rootStep: RootStageStep?) {
        if !allowLink && TrashMover.isSymbolicLink(standardized) {
            return (.refused(.link), nil)
        }
        guard TrashMover.isPresent(standardized) else {
            return (.refused(.gone), nil)
        }
        let bytes = measure()
        if !bootoutDaemon {
            do {
                try trashMover.move(standardized)
                return (.moved(bytes: bytes), nil)
            } catch {
                guard TrashMover.isPermissionDenied(error) else {
                    return (.failed(.other), nil)
                }
            }
        }

        guard let target = PrivilegedPathPolicy.target(of: standardized),
            allowsPrivilegedTarget(target, allowSymlink: allowLink, isRestrictedApp: isRestrictedApp)
        else {
            return (.refused(.protectedLocation), nil)
        }
        if let status = await PrivilegedStaging.stageThroughHelper(
            standardized, name: target.name, allowSymlink: allowLink, unloadingDaemon: bootoutDaemon, bytes: bytes,
            helperClient: helperClient, staging: stagingDirectory, trashMover: trashMover)
        {
            return (status, nil)
        }
        guard AdministratorShell.isStageableName(target.name) else {
            return (.failed(.other), nil)
        }
        let step = AdministratorShell.stageEntryStep(
            targetPath: target.path,
            targetName: target.name,
            bootout: bootoutDaemon,
            staging: stagingDirectory,
            owner: Self.currentUser
        )
        return (nil, RootStageStep(bytes: bytes, targetPath: target.path, step: step))
    }

    private func allowsPrivilegedTarget(
        _ target: PrivilegedPathPolicy.Target,
        allowSymlink: Bool,
        isRestrictedApp: Bool
    ) -> Bool {
        let isLink = TrashMover.isSymbolicLink(URL(fileURLWithPath: target.path))
        if PrivilegedPathPolicy.allowsStaging(
            ofResolvedPath: target.path,
            allowSymlink: allowSymlink,
            isSymbolicLink: isLink,
            isRestrictedApp: isRestrictedApp)
        {
            return true
        }
        guard !isRestrictedApp,
            !SafetyExclusionPolicy.isProtected(url: URL(fileURLWithPath: target.path))
        else {
            return false
        }
        return additionalPrivilegedPrefixes.contains { target.path.hasPrefix($0) }
    }

    /// What an administrator's stage step did with its item (`PrivilegedStaging.shellOutcome`).
    private func finishStagedShellOutcome(
        _ outcome: AdministratorShell.StepResult?,
        bytes: Int64
    ) -> RemovalOutcome.Status {
        PrivilegedStaging.shellOutcome(outcome, bytes: bytes, staging: stagingDirectory, trashMover: trashMover)
    }

    private func discoverDetailedServiceFiles(
        for url: URL,
        bundleID: String,
        displayName: String,
        bundleName: String?,
        others: [URL],
        otherAppNames: [String],
        otherIdentifiers: [String] = [],
        hasOtherCopy: Bool = false,
        cachedReceipts: [InstallerReceipts.Receipt],
        searchRoots: ServiceFileSearch.SearchRoots
    ) async -> [ServiceFile] {
        let parts = AppBundleInspector.cachedEmbeddedParts(of: url)
        var groups = AppBundleInspector.appGroups(of: url)
        for group in parts.appGroups where !groups.contains(group) {
            groups.append(group)
        }
        let baseIdentity = ServiceFileSearch.AppIdentity(
            name: displayName, bundleIdentifier: bundleID, appGroups: groups, bundleName: bundleName,
            bundleURL: url, embeddedIdentifiers: parts.identifiers, executableNames: parts.executableNames,
            embeddedNames: parts.names, developerNames: parts.developerNames, packages: [],
            sharedIdentifiers: [], sharedNames: [], otherAppNames: [])
        let allIDs = ServiceFileSearch.identifiers(for: baseIdentity)
        let embeddedOnly = allIDs.filter { $0.lowercased() != bundleID.lowercased() }
        let shared = Self.sharedEmbeddedParts(parts, identifiers: embeddedOnly, in: others)

        var packages: [InstallerReceipts.PackageRecord] = []
        if !cachedReceipts.isEmpty {
            let pkgutilRunner =
                roots.receipts.map { InstallerReceipts.cachedPkgutil(self.pkgutil, receipts: $0) } ?? self.pkgutil
            packages = await InstallerReceipts.packages(
                for: url, bundleIdentifier: bundleID, receipts: cachedReceipts, root: roots.systemRoot,
                pkgutil: pkgutilRunner)
        }

        let identity = ServiceFileSearch.AppIdentity(
            name: displayName, bundleIdentifier: bundleID, appGroups: groups, bundleName: bundleName,
            bundleURL: url, embeddedIdentifiers: parts.identifiers, executableNames: parts.executableNames,
            embeddedNames: parts.names, developerNames: parts.developerNames, packages: packages,
            sharedIdentifiers: shared.identifiers, sharedNames: shared.names,
            otherAppNames: otherAppNames, otherIdentifiers: otherIdentifiers, hasOtherCopy: hasOtherCopy)

        // Measure the app bundle using Clarify's existing metric so symlink and empty-file semantics stay identical.
        let legacyBundleSize = calculateItemSize(url: url)
        let bundleTree = DirectoryMetrics.TreeMeasure(
            allocatedBytes: legacyBundleSize, logicalBytes: legacyBundleSize, counts: nil)
        return ServiceFileSearch.discover(for: identity, bundleSize: bundleTree, in: searchRoots)
    }

    private static func sharedEmbeddedParts(
        _ parts: AppBundleInspector.EmbeddedParts,
        identifiers: [String],
        in others: [URL]
    ) -> (identifiers: [String], names: [String]) {
        let wanted = parts.paths.filter { part in identifiers.contains { $0.lowercased() == part.key.lowercased() } }
        guard !wanted.isEmpty else { return ([], []) }
        var shared: (identifiers: [String], names: [String]) = ([], [])
        for (identifier, path) in wanted.sorted(by: { $0.key < $1.key })
        where others.contains(where: { AppBundleInspector.carries($0, identifier: identifier, at: path) }) {
            shared.identifiers.append(identifier)
            let partURL = URL(fileURLWithPath: path)
            if partURL.pathExtension.lowercased() == "app" {
                shared.names.append(partURL.deletingPathExtension().lastPathComponent)
            }
        }
        return shared
    }

    private func calculateItemSize(url: URL) -> Int64 {
        DirectoryMetrics.measure(url, maxFiles: .max).bytes
    }
}
