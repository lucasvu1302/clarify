import Foundation

/// Coordinator for Checkup: a 5-pillar scan and cleanup
public actor CheckupUseCase {
    private let junkScanner: any JunkScanning
    private let performanceEngine: any PerformanceMaintaining
    private let fileReviewEngine: any FileReviewScanning
    private let protectionScanner: any PersistenceScanning
    private let applicationsEngine: any ApplicationsManaging
    private let settings: any SettingsRepository
    private let sounds: any SoundFeedback

    public init(
        junkScanner: any JunkScanning,
        performanceEngine: any PerformanceMaintaining,
        fileReviewEngine: any FileReviewScanning,
        protectionScanner: any PersistenceScanning,
        applicationsEngine: any ApplicationsManaging,
        settings: any SettingsRepository,
        sounds: any SoundFeedback
    ) {
        self.junkScanner = junkScanner
        self.performanceEngine = performanceEngine
        self.fileReviewEngine = fileReviewEngine
        self.protectionScanner = protectionScanner
        self.applicationsEngine = applicationsEngine
        self.settings = settings
        self.sounds = sounds
    }

    public struct PartialMetrics: Sendable, Equatable {
        public var junkBytesReclaimable: Int64?
        public var threatsDetectedCount: Int?
        public var optimizationTasksCount: Int?
        public var appUpdatesCount: Int?
        public var fileReviewBytesFound: Int64?
        /// The pillars the scan skipped, as Settings turns them off: their numbers are not coming.
        public var skipped: Set<CheckupPillar>

        public init(
            junkBytesReclaimable: Int64? = nil,
            threatsDetectedCount: Int? = nil,
            optimizationTasksCount: Int? = nil,
            appUpdatesCount: Int? = nil,
            fileReviewBytesFound: Int64? = nil,
            skipped: Set<CheckupPillar> = []
        ) {
            self.junkBytesReclaimable = junkBytesReclaimable
            self.threatsDetectedCount = threatsDetectedCount
            self.optimizationTasksCount = optimizationTasksCount
            self.appUpdatesCount = appUpdatesCount
            self.fileReviewBytesFound = fileReviewBytesFound
            self.skipped = skipped
        }
    }

    public func executeCheckupScan(
        minimumStepDurationNanoseconds: UInt64 = 0,
        onPartialMetrics: (@Sendable (PartialMetrics) -> Void)? = nil,
        onProgress: @Sendable @escaping (Double, String) -> Void
    ) async -> CheckupReport {
        await MainActor.run { sounds.play(.scanStarted) }
        let enabledNodes = settings.enabledScanningNodes()
        let junkSweepEnabled = enabledNodes.contains(CheckupPillar.junkSweep.rawValue)
        let securityEnabled = enabledNodes.contains(CheckupPillar.security.rawValue)
        let upkeepEnabled = enabledNodes.contains(CheckupPillar.upkeep.rawValue)
        let appsEnabled = enabledNodes.contains(CheckupPillar.apps.rawValue)
        let fileReviewEnabled = enabledNodes.contains(CheckupPillar.fileReview.rawValue)

        // A pillar turned off sends no number: the screen shows it skipped (ADR-CLARIFY-2026-10-29-004).
        var partial = PartialMetrics()
        func send(_ pillar: CheckupPillar, enabled: Bool) {
            if !enabled { partial.skipped.insert(pillar) }
            onPartialMetrics?(partial)
        }

        func waitRemainder(since startNs: UInt64) async {
            guard minimumStepDurationNanoseconds > 0, !Task.isCancelled else { return }
            let elapsed = DispatchTime.now().uptimeNanoseconds &- startNs
            if elapsed < minimumStepDurationNanoseconds {
                try? await Task.sleep(nanoseconds: minimumStepDurationNanoseconds - elapsed)
            }
        }

        /// Reports a step's first progress and message, runs it, then waits out the step's least time; nil when the
        /// scan was cancelled before the step or during it, as the scan then stops.
        func runStep<T>(start: Double, message: String, _ body: () async -> T) async -> T? {
            guard !Task.isCancelled else { return nil }
            let startNs = DispatchTime.now().uptimeNanoseconds
            onProgress(start, message)
            let result = await body()
            await waitRemainder(since: startNs)
            return Task.isCancelled ? nil : result
        }

        /// What a pillar turned off in Settings gets from its step: no scan, only the last report a scan would send.
        func skipped<T>(_ report: (Double) -> Void, _ nothing: T) -> T {
            report(1.0)
            return nothing
        }

        // Step 1: Cleanup (0.00 ..< 0.25)
        let junkProgress: @Sendable (Double) -> Void = { p in
            onProgress(0.08 + p * 0.16, "Analyzing ~/Library/Caches & Xcode DerivedData...")
        }
        guard
            let junkRes = await runStep(
                start: 0.06, message: "Scanning system & AI caches...",
                {
                    guard junkSweepEnabled else { return skipped(junkProgress, JunkScanResult(items: [])) }
                    return await junkScanner.scanAllJunk(onProgress: junkProgress)
                })
        else { return Self.stoppedReport() }

        let nonIgnoredJunkItems: [JunkItem] =
            junkSweepEnabled
            ? Self.notIgnored(junkRes.items, path: \.url.path, in: settings)
            : []
        let junkBytes = nonIgnoredJunkItems.reduce(Int64(0)) { $0 + $1.sizeBytes }
        partial.junkBytesReclaimable = junkSweepEnabled ? junkBytes : nil
        send(.junkSweep, enabled: junkSweepEnabled)

        // Step 2: Protection (0.25 ..< 0.45)
        let protectionProgress: @Sendable (Double) -> Void = { p in
            onProgress(0.28 + p * 0.16, "Checking LaunchAgents, LaunchDaemons and their code signatures...")
        }
        guard
            let protIssues = await runStep(
                start: 0.26, message: "Checking LaunchAgents, LaunchDaemons and their code signatures...",
                {
                    guard securityEnabled else { return skipped(protectionProgress, [PersistenceItem]()) }
                    return await protectionScanner.scanBackgroundPersistence(onProgress: protectionProgress)
                })
        else { return Self.stoppedReport() }

        let filteredProtIssues =
            securityEnabled
            ? Self.notIgnored(protIssues, path: \.path.path, in: settings)
            : []
        partial.threatsDetectedCount = securityEnabled ? filteredProtIssues.count : nil
        send(.security, enabled: securityEnabled)

        // Step 3: Performance (0.45 ..< 0.65)
        let performanceProgress: @Sendable (Double) -> Void = { p in
            onProgress(0.48 + p * 0.16, "Preparing maintenance tasks.")
        }
        guard
            let perfRes = await runStep(
                start: 0.46, message: "Preparing maintenance tasks.",
                {
                    guard upkeepEnabled else { return skipped(performanceProgress, Self.noPerformanceAudit) }
                    // The tasks alone: Checkup shows no startup item, so it asks for no login item (spec 30-007).
                    return await performanceEngine.evaluateMaintenanceTasks(onProgress: performanceProgress)
                })
        else { return Self.stoppedReport() }

        partial.optimizationTasksCount = upkeepEnabled ? perfRes.availableTaskCount : nil
        send(.upkeep, enabled: upkeepEnabled)

        // Step 4: Applications (0.65 ..< 0.82)
        let applicationsProgress: @Sendable (Double) -> Void = { p in
            onProgress(0.68 + p * 0.13, "Comparing app versions with new releases.")
        }
        guard
            let appsList = await runStep(
                start: 0.66, message: "Comparing app versions with new releases.",
                {
                    guard appsEnabled else { return skipped(applicationsProgress, [InstalledAppInfo]()) }
                    return await applicationsEngine.scanInstalledApplications(onProgress: applicationsProgress)
                })
        else { return Self.stoppedReport() }

        let filteredApps =
            appsEnabled
            ? Self.notIgnored(appsList, path: \.bundleURL.path, in: settings)
            : []
        // No update check runs while Applications is off, so there is no count (ADR-CLARIFY-2026-10-29-004).
        let appsWithUpdates =
            appsEnabled
            ? Self.appsWithUpdates(filteredApps, skippedVersions: settings.loadSkippedAppUpdates())
            : nil
        partial.appUpdatesCount = appsWithUpdates?.count
        send(.apps, enabled: appsEnabled)

        // Step 5: File Review (0.82 ..< 1.00)
        let fileReviewProgress: @Sendable (String, Double) -> Void = { status, p in onProgress(0.84 + p * 0.14, status)
        }
        guard
            let fileReviewRes = await runStep(
                start: 0.83, message: "Looking for large files that take up space",
                {
                    guard fileReviewEnabled else {
                        return skipped(
                            { fileReviewProgress("Looking for large files that take up space", $0) },
                            Self.noReviewFiles)
                    }
                    // The large unopened files and the downloads its review lists, and no duplicate or look-alike photo,
                    // which it would only drop (spec 30-011).
                    return await fileReviewEngine.scanLargeUnopenedFiles(
                        in: [FileManager.default.homeDirectoryForCurrentUser], onProgress: fileReviewProgress)
                })
        else { return Self.stoppedReport() }

        let filteredReviewFiles =
            fileReviewEnabled
            ? Self.notIgnored(fileReviewRes.largeUnopenedFiles, path: \.url.path, in: settings)
            : []
        // The files File Review's review lists, and no duplicate or look-alike photo it does not (spec 30-005, R3).
        let fileReviewBytes = filteredReviewFiles.reduce(Int64(0)) { $0 + $1.sizeBytes }
        partial.fileReviewBytesFound = fileReviewEnabled ? fileReviewBytes : nil
        send(.fileReview, enabled: fileReviewEnabled)

        guard !Task.isCancelled else { return Self.stoppedReport() }
        onProgress(1.0, "Checkup scan complete")
        await MainActor.run { sounds.play(.scanCompleted) }

        return CheckupReportBuilder(
            junkSweepEnabled: junkSweepEnabled, securityEnabled: securityEnabled,
            upkeepEnabled: upkeepEnabled, fileReviewEnabled: fileReviewEnabled,
            nonIgnoredJunkItems: nonIgnoredJunkItems, junkBytes: junkBytes, filteredProtIssues: filteredProtIssues,
            perfRes: perfRes, appsWithUpdates: appsWithUpdates, filteredReviewFiles: filteredReviewFiles,
            fileReviewBytes: fileReviewBytes
        ).report(at: Date())
    }

    /// The apps of `apps` with an update, one per bundle id whatever its case, the copy in /Applications/ when there
    /// are two, by name and apps of one name by bundle id: as the Applications screen lists them.
    static func appsWithUpdates(
        _ apps: [InstalledAppInfo], skippedVersions: [String: String] = [:]
    ) -> [InstalledAppInfo] {
        var byBundleID: [String: InstalledAppInfo] = [:]
        for app in apps where app.hasUpdateAvailable && !app.isUpdateSkipped(in: skippedVersions) {
            let id = app.bundleIdentifier.lowercased()
            if let kept = byBundleID[id],
                !(app.bundleURL.path.hasPrefix("/Applications/") && !kept.bundleURL.path.hasPrefix("/Applications/"))
            {
                continue
            }
            byBundleID[id] = app
        }
        return byBundleID.values.sorted {
            let order = $0.displayName.localizedCaseInsensitiveCompare($1.displayName)
            if order != .orderedSame { return order == .orderedAscending }
            return $0.bundleIdentifier.lowercased() < $1.bundleIdentifier.lowercased()
        }
    }

    /// What a pillar turned off finds: nothing.
    private static let noPerformanceAudit = PerformanceAuditSummary(availableTasks: [], tasks: [], startupItems: [])
    private static let noReviewFiles = FileReviewScanResult(
        largeUnopenedItems: [], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [])

    /// The report of a scan cancelled before its end, which the screen that cancelled it drops: nothing found.
    private static func stoppedReport() -> CheckupReport {
        CheckupReportBuilder(
            junkSweepEnabled: false, securityEnabled: false, upkeepEnabled: false, fileReviewEnabled: false,
            nonIgnoredJunkItems: [], junkBytes: 0, filteredProtIssues: [], perfRes: noPerformanceAudit,
            appsWithUpdates: nil, filteredReviewFiles: [], fileReviewBytes: 0
        ).report(at: Date())
    }

    /// The items whose path the ignore list leaves in, in their order. The list is read once for all of them.
    private static func notIgnored<Item>(
        _ items: [Item], path: (Item) -> String, in settings: any SettingsRepository
    ) -> [Item] {
        let ignored = IgnoreList(settings.loadIgnoredPaths())
        return items.filter { !ignored.contains(path($0)) }
    }

    /// Cleans `junkItems`, the junk the review left ticked, and plays the completion sound. The use case keeps
    /// nothing from its scan, so any instance cleans what it is handed, as the shell builds a new one each time it
    /// draws.
    public func executeCheckupCleanup(
        junkItems: [JunkItem], onProgress: @Sendable @escaping (Double) -> Void
    ) async -> [RemovalOutcome] {
        onProgress(0.15)
        var cleaned: [RemovalOutcome] = []
        if !junkItems.isEmpty {
            cleaned = await junkScanner.cleanItems(junkItems)
        }
        onProgress(1.0)
        await MainActor.run { sounds.play(.cleanCompleted) }
        return cleaned
    }
}
