import AppKit
import ClarifyDomain
import CoreServices
import Foundation
import os

/// Watches the user's Trash folders via `FSEvents`. When a trashed `.app` whose app is gone left files in the user's
/// home folder, it offers those files, each on its own line; when the user ticks some, it moves them to the Trash as
/// the user, never through the helper, an administrator's password or a bootout (ADR-CLARIFY-2026-11-30-002's
/// successor). What sits outside the home folder, launch items and anything another installed app may own is left to
/// Applications › Leftovers.
public final class TrashFolderWatcher: TrashWatching, @unchecked Sendable {
    private struct StreamState {
        var stream: FSEventStreamRef?
        var handler: (@Sendable (URL) -> Void)?
        var observers: [NSObjectProtocol] = []
    }

    /// The kinds of file the prompt never offers: the app itself, what an installer or the command line put outside
    /// the home folder, and launch items, which a removal must stop first.
    private static let excludedKinds: Set<ServiceFileKind> = [.bundle, .receipt, .commandLineTool, .launchItem]

    /// The extensions a leftover's name may carry after the bundle id it is named by.
    private static let identifierFileExtensions: Set<String> = ["plist", "savedstate", "binarycookies", "log"]

    private let state = OSAllocatedUnfairLock(uncheckedState: StreamState())
    private let queue = DispatchQueue(label: "com.lucasvu-labs.clarify.trash-watcher", qos: .utility)
    private let home: URL
    private let systemLibrary: URL
    private let applicationFolders: [URL]
    private let supportFolders: [URL]
    private let copiesOfBundleID: @Sendable (String) -> [URL]
    private let installedApps: @Sendable () async -> [URL]?
    private let runningBundleIDs: @Sendable () async -> [String]
    private let ignoreList: @Sendable () -> IgnoreList
    private let ledger: TrashLedger
    private let trashMover: TrashMover

    /// The live watcher. It searches no system folder: `/var/empty` stands in for the system library, so only the
    /// user's own Library is probed.
    public convenience init() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let applications = ApplicationsService()
        self.init(
            home: home,
            systemLibrary: URL(fileURLWithPath: "/var/empty"),
            applicationFolders: [
                URL(fileURLWithPath: "/Applications"),
                home.appendingPathComponent("Applications"),
            ],
            supportFolders: [
                URL(fileURLWithPath: "/System/Applications"),
                URL(fileURLWithPath: "/Library/Application Support"),
                home.appendingPathComponent("Library/Application Support"),
            ],
            copiesOfBundleID: { id in
                NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id)
            },
            installedApps: applications.installedApps,
            runningBundleIDs: applications.runningBundleIDs,
            ignoreList: { IgnoreList(SettingsStore.loadIgnoredPaths()) },
            ledger: .shared,
            trashMover: .live
        )
    }

    /// A watcher whose user is at `home`, which looks for installed copies in `applicationFolders` (three levels deep)
    /// and `supportFolders` (one level), through Launch Services' `copiesOfBundleID`, Spotlight's `installedApps` (nil
    /// when it cannot answer) and `runningBundleIDs`, skips what `ledger` says Clarify trashed, and moves through
    /// `trashMover`. `systemLibrary` is probed and its finds dropped, so a test can prove nothing outside home is
    /// offered.
    init(
        home: URL,
        systemLibrary: URL,
        applicationFolders: [URL] = [],
        supportFolders: [URL] = [],
        copiesOfBundleID: @escaping @Sendable (String) -> [URL] = { _ in [] },
        installedApps: @escaping @Sendable () async -> [URL]? = { [] },
        runningBundleIDs: @escaping @Sendable () async -> [String] = { [] },
        ignoreList: @escaping @Sendable () -> IgnoreList = { IgnoreList([:]) },
        ledger: TrashLedger = TrashLedger(),
        trashMover: TrashMover
    ) {
        self.home = home.standardizedFileURL
        self.systemLibrary = systemLibrary
        self.applicationFolders = applicationFolders
        self.supportFolders = supportFolders
        self.copiesOfBundleID = copiesOfBundleID
        self.installedApps = installedApps
        self.runningBundleIDs = runningBundleIDs
        self.ignoreList = ignoreList
        self.ledger = ledger
        self.trashMover = trashMover
    }

    deinit {
        stop()
    }

    public func start(onAppTrashed: @escaping @Sendable (URL) -> Void) {
        state.withLockUnchecked { $0.handler = onAppTrashed }
        restartStream()
        let center = NSWorkspace.shared.notificationCenter
        let notifications = [
            NSWorkspace.didMountNotification,
            NSWorkspace.didUnmountNotification,
            NSWorkspace.didWakeNotification,
        ]
        let observers = notifications.map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.restartStream()
            }
        }
        let previousObservers = state.withLockUnchecked { current -> [NSObjectProtocol] in
            defer { current.observers = observers }
            return current.observers
        }
        previousObservers.forEach { center.removeObserver($0) }
    }

    public func stop() {
        let (stream, observers) = state.withLockUnchecked { current -> (FSEventStreamRef?, [NSObjectProtocol]) in
            defer {
                current.stream = nil
                current.observers = []
                current.handler = nil
            }
            return (current.stream, current.observers)
        }
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        if let stream { Self.tearDown(stream) }
    }

    // MARK: - Inspection

    /// A trashed bundle that passed the cheap checks, before the installed apps are listed.
    private struct TrashedBundle {
        let url: URL
        let info: [String: Any]
        let bundleID: String
    }

    @concurrent
    public func inspectTrashedBundles(
        _ bundleURLs: [URL],
        ignoredBundleIDs: Set<String>
    ) async -> [TrashedAppCandidate] {
        let ignoredFolded = Set(ignoredBundleIDs.map { $0.lowercased() })
        let currentIgnoreList = ignoreList()
        var trashed: [TrashedBundle] = []
        var seenIDs = Set<String>()
        for rawURL in bundleURLs {
            let bundle = rawURL.standardizedFileURL
            guard TrashAppPath.isInTrash(bundle), !ledger.contains(bundle) else { continue }
            let info = AppBundleInspector.infoDictionary(of: bundle)
            guard let rawID = info["CFBundleIdentifier"] as? String else { continue }
            let bundleID = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            let folded = bundleID.lowercased()
            guard Self.isSpecificIdentifier(bundleID),
                !folded.hasPrefix("com.apple."),
                !ignoredFolded.contains(folded),
                !isProtectedOrIgnored(bundle: bundle, bundleID: bundleID, info: info, ignoreList: currentIgnoreList),
                seenIDs.insert(folded).inserted
            else { continue }
            trashed.append(TrashedBundle(url: bundle, info: info, bundleID: bundleID))
        }
        guard !trashed.isEmpty, let installed = await installedIdentifiers() else { return [] }
        let vendorPrefixes = Self.vendorPrefixes(of: installed)
        let searchRoots = ServiceFileSearch.SearchRoots(
            userLibrary: home.appendingPathComponent("Library"),
            systemLibrary: systemLibrary,
            sharedLibrary: nil,
            userCache: nil,
            userTemp: nil,
            commandLineFolders: [],
            receipts: nil
        )
        let realHome = RemovalGuard.realPath(of: home.path) ?? home.path

        var candidates: [TrashedAppCandidate] = []
        for entry in trashed where !isInstalled(entry.bundleID, installed: installed) {
            // A name left empty or blank is no name, as the Uninstaller reads it: the bundle's file name stands in.
            let displayName =
                ApplicationsService.named(entry.info["CFBundleDisplayName"])
                ?? ApplicationsService.named(entry.info["CFBundleName"])
                ?? entry.url.deletingPathExtension().lastPathComponent
            let parts = AppBundleInspector.embeddedParts(of: entry.url)
            var appGroups = AppBundleInspector.appGroups(of: entry.url)
            for group in parts.appGroups where !appGroups.contains(group) {
                appGroups.append(group)
            }
            let identity = ServiceFileSearch.AppIdentity(
                name: displayName,
                bundleIdentifier: entry.bundleID,
                appGroups: appGroups,
                bundleName: AppBundleInspector.bundleName(of: entry.url, info: entry.info),
                bundleURL: entry.url,
                embeddedIdentifiers: parts.identifiers,
                executableNames: parts.executableNames,
                embeddedNames: parts.names,
                developerNames: parts.developerNames,
                packages: [],
                sharedIdentifiers: parts.identifiers.filter { installed.contains($0.lowercased()) },
                sharedNames: [],
                otherAppNames: []
            )
            let discovered = ServiceFileSearch.discover(
                for: identity,
                bundleSize: DirectoryMetrics.TreeMeasure(allocatedBytes: 0, logicalBytes: 0, counts: nil),
                in: searchRoots
            )
            let leftovers = discovered.filter { file in
                !Self.excludedKinds.contains(file.kind)
                    && file.selectedByDefault
                    && !file.isShared
                    && !file.isSymbolicLink
                    && !currentIgnoreList.contains(file.url.standardizedFileURL.path)
                    && isUsersOwnLeftover(file.url, realHome: realHome)
                    && !Self.mayBelongToInstalledApp(file.url, installed: installed, vendorPrefixes: vendorPrefixes)
            }
            .map { TrashedLeftover(url: $0.url.standardizedFileURL, sizeBytes: max($0.size, $0.fileSize)) }
            guard !leftovers.isEmpty, leftovers.reduce(Int64(0), { $0 + $1.sizeBytes }) > 0 else { continue }
            candidates.append(
                TrashedAppCandidate(
                    bundleURL: entry.url,
                    bundleIdentifier: entry.bundleID,
                    displayName: displayName,
                    leftovers: leftovers
                )
            )
        }
        return candidates
    }

    @concurrent
    public func candidatesStillInTrash(_ candidates: [TrashedAppCandidate]) async -> [TrashedAppCandidate] {
        candidates.filter { TrashAppPath.isInTrash($0.bundleURL) && TrashMover.isPresent($0.bundleURL) }
    }

    // MARK: - Moving the ticked leftovers

    @concurrent
    public func cleanTrashedAppLeftovers(_ candidates: [TrashedAppCandidate], selected: Set<URL>) async
        -> [RemovalOutcome]
    {
        let ticked = Set(selected.map(\.standardizedFileURL))
        let offered = candidates.map { candidate in
            (candidate, candidate.leftovers.map(\.url).filter { ticked.contains($0.standardizedFileURL) })
        }
        .filter { !$0.1.isEmpty }
        guard !offered.isEmpty else { return [] }
        let installed = await installedIdentifiers()
        let running = Set(await runningBundleIDs().map { $0.lowercased() })
        let realHome = RemovalGuard.realPath(of: home.path) ?? home.path

        var outcomes: [RemovalOutcome] = []
        for (candidate, urls) in offered {
            let refusal: RemovalOutcome.Refusal?
            if running.contains(candidate.bundleIdentifier.lowercased()) {
                refusal = .appRunning
            } else if !TrashMover.isPresent(candidate.bundleURL) || !TrashAppPath.isInTrash(candidate.bundleURL)
                || installed.map({ isInstalled(candidate.bundleIdentifier, installed: $0) }) ?? true
            {
                refusal = .inApplications
            } else {
                refusal = nil
            }
            for url in urls {
                let status: RemovalOutcome.Status
                if let refusal {
                    status = .refused(refusal)
                } else if !TrashMover.isPresent(url) {
                    status = .refused(.gone)
                } else if TrashMover.isSymbolicLink(url) {
                    status = .refused(.link)
                } else if RemovalGuard.isProtected(url) || RemovalGuard.isSystemOrRootProtected(url)
                    || !isUsersOwnLeftover(url, realHome: realHome)
                {
                    status = .refused(.protectedLocation)
                } else {
                    status = trashMover.remove(url, measure: { DirectoryMetrics.measure(url, maxFiles: .max).bytes })
                }
                outcomes.append(RemovalOutcome(url: url, status: status))
            }
        }
        return outcomes
    }

    // MARK: - Checks

    /// Whether `id` names one app: an id `ServiceFileSearch` can search by, of three parts or more, as
    /// `com.vendor.app` is; `com` alone would match every file of every vendor.
    static func isSpecificIdentifier(_ id: String) -> Bool {
        guard ServiceFileSearch.isUsableIdentifier(id) else { return false }
        let parts = id.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 3 && parts.allSatisfy { !$0.isEmpty }
    }

    /// Whether the trashed `bundle` is part of macOS, Clarify or a security tool, or was installed where the
    /// Uninstaller's ignore list keeps it: the list names the app's installed place, never its place in the Trash.
    private func isProtectedOrIgnored(bundle: URL, bundleID: String, info: [String: Any], ignoreList: IgnoreList)
        -> Bool
    {
        if SafetyExclusionPolicy.isAppProtected(
            bundleURL: bundle, bundleIdentifier: bundleID,
            isSystemRestricted: AppBundleInspector.isSystemRestricted(bundle))
        {
            return true
        }
        var names = [bundle.lastPathComponent]
        for key in ["CFBundleName", "CFBundleDisplayName"] {
            if let name = info[key] as? String, !name.isEmpty, !name.contains("/") {
                names.append(name + ".app")
            }
        }
        return applicationFolders.contains { folder in
            names.contains { name in
                ignoreList.contains(
                    folder.appendingPathComponent(name).standardizedFileURL.path,
                    category: IgnoreCategory.uninstaller.rawValue)
            }
        }
    }

    /// The lowercased bundle ids of the apps on this Mac outside a Trash, as `ApplicationsService.scanOrphanLeftovers`
    /// counts them: what runs, what Spotlight lists, what sits in the application and support folders, and the
    /// bundles each of those embeds. Nil when Spotlight cannot answer, as an unknown list never reads as "gone"
    /// (ADR-CLARIFY-2026-10-30-008).
    private func installedIdentifiers() async -> Set<String>? {
        guard let listed = await installedApps() else { return nil }
        var installed = Set(await runningBundleIDs().map { $0.lowercased() })
        let apps =
            applicationFolders.flatMap { ApplicationsService.apps(in: $0, depth: 3) }
            + supportFolders.flatMap { ApplicationsService.apps(in: $0, depth: 1) }
            + listed
        var seen = Set<String>()
        for app in apps where !TrashAppPath.isInTrash(app) && seen.insert(app.standardizedFileURL.path).inserted {
            installed.formUnion(ApplicationsService.bundleIDs(ofAppAndItsBundles: app).map { $0.lowercased() })
            installed.formUnion(AppBundleInspector.embeddedParts(of: app).identifiers.map { $0.lowercased() })
        }
        installed.remove("")
        return installed
    }

    /// Whether the app `id` is installed outside a Trash: in `installed`, or a copy Launch Services knows.
    private func isInstalled(_ id: String, installed: Set<String>) -> Bool {
        installed.contains(id.lowercased())
            || copiesOfBundleID(id).contains { !TrashAppPath.isInTrash($0) && TrashMover.isPresent($0) }
    }

    /// Whether `url` is the user's own: inside the home folder, reached through no link, its last part included.
    private func isUsersOwnLeftover(_ url: URL, realHome: String) -> Bool {
        let written = url.standardizedFileURL.path
        guard written.hasPrefix(home.path + "/"), !TrashAppPath.isInTrash(url),
            !url.pathComponents.contains("PrivilegedHelperTools"),
            let real = RemovalGuard.realPath(of: written)
        else { return false }
        let relative = String(written.dropFirst(home.path.count))
        return real.lowercased() == (realHome + relative).lowercased()
            && !RemovalGuard.isProtected(url)
            && !RemovalGuard.isSystemOrRootProtected(url)
    }

    /// The vendor prefixes (`com.vendor`) of `installed`.
    private static func vendorPrefixes(of installed: Set<String>) -> Set<String> {
        Set(
            installed.compactMap { id -> String? in
                let parts = id.split(separator: ".")
                return parts.count >= 2 ? "\(parts[0]).\(parts[1])" : nil
            })
    }

    /// Whether the file at `url` is named after an installed app or its vendor, by the rule Apps' Leftovers
    /// keeps (ADR-CLARIFY-2026-10-30-008).
    private static func mayBelongToInstalledApp(_ url: URL, installed: Set<String>, vendorPrefixes: Set<String>)
        -> Bool
    {
        var name = url.lastPathComponent.lowercased()
        let ext = (name as NSString).pathExtension
        if identifierFileExtensions.contains(ext) {
            name = (name as NSString).deletingPathExtension
        }
        return ApplicationsService.matchesInstalled(name, installed: installed, vendorPrefixes: vendorPrefixes)
    }

    // MARK: - FSEvents

    /// The Trash folders to watch: the home folder's, and this user's on every local, writable volume other than the
    /// startup one, whether or not that folder exists yet, as FSEvents reports what is made inside a watched path
    /// later.
    static func trashFolders(home: URL, volumes: [URL], userID: uid_t) -> [URL] {
        var folders = [home.appendingPathComponent(".Trash", isDirectory: true)]
        for volume in volumes {
            let trash = volume.appendingPathComponent(".Trashes/\(userID)", isDirectory: true)
            if !folders.contains(trash) {
                folders.append(trash)
            }
        }
        return folders
    }

    static func trashFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        let keys: [URLResourceKey] = [.volumeIsReadOnlyKey, .volumeIsLocalKey, .volumeIsRootFileSystemKey]
        let volumes =
            (FileManager.default.mountedVolumeURLs(
                includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [])
            .filter { volume in
                guard let values = try? volume.resourceValues(forKeys: Set(keys)) else { return false }
                return values.volumeIsReadOnly != true && values.volumeIsLocal == true
                    && values.volumeIsRootFileSystem != true
            }
        return trashFolders(home: home, volumes: volumes, userID: getuid())
    }

    private func restartStream() {
        let paths = Self.trashFolders().map { $0.path(percentEncoded: false) }
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagNoDefer
        )
        let callback: FSEventStreamCallback = { _, info, count, rawPaths, rawFlags, _ in
            guard let info else { return }
            let watcher = Unmanaged<TrashFolderWatcher>.fromOpaque(info).takeUnretainedValue()
            guard let pathList = unsafeBitCast(rawPaths, to: NSArray.self) as? [String] else { return }
            let flagList = (0..<count).map { rawFlags[$0] }
            watcher.handleEvents(paths: pathList, flags: flagList)
        }
        guard
            let stream = FSEventStreamCreate(
                kCFAllocatorDefault,
                callback,
                &context,
                paths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.5,
                flags
            )
        else { return }

        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }
        let previous = state.withLockUnchecked { current -> FSEventStreamRef? in
            defer { current.stream = stream }
            return current.stream
        }
        if let previous { Self.tearDown(previous) }
    }

    private func handleEvents(paths: [String], flags: [FSEventStreamEventFlags]) {
        guard let handler = state.withLockUnchecked({ $0.handler }) else { return }
        let arrivalMask = FSEventStreamEventFlags(
            kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed)
        var reported = Set<String>()
        for (path, flag) in zip(paths, flags) where flag & arrivalMask != 0 {
            guard let bundle = TrashAppPath.appBundle(containing: path),
                FileManager.default.fileExists(atPath: bundle.appendingPathComponent("Contents/Info.plist").path),
                reported.insert(bundle.standardizedFileURL.path).inserted
            else { continue }
            handler(bundle)
        }
    }

    private static func tearDown(_ stream: FSEventStreamRef) {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }
}
