import ClarifyDomain
import Foundation

// Fakes of the Domain ports for the tests. None of them touches the Mac: no files, no processes,
// no permission prompts and no sounds. Given a `PortCallLog`, each one records the methods it runs.

/// The port methods the fakes ran, in order and from any thread, so a test can show what a screen asked for.
public final class PortCallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var names: [String] = []

    public init() {}

    /// The methods called so far, such as `scanAllJunk(onProgress:)`.
    public var calls: [String] {
        lock.withLock { names }
    }

    public func record(_ method: String = #function) {
        lock.withLock { names.append(method) }
    }
}

public struct FakeJunkScanner: JunkScanning {
    public var result: JunkScanResult
    public var log: PortCallLog?

    public init(result: JunkScanResult = JunkScanResult(items: []), log: PortCallLog? = nil) {
        self.result = result
        self.log = log
    }

    public func scanAllJunk(onProgress: @Sendable @escaping (Double) -> Void) async -> JunkScanResult {
        log?.record()
        onProgress(1.0)
        return result
    }

    public func cleanItems(_ items: [JunkItem]) async -> [RemovalOutcome] {
        log?.record()
        return items.map { RemovalOutcome(url: $0.url, status: .moved(bytes: $0.sizeBytes)) }
    }
}

public struct FakePersistenceScanner: PersistenceScanning {
    public var suspicious: [PersistenceItem]
    public var all: [PersistenceItem]
    public var log: PortCallLog?

    public init(suspicious: [PersistenceItem] = [], all: [PersistenceItem] = [], log: PortCallLog? = nil) {
        self.suspicious = suspicious
        self.all = all
        self.log = log
    }

    public func scanBackgroundPersistence(onProgress: @Sendable @escaping (Double) -> Void) async -> [PersistenceItem] {
        log?.record()
        onProgress(1.0)
        return suspicious
    }

    public func scanAllPersistenceItems(onProgress: @Sendable @escaping (Double) -> Void) async -> [PersistenceItem] {
        log?.record()
        onProgress(1.0)
        return all
    }

    /// Clears nothing and records nothing, and reports every list emptied, holding no item before.
    public func clearRecentItems(_ lists: [RecentItemsList]) async -> [RecentItemsList: Int] {
        Dictionary(lists.map { ($0, 0) }) { first, _ in first }
    }

    /// Removes nothing and records nothing, and reports every threat removed.
    public func removeThreats(_ threats: [PersistenceItem]) async -> [ThreatRemovalOutcome] {
        threats.map { ThreatRemovalOutcome(threatID: $0.id, status: .removed) }
    }

    /// Removes nothing and records nothing, and reports every Chrome trace removed, holding no item before.
    public func removeChromeTraces(_ traces: [ChromeTrace]) async -> [ChromeTrace: Int] {
        Dictionary(traces.map { ($0, 0) }) { first, _ in first }
    }
}

/// Answers which apps are open from `running`, and records each app it is asked to quit: an app in `quitting` leaves
/// the open apps when asked, any other stays open. It quits no real app. As `RunningAppQuitter` does, it lists each
/// ticked copy once, by that copy's own path and name, and a request to quit a copy quits the processes of that copy
/// only (`AppProcessMatch`).
public final class FakeAppQuitter: AppQuitting, @unchecked Sendable {
    public let log: PortCallLog?
    private let lock = NSLock()
    private var open: [RunningApp]
    private let quitting: Set<String>
    private var asked: [String] = []

    public init(running: [RunningApp] = [], quitting: Set<String> = [], log: PortCallLog? = nil) {
        self.open = running
        self.quitting = quitting
        self.log = log
    }

    /// The bundle ids each request to quit named, in order.
    public var quitRequests: [String] {
        lock.withLock { asked }
    }

    /// Lets the app with `bundleID` leave the open apps, as when the user quits it.
    public func close(_ bundleID: String) {
        lock.withLock { open.removeAll { $0.bundleID == bundleID } }
    }

    public func runningApps(among bundleIDs: [String]) async -> [RunningApp] {
        log?.record()
        var listed: Set<String> = []
        return lock.withLock {
            bundleIDs.compactMap { id in listed.insert(id).inserted ? open.first { $0.bundleID == id } : nil }
        }
    }

    public func quit(_ bundleID: String, timeout: Duration) async -> Bool {
        log?.record()
        return lock.withLock {
            asked.append(bundleID)
            if quitting.contains(bundleID) { open.removeAll { $0.bundleID == bundleID } }
            return !open.contains { $0.bundleID == bundleID }
        }
    }

    public func runningApps(matching targets: [AppBundleTarget]) async -> [RunningApp] {
        log?.record()
        var seen: Set<String> = []
        return lock.withLock {
            targets.compactMap { target in
                guard seen.insert(target.bundleURL.standardizedFileURL.path).inserted,
                    let matched = open.first(where: { Self.belongs($0, to: target) })
                else { return nil }
                return RunningApp(
                    bundleID: target.bundleID.isEmpty ? target.bundleURL.path : target.bundleID,
                    name: target.displayName.isEmpty ? matched.name : target.displayName,
                    path: target.bundleURL.path)
            }
        }
    }

    public func quit(_ target: AppBundleTarget, timeout: Duration) async -> Bool {
        log?.record()
        return lock.withLock {
            asked.append(target.bundleID)
            if quitting.contains(target.bundleID) { open.removeAll { Self.belongs($0, to: target) } }
            return !open.contains { Self.belongs($0, to: target) }
        }
    }

    /// Whether the open `app` is a process of `target`'s copy.
    private static func belongs(_ app: RunningApp, to target: AppBundleTarget) -> Bool {
        AppProcessMatch.belongs(
            processBundleID: app.bundleID, processBundleURL: app.path.map { URL(fileURLWithPath: $0) },
            executableURL: nil, to: target)
    }
}

/// Records each call and hands back `snapshot` and `items` at once, but holds the deep malware scan until
/// `finishDeepScan(scannedFilesCount:threats:)`, keeping its progress callback so a test can send reports. It records
/// what it is asked to clean and remove, and cleans and removes nothing: a removal reports each threat by `statuses`,
/// keyed by the threat's name, and removed when its name is not there. With `holdsRemovals`, a removal or a clearing
/// of Recent Items waits for `finishRemoval()`. Each scan of the persistence items passes `scanGate`.
public final class GatedPersistenceScanner: PersistenceScanning, @unchecked Sendable {
    public let snapshot: ProtectionAuditSnapshot
    public let items: [PersistenceItem]
    public let statuses: [String: ThreatRemovalOutcome.Status]
    public let holdsRemovals: Bool
    public let scanGate: CallGate
    /// The Recent Items lists a clearing leaves holding items.
    public let listsLeft: [RecentItemsList]
    /// The Chrome traces a removal leaves.
    public let chromeLeft: [ChromeTrace]
    public let log = PortCallLog()
    private let lock = NSLock()
    private var inspected: (@Sendable (String, Int) -> Void)?
    private var deepScan: CheckedContinuation<(scannedFilesCount: Int, threats: [PersistenceItem]), Never>?
    private var cleared: [[RecentItemsList]] = []
    private var chromeRemovals: [[ChromeTrace]] = []
    private var removals: [[String]] = []
    private var heldRemovals: [CheckedContinuation<Void, Never>] = []
    private var deepScanCancelled: Bool?

    public init(
        snapshot: ProtectionAuditSnapshot = ProtectionAuditSnapshot(), items: [PersistenceItem] = [],
        statuses: [String: ThreatRemovalOutcome.Status] = [:], holdsRemovals: Bool = false,
        listsLeft: [RecentItemsList] = [], chromeLeft: [ChromeTrace] = [], scanGate: CallGate = CallGate()
    ) {
        self.snapshot = snapshot
        self.items = items
        self.statuses = statuses
        self.holdsRemovals = holdsRemovals
        self.listsLeft = listsLeft
        self.chromeLeft = chromeLeft
        self.scanGate = scanGate
    }

    /// Whether the deep scan's task was cancelled by the time it ended; nil before it ended.
    public var deepScanWasCancelled: Bool? {
        lock.withLock { deepScanCancelled }
    }

    /// The deep scan's progress callback, once the screen has started that scan.
    public var onFileInspected: (@Sendable (String, Int) -> Void)? {
        lock.withLock { inspected }
    }

    public func scanBackgroundPersistence(onProgress: @Sendable @escaping (Double) -> Void) async -> [PersistenceItem] {
        log.record()
        onProgress(1.0)
        return []
    }

    public func scanAllPersistenceItems(onProgress: @Sendable @escaping (Double) -> Void) async -> [PersistenceItem] {
        log.record()
        await scanGate.pass()
        onProgress(1.0)
        return items
    }

    public func scanProtectionAuditSnapshot() async -> ProtectionAuditSnapshot {
        log.record()
        return snapshot
    }

    public func scanDeepMalwareFiles(
        onFileInspected: @Sendable @escaping (String, Int) -> Void
    ) async -> (scannedFilesCount: Int, threats: [PersistenceItem]) {
        log.record()
        let result = await withCheckedContinuation { continuation in
            lock.withLock {
                inspected = onFileInspected
                deepScan = continuation
            }
        }
        let cancelled = Task.isCancelled
        lock.withLock { deepScanCancelled = cancelled }
        return result
    }

    /// Records the lists asked for, and reports each one not in `listsLeft` emptied, holding the count `snapshot` gives.
    public func clearRecentItems(_ lists: [RecentItemsList]) async -> [RecentItemsList: Int] {
        log.record()
        lock.withLock { cleared.append(lists) }
        if holdsRemovals {
            await withCheckedContinuation { continuation in
                lock.withLock { heldRemovals.append(continuation) }
            }
        }
        let held: [RecentItemsList: Int] = [
            .applications: snapshot.recentAppsCount ?? 0, .documents: snapshot.recentDocsCount ?? 0,
            .servers: snapshot.recentServersCount ?? 0,
        ]
        return Dictionary(lists.filter { !listsLeft.contains($0) }.map { ($0, held[$0] ?? 0) }) { first, _ in first }
    }

    /// The Recent Items lists each clearing asked for, in order.
    public var clearedLists: [[RecentItemsList]] {
        lock.withLock { cleared }
    }

    /// Records the Chrome traces asked for, and reports each one not in `chromeLeft` removed, holding the count
    /// `snapshot` gives.
    public func removeChromeTraces(_ traces: [ChromeTrace]) async -> [ChromeTrace: Int] {
        log.record()
        lock.withLock { chromeRemovals.append(traces) }
        let held: [ChromeTrace: Int] = [
            .cookies: snapshot.chromeCookiesCount ?? 0, .downloadsHistory: snapshot.chromeDownloadsCount ?? 0,
        ]
        return Dictionary(traces.filter { !chromeLeft.contains($0) }.map { ($0, held[$0] ?? 0) }) { first, _ in first }
    }

    /// The Chrome traces each removal asked for, in order.
    public var removedChromeTraces: [[ChromeTrace]] {
        lock.withLock { chromeRemovals }
    }

    public func removeThreats(_ threats: [PersistenceItem]) async -> [ThreatRemovalOutcome] {
        log.record()
        lock.withLock { removals.append(threats.map(\.name)) }
        if holdsRemovals {
            await withCheckedContinuation { continuation in
                lock.withLock { heldRemovals.append(continuation) }
            }
        }
        return threats.map { ThreatRemovalOutcome(threatID: $0.id, status: statuses[$0.name] ?? .removed) }
    }

    /// The names of the threats each removal was asked for, one list a removal, in order.
    public var removedThreatNames: [[String]] {
        lock.withLock { removals }
    }

    /// Whether a removal waits for `finishRemoval()`.
    public var isHoldingRemoval: Bool {
        lock.withLock { !heldRemovals.isEmpty }
    }

    /// Lets every removal that waits end; does nothing when none waits.
    public func finishRemoval() {
        let waiting = lock.withLock {
            defer { heldRemovals = [] }
            return heldRemovals
        }
        waiting.forEach { $0.resume() }
    }

    /// Ends the deep scan the screen waits for with these results; does nothing when no deep scan waits.
    public func finishDeepScan(scannedFilesCount: Int, threats: [PersistenceItem] = []) {
        let waiting = lock.withLock {
            defer { deepScan = nil }
            return deepScan
        }
        waiting?.resume(returning: (scannedFilesCount, threats))
    }
}

public struct FakePerformanceMaintainer: PerformanceMaintaining {
    public var summary: PerformanceAuditSummary
    public var log: PortCallLog?

    public init(
        summary: PerformanceAuditSummary = PerformanceAuditSummary(
            availableTasks: [], tasks: [], startupItems: []),
        log: PortCallLog? = nil
    ) {
        self.summary = summary
        self.log = log
    }

    public func evaluateSystemOptimizationOpportunities(
        onProgress: @Sendable @escaping (Double) -> Void
    ) async -> PerformanceAuditSummary {
        log?.record()
        onProgress(1.0)
        return summary
    }

    public func evaluateMaintenanceTasks(onProgress: @Sendable @escaping (Double) -> Void) async
        -> PerformanceAuditSummary
    {
        log?.record()
        onProgress(1.0)
        return summary
    }

    /// Runs nothing and reports every task finished.
    public func executeTasks(
        _ tasks: [MaintenanceTaskType], helperClient: any PrivilegedCommandRunning
    ) async -> [MaintenanceTaskType: MaintenanceTaskFailure] {
        log?.record()
        return [:]
    }

    /// Removes nothing and records nothing, and reports every item moved, as the port's default body did.
    public func removeStartupItems(_ items: [StartupItem]) async -> [RemovalOutcome] {
        items.map { RemovalOutcome(url: $0.path, status: .moved(bytes: 0)) }
    }

    public func setStartupItemEnabled(_ enabled: Bool, item: StartupItem) async -> StartupToggleOutcome {
        log?.record()
        return .toggled(isEnabled: enabled)
    }

    public func removePlugins(_ plugins: [PluginItem]) async -> [RemovalOutcome] {
        log?.record()
        return plugins.map { RemovalOutcome(url: $0.url, status: .moved(bytes: $0.sizeBytes)) }
    }
}

public struct FakeCommandRunner: PrivilegedCommandRunning {
    public var log: PortCallLog?

    public init(log: PortCallLog? = nil) {
        self.log = log
    }

    /// Runs nothing and reports every task finished.
    public func runAsAdministrator(
        _ tasks: [MaintenanceTaskType]
    ) async -> [MaintenanceTaskType: MaintenanceTaskFailure] {
        log?.record()
        return [:]
    }
}

public struct FakeApplicationsManager: ApplicationsManaging {
    public var apps: [InstalledAppInfo]
    public var leftovers: [LeftoverGroup]
    public var log: PortCallLog?

    public init(apps: [InstalledAppInfo] = [], leftovers: [LeftoverGroup] = [], log: PortCallLog? = nil) {
        self.apps = apps
        self.leftovers = leftovers
        self.log = log
    }

    public func scanInstalledApplications(onProgress: (@Sendable (Double) -> Void)?) async -> [InstalledAppInfo] {
        log?.record()
        onProgress?(1.0)
        return apps
    }

    public func scanInstalledApplications(onProgress: (@Sendable (Double) -> Void)?, checkingUpdates: Bool) async
        -> [InstalledAppInfo]
    {
        log?.record()
        onProgress?(1.0)
        return apps
    }

    public func scanOrphanLeftovers(allInstalledBundleIDs: Set<String>) async -> [LeftoverGroup]? {
        log?.record()
        return leftovers
    }

    /// Removes nothing and records nothing, and reports each bundle, then its app's own files, and each group's file
    /// moved with no bytes, in the order the port gives them.
    public func removeApplicationsAndFiles(apps: [InstalledAppInfo], leftoverGroups: [LeftoverGroup]) async
        -> [RemovalOutcome]
    {
        (apps.flatMap { [$0.bundleURL] + $0.serviceFiles } + leftoverGroups.flatMap(\.serviceFiles)).map {
            RemovalOutcome(url: $0, status: .moved(bytes: 0))
        }
    }

    public func resetApplication(_ app: InstalledAppInfo, urls: [URL]?, keepPreferences: Bool) async -> [RemovalOutcome]
    {
        []
    }
}

/// Hands back the apps and groups it was given, records every call in order with what each removal asked for, and
/// removes nothing. Unlike `FakeApplicationsManager`, it answers the installation files scan itself rather than leaving
/// it to the port's default body. Each bundle's, each own file's and each group file's outcome is the status `statuses`
/// gives for its path, otherwise moved with 0 bytes freed; as the service does, an app's own files come after its
/// bundle, and only when the bundle moved. Each removal, once recorded, passes `gate`, and each scan of the installed
/// apps passes `scanGate`. With `listsApps` false, the leftover scan says it could not list the apps on the Mac.
public final class RecordingApplicationsManager: ApplicationsManaging, @unchecked Sendable {
    public let apps: [InstalledAppInfo]
    public let leftovers: [LeftoverGroup]
    public let installers: [LeftoverGroup]
    public let statuses: [String: RemovalOutcome.Status]
    public let listsApps: Bool
    public let gate: CallGate
    public let scanGate: CallGate
    private let lock = NSLock()
    private var recordedCalls: [String] = []
    private var recordedRemovals: [(apps: [InstalledAppInfo], groups: [LeftoverGroup])] = []
    private var recordedResets: [(app: InstalledAppInfo, urls: [URL]?, keepPreferences: Bool)] = []
    private var recordedUpdateChecks: [Bool] = []
    private var storedFolderItems: [String: [FolderItem]] = [:]
    private var storedFolderGate = CallGate()
    private var storedInspectedApps: [String: InstalledAppInfo] = [:]
    private var storedDefaultAppBindings: [DefaultAppBinding] = []
    private var storedDefaultAppChanges: [(role: DefaultAppRole, url: URL)] = []
    private var storedDefaultAppChangeSucceeds = true

    // What a test sets here and what the calls read go through `lock`, as the recorded calls do.

    /// The items a folder load answers, by the folder's standardized path.
    public var folderItemsByPath: [String: [FolderItem]] {
        get { lock.withLock { storedFolderItems } }
        set { lock.withLock { storedFolderItems = newValue } }
    }

    /// Each folder load passes this gate before it answers.
    public var folderGate: CallGate {
        get { lock.withLock { storedFolderGate } }
        set { lock.withLock { storedFolderGate = newValue } }
    }

    /// The app an inspection answers, by the bundle's standardized path.
    public var inspectedAppsByPath: [String: InstalledAppInfo] {
        get { lock.withLock { storedInspectedApps } }
        set { lock.withLock { storedInspectedApps = newValue } }
    }

    /// The default apps a load answers; a change that takes updates them.
    public var defaultAppBindings: [DefaultAppBinding] {
        get { lock.withLock { storedDefaultAppBindings } }
        set { lock.withLock { storedDefaultAppBindings = newValue } }
    }

    /// The changes of a default app asked for, in order.
    public var recordedDefaultAppChanges: [(role: DefaultAppRole, url: URL)] {
        lock.withLock { storedDefaultAppChanges }
    }

    /// Whether a change of a default app takes; when false, the bindings stay as they were.
    public var defaultAppChangeSucceeds: Bool {
        get { lock.withLock { storedDefaultAppChangeSucceeds } }
        set { lock.withLock { storedDefaultAppChangeSucceeds = newValue } }
    }

    public init(
        apps: [InstalledAppInfo] = [], leftovers: [LeftoverGroup] = [], installers: [LeftoverGroup] = [],
        statuses: [String: RemovalOutcome.Status] = [:], listsApps: Bool = true, gate: CallGate = CallGate(),
        scanGate: CallGate = CallGate()
    ) {
        self.apps = apps
        self.leftovers = leftovers
        self.installers = installers
        self.statuses = statuses
        self.listsApps = listsApps
        self.gate = gate
        self.scanGate = scanGate
    }

    /// The methods called so far, in order.
    public var calls: [String] {
        lock.withLock { recordedCalls }
    }

    /// What each removal asked to remove, in order.
    public var removals: [(apps: [InstalledAppInfo], groups: [LeftoverGroup])] {
        lock.withLock { recordedRemovals }
    }

    /// What each reset asked to reset, in order.
    public var resets: [(app: InstalledAppInfo, urls: [URL]?, keepPreferences: Bool)] {
        lock.withLock { recordedResets }
    }

    public func scanInstalledApplications(onProgress: (@Sendable (Double) -> Void)?) async -> [InstalledAppInfo] {
        record()
        await scanGate.pass()
        onProgress?(1.0)
        return apps
    }

    /// Whether each scan that said checked updates, in order; a scan through `scanInstalledApplications(onProgress:)`
    /// is not listed.
    public var scanUpdateChecks: [Bool] {
        lock.withLock { recordedUpdateChecks }
    }

    public func scanInstalledApplications(onProgress: (@Sendable (Double) -> Void)?, checkingUpdates: Bool) async
        -> [InstalledAppInfo]
    {
        record()
        lock.withLock { recordedUpdateChecks.append(checkingUpdates) }
        await scanGate.pass()
        onProgress?(1.0)
        return apps
    }

    public func scanOrphanLeftovers(allInstalledBundleIDs: Set<String>) async -> [LeftoverGroup]? {
        record()
        return listsApps ? leftovers : nil
    }

    public func scanInstallationFiles() async -> [LeftoverGroup] {
        record()
        return installers
    }

    public func removeApplicationsAndFiles(apps: [InstalledAppInfo], leftoverGroups: [LeftoverGroup]) async
        -> [RemovalOutcome]
    {
        record()
        lock.withLock { recordedRemovals.append((apps, leftoverGroups)) }
        await gate.pass()
        let outcome = { (url: URL) in RemovalOutcome(url: url, status: self.statuses[url.path] ?? .moved(bytes: 0)) }
        let appOutcomes = apps.flatMap { app -> [RemovalOutcome] in
            let bundle = outcome(app.bundleURL)
            guard case .moved = bundle.status else { return [bundle] }
            return [bundle] + app.serviceFiles.map(outcome)
        }
        return appOutcomes + leftoverGroups.flatMap(\.serviceFiles).map(outcome)
    }

    public func resetApplication(_ app: InstalledAppInfo, urls: [URL]?, keepPreferences: Bool) async -> [RemovalOutcome]
    {
        record()
        lock.withLock { recordedResets.append((app, urls, keepPreferences)) }
        await gate.pass()
        let targets = urls ?? AppResetPolicy.resettableFiles(for: app, keepPreferences: keepPreferences).map(\.url)
        return targets.map { url in
            RemovalOutcome(url: url, status: statuses[url.path] ?? .moved(bytes: app.fileSizes[url] ?? 0))
        }
    }

    public func loadFolderItems(in folder: URL) async -> [FolderItem] {
        record()
        await folderGate.pass()
        return lock.withLock { storedFolderItems[folder.standardizedFileURL.path] ?? [] }
    }

    public func inspectApplication(at bundleURL: URL) async -> InstalledAppInfo? {
        record()
        return lock.withLock { storedInspectedApps[bundleURL.standardizedFileURL.path] }
    }

    public func loadDefaultAppBindings() async -> [DefaultAppBinding] {
        record()
        return lock.withLock { storedDefaultAppBindings }
    }

    public func setDefaultApplication(_ bundleURL: URL, for role: DefaultAppRole) async -> Bool {
        record()
        return lock.withLock {
            storedDefaultAppChanges.append((role, bundleURL))
            guard storedDefaultAppChangeSucceeds else { return false }
            storedDefaultAppBindings = storedDefaultAppBindings.map { binding in
                guard binding.role == role,
                    let match = binding.candidates.first(where: { $0.bundleURL == bundleURL })
                else { return binding }
                return DefaultAppBinding(role: role, currentHandler: match, candidates: binding.candidates)
            }
            return true
        }
    }

    private func record(_ method: String = #function) {
        lock.withLock { recordedCalls.append(method) }
    }
}

/// Hands back the junk it was given, records what each cleaning asked for and cleans nothing. Each item's outcome is
/// the status `statuses` gives for its path, otherwise moved with 0 bytes freed. Each cleaning, once recorded, passes
/// `gate`, and each scan passes `scanGate` before its last report.
public final class RecordingJunkScanner: JunkScanning, @unchecked Sendable {
    public let result: JunkScanResult
    public let statuses: [String: RemovalOutcome.Status]
    public let gate: CallGate
    public let scanGate: CallGate
    private let lock = NSLock()
    private var recordedCleanings: [[JunkItem]] = []

    public init(
        result: JunkScanResult = JunkScanResult(items: []), statuses: [String: RemovalOutcome.Status] = [:],
        gate: CallGate = CallGate(), scanGate: CallGate = CallGate()
    ) {
        self.result = result
        self.statuses = statuses
        self.gate = gate
        self.scanGate = scanGate
    }

    /// What each cleaning asked to clean, in order.
    public var cleanings: [[JunkItem]] {
        lock.withLock { recordedCleanings }
    }

    public func scanAllJunk(onProgress: @Sendable @escaping (Double) -> Void) async -> JunkScanResult {
        await scanGate.pass()
        onProgress(1.0)
        return result
    }

    public func cleanItems(_ items: [JunkItem]) async -> [RemovalOutcome] {
        lock.withLock { recordedCleanings.append(items) }
        await gate.pass()
        return items.map { RemovalOutcome(url: $0.url, status: statuses[$0.url.path] ?? .moved(bytes: 0)) }
    }
}

/// Hands back the audit it was given and records each task it is asked to run and each startup removal, in order. It
/// runs and removes nothing, never touches the command runner it is handed, and reports the task `failing` not finished,
/// for `failure` when given, otherwise as a failed command. Each startup item's outcome is the status `statuses` gives
/// for its path, otherwise moved. Each Run and each startup removal, once recorded, passes `gate`, and each evaluation
/// passes `scanGate` before its report.
public final class RecordingPerformanceMaintainer: PerformanceMaintaining, @unchecked Sendable {
    public let summary: PerformanceAuditSummary
    public let failing: MaintenanceTaskType?
    public let failure: MaintenanceTaskFailure?
    public let statuses: [String: RemovalOutcome.Status]
    public let gate: CallGate
    public let scanGate: CallGate
    private let lock = NSLock()
    private var recordedTasks: [MaintenanceTaskType] = []
    private var recordedRemovals: [[StartupItem]] = []
    private var recordedToggles: [(label: String?, enabled: Bool)] = []
    private var recordedPluginRemovals: [[PluginItem]] = []
    public var toggleOutcomes: [String: StartupToggleOutcome] = [:]

    public init(
        summary: PerformanceAuditSummary = PerformanceAuditSummary(
            availableTasks: [], tasks: [], startupItems: []),
        failing: MaintenanceTaskType? = nil, failure: MaintenanceTaskFailure? = nil,
        statuses: [String: RemovalOutcome.Status] = [:], gate: CallGate = CallGate(), scanGate: CallGate = CallGate()
    ) {
        self.summary = summary
        self.failing = failing
        self.failure = failure
        self.statuses = statuses
        self.gate = gate
        self.scanGate = scanGate
    }

    /// The tasks asked to run, in order.
    public var tasksRun: [MaintenanceTaskType] {
        lock.withLock { recordedTasks }
    }

    /// What each startup removal asked to remove, in order.
    public var removals: [[StartupItem]] {
        lock.withLock { recordedRemovals }
    }

    public var toggles: [(label: String?, enabled: Bool)] {
        lock.withLock { recordedToggles }
    }

    public var pluginRemovals: [[PluginItem]] {
        lock.withLock { recordedPluginRemovals }
    }

    public func evaluateSystemOptimizationOpportunities(
        onProgress: @Sendable @escaping (Double) -> Void
    ) async -> PerformanceAuditSummary {
        await scanGate.pass()
        onProgress(1.0)
        return summary
    }

    public func evaluateMaintenanceTasks(onProgress: @Sendable @escaping (Double) -> Void) async
        -> PerformanceAuditSummary
    {
        await scanGate.pass()
        onProgress(1.0)
        return summary
    }

    public func executeTasks(
        _ tasks: [MaintenanceTaskType], helperClient: any PrivilegedCommandRunning
    ) async -> [MaintenanceTaskType: MaintenanceTaskFailure] {
        lock.withLock { recordedTasks.append(contentsOf: tasks) }
        await gate.pass()
        guard let failing, tasks.contains(failing) else { return [:] }
        return [failing: failure ?? .commandFailed]
    }

    public func removeStartupItems(_ items: [StartupItem]) async -> [RemovalOutcome] {
        lock.withLock { recordedRemovals.append(items) }
        await gate.pass()
        return items.map { RemovalOutcome(url: $0.path, status: statuses[$0.path.path] ?? .moved(bytes: 0)) }
    }

    public func setStartupItemEnabled(_ enabled: Bool, item: StartupItem) async -> StartupToggleOutcome {
        lock.withLock { recordedToggles.append((item.launchdLabel, enabled)) }
        await gate.pass()
        if let label = item.launchdLabel, let custom = toggleOutcomes[label] {
            return custom
        }
        return .toggled(isEnabled: enabled)
    }

    public func removePlugins(_ plugins: [PluginItem]) async -> [RemovalOutcome] {
        lock.withLock { recordedPluginRemovals.append(plugins) }
        await gate.pass()
        return plugins.map {
            RemovalOutcome(url: $0.url, status: statuses[$0.url.path] ?? .moved(bytes: $0.sizeBytes))
        }
    }
}

/// Hands back `result` and removes nothing: each URL's outcome is the status `statuses` gives for its path, otherwise
/// moved with 0 bytes freed. Each removal, once recorded, passes `gate`, and each scan passes `scanGate` before its
/// last report.
public struct FakeFileReviewScanner: FileReviewScanning {
    public var result: FileReviewScanResult
    public var log: PortCallLog?
    public var statuses: [String: RemovalOutcome.Status]
    public var gate: CallGate
    public var scanGate: CallGate

    public init(
        result: FileReviewScanResult = FileReviewScanResult(
            largeUnopenedItems: [], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: []),
        log: PortCallLog? = nil, statuses: [String: RemovalOutcome.Status] = [:], gate: CallGate = CallGate(),
        scanGate: CallGate = CallGate()
    ) {
        self.result = result
        self.log = log
        self.statuses = statuses
        self.gate = gate
        self.scanGate = scanGate
    }

    public func scanFileReview(
        in roots: [URL],
        onProgress: @Sendable @escaping (String, Double) -> Void
    ) async -> FileReviewScanResult {
        log?.record()
        await scanGate.pass()
        onProgress("done", 1.0)
        return result
    }

    /// `result` without its duplicates and look-alike photos, which this scan never looks for.
    public func scanLargeUnopenedFiles(
        in roots: [URL],
        onProgress: @Sendable @escaping (String, Double) -> Void
    ) async -> FileReviewScanResult {
        log?.record()
        await scanGate.pass()
        onProgress("done", 1.0)
        return FileReviewScanResult(
            largeUnopenedItems: result.largeUnopenedItems, duplicateGroups: [], lookalikePhotoGroups: [],
            downloadItems: result.downloadItems)
    }

    public func removeItems(at urls: [URL]) async -> [RemovalOutcome] {
        log?.record()
        await gate.pass()
        return urls.map { RemovalOutcome(url: $0, status: statuses[$0.path] ?? .moved(bytes: 0)) }
    }
}

/// Removes nothing: each URL's outcome is the status `statuses` gives for its path, otherwise moved with 0 bytes freed.
/// A folder's children are those `loaded` gives for its path, otherwise those it holds. Each removal and each load of
/// children, once recorded, passes `gate`; each scan passes `scanGate`, then reports its end and hands back an empty
/// folder.
public struct FakeStorageMapScanner: StorageMapScanning {
    public var log: PortCallLog?
    public var statuses: [String: RemovalOutcome.Status]
    public var loaded: [String: [StorageMapNode]]
    public var gate: CallGate
    public var scanGate: CallGate
    /// The volume's figures it reports; nil as for a volume that cannot be read.
    public var volumeMetrics: VolumeMetrics?

    public init(
        log: PortCallLog? = nil, statuses: [String: RemovalOutcome.Status] = [:],
        loaded: [String: [StorageMapNode]] = [:], gate: CallGate = CallGate(), scanGate: CallGate = CallGate(),
        volumeMetrics: VolumeMetrics? = VolumeMetrics(
            volumeName: "Test HD", totalBytes: 1_000_000, usedBytes: 400_000, freeBytes: 600_000)
    ) {
        self.log = log
        self.statuses = statuses
        self.loaded = loaded
        self.gate = gate
        self.scanGate = scanGate
        self.volumeMetrics = volumeMetrics
    }

    public func queryVolumeMetrics() -> VolumeMetrics? {
        log?.record()
        return volumeMetrics
    }

    public func buildDiskTree(
        rootURL: URL,
        maxDepth: Int,
        onProgress: @Sendable @escaping (String, Double, Int) -> Void
    ) async -> StorageMapNode {
        log?.record()
        await scanGate.pass()
        onProgress(rootURL.path, 1.0, 1)
        return StorageMapNode(url: rootURL, isDirectory: true)
    }

    public func loadChildren(for node: StorageMapNode) async -> [StorageMapNode] {
        log?.record()
        await gate.pass()
        return loaded[node.url.path] ?? node.children
    }

    public func removeItems(at urls: [URL]) async -> [RemovalOutcome] {
        log?.record()
        await gate.pass()
        return urls.map { RemovalOutcome(url: $0, status: statuses[$0.path] ?? .moved(bytes: 0)) }
    }
}

/// Sends the progress reports it was given and hands back a tree from `makeTree`, a new one for each scan. It reads
/// and removes nothing.
public final class ScriptedStorageMapScanner: StorageMapScanning, @unchecked Sendable {
    public let reports: [(path: String, progress: Double, count: Int)]
    private let makeTree: @Sendable () -> StorageMapNode

    public init(
        reports: [(path: String, progress: Double, count: Int)], makeTree: @escaping @Sendable () -> StorageMapNode
    ) {
        self.reports = reports
        self.makeTree = makeTree
    }

    public func queryVolumeMetrics() -> VolumeMetrics? {
        VolumeMetrics(volumeName: "Test HD", totalBytes: 1_000_000, usedBytes: 400_000, freeBytes: 600_000)
    }

    public func buildDiskTree(
        rootURL: URL,
        maxDepth: Int,
        onProgress: @Sendable @escaping (String, Double, Int) -> Void
    ) async -> StorageMapNode {
        for report in reports {
            onProgress(report.path, report.progress, report.count)
        }
        return makeTree()
    }

    public func loadChildren(for node: StorageMapNode) async -> [StorageMapNode] {
        node.children
    }

    public func removeItems(at urls: [URL]) async -> [RemovalOutcome] {
        urls.map { RemovalOutcome(url: $0, status: .moved(bytes: 0)) }
    }
}

public struct FakePrivacyScanner: PrivacyScanning {
    public var items: [PrivacyItem]
    public var log: PortCallLog?

    public init(items: [PrivacyItem] = [], log: PortCallLog? = nil) {
        self.items = items
        self.log = log
    }

    public func scanPrivacyTraces() async -> PrivacyScanResult {
        log?.record()
        return PrivacyScanResult(items: items)
    }
}

/// Gives the sample it was made with, or a small fixed one, and records whether each sample was taken on the main
/// thread. Each sample taken through `sample()` first passes `gate`, off the caller's actor as the port's is.
public final class FakeTelemetry: TelemetrySampling, @unchecked Sendable {
    public let log: PortCallLog?
    public let gate: CallGate
    private let sample: SystemTelemetry
    private let lock = NSLock()
    private var threads: [Bool] = []

    public init(
        log: PortCallLog? = nil,
        sample: SystemTelemetry = SystemTelemetry(
            cpuUsagePercent: 10, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1, diskTotalBytes: 2,
            batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: 0, uploadSpeedKBps: 0),
        gate: CallGate = CallGate()
    ) {
        self.log = log
        self.sample = sample
        self.gate = gate
    }

    /// For each sample so far, whether it was taken on the main thread.
    public var samplesOnMainThread: [Bool] {
        lock.withLock { threads }
    }

    public func sampleCurrentTelemetry() -> SystemTelemetry {
        log?.record()
        let onMainThread = Thread.isMainThread
        lock.withLock { threads.append(onMainThread) }
        return sample
    }

    @concurrent
    public func sample() async -> SystemTelemetry {
        await gate.pass()
        return sampleCurrentTelemetry()
    }
}

/// Hands back `entries` and unsyncs nothing. An unsync reports each entry by `statuses`, keyed by the entry's name,
/// and evicted with its size when its name is not there; it records the names it was asked for, not in `log`. With
/// `holdsScans`, each scan waits for a `finishScan()`, the first begun ending first; with `holdsUnsyncs`, an unsync
/// waits for `finishUnsync()`.
public final class FakeCloudFiles: CloudFileScanning, @unchecked Sendable {
    public let entries: [CloudFileEntry]
    public let log: PortCallLog?
    public let statuses: [String: CloudUnsyncOutcome.Status]
    public let holdsScans: Bool
    public let holdsUnsyncs: Bool
    private let lock = NSLock()
    private var unsyncs: [[String]] = []
    private var heldScans: [CheckedContinuation<Void, Never>] = []
    private var heldUnsync: CheckedContinuation<Void, Never>?

    public init(
        entries: [CloudFileEntry] = [], log: PortCallLog? = nil, statuses: [String: CloudUnsyncOutcome.Status] = [:],
        holdsScans: Bool = false, holdsUnsyncs: Bool = false
    ) {
        self.entries = entries
        self.log = log
        self.statuses = statuses
        self.holdsScans = holdsScans
        self.holdsUnsyncs = holdsUnsyncs
    }

    public func collectCloudEntries() async -> [CloudFileEntry] {
        log?.record()
        if holdsScans {
            await withCheckedContinuation { continuation in
                lock.withLock { heldScans.append(continuation) }
            }
        }
        return entries
    }

    public func unsyncEntries(_ entries: [CloudFileEntry]) async -> [CloudUnsyncOutcome] {
        lock.withLock { unsyncs.append(entries.map(\.name)) }
        if holdsUnsyncs {
            await withCheckedContinuation { continuation in
                lock.withLock { heldUnsync = continuation }
            }
        }
        return entries.map {
            CloudUnsyncOutcome(entryID: $0.id, status: statuses[$0.name] ?? .evicted(bytes: $0.sizeBytes))
        }
    }

    /// The names of the entries each unsync was asked for, one list an unsync, in order.
    public var unsyncedNames: [[String]] {
        lock.withLock { unsyncs }
    }

    /// How many scans wait for `finishScan()`.
    public var heldScanCount: Int {
        lock.withLock { heldScans.count }
    }

    /// Whether a scan waits for `finishScan()`.
    public var isHoldingScan: Bool {
        heldScanCount > 0
    }

    /// Whether an unsync waits for `finishUnsync()`.
    public var isHoldingUnsync: Bool {
        lock.withLock { heldUnsync != nil }
    }

    /// Lets the scan that has waited longest end; does nothing when none waits.
    public func finishScan() {
        let waiting = lock.withLock { heldScans.isEmpty ? nil : heldScans.removeFirst() }
        waiting?.resume()
    }

    /// Lets the unsync that waits end; does nothing when none waits.
    public func finishUnsync() {
        let waiting = lock.withLock {
            defer { heldUnsync = nil }
            return heldUnsync
        }
        waiting?.resume()
    }
}

public struct FakeFileSystem: FileExistenceChecking {
    public var existing: Set<String>
    public var log: PortCallLog?

    public init(existing: Set<String> = [], log: PortCallLog? = nil) {
        self.existing = existing
        self.log = log
    }

    public func fileExists(atPath path: String) -> Bool {
        log?.record()
        return existing.contains(path)
    }
}

/// In-memory settings with the same rules as `SettingsStore` for scanning nodes and the ignore list.
public final class FakeSettings: SettingsRepository, @unchecked Sendable {
    private let lock = NSLock()
    private var nodes: Set<String>
    private var ignored: [String: [String]]
    private var skippedUpdates: [String: String] = [:]
    private var ignoredTrashPrompts: Set<String> = []
    private let trashSize: Int64?
    private var trashThreads: [Bool] = []
    private let trashGate: DispatchSemaphore?
    private var fullDiskAccessAnswer: Bool
    private var fullDiskAccessThreads: [Bool] = []
    private let log: PortCallLog?
    private let diskSpace: (freeBytes: Int64, totalBytes: Int64)?

    /// With `holdingTrashSize`, `currentTrashSizeBytes()` waits until `releaseTrashSize()`, as a long walk of the
    /// Trash would, or until the task running it is cancelled, as the real walk checks between files. `diskSpace` is
    /// what `currentDiskSpace()` answers, nil as when the volume cannot be read.
    public init(
        enabledNodes: Set<String>, ignored: [String: [String]] = [:], trashSizeBytes: Int64? = 0,
        holdingTrashSize: Bool = false, fullDiskAccess: Bool = false, log: PortCallLog? = nil,
        diskSpace: (freeBytes: Int64, totalBytes: Int64)? = (1, 2)
    ) {
        self.diskSpace = diskSpace
        self.fullDiskAccessAnswer = fullDiskAccess
        self.nodes = enabledNodes
        self.ignored = ignored
        self.trashSize = trashSizeBytes
        self.trashGate = holdingTrashSize ? DispatchSemaphore(value: 0) : nil
        self.log = log
    }

    /// Lets a held `currentTrashSizeBytes()` return.
    public func releaseTrashSize() {
        trashGate?.signal()
    }

    /// For each `currentTrashSizeBytes()` call so far, whether it ran on the main thread.
    public var trashSizeCallsOnMainThread: [Bool] {
        lock.withLock { trashThreads }
    }

    /// The answer the next Full Disk Access checks give.
    public var fullDiskAccess: Bool {
        get { lock.withLock { fullDiskAccessAnswer } }
        set { lock.withLock { fullDiskAccessAnswer = newValue } }
    }

    /// For each `hasFullDiskAccess()` call so far, whether it ran on the main thread.
    public var fullDiskAccessCallsOnMainThread: [Bool] {
        lock.withLock { fullDiskAccessThreads }
    }

    public var defaultScanningNodes: Set<String> { [] }

    public func enabledScanningNodes() -> Set<String> {
        log?.record()
        return lock.withLock { nodes }
    }

    public func saveEnabledScanningNodes(_ nodes: Set<String>) {
        log?.record()
        lock.withLock { self.nodes = nodes }
    }

    public func loadIgnoredPaths() -> [String: [String]] {
        log?.record()
        return lock.withLock { ignored }
    }

    public func saveIgnoredPaths(_ map: [String: [String]]) {
        log?.record()
        lock.withLock { ignored = map }
    }

    public func isPathIgnored(_ path: String, categoryRawValue: String?) -> Bool {
        log?.record()
        return IgnoreList(lock.withLock { ignored }).contains(path, category: categoryRawValue)
    }

    public func hasFullDiskAccess() -> Bool {
        log?.record()
        let onMainThread = Thread.isMainThread
        return lock.withLock {
            fullDiskAccessThreads.append(onMainThread)
            return fullDiskAccessAnswer
        }
    }

    public func currentTrashSizeBytes() -> Int64? {
        log?.record()
        let onMainThread = Thread.isMainThread
        lock.withLock { trashThreads.append(onMainThread) }
        // Held only off the main thread: a walk back on the main thread fails its test instead of hanging it.
        if !onMainThread, let trashGate {
            while trashGate.wait(timeout: .now() + .milliseconds(10)) == .timedOut {
                if Task.isCancelled {
                    return nil
                }
            }
        }
        return trashSize
    }

    public func currentDiskSpace() -> (freeBytes: Int64, totalBytes: Int64)? {
        log?.record()
        return diskSpace
    }

    public func loadSkippedAppUpdates() -> [String: String] {
        log?.record()
        return lock.withLock { skippedUpdates }
    }

    /// A bundle id as `SettingsStore` keys it: trimmed and lowercased.
    private static func key(_ bundleID: String) -> String {
        bundleID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public func skipAppUpdate(bundleID: String, version: String) {
        log?.record()
        let key = Self.key(bundleID)
        guard !key.isEmpty, !version.isEmpty else { return }
        lock.withLock { skippedUpdates[key] = version }
    }

    public func unskipAppUpdate(bundleID: String) {
        log?.record()
        _ = lock.withLock { skippedUpdates.removeValue(forKey: Self.key(bundleID)) }
    }

    public func loadIgnoredTrashPromptBundleIDs() -> Set<String> {
        log?.record()
        return lock.withLock { ignoredTrashPrompts }
    }

    public func ignoreInTrashPrompt(bundleID: String) {
        log?.record()
        let key = Self.key(bundleID)
        guard !key.isEmpty else { return }
        _ = lock.withLock { ignoredTrashPrompts.insert(key) }
    }

    public func askAgainInTrashPrompt(bundleID: String) {
        log?.record()
        _ = lock.withLock { ignoredTrashPrompts.remove(Self.key(bundleID)) }
    }
}

/// Test double for `TrashWatching` that records start/stop/inspect/clean calls without touching FSEvents or disk.
/// `bundlesInTrash` says which bundles a shown prompt still finds in the Trash (all of them when nil), and `status`
/// what a move of each ticked URL does; each inspect records whether it ran on the main thread, and each presence check
/// the bundles it was asked about. The gates hold an inspection, a presence check or a move, as slow ones would; an
/// inspection whose task was cancelled finds nothing, as the real one stops its search early.
public final class FakeTrashWatcher: TrashWatching, @unchecked Sendable {
    private let lock = NSLock()
    private var handler: (@Sendable (URL) -> Void)?
    private var storedCandidates: [TrashedAppCandidate]
    private var storedBundlesInTrash: Set<URL>?
    private var storedStatus: @Sendable (URL) -> RemovalOutcome.Status = { _ in .moved(bytes: 1_024) }
    private var storedStartCount = 0
    private var storedStopCount = 0
    private var storedInspectsOnMainThread: [Bool] = []
    private var storedCleanedBatches: [[TrashedAppCandidate]] = []
    private var storedCleanedSelections: [Set<URL>] = []
    private var storedInspectGate: CallGate?
    private var storedPresenceGate: CallGate?
    private var storedCleanGate: CallGate?
    private var storedPresenceChecks: [[URL]] = []

    public init(candidates: [TrashedAppCandidate] = []) {
        self.storedCandidates = candidates
    }

    /// Holds each inspection at the gate before it answers, as a slow look through the Mac's apps would.
    public var inspectGate: CallGate? {
        get { lock.withLock { storedInspectGate } }
        set { lock.withLock { storedInspectGate = newValue } }
    }

    /// Holds each presence check at the gate before it answers.
    public var presenceGate: CallGate? {
        get { lock.withLock { storedPresenceGate } }
        set { lock.withLock { storedPresenceGate = newValue } }
    }

    /// Holds each move at the gate before it answers.
    public var cleanGate: CallGate? {
        get { lock.withLock { storedCleanGate } }
        set { lock.withLock { storedCleanGate = newValue } }
    }

    /// The bundles each presence check was asked about, in order.
    public var presenceChecks: [[URL]] { lock.withLock { storedPresenceChecks } }

    public var candidates: [TrashedAppCandidate] {
        get { lock.withLock { storedCandidates } }
        set { lock.withLock { storedCandidates = newValue } }
    }

    public var bundlesInTrash: Set<URL>? {
        get { lock.withLock { storedBundlesInTrash } }
        set { lock.withLock { storedBundlesInTrash = newValue } }
    }

    public var status: @Sendable (URL) -> RemovalOutcome.Status {
        get { lock.withLock { storedStatus } }
        set { lock.withLock { storedStatus = newValue } }
    }

    public var startCount: Int { lock.withLock { storedStartCount } }
    public var stopCount: Int { lock.withLock { storedStopCount } }
    public var inspectsOnMainThread: [Bool] { lock.withLock { storedInspectsOnMainThread } }
    public var cleanedBatches: [[TrashedAppCandidate]] { lock.withLock { storedCleanedBatches } }
    public var cleanedSelections: [Set<URL>] { lock.withLock { storedCleanedSelections } }

    public func start(onAppTrashed: @escaping @Sendable (URL) -> Void) {
        lock.withLock {
            storedStartCount += 1
            handler = onAppTrashed
        }
    }

    public func stop() {
        lock.withLock {
            storedStopCount += 1
            handler = nil
        }
    }

    public func simulateArrival(_ url: URL) {
        let current = lock.withLock { handler }
        current?(url)
    }

    @concurrent
    public func inspectTrashedBundles(_ bundleURLs: [URL], ignoredBundleIDs: Set<String>) async
        -> [TrashedAppCandidate]
    {
        let ignoredFolded = Set(ignoredBundleIDs.map { $0.lowercased() })
        let onMain = Self.isOnMainThread()
        if let gate = inspectGate {
            await gate.pass()
        }
        let cancelled = Task.isCancelled
        return lock.withLock {
            storedInspectsOnMainThread.append(onMain)
            guard !cancelled else { return [] }
            return storedCandidates.filter { candidate in
                bundleURLs.contains(candidate.bundleURL)
                    && !ignoredFolded.contains(candidate.bundleIdentifier.lowercased())
            }
        }
    }

    private static func isOnMainThread() -> Bool {
        Thread.isMainThread
    }

    @concurrent
    public func candidatesStillInTrash(_ candidates: [TrashedAppCandidate]) async -> [TrashedAppCandidate] {
        let gate = lock.withLock {
            storedPresenceChecks.append(candidates.map(\.bundleURL))
            return storedPresenceGate
        }
        if let gate {
            await gate.pass()
        }
        let inTrash = lock.withLock { storedBundlesInTrash }
        guard let inTrash else { return candidates }
        return candidates.filter { inTrash.contains($0.bundleURL) }
    }

    @concurrent
    public func cleanTrashedAppLeftovers(_ candidates: [TrashedAppCandidate], selected: Set<URL>) async
        -> [RemovalOutcome]
    {
        let (status, gate) = lock.withLock {
            storedCleanedBatches.append(candidates)
            storedCleanedSelections.append(selected)
            return (storedStatus, storedCleanGate)
        }
        if let gate {
            await gate.pass()
        }
        return candidates.flatMap(\.leftoverURLs).filter { selected.contains($0) }.map {
            RemovalOutcome(url: $0, status: status($0))
        }
    }
}

/// Every permission reads as not granted, and the requests change nothing.
/// Answers each permission check with the value set for it, which a test may change between refreshes, and records each
/// check with whether it ran on the main thread, and the Full Disk Access answer App Management was given. With
/// `holdingAutomation`, an automation check off the main thread waits until `releaseAutomation()`, as a slow one
/// would. It requests, opens and probes nothing: those methods only record, the Automation request with whether it ran
/// on the main thread. An Automation request on the main thread runs `duringAutomationRequest`, as the run loop
/// handles a click while the AppleScript waits.
public final class FakePermissionProbe: PermissionProbing, @unchecked Sendable {
    /// The answer of each check.
    public struct Answers: Sendable {
        public var automation: Bool
        public var appManagement: Bool
        public var backgroundHelper: HelperStatus

        public init(
            automation: Bool = false,
            appManagement: Bool = false,
            backgroundHelper: HelperStatus = .notRegistered
        ) {
            self.automation = automation
            self.appManagement = appManagement
            self.backgroundHelper = backgroundHelper
        }
    }

    public let log: PortCallLog?
    private let lock = NSLock()
    private var current: Answers
    private var threads: [(check: String, onMainThread: Bool)] = []
    private var fullDiskAccessGiven: [Bool] = []
    private let automationGate: DispatchSemaphore?
    private var prompts: [(request: String, onMainThread: Bool)] = []
    private var duringAutomation: (@MainActor @Sendable () -> Void)?

    public init(log: PortCallLog? = nil, answers: Answers = Answers(), holdingAutomation: Bool = false) {
        self.log = log
        self.current = answers
        self.automationGate = holdingAutomation ? DispatchSemaphore(value: 0) : nil
    }

    /// The answers the next checks give.
    public var answers: Answers {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    /// Each check so far, in order, with whether it ran on the main thread.
    public var checks: [(check: String, onMainThread: Bool)] {
        lock.withLock { threads }
    }

    /// The Full Disk Access answer each App Management check was given, in order.
    public var appManagementFullDiskAccess: [Bool] {
        lock.withLock { fullDiskAccessGiven }
    }

    /// Lets a held automation check return.
    public func releaseAutomation() {
        automationGate?.signal()
    }

    /// The Automation requests so far, in order, with whether each ran on the main thread.
    public var requests: [(request: String, onMainThread: Bool)] {
        lock.withLock { prompts }
    }

    /// What runs while an Automation request is in the probe on the main thread.
    public var duringAutomationRequest: (@MainActor @Sendable () -> Void)? {
        get { lock.withLock { duringAutomation } }
        set { lock.withLock { duringAutomation = newValue } }
    }

    private func prompt(_ name: String = #function) {
        log?.record(name)
        let onMainThread = Thread.isMainThread
        lock.withLock { prompts.append((name, onMainThread)) }
    }

    private func check(_ name: String = #function) -> Answers {
        log?.record(name)
        let onMainThread = Thread.isMainThread
        return lock.withLock {
            threads.append((name, onMainThread))
            return current
        }
    }

    public func onboardingHasFullDiskAccess() -> Bool {
        log?.record()
        return false
    }

    public func touchSafariFolderForFullDiskAccess() {
        log?.record()
    }

    public func checkAutomationPermission() -> Bool {
        let answers = check()
        // Held only off the main thread: a check back on the main thread fails its test instead of hanging it.
        if !Thread.isMainThread {
            automationGate?.wait()
        }
        return answers.automation
    }

    public func checkAppManagementPermission(hasFDA: Bool) -> Bool {
        lock.withLock { fullDiskAccessGiven.append(hasFDA) }
        return check().appManagement
    }

    public func checkBackgroundHelperStatus() -> HelperStatus {
        check().backgroundHelper
    }

    public func touchProtectedPathsForFullDiskAccess() {
        log?.record()
    }

    public func runSystemEventsAutomationProbe() {
        prompt()
        if Thread.isMainThread, let duringAutomationRequest {
            MainActor.assumeIsolated { duringAutomationRequest() }
        }
    }

    public func probeAppManagementAccess() {
        log?.record()
    }

    public var registerBackgroundHelperError: (any Error)?

    public func registerBackgroundHelper() throws {
        log?.record()
        let errorToThrow = lock.withLock { () -> (any Error)? in
            if current.backgroundHelper == .notRegistered {
                current.backgroundHelper = .requiresApproval
            }
            return registerBackgroundHelperError
        }
        if let errorToThrow {
            throw errorToThrow
        }
    }
}

/// Records the sounds a use case asks for, in order.
@MainActor
public final class RecordingSoundFeedback: SoundFeedback {
    public private(set) var events: [SoundEvent] = []

    public init() {}

    public func play(_ event: SoundEvent) {
        events.append(event)
    }
}
