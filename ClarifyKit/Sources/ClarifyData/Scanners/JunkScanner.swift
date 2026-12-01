import ClarifyDomain
import Darwin
import Foundation

/// Junk Sweep's engine: Junk Files, Trash Folders and AI Files.
public actor JunkScanner {
    /// The folders a junk scan reads: the user's home, and this Mac's library, system logs, temporary files, mounted
    /// volumes and the folders of apps, `/Applications` and `~/Applications`; coresymbolicationd's cache, and where the
    /// administrator's script stages what it moves out of it. Removals keep reading the real home for the Trash they
    /// refuse.
    struct Locations: Sendable {
        let home: URL
        let library: URL
        let varLog: URL
        let temporary: URL
        let volumes: URL
        let applications: [URL]
        let symbolCache: URL
        let staging: URL

        /// This Mac's folders, read as a scanner is made.
        static var live: Locations {
            let home = FileManager.default.homeDirectoryForCurrentUser
            return Locations(
                home: home,
                library: URL(fileURLWithPath: "/Library"),
                varLog: URL(fileURLWithPath: "/private/var/log"),
                temporary: URL(fileURLWithPath: "/private/tmp"),
                volumes: URL(fileURLWithPath: "/Volumes"),
                applications: [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")],
                symbolCache: SymbolCacheProbe.cacheURL,
                staging: URL(fileURLWithPath: "/private/var/tmp"))
        }
    }

    let locations: Locations
    let trashMover: TrashMover
    /// Asks coresymbolicationd how much its cache holds; nil lists no cache.
    let symbolCache: @Sendable () -> SymbolCacheProbe.Size?
    /// Cuts the code for other processors out of the apps a Clean was given.
    let thinner: AppThinner
    /// Runs the steps of a Clean that only root may take, asking for the administrator's password once.
    let administrator: AdministratorShell
    /// Moves root-owned items into staging via `ClarifyHelper` when enabled, before falling back to `administrator`.
    let helperClient: PrivilegedHelperClient

    public init() {
        self.init(
            locations: .live, trashMover: .live, symbolCache: { SymbolCacheProbe.size() }, thinner: .live,
            administrator: .live, helperClient: PrivilegedHelperClient())
    }

    /// A scanner that reads `locations`, trashes through `trashMover`, asks `symbolCache`, thins through `thinner` and
    /// runs root's steps through `administrator`, for the tests. By default it lists no symbol cache, thins no app and
    /// runs nothing as root.
    init(
        locations: Locations, trashMover: TrashMover,
        symbolCache: @escaping @Sendable () -> SymbolCacheProbe.Size? = { nil }, thinner: AppThinner = .unavailable,
        administrator: AdministratorShell = .unavailable,
        helperClient: PrivilegedHelperClient = .unavailable
    ) {
        self.locations = locations
        self.trashMover = trashMover
        self.symbolCache = symbolCache
        self.thinner = thinner
        self.administrator = administrator
        self.helperClient = helperClient
    }

    private static let aiExcludedCacheNames: Set<String> = [
        "com.google.antigravity",
        "com.google.antigravity.ShipIt",
        "com.anthropic.claudefordesktop",
        "com.anthropic.claudefordesktop.ShipIt",
        "com.todesktop.230313mzl4w4u92",
        "com.todesktop.230313mzl4w4u92.ShipIt",
        "com.openai.codex",
        "claude-cli-nodejs",
        "com.apple.dt.Xcode",
        "com.macpaw.CleanMyMac5",
    ]

    private static let excludedUserLogNames: Set<String> = [
        "Claude",
        "Antigravity",
        "CoreSimulator",
    ]

    private static let excludedVarLogNames: Set<String> = [
        "CoreCapture",
        "com.apple.xpc.launchd",
        "powermanagement",
        "netbird",
    ]

    public func scanAllJunk(
        onProgress: @Sendable @escaping (Double) -> Void
    ) async -> JunkScanResult {
        var discoveredItems: [JunkItem] = []
        let fileManager = FileManager.default
        let home = locations.home

        /// What the scan found so far, largest first; a cancelled scan stops with it after the step it is in.
        func found() -> JunkScanResult {
            JunkScanResult(items: discoveredItems.sorted { $0.sizeBytes > $1.sizeBytes })
        }

        onProgress(0.06)

        // 1. User Caches (~/Library/Caches + ~/Library/Containers/*/Data/Library/Caches)
        let userCachesURL = home.appendingPathComponent("Library/Caches")
        discoveredItems.append(
            contentsOf: scanDirectory(
                userCachesURL,
                category: .userCache,
                autoSelect: true,
                minSize: 64 * 1024,
                excludedNames: Self.aiExcludedCacheNames
            )
        )
        let containers = containerFolders(home: home)
        discoveredItems.append(contentsOf: scanContainerCaches(containers))
        guard !Task.isCancelled else { return found() }
        onProgress(0.22)

        // 2. System Caches (coresymbolicationd's cache, as the daemon counts it, and /Library/Caches)
        if let size = symbolCache(), size.bytes >= 64 * 1024 {
            discoveredItems.append(
                JunkItem(
                    url: locations.symbolCache, sizeBytes: size.bytes, category: .systemCache,
                    isSafeToAutoSelect: true, itemCount: size.count, customTitle: "com.apple.coresymbolicationd"))
        }
        let systemCachesURL = locations.library.appendingPathComponent("Caches")
        discoveredItems.append(
            contentsOf: scanSystemCachesDirectory(systemCachesURL)
        )
        guard !Task.isCancelled else { return found() }
        onProgress(0.34)

        // 3. User Logs (~/Library/Logs) & System Logs (/Library/Logs, /private/var/log)
        let userLogsURL = home.appendingPathComponent("Library/Logs")
        let systemLogsURL = locations.library.appendingPathComponent("Logs")
        let varLogsURL = locations.varLog
        discoveredItems.append(
            contentsOf: scanDirectory(
                userLogsURL,
                category: .userLogs,
                autoSelect: true,
                minSize: 8 * 1024,
                excludedNames: Self.excludedUserLogNames
            )
        )
        discoveredItems.append(contentsOf: scanContainerLogs(containers))
        discoveredItems.append(
            contentsOf: scanDirectory(systemLogsURL, category: .systemLogs, autoSelect: true, minSize: 16 * 1024)
        )
        discoveredItems.append(
            contentsOf: scanDirectory(
                varLogsURL,
                category: .systemLogs,
                autoSelect: true,
                minSize: 16 * 1024,
                excludedNames: Self.excludedVarLogNames
            )
        )
        guard !Task.isCancelled else { return found() }
        onProgress(0.48)

        // 4. Xcode developer data
        let xcodeDeveloperURL = home.appendingPathComponent("Library/Developer/Xcode")
        let derivedDataURL = xcodeDeveloperURL.appendingPathComponent("DerivedData")
        let archivesURL = xcodeDeveloperURL.appendingPathComponent("Archives")
        let simulatorCachesURL = home.appendingPathComponent("Library/Developer/CoreSimulator/Caches")
        let xcodeCacheURL = home.appendingPathComponent("Library/Caches/com.apple.dt.Xcode")

        discoveredItems.append(
            contentsOf: scanDirectory(
                derivedDataURL,
                category: .xcodeDerivedData,
                autoSelect: false,
                minSize: 128 * 1024
            )
        )
        discoveredItems.append(
            contentsOf: scanDirectory(
                archivesURL,
                category: .xcodeArchives,
                autoSelect: false,
                minSize: 128 * 1024
            )
        )
        discoveredItems.append(
            contentsOf: scanDirectory(
                simulatorCachesURL,
                category: .xcodeSimulators,
                autoSelect: false,
                minSize: 128 * 1024
            )
        )
        if fileManager.fileExists(atPath: xcodeCacheURL.path),
            let item = measuredItem(
                xcodeCacheURL, category: .xcodeDerivedData, autoSelect: false, minSize: 64 * 1024,
                title: "Xcode Caches")
        {
            discoveredItems.append(item)
        }
        guard !Task.isCancelled else { return found() }
        onProgress(0.64)

        // 5. AI Files (Claude Code /private/tmp/claude-*, Claude Desktop, Antigravity/Gemini, Codex, Cursor, OpenCode, Local Models)
        discoveredItems.append(contentsOf: scanAIFiles(home: home))
        guard !Task.isCancelled else { return found() }
        onProgress(0.72)

        // 6. Universal Binaries: the code apps in /Applications and ~/Applications carry for other processors, which
        // Clean cuts out of a checked copy (ADR-CLARIFY-2026-10-30-004), listed only where this Mac's copy step cuts
        // (ADR-CLARIFY-2026-12-01-002)
        discoveredItems.append(contentsOf: await scanUniversalApps())
        guard !Task.isCancelled else { return found() }
        onProgress(0.80)

        // 7. Broken Login Items & Preferences
        discoveredItems.append(contentsOf: scanBrokenLoginItemsAndPreferences(home: home))
        guard !Task.isCancelled else { return found() }
        onProgress(0.88)

        // 8. Trash Folders & Incomplete Downloads
        discoveredItems.append(contentsOf: scanTrashFolders(home: home))

        let downloadsURL = home.appendingPathComponent("Downloads")
        discoveredItems.append(contentsOf: scanIncompleteDownloads(in: downloadsURL))
        guard !Task.isCancelled else { return found() }
        onProgress(1.0)

        return found()
    }

    public func cleanItems(_ items: [JunkItem]) async -> [RemovalOutcome] {
        let homeTrashPrefix = FileManager.default.homeDirectoryForCurrentUser.standardized.path + "/.Trash"
        var statuses = [RemovalOutcome.Status?](repeating: nil, count: items.count)
        var rootSteps: [(index: Int, step: RootStep)] = []

        for (index, item) in items.enumerated() {
            switch await cleanPlan(for: item, homeTrashPrefix: homeTrashPrefix) {
            case .done(let status): statuses[index] = status
            case .asRoot(let step): rootSteps.append((index, step))
            }
        }

        // Every step only root may take runs in one script, so macOS asks for the password once.
        let results = await administrator.run(rootSteps.map(\.step.commands), prompt: Self.administratorPrompt)
        for ((index, step), result) in zip(rootSteps, results) {
            statuses[index] = step.finish(result)
        }
        return zip(items, statuses).map { RemovalOutcome(url: $0.url, status: $1 ?? .failed(.other)) }
    }

    /// The words of the administrator's password dialog.
    private static var administratorPrompt: String {
        String(localized: "Clarify needs an administrator's password to clean what only an administrator can change.")
    }

    /// What a Clean does with one item: decides at once, or leaves a step to the administrator's script.
    private enum CleanPlan {
        case done(RemovalOutcome.Status)
        case asRoot(RootStep)
    }

    /// A step of the administrator's script, with what the user's process does once the script has run.
    private struct RootStep {
        let commands: String
        let finish: (AdministratorShell.StepResult) -> RemovalOutcome.Status
    }

    /// What cleaning `item` does: it moves the item to the Trash, freeing what its scan measured; it cuts an app of the
    /// user; it leaves coresymbolicationd's cache to the administrator's script; or it leaves the item, and says why.
    /// Nothing is counted for an item that stays.
    private func cleanPlan(for item: JunkItem, homeTrashPrefix: String) async -> CleanPlan {
        let standardized = item.url.standardized
        let path = standardized.path

        // An item already in a Trash stays there, as Clarify never empties the Trash: anything in ~/.Trash, and
        // whatever the scan lists as Trash folders, each volume's `.Trashes/<uid>` too.
        if item.category == .trashFolders || path == homeTrashPrefix || path.hasPrefix(homeTrashPrefix + "/") {
            return .done(.refused(.inTrash))
        }
        if item.category == .universalBinaries {
            return await thinPlan(for: item, app: standardized)
        }
        if item.category == .systemCache && path == locations.symbolCache.standardized.path {
            return await symbolCachePlan(for: item, cache: standardized)
        }
        // An app's files leave only with the app, in Apps' Uninstaller, or as the code Universal Binaries cuts.
        // An item under /Applications that reaches the cleanup another way is refused.
        if path.hasPrefix("/Applications/") {
            return .done(.refused(.inApplications))
        }
        guard !RemovalGuard.isProtected(standardized) else {
            return .done(.refused(.protectedLocation))
        }
        return .done(trashMover.remove(standardized, measure: { item.sizeBytes }))
    }

    /// coresymbolicationd's cache, which only root may move. When `ClarifyHelper` is enabled, it stages the cache's
    /// entries into `Locations.staging` over XPC without a password prompt; otherwise `AdministratorShell` asks once.
    /// In both cases this process, as the user, puts the staged folder in the Trash; when the Trash refuses it, the
    /// folder stays staged, the user's, and the outcome says where (ADR-CLARIFY-2026-11-30-001).
    private func symbolCachePlan(for item: JunkItem, cache: URL) async -> CleanPlan {
        guard TrashMover.isPresent(cache) else { return .done(.refused(.gone)) }
        let resolvedStagingBase =
            RemovalGuard.realPath(of: locations.staging.path) ?? locations.staging.standardized.path
        let resolvedStagingPrefix = resolvedStagingBase + "/clarify-symbols."
        let sent = Date()
        do {
            let stageResult = try await helperClient.stageSymbolCache()
            let moved = stageResult.stagedURL
            let movedPath = RemovalGuard.realPath(of: moved.path) ?? moved.standardized.path
            guard movedPath.hasPrefix(resolvedStagingPrefix) else {
                return .done(.failed(.other))
            }
            let status = PrivilegedStaging.trash(moved, bytes: item.sizeBytes, trashMover: trashMover)
            guard case .moved = status, stageResult.partialError != nil else { return .done(status) }
            return .done(.failed(.other))
        } catch PrivilegedHelperError.unavailable {
            // Fall back to AdministratorShell below.
        } catch PrivilegedHelperError.outcomeUnknown {
            // The request may have staged the cache: never run it again, look for what moved (D13).
            return .done(
                PrivilegedStaging.unknownSymbolCacheOutcome(
                    cache: cache, sentAt: sent, staging: locations.staging, bytes: item.sizeBytes,
                    trashMover: trashMover))
        } catch {
            return .done(.failed(.other))
        }

        let staging = locations.staging.standardized.path + "/clarify-symbols."
        let step = AdministratorShell.symbolCacheStep(
            cache: cache, staging: locations.staging, name: "com.apple.coresymbolicationd \(Self.trashStamp())",
            owner: Self.user, restart: "/usr/bin/killall coresymbolicationd")
        let trashMover = trashMover
        return .asRoot(
            RootStep(commands: step) { outcome in
                guard outcome.result != .notRun else { return .refused(.administratorDeclined) }
                // The folder the script said, which must be the one it made: a staging folder of its own.
                guard let said = outcome.said.last, URL(fileURLWithPath: said).standardized.path.hasPrefix(staging)
                else { return .failed(.other) }
                let status = PrivilegedStaging.trash(
                    URL(fileURLWithPath: said), bytes: item.sizeBytes, trashMover: trashMover)
                guard case .moved = status else { return status }
                return outcome.result == .done ? status : .failed(.other)
            })
    }

    /// What cleaning `app`'s Universal Binaries row does. Only an app of the user, right inside a folder of apps, that
    /// `RemovalGuard` lets through, is cut, and never while it or an app inside it is open. The copy that keeps this
    /// Mac's code must pass its signature check before anything changes; the app is checked for being open again just
    /// before the swap, as the copy takes a while.
    private func thinPlan(for item: JunkItem, app: URL) async -> CleanPlan {
        let folder = app.deletingLastPathComponent().resolvingSymlinksInPath().path
        guard app.pathExtension == "app", appFolders().contains(folder) else {
            return .done(.refused(.protectedLocation))
        }
        if TrashMover.isSymbolicLink(app) {
            return .done(.refused(.link))
        }
        guard TrashMover.isPresent(app) else { return .done(.refused(.gone)) }
        guard !RemovalGuard.isProtected(app) else { return .done(.refused(.protectedLocation)) }
        guard thinner.owner(app)?.user == Self.user.user else { return .done(.refused(.installedForAllUsers)) }
        if isOpen(app) {
            return .done(.refused(.appRunning))
        }
        guard let copy = await thinner.makeCopy(app, thinner.processor) else { return .done(.failed(.cutFailed)) }
        guard thinner.isValidlySigned(copy) else {
            thinner.discard(copy)
            return .done(.refused(.signatureWouldBreak))
        }
        if isOpen(app) {
            thinner.discard(copy)
            return .done(.refused(.appRunning))
        }
        do {
            try thinner.swap(app, copy)
            return .done(.moved(bytes: item.sizeBytes))
        } catch AppThinner.SwapError.leftInTrash {
            thinner.discard(copy)
            return .done(.failed(.leftInTrash))
        } catch {
            thinner.discard(copy)
            return .done(.failed(TrashMover.isPermissionDenied(error) ? .cutNotAllowed : .cutFailed))
        }
    }

    /// Whether `app`, or an app inside it such as a helper, is open.
    private func isOpen(_ app: URL) -> Bool {
        let path = app.resolvingSymlinksInPath().path
        return thinner.openApps().contains { $0 == path || $0.hasPrefix(path + "/") }
    }

    /// The real paths of the folders of apps, each once: a `~/Applications` that links to `/Applications` adds nothing.
    private func appFolders() -> [String] {
        var seen = Set<String>()
        return locations.applications.compactMap { folder in
            let path = folder.resolvingSymlinksInPath().path
            return seen.insert(path).inserted ? path : nil
        }
    }

    /// This user and their group, who get what the administrator's script moves.
    private static var user: AdministratorShell.Owner {
        AdministratorShell.Owner(user: getuid(), group: getgid())
    }

    /// Now, as the name of a folder in the Trash takes it.
    private static func trashStamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: Date())
    }

    // MARK: - Universal Binaries

    /// The apps of the user right inside each folder of apps, each folder read once, that carry code for other
    /// processors than this Mac's, with the bytes of that code: never Apple's apps or Clarify, never an app installed
    /// for all users, never through a link, and only from 64 KiB of such code. Once it has read them, and only when it
    /// found one and was not stopped, it asks once whether this Mac's copy step cuts (`AppThinner.canCut`): a copy step
    /// that keeps another processor's code lists none, as Clean could cut none; one that could not be asked lists them,
    /// as each Clean still checks its copy (ADR-CLARIFY-2026-12-01-002).
    private func scanUniversalApps() async -> [JunkItem] {
        var items: [JunkItem] = []
        for folder in appFolders() {
            let apps =
                (try? FileManager.default.contentsOfDirectory(
                    at: URL(fileURLWithPath: folder), includingPropertiesForKeys: [.isSymbolicLinkKey],
                    options: [.skipsHiddenFiles])) ?? []
            for app in apps where app.pathExtension == "app" {
                if Task.isCancelled { break }
                if (try? app.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    continue
                }
                guard !SafetyExclusionPolicy.isProtected(url: app), thinner.owner(app)?.user == Self.user.user else {
                    continue
                }
                let identifier = Bundle(url: app)?.bundleIdentifier ?? ""
                if identifier.hasPrefix("com.apple.") || identifier.hasPrefix("com.lucasvu-labs.clarify") {
                    continue
                }
                guard let code = UniversalBinaries.measure(app: app, keeping: thinner.processor),
                    code.bytes >= 64 * 1024
                else { continue }
                items.append(
                    JunkItem(
                        url: app, sizeBytes: code.bytes, category: .universalBinaries, isSafeToAutoSelect: false,
                        itemCount: code.files, customTitle: app.lastPathComponent))
            }
        }
        guard !items.isEmpty, !Task.isCancelled, await thinner.canCut(thinner.processor) != false else { return [] }
        return items
    }

    // MARK: - System Caches (iconservices.store index + /Library/Caches)

    private func scanSystemCachesDirectory(_ rootURL: URL) -> [JunkItem] {
        let fileManager = FileManager.default
        guard
            let contents = try? fileManager.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )
        else { return [] }

        var items: [JunkItem] = []
        for fileURL in contents {
            if Task.isCancelled { break }
            let name = fileURL.lastPathComponent
            if name == ".DS_Store" || name == ".localized" { continue }
            if (try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                continue
            }

            if name == "com.apple.iconservices.store" {
                let iconMetrics = measureIconServicesStore(at: fileURL)
                if iconMetrics.bytes >= 64 * 1024 {
                    items.append(
                        JunkItem(
                            url: fileURL,
                            sizeBytes: iconMetrics.bytes,
                            category: .systemCache,
                            isSafeToAutoSelect: true,
                            itemCount: iconMetrics.count,
                            customTitle: "com.apple.iconservices.store"
                        )
                    )
                }
                continue
            }

            guard !SafetyExclusionPolicy.isProtected(url: fileURL) else { continue }
            if let item = measuredItem(
                fileURL, category: .systemCache, autoSelect: true, minSize: 64 * 1024)
            {
                items.append(item)
            }
        }
        return items
    }

    private func measureIconServicesStore(at storeURL: URL) -> (bytes: Int64, count: Int) {
        var st = stat()
        guard stat(storeURL.path, &st) == 0 else { return (0, 0) }
        let totalDirEntries = max(1, Int(st.st_size) / 32 - 2)

        // Read DARWIN_USER_CACHE_DIR/com.apple.iconservices/store.index to stat individual .isdata entries
        let indexURL = URL(fileURLWithPath: NSTemporaryDirectory())
            .deletingLastPathComponent()
            .appendingPathComponent("C/com.apple.iconservices/store.index")
        guard let data = try? Data(contentsOf: indexURL), data.count > 32132 else {
            return (0, 0)
        }

        var matchedCount = 0
        var matchedAllocatedBytes: Int64 = 0
        var seenUUIDs = Set<UUID>()
        let storePath = storeURL.path

        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            let limit = data.count - 16
            var offset = 32116
            while offset <= limit {
                let uuidBytes = uuid_t(
                    base[offset], base[offset + 1], base[offset + 2], base[offset + 3],
                    base[offset + 4], base[offset + 5], base[offset + 6], base[offset + 7],
                    base[offset + 8], base[offset + 9], base[offset + 10], base[offset + 11],
                    base[offset + 12], base[offset + 13], base[offset + 14], base[offset + 15]
                )
                let uuid = UUID(uuid: uuidBytes)
                if !seenUUIDs.contains(uuid) {
                    let candidatePath = "\(storePath)/\(uuid.uuidString).isdata"
                    var fileStat = stat()
                    if stat(candidatePath, &fileStat) == 0 {
                        seenUUIDs.insert(uuid)
                        matchedCount += 1
                        matchedAllocatedBytes += Int64(fileStat.st_blocks) * 512
                    }
                }
                offset += 152
            }
        }

        guard matchedCount > 0 else { return (0, 0) }
        let estimatedTotalBytes: Int64
        if totalDirEntries > matchedCount {
            estimatedTotalBytes = Int64(
                (Double(matchedAllocatedBytes) * Double(totalDirEntries)) / Double(matchedCount)
            )
        } else {
            estimatedTotalBytes = matchedAllocatedBytes
        }
        return (estimatedTotalBytes, max(totalDirEntries, matchedCount))
    }

    // MARK: - Container Caches & Logs

    /// The app containers in `home`'s `Library/Containers`, listed once a scan for their caches and their logs; none
    /// when the folder cannot be read.
    private func containerFolders(home: URL) -> [URL] {
        let containersURL = home.appendingPathComponent("Library/Containers")
        return
            (try? FileManager.default.contentsOfDirectory(
                at: containersURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: [.skipsHiddenFiles]
            )) ?? []
    }

    private func scanContainerCaches(_ containers: [URL]) -> [JunkItem] {
        let fileManager = FileManager.default
        var items: [JunkItem] = []
        for containerURL in containers {
            let bundleID = containerURL.lastPathComponent
            if Self.aiExcludedCacheNames.contains(bundleID) { continue }
            let cachesURL = containerURL.appendingPathComponent("Data/Library/Caches")
            if (try? cachesURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                continue
            }
            guard fileManager.fileExists(atPath: cachesURL.path) else { continue }
            if let item = measuredItem(
                cachesURL, category: .userCache, autoSelect: true, minSize: 256 * 1024,
                title: bundleID)
            {
                items.append(item)
            }
        }
        return items
    }

    private func scanContainerLogs(_ containers: [URL]) -> [JunkItem] {
        let fileManager = FileManager.default
        var items: [JunkItem] = []
        for containerURL in containers {
            let bundleID = containerURL.lastPathComponent
            let logsURL = containerURL.appendingPathComponent("Data/Library/Logs")
            if (try? logsURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                continue
            }
            guard fileManager.fileExists(atPath: logsURL.path) else { continue }
            if let item = measuredItem(
                logsURL, category: .userLogs, autoSelect: true, minSize: 16 * 1024, title: bundleID)
            {
                items.append(item)
            }
        }
        return items
    }

    // MARK: - AI Files (AI tools' caches and local models)

    private func scanAIFiles(home: URL) -> [JunkItem] {
        let fileManager = FileManager.default
        var results: [JunkItem] = []

        // 1. /private/tmp/claude-* and /private/tmp/codex* temporary agent footprints
        let privateTmpURL = locations.temporary
        if let tmpEntries = try? fileManager.contentsOfDirectory(
            at: privateTmpURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for entryURL in tmpEntries {
                let name = entryURL.lastPathComponent
                let isClaudeTmp = name.hasPrefix("claude-") || name == "claude"
                let isCodexTmp = name.hasPrefix("codex-browser-use") || name.hasPrefix("codex-")
                guard isClaudeTmp || isCodexTmp else { continue }
                if (try? entryURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    continue
                }
                if let item = measuredItem(
                    entryURL, category: .aiFiles, autoSelect: false, minSize: 16 * 1024,
                    title: isClaudeTmp ? "Claude Code Temporary Files (\(name))" : "Codex Temporary Files (\(name))")
                {
                    results.append(item)
                }
            }
        }

        // 2. User-home AI tool caches, logs, browser profiles & local models
        let aiPaths: [(String, String, Bool)] = [
            // Claude Code
            (".claude/debug", "Claude Code Debug Logs", false),
            (".claude/cache", "Claude Code Cache", false),
            (".claude/telemetry", "Claude Code Telemetry", false),
            (".claude/stats-cache.json", "Claude Code Stats Cache", false),
            (".claude/mcp-needs-auth-cache.json", "Claude Code MCP Auth Cache", false),
            (".claude/plugins/install-counts-cache.json", "Claude Code Plugin Cache", false),
            (".claude/shell-snapshots", "Claude Code Shell Snapshots", false),
            (".local/share/claude/versions", "Claude Code Stale Versions", false),
            ("Library/Caches/claude-cli-nodejs", "Claude CLI Cache", false),
            // Claude Desktop
            ("Library/Logs/Claude", "Claude Desktop Logs", false),
            ("Library/Caches/com.anthropic.claudefordesktop", "Claude Desktop Cache", false),
            ("Library/Caches/com.anthropic.claudefordesktop.ShipIt", "Claude Updater Cache", false),
            ("Library/Application Support/Claude/Cache", "Claude App Cache", false),
            ("Library/Application Support/Claude/Code Cache", "Claude Code Cache", false),
            ("Library/Application Support/Claude/GPUCache", "Claude GPU Cache", false),
            ("Library/Application Support/Claude/DawnCache", "Claude Dawn Cache", false),
            ("Library/Application Support/Claude/DawnGraphiteCache", "Claude Dawn Graphite Cache", false),
            ("Library/Application Support/Claude/DawnWebGPUCache", "Claude WebGPU Cache", false),
            ("Library/Application Support/Claude/GraphiteDawnCache", "Claude Graphite Cache", false),
            ("Library/Application Support/Claude/Service Worker/CacheStorage", "Claude Service Worker Cache", false),
            ("Library/Application Support/Claude/logs", "Claude Support Logs", false),
            // Gemini / Antigravity
            (".gemini/antigravity-browser-profile/Default/Cache", "Antigravity Browser Cache", false),
            (".gemini/antigravity-browser-profile/Default/Code Cache", "Antigravity Browser Code Cache", false),
            (".gemini/antigravity-browser-profile/Default/GPUCache", "Antigravity Browser GPU Cache", false),
            (".gemini/antigravity-browser-profile/Default/DawnGraphiteCache", "Antigravity Dawn Graphite Cache", false),
            (".gemini/antigravity-browser-profile/Default/DawnWebGPUCache", "Antigravity Dawn WebGPU Cache", false),
            (
                ".gemini/antigravity-browser-profile/Default/Service Worker/CacheStorage",
                "Antigravity Service Worker Cache", false
            ),
            (".gemini/antigravity-browser-profile/GraphiteDawnCache", "Antigravity Graphite Cache", false),
            (".gemini/antigravity-browser-profile/component_crx_cache", "Antigravity Component Cache", false),
            (".gemini/antigravity-browser-profile/extensions_crx_cache", "Antigravity Extensions Cache", false),
            ("Library/Caches/com.google.antigravity", "Gemini / Antigravity Cache", false),
            ("Library/Caches/com.google.antigravity.ShipIt", "Antigravity Updater Cache", false),
            ("Library/Application Support/Antigravity/Cache", "Antigravity App Cache", false),
            ("Library/Application Support/Antigravity/Code Cache", "Antigravity Code Cache", false),
            ("Library/Application Support/Antigravity/GPUCache", "Antigravity GPU Cache", false),
            ("Library/Application Support/Antigravity/DawnGraphiteCache", "Antigravity App Dawn Cache", false),
            ("Library/Application Support/Antigravity/DawnWebGPUCache", "Antigravity App WebGPU Cache", false),
            ("Library/Application Support/Antigravity/GraphiteDawnCache", "Antigravity App Graphite Cache", false),
            (
                "Library/Application Support/Antigravity/Service Worker/CacheStorage", "Antigravity App Service Worker",
                false
            ),
            ("Library/Application Support/Antigravity/logs", "Antigravity Logs", false),
            ("Library/Logs/Antigravity", "Antigravity System Logs", false),
            // Codex
            (".codex/cache/codex_apps_tools", "Codex Tools Cache", false),
            (".codex/cache/codex_apps_server_info", "Codex Server Cache", false),
            (".codex/tmp", "Codex Temporary Files", false),
            (".codex/log", "Codex Logs", false),
            ("Library/Caches/com.openai.codex", "Codex App Cache", false),
            // Cursor & OpenCode & Chrome DevTools MCP & Local Models
            (".local/share/cursor-agent", "Cursor Agent Data", false),
            ("Library/Caches/com.todesktop.230313mzl4w4u92", "Cursor IDE Cache", false),
            ("Library/Application Support/Cursor/logs", "Cursor Logs", false),
            ("Library/Application Support/Cursor/Cache", "Cursor App Cache", false),
            ("Library/Application Support/Cursor/Code Cache", "Cursor Code Cache", false),
            (".local/share/opencode/log", "OpenCode Logs", false),
            (".cache/opencode", "OpenCode Cache", false),
            (".cache/chrome-devtools-mcp", "Chrome DevTools MCP Cache", false),
            (".ollama/models", "Ollama Local Models", false),
            (".cache/huggingface", "HuggingFace Cache", false),
            (".cache/lm-studio", "LM Studio Models", false),
        ]

        for (relPath, label, autoSel) in aiPaths {
            let url = home.appendingPathComponent(relPath)
            if fileManager.fileExists(atPath: url.path),
                let item = measuredItem(
                    url, category: .aiFiles, autoSelect: autoSel, minSize: 4 * 1024, title: label)
            {
                results.append(item)
            }
        }

        return results
    }

    // MARK: - Trash Folders

    /// The Trash folders' items, listed for their size and never selected: Clarify never empties the Trash
    /// (ADR-CLARIFY-2026-10-29-004).
    private func scanTrashFolders(home: URL) -> [JunkItem] {
        var results: [JunkItem] = []
        let trashURL = home.appendingPathComponent(".Trash")
        results.append(
            contentsOf: scanDirectory(
                trashURL,
                category: .trashFolders,
                autoSelect: false,
                minSize: 1024,
                includeHidden: true
            )
        )

        // Mounted volume .Trashes/<uid>
        let uid = getuid()
        let volumesURL = locations.volumes
        if let volumes = try? FileManager.default.contentsOfDirectory(
            at: volumesURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for volURL in volumes {
                if (try? volURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    continue
                }
                let volTrashURL = volURL.appendingPathComponent(".Trashes/\(uid)")
                results.append(
                    contentsOf: scanDirectory(
                        volTrashURL,
                        category: .trashFolders,
                        autoSelect: false,
                        minSize: 1024,
                        includeHidden: true
                    )
                )
            }
        }

        return results
    }

    // MARK: - Helpers

    private func scanDirectory(
        _ rootURL: URL,
        category: JunkItem.Category,
        autoSelect: Bool,
        minSize: Int64,
        includeHidden: Bool = false,
        excludedNames: Set<String> = []
    ) -> [JunkItem] {
        let fileManager = FileManager.default
        let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        guard
            let contents = try? fileManager.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                options: options
            )
        else { return [] }

        var items: [JunkItem] = []
        for fileURL in contents {
            if Task.isCancelled { break }
            let name = fileURL.lastPathComponent
            if name == ".DS_Store" || name == ".localized" || excludedNames.contains(name) { continue }
            guard !SafetyExclusionPolicy.isProtected(url: fileURL) else { continue }
            if (try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                continue
            }
            if let item = measuredItem(
                fileURL, category: category, autoSelect: autoSelect, minSize: minSize)
            {
                items.append(item)
            }
        }
        return items
    }

    /// `url` as an item of `category`, measured over all its files, or nil when it holds less than `minSize` bytes.
    /// The caller has made its own checks first.
    private func measuredItem(
        _ url: URL, category: JunkItem.Category, autoSelect: Bool, minSize: Int64, title: String? = nil
    ) -> JunkItem? {
        let metrics = calculateTreeMetrics(url: url)
        guard metrics.bytes >= minSize else { return nil }
        return JunkItem(
            url: url, sizeBytes: metrics.bytes, category: category, isSafeToAutoSelect: autoSelect,
            itemCount: metrics.count, customTitle: title)
    }

    private func scanBrokenLoginItemsAndPreferences(home: URL) -> [JunkItem] {
        let fileManager = FileManager.default
        var results: [JunkItem] = []

        // Check ~/Library/LaunchAgents, /Library/LaunchAgents, and /Library/LaunchDaemons for broken plists
        let launchDirs: [URL] = [
            home.appendingPathComponent("Library/LaunchAgents"),
            locations.library.appendingPathComponent("LaunchAgents"),
            locations.library.appendingPathComponent("LaunchDaemons"),
        ]

        for dirURL in launchDirs {
            guard
                let plists = try? fileManager.contentsOfDirectory(
                    at: dirURL,
                    includingPropertiesForKeys: [
                        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey, .isSymbolicLinkKey,
                    ],
                    options: [.skipsHiddenFiles]
                )
            else { continue }

            for plistURL in plists where plistURL.pathExtension == "plist" {
                if (try? plistURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    continue
                }
                let vals = try? plistURL.resourceValues(forKeys: [
                    .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
                ])
                let allocatedSize = Int64(
                    vals?.totalFileAllocatedSize ?? vals?.fileAllocatedSize ?? vals?.fileSize ?? 4096
                )
                guard let data = try? Data(contentsOf: plistURL) else { continue }
                guard
                    let dict = try? PropertyListSerialization.propertyList(from: data, format: nil)
                        as? [String: Any]
                else {
                    results.append(
                        JunkItem(
                            url: plistURL,
                            sizeBytes: max(allocatedSize, 4096),
                            category: .brokenPreferences,
                            isSafeToAutoSelect: true
                        )
                    )
                    continue
                }
                let execPath: String? = {
                    if let prog = dict["Program"] as? String, !prog.isEmpty { return prog }
                    if let args = dict["ProgramArguments"] as? [String], let first = args.first, !first.isEmpty {
                        return first
                    }
                    return nil
                }()
                let isBroken: Bool
                if let execPath {
                    isBroken = execPath.hasPrefix("/") && !fileManager.fileExists(atPath: execPath)
                } else {
                    isBroken = true
                }
                if isBroken {
                    results.append(
                        JunkItem(
                            url: plistURL,
                            sizeBytes: max(allocatedSize, 4096),
                            category: .brokenPreferences,
                            isSafeToAutoSelect: true
                        )
                    )
                }
            }
        }

        // Check ~/Library/Preferences for corrupted .plist files
        let prefsURL = home.appendingPathComponent("Library/Preferences")
        if let plists = try? fileManager.contentsOfDirectory(
            at: prefsURL,
            includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) {
            for plistURL in plists where plistURL.pathExtension == "plist" {
                if (try? plistURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                    continue
                }
                guard
                    let vals = try? plistURL.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]),
                    let fileSize = vals.fileSize,
                    fileSize > 0 && fileSize < 512 * 1024
                else { continue }
                if let data = try? Data(contentsOf: plistURL),
                    (try? PropertyListSerialization.propertyList(from: data, format: nil)) == nil
                {
                    let alloc = Int64(vals.totalFileAllocatedSize ?? fileSize)
                    results.append(
                        JunkItem(
                            url: plistURL,
                            sizeBytes: alloc,
                            category: .brokenPreferences,
                            isSafeToAutoSelect: true
                        )
                    )
                }
            }
        }

        return results
    }

    private func scanIncompleteDownloads(in directoryURL: URL) -> [JunkItem] {
        let fileManager = FileManager.default
        let suffixes = [".crdownload", ".download", ".part"]
        guard
            let files = try? fileManager.contentsOfDirectory(
                at: directoryURL,
                includingPropertiesForKeys: [
                    .fileSizeKey, .contentModificationDateKey, .isSymbolicLinkKey, .isDirectoryKey,
                ]
            )
        else { return [] }

        var items: [JunkItem] = []
        let now = Date()
        for file in files {
            if (try? file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                continue
            }
            if suffixes.contains(where: { file.path.hasSuffix($0) }) {
                if let resourceValues = try? file.resourceValues(forKeys: [
                    .fileSizeKey, .contentModificationDateKey, .isDirectoryKey,
                ]),
                    let modDate = resourceValues.contentModificationDate,
                    now.timeIntervalSince(modDate) > 86400
                {
                    // A partial download can be a folder, as Safari's .download is: it counts its files' bytes.
                    let size =
                        resourceValues.isDirectory == true
                        ? calculateTreeMetrics(url: file, useLogicalSize: true).bytes
                        : Int64(resourceValues.fileSize ?? 0)
                    items.append(
                        JunkItem(url: file, sizeBytes: size, category: .brokenDownloads, isSafeToAutoSelect: true))
                }
            }
        }
        return items
    }

    /// The bytes and files of `url`, every file counted: a cap would measure a large folder short, as one on Claude
    /// Code's temporary files did, by 16.8 GB (spec 30-012).
    private func calculateTreeMetrics(url: URL, useLogicalSize: Bool = false) -> (bytes: Int64, count: Int) {
        DirectoryMetrics.measure(url, maxFiles: .max, size: useLogicalSize ? .logical : .allocated)
    }
}
