import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

/// Verifies that Checkup aggregates real scan results without artificial floor values.
@Suite("CheckupUseCase")
struct CheckupUseCaseTests {
    private static let allModules: Set<String> = ["junkSweep", "security", "upkeep", "apps", "fileReview"]

    private func makeUseCase(
        settings: FakeSettings,
        junk: JunkScanResult = JunkScanResult(items: []),
        suspicious: [PersistenceItem] = [],
        tasks: [MaintenanceTaskType] = [],
        apps: [InstalledAppInfo] = [],
        sounds: RecordingSoundFeedback
    ) -> CheckupUseCase {
        CheckupUseCase(
            junkScanner: FakeJunkScanner(result: junk),
            performanceEngine: FakePerformanceMaintainer(
                summary: PerformanceAuditSummary(availableTasks: tasks, tasks: [], startupItems: [])),
            fileReviewEngine: FakeFileReviewScanner(),
            protectionScanner: FakePersistenceScanner(suspicious: suspicious),
            applicationsEngine: FakeApplicationsManager(apps: apps),
            settings: settings,
            sounds: sounds
        )
    }

    private func app(_ name: String, size: Int64) -> InstalledAppInfo {
        InstalledAppInfo(
            bundleURL: URL(fileURLWithPath: "/Applications/\(name).app"), bundleIdentifier: "com.example.\(name)",
            displayName: name, version: "1.0", vendor: "Example", totalSizeBytes: size, serviceFiles: [])
    }

    @Test @MainActor func emptyScanReportsZeroWithoutArtificialFloors() async {
        let sounds = RecordingSoundFeedback()
        let useCase = makeUseCase(settings: FakeSettings(enabledNodes: Self.allModules), sounds: sounds)
        let report = await useCase.executeCheckupScan { _, _ in }

        #expect(report.junkBytesReclaimable == 0)
        #expect(report.fileReviewBytesFound == 0)
        #expect(report.threatsDetectedCount == 0)
        #expect(report.appUpdatesCount == 0)
        #expect(report.protectionItems.isEmpty, "no threat, so no row: nothing is made up (spec 30-002, R3.b)")
        #expect(sounds.events == [.scanStarted, .scanCompleted])
    }

    @Test @MainActor func disabledModulesReportNothing() async {
        let sounds = RecordingSoundFeedback()
        let junk = JunkScanResult(items: [
            JunkItem(
                url: URL(fileURLWithPath: "/tmp/a"), sizeBytes: 900_000_000, category: .userCache,
                isSafeToAutoSelect: true)
        ])
        let useCase = makeUseCase(
            settings: FakeSettings(enabledNodes: []), junk: junk, tasks: [.flushDNS],
            apps: [app("A", size: 1_000)], sounds: sounds)
        let report = await useCase.executeCheckupScan { _, _ in }

        // A pillar turned off has no number: nothing was looked at (spec 30-002, R2.b).
        #expect(report.junkBytesReclaimable == nil)
        #expect(report.threatsDetectedCount == nil)
        #expect(report.optimizationTasksCount == nil)
        #expect(report.appUpdatesCount == nil, "no update check ran, so there is no count (spec 025, R5.b)")
        #expect(report.fileReviewBytesFound == nil)
        #expect(report.junkItems.isEmpty)
        #expect(report.applicationItems.isEmpty)
        #expect(report.protectionItems.isEmpty)
    }

    @Test @MainActor func ignoredPathsAreLeftOutOfEveryList() async {
        let sounds = RecordingSoundFeedback()
        let keep = URL(fileURLWithPath: "/tmp/keep")
        let skip = URL(fileURLWithPath: "/tmp/ignored/cache")
        let junk = JunkScanResult(items: [
            JunkItem(url: keep, sizeBytes: 600_000_000, category: .userCache, isSafeToAutoSelect: true),
            JunkItem(url: skip, sizeBytes: 100, category: .systemLogs, isSafeToAutoSelect: true),
        ])
        let threat = PersistenceItem(
            name: "evil", location: .userLaunchAgent, executablePath: "/tmp/ignored/evil.plist", isSuspicious: true,
            reason: "Executes from temporary or hidden directory")
        let settings = FakeSettings(enabledNodes: Self.allModules, ignored: ["any": ["/tmp/ignored"]])
        let useCase = makeUseCase(settings: settings, junk: junk, suspicious: [threat], sounds: sounds)
        let report = await useCase.executeCheckupScan { _, _ in }

        #expect(report.junkItems.map(\.subtitle) == [keep.path])
        #expect(report.junkBytesReclaimable == 600_000_000)
        #expect(report.threatsDetectedCount == 0)
    }

    private static func fileReviewFile(_ path: String) -> FileReviewItem {
        FileReviewItem(
            name: URL(fileURLWithPath: path).lastPathComponent, url: URL(fileURLWithPath: path), breadcrumbPath: path,
            sizeBytes: 1_000_000_000, category: .largeUnopened, kindFilter: .other, sizeFilter: .huge,
            lastAccessDate: Date(timeIntervalSince1970: 0), iconType: .video)
    }

    /// A path is ignored when it is an ignored path or lies inside one, whatever list it was ignored in: every list
    /// leaves it out, a sibling whose name only starts the same stays, and the cleanup cleans only the safe items left.
    @Test @MainActor func ignoredPathsLeaveEveryListAndTheCleanup() async {
        func junk(_ path: String, safe: Bool = true) -> JunkItem {
            JunkItem(url: URL(fileURLWithPath: path), sizeBytes: 100, category: .userCache, isSafeToAutoSelect: safe)
        }
        let scanner = RecordingJunkScanner(
            result: JunkScanResult(items: [
                junk("/tmp/keep"), junk("/tmp/ignored/cache"), junk("/tmp/ignoredsibling"),
                junk("/tmp/unsafe", safe: false),
            ]))
        let threat = PersistenceItem(
            name: "evil", location: .userLaunchAgent, executablePath: "/tmp/ignored/evil.plist", isSuspicious: true,
            reason: "Executes from temporary or hidden directory")
        let fileReview = FileReviewScanResult(
            largeUnopenedItems: [Self.fileReviewFile("/tmp/ignored/big.mov"), Self.fileReviewFile("/tmp/k/big.mov")],
            duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [])
        let settings = FakeSettings(
            enabledNodes: Self.allModules, ignored: ["junkSweep": ["/tmp/ignored"], "updater": ["/Applications/B.app"]])
        let useCase = CheckupUseCase(
            junkScanner: scanner, performanceEngine: FakePerformanceMaintainer(),
            fileReviewEngine: FakeFileReviewScanner(result: fileReview),
            protectionScanner: FakePersistenceScanner(suspicious: [threat]),
            // Both apps have an update, so the review would list both but for the ignore list.
            applicationsEngine: FakeApplicationsManager(
                apps: ["A", "B"].map { name in
                    InstalledAppInfo(
                        bundleURL: URL(fileURLWithPath: "/Applications/\(name).app"),
                        bundleIdentifier: "com.example.\(name)", displayName: name, version: "1.0", vendor: "Example",
                        totalSizeBytes: 400, serviceFiles: [], hasUpdateAvailable: true)
                }),
            settings: settings, sounds: RecordingSoundFeedback())
        let report = await useCase.executeCheckupScan { _, _ in }

        #expect(report.junkItems.map(\.subtitle) == ["/tmp/keep", "/tmp/ignoredsibling", "/tmp/unsafe"])
        #expect(report.applicationItems.map(\.name) == ["A"])
        #expect(report.fileReviewItems.map(\.subtitle) == ["/tmp/k"])
        #expect(report.threatsDetectedCount == 0)

        _ = await useCase.executeCheckupCleanup(
            junkItems: report.junkItems.filter(\.isSelected).compactMap(\.junkItem)
        ) { _ in }
        #expect(scanner.cleanings.map { $0.map(\.url.path) } == [["/tmp/keep", "/tmp/ignoredsibling"]])
    }

    /// Run cleans the junk it is handed, on a use case other than the one that scanned, as the shell builds a new one
    /// each time it draws; handed nothing, it cleans nothing.
    @Test @MainActor func aRunCleansTheJunkItIsHandedOnAFreshUseCase() async {
        let keep = JunkItem(
            url: URL(fileURLWithPath: "/tmp/keep"), sizeBytes: 100, category: .userCache, isSafeToAutoSelect: true)
        let scanner = RecordingJunkScanner(
            result: JunkScanResult(items: [keep]), statuses: ["/tmp/keep": .moved(bytes: 100)])
        func useCase() -> CheckupUseCase {
            CheckupUseCase(
                junkScanner: scanner, performanceEngine: FakePerformanceMaintainer(),
                fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
                applicationsEngine: FakeApplicationsManager(), settings: FakeSettings(enabledNodes: Self.allModules),
                sounds: RecordingSoundFeedback())
        }
        _ = await useCase().executeCheckupScan { _, _ in }

        let nothing = await useCase().executeCheckupCleanup(junkItems: []) { _ in }
        let cleaned = await useCase().executeCheckupCleanup(junkItems: [keep]) { _ in }

        #expect(nothing.isEmpty)
        #expect(cleaned == [RemovalOutcome(url: keep.url, status: .moved(bytes: 100))])
        #expect(scanner.cleanings.map { $0.map(\.url.path) } == [["/tmp/keep"]])
    }

    /// Each list's step reads the ignore list once, not once per item, and a step that is off reads nothing.
    @Test @MainActor func eachStepReadsTheIgnoreListOnce() async {
        let junk = JunkScanResult(
            items: (0..<5).map {
                JunkItem(
                    url: URL(fileURLWithPath: "/tmp/junk\($0)"), sizeBytes: 1, category: .userCache,
                    isSafeToAutoSelect: true)
            })
        let apps = [app("A", size: 1), app("B", size: 1)]
        func reads(enabled: Set<String>) async -> (loads: Int, checks: Int) {
            let log = PortCallLog()
            let settings = FakeSettings(enabledNodes: enabled, ignored: ["junkSweep": ["/tmp/junk0"]], log: log)
            let useCase = makeUseCase(settings: settings, junk: junk, apps: apps, sounds: RecordingSoundFeedback())
            _ = await useCase.executeCheckupScan { _, _ in }
            return (
                log.calls.filter { $0 == "loadIgnoredPaths()" }.count,
                log.calls.filter { $0.hasPrefix("isPathIgnored") }.count
            )
        }

        let all = await reads(enabled: Self.allModules)
        #expect(all.loads == 4)
        #expect(all.checks == 0)
        let cleanupOnly = await reads(enabled: ["junkSweep"])
        #expect(cleanupOnly.loads == 1)
        #expect(cleanupOnly.checks == 0)
        let none = await reads(enabled: ["upkeep"])
        #expect(none.loads == 0)
        #expect(none.checks == 0)
    }

    /// The update count is the number of apps with an update, one per bundle id, as Applications lists them: 3 of 36
    /// apps have one, two of them copies of one app, so 2 (spec 025, R5.a). The review lists those apps, by name, each
    /// with its version and the new one, and no other app (spec 30-002, R3.a).
    @Test @MainActor func theUpdateCountAndReviewAreTheAppsWithAnUpdate() async {
        let sounds = RecordingSoundFeedback()
        let apps = (0..<36).reversed().map { index in
            InstalledAppInfo(
                bundleURL: URL(fileURLWithPath: "/Applications/App\(index).app"),
                bundleIdentifier: index == 3 ? "COM.EXAMPLE.APP2" : "com.example.App\(index)",
                displayName: "App\(index)", version: "1.0", vendor: "Example", totalSizeBytes: 400, serviceFiles: [],
                hasUpdateAvailable: [2, 3, 7].contains(index),
                updateNewVersion: [2, 3, 7].contains(index) ? "2.\(index)" : nil)
        }
        let useCase = makeUseCase(
            settings: FakeSettings(enabledNodes: Self.allModules), tasks: [.flushDNS, .rebuildSpotlight], apps: apps,
            sounds: sounds)
        let report = await useCase.executeCheckupScan { _, _ in }

        #expect(report.appUpdatesCount == 2)
        #expect(report.applicationItems.map { "\($0.name)|\($0.subtitle)" } == ["App3|1.0 > 2.3", "App7|1.0 > 2.7"])
        #expect(report.optimizationTasksCount == 2)
    }

    /// The File Review card's number is what its review lists, the large unopened files (spec 30-005, R3.a). Its step asks
    /// for no duplicate or look-alike photo at all (spec 30-011, `aScanAsksForNoDuplicateOrLookalikePhoto`).
    @Test @MainActor func theFileReviewNumberIsWhatItsReviewLists() async {
        let fileReview = FileReviewScanResult(
            largeUnopenedItems: [Self.fileReviewFile("/tmp/k/big.mov")], duplicateGroups: [], lookalikePhotoGroups: [],
            downloadItems: [])
        let useCase = CheckupUseCase(
            junkScanner: FakeJunkScanner(), performanceEngine: FakePerformanceMaintainer(),
            fileReviewEngine: FakeFileReviewScanner(result: fileReview), protectionScanner: FakePersistenceScanner(),
            applicationsEngine: FakeApplicationsManager(), settings: FakeSettings(enabledNodes: Self.allModules),
            sounds: RecordingSoundFeedback())

        let report = await useCase.executeCheckupScan { _, _ in }
        let listed = report.fileReviewItems.reduce(Int64(0)) { $0 + $1.sizeBytes }

        #expect(listed == 1_000_000_000)
        #expect(report.fileReviewBytesFound == listed)
    }

    @Test @MainActor func progressEndsWithTheCompletionMessage() async {
        let sounds = RecordingSoundFeedback()
        let useCase = makeUseCase(settings: FakeSettings(enabledNodes: Self.allModules), sounds: sounds)
        let log = ProgressLog()
        _ = await useCase.executeCheckupScan { fraction, message in log.append(fraction, message) }

        let last = log.entries.last
        #expect(last?.0 == 1.0)
        #expect(last?.1 == "Checkup scan complete")
        #expect(log.entries.first?.1 == "Scanning system & AI caches...")
    }

    /// A scan says, at each step, which pillar it skipped as Settings turns it off, so the screen waits for no number
    /// of it; with every pillar on it skips none (spec 025, R5.b; spec 30-002, R2).
    @Test @MainActor func aSkippedPillarIsSaidSo() async {
        final class Last: @unchecked Sendable {
            private let lock = NSLock()
            private var stored: CheckupUseCase.PartialMetrics?
            var value: CheckupUseCase.PartialMetrics? { lock.withLock { stored } }
            func set(_ metrics: CheckupUseCase.PartialMetrics) { lock.withLock { stored = metrics } }
        }
        func lastMetrics(_ enabled: Set<String>) async -> CheckupUseCase.PartialMetrics? {
            let last = Last()
            _ = await makeUseCase(settings: FakeSettings(enabledNodes: enabled), sounds: RecordingSoundFeedback())
                .executeCheckupScan(onPartialMetrics: { last.set($0) }) { _, _ in }
            return last.value
        }

        let off = await lastMetrics(["junkSweep"])
        let on = await lastMetrics(Self.allModules)

        #expect(off?.skipped == [.security, .upkeep, .apps, .fileReview])
        #expect(off?.threatsDetectedCount == nil)
        #expect(off?.appUpdatesCount == nil)
        #expect(on?.skipped == [])
        #expect(on?.appUpdatesCount == 0)
    }

    /// A scan asks the performance engine for its tasks alone: Checkup shows no startup item, so it asks for no
    /// login item, which could raise the Automation prompt (spec 30-007, R3.a).
    @Test @MainActor func aScanAsksForNoLoginItem() async {
        let calls = PortCallLog()
        let useCase = CheckupUseCase(
            junkScanner: FakeJunkScanner(), performanceEngine: FakePerformanceMaintainer(log: calls),
            fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
            applicationsEngine: FakeApplicationsManager(), settings: FakeSettings(enabledNodes: Self.allModules),
            sounds: RecordingSoundFeedback())

        _ = await useCase.executeCheckupScan { _, _ in }

        #expect(calls.calls == ["evaluateMaintenanceTasks(onProgress:)"])
    }

    /// A scan asks File Review's engine for the large unopened files and the downloads alone, which its review lists: no
    /// file is hashed for duplicates and no image compared (spec 30-011, R2.a).
    @Test @MainActor func aScanAsksForNoDuplicateOrLookalikePhoto() async {
        let calls = PortCallLog()
        let useCase = CheckupUseCase(
            junkScanner: FakeJunkScanner(), performanceEngine: FakePerformanceMaintainer(),
            fileReviewEngine: FakeFileReviewScanner(log: calls), protectionScanner: FakePersistenceScanner(),
            applicationsEngine: FakeApplicationsManager(), settings: FakeSettings(enabledNodes: Self.allModules),
            sounds: RecordingSoundFeedback())

        _ = await useCase.executeCheckupScan { _, _ in }

        #expect(calls.calls == ["scanLargeUnopenedFiles(in:onProgress:)"])
    }

    /// A scan looks for no leftover: nothing in Checkup shows them, and Run never removes them (spec 30-002, R6.b).
    @Test @MainActor func aScanLooksForNoLeftovers() async {
        let calls = PortCallLog()
        let useCase = CheckupUseCase(
            junkScanner: FakeJunkScanner(log: calls), performanceEngine: FakePerformanceMaintainer(log: calls),
            fileReviewEngine: FakeFileReviewScanner(log: calls), protectionScanner: FakePersistenceScanner(log: calls),
            applicationsEngine: FakeApplicationsManager(log: calls),
            settings: FakeSettings(enabledNodes: Self.allModules), sounds: RecordingSoundFeedback())

        _ = await useCase.executeCheckupScan { _, _ in }

        #expect(calls.calls.contains("scanInstalledApplications(onProgress:)"))
        #expect(!calls.calls.contains("scanOrphanLeftovers(allInstalledBundleIDs:)"))
    }

    /// With only Cleanup on, a scan asks only the junk scanner, and its steps report the same progress as with every
    /// pillar on (spec 018, R4.a).
    @Test @MainActor func aScanAsksOnlyThePillarsTurnedOn() async {
        let calls = PortCallLog()
        func useCase(_ enabled: Set<String>) -> CheckupUseCase {
            CheckupUseCase(
                junkScanner: FakeJunkScanner(log: calls), performanceEngine: FakePerformanceMaintainer(log: calls),
                fileReviewEngine: FakeFileReviewScanner(log: calls),
                protectionScanner: FakePersistenceScanner(log: calls),
                applicationsEngine: FakeApplicationsManager(log: calls), settings: FakeSettings(enabledNodes: enabled),
                sounds: RecordingSoundFeedback())
        }
        let everyPillar = ProgressLog()
        _ = await useCase(Self.allModules).executeCheckupScan { fraction, message in
            everyPillar.append(fraction, message)
        }
        let askedBefore = calls.calls.count
        let cleanupOnly = ProgressLog()

        _ = await useCase(["junkSweep"]).executeCheckupScan { fraction, message in
            cleanupOnly.append(fraction, message)
        }

        #expect(Array(calls.calls.dropFirst(askedBefore)) == ["scanAllJunk(onProgress:)"])
        #expect(cleanupOnly.entries.map { $0.0 } == everyPillar.entries.map { $0.0 })
    }

    /// A scan cancelled as its junk step reports runs no further step and reports nothing more: only the junk scanner
    /// is asked, and the only sound is the start's (spec 014, R3.a).
    @Test @MainActor func aCancelledScanRunsNoFurtherStepAndPlaysNoCompletionSound() async {
        let sounds = RecordingSoundFeedback()
        let calls = PortCallLog()
        let useCase = CheckupUseCase(
            junkScanner: FakeJunkScanner(log: calls), performanceEngine: FakePerformanceMaintainer(log: calls),
            fileReviewEngine: FakeFileReviewScanner(log: calls), protectionScanner: FakePersistenceScanner(log: calls),
            applicationsEngine: FakeApplicationsManager(log: calls),
            settings: FakeSettings(enabledNodes: Self.allModules), sounds: sounds)
        let log = ProgressLog()

        _ = await Task { @MainActor in
            await useCase.executeCheckupScan { fraction, message in
                log.append(fraction, message)
                if fraction > 0.06 { withUnsafeCurrentTask { $0?.cancel() } }
            }
        }.value

        #expect(calls.calls == ["scanAllJunk(onProgress:)"])
        #expect(log.entries.count == 2, "the junk step's start and its scanner's one report")
        #expect(sounds.events == [.scanStarted])
    }
}

/// A whole Checkup scan as it ran on 2026-10-28: every progress report and partial metric, the sounds, every field of
/// the report but its time, and what the cleanup after it cleans, with every pillar on and with every pillar off.
@Suite("CheckupUseCase golden")
struct CheckupUseCaseGoldenTests {
    /// The partial metrics a scan sent, in order.
    private final class MetricsLog: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [CheckupUseCase.PartialMetrics] = []

        func append(_ metrics: CheckupUseCase.PartialMetrics) {
            lock.withLock { stored.append(metrics) }
        }

        var lines: [String] {
            lock.withLock {
                stored.map { m in
                    // "off" for a pillar the scan skipped, "-" for a number not sent yet.
                    func field(_ value: (some CustomStringConvertible)?, _ pillar: CheckupPillar) -> String {
                        m.skipped.contains(pillar) ? "off" : value.map(\.description) ?? "-"
                    }
                    return [
                        field(m.junkBytesReclaimable, .junkSweep), field(m.threatsDetectedCount, .security),
                        field(m.optimizationTasksCount, .upkeep), field(m.appUpdatesCount, .apps),
                        field(m.fileReviewBytesFound, .fileReview),
                    ].joined(separator: ",")
                }
            }
        }
    }

    private static func items(_ items: [CheckupReviewItem]) -> [String] {
        items.map { "\($0.name)|\($0.subtitle)|\($0.sizeBytes)|\($0.icon)|\($0.isSelected)" }
    }

    /// Runs a scan and the cleanup after it over a fixed set of fakes, and describes all of it.
    @MainActor
    private static func run(enabled: Set<String>) async -> [String] {
        func junk(_ path: String, safe: Bool = true) -> JunkItem {
            JunkItem(url: URL(fileURLWithPath: path), sizeBytes: 100, category: .userCache, isSafeToAutoSelect: safe)
        }
        let scanner = RecordingJunkScanner(
            result: JunkScanResult(items: [
                junk("/tmp/keep"), junk("/tmp/ignored/cache"), junk("/tmp/unsafe", safe: false),
            ]))
        let threats = [
            PersistenceItem(
                name: "evil", location: .userLaunchAgent, executablePath: "/tmp/evil.plist", isSuspicious: true,
                reason: "Executes from temporary or hidden directory"),
            PersistenceItem(
                name: "hidden", location: .userLaunchAgent, executablePath: "/tmp/ignored/hidden.plist",
                isSuspicious: true, reason: "x"),
        ]
        let fileReview = FileReviewScanResult(
            largeUnopenedItems: [
                FileReviewItem(
                    name: "big.mov", url: URL(fileURLWithPath: "/tmp/k/big.mov"), breadcrumbPath: "/tmp/k/big.mov",
                    sizeBytes: 1_000_000_000, category: .largeUnopened, kindFilter: .other, sizeFilter: .huge,
                    lastAccessDate: Date(timeIntervalSince1970: 0), iconType: .video)
            ], duplicateGroups: [], lookalikePhotoGroups: [], downloadItems: [])
        let apps = (0..<9).map { index in
            InstalledAppInfo(
                bundleURL: URL(fileURLWithPath: "/Applications/App\(index).app"),
                bundleIdentifier: "com.example.app\(index)", displayName: "App\(index)", version: "1.\(index)",
                vendor: "Example", totalSizeBytes: Int64(400 + index), serviceFiles: [])
        }
        let sounds = RecordingSoundFeedback()
        let useCase = CheckupUseCase(
            junkScanner: scanner,
            performanceEngine: FakePerformanceMaintainer(
                summary: PerformanceAuditSummary(
                    availableTasks: [.flushDNS, .rebuildSpotlight], tasks: [], startupItems: [])),
            fileReviewEngine: FakeFileReviewScanner(result: fileReview),
            protectionScanner: FakePersistenceScanner(suspicious: threats),
            applicationsEngine: FakeApplicationsManager(apps: apps),
            settings: FakeSettings(enabledNodes: enabled, ignored: ["junkSweep": ["/tmp/ignored"]]), sounds: sounds)
        let progress = ProgressLog()
        let metrics = MetricsLog()

        let report = await useCase.executeCheckupScan(onPartialMetrics: { metrics.append($0) }) { fraction, message in
            progress.append(fraction, message)
        }
        let cleaned = await useCase.executeCheckupCleanup(
            junkItems: report.junkItems.filter(\.isSelected).compactMap(\.junkItem)
        ) { _ in }

        return progress.entries.map { "progress \($0.0) \($0.1)" } + metrics.lines.map { "metrics \($0)" }
            + [
                "report "
                    + [
                        report.junkBytesReclaimable.map(String.init), report.threatsDetectedCount.map(String.init),
                        report.optimizationTasksCount.map(String.init), report.appUpdatesCount.map(String.init),
                        report.fileReviewBytesFound.map(String.init),
                    ].map { $0 ?? "-" }.joined(separator: " ")
            ] + Self.items(report.junkItems).map { "junk \($0)" }
            + Self.items(report.protectionItems).map { "protection \($0)" }
            + Self.items(report.performanceItems).map { "performance \($0)" }
            + Self.items(report.applicationItems).map { "app \($0)" }
            + Self.items(report.fileReviewItems).map { "fileReview \($0)" }
            + [
                "sounds \(sounds.events)",
                "cleaned \(cleaned.reduce(Int64(0)) { $0 + $1.movedBytes }) \(scanner.cleanings.map { $0.map(\.url.path) })",
            ]
    }

    @Test @MainActor func aScanWithEveryPillarOn() async {
        let lines = await Self.run(enabled: ["junkSweep", "security", "upkeep", "apps", "fileReview"])
        let expected: [String] =
            [
                "progress 0.06 Scanning system & AI caches...",
                "progress 0.24 Analyzing ~/Library/Caches & Xcode DerivedData...",
                "progress 0.26 Checking LaunchAgents, LaunchDaemons and their code signatures...",
                "progress 0.44000000000000006 Checking LaunchAgents, LaunchDaemons and their code signatures...",
                "progress 0.46 Preparing maintenance tasks.",
                "progress 0.64 Preparing maintenance tasks.",
                "progress 0.66 Comparing app versions with new releases.",
                "progress 0.81 Comparing app versions with new releases.",
                "progress 0.83 Looking for large files that take up space", "progress 0.98 done",
                "progress 1.0 Checkup scan complete",
                "metrics 200,-,-,-,-", "metrics 200,1,-,-,-", "metrics 200,1,2,-,-", "metrics 200,1,2,0,-",
                "metrics 200,1,2,0,1000000000", "report 200 1 2 0 1000000000",
                "junk User Cache Files|/tmp/keep|100|trash.fill|true",
                "junk User Cache Files|/tmp/unsafe|100|trash.fill|false",
                "protection evil|Executes from temporary or hidden directory — /tmp/evil.plist|0|"
                    + "exclamationmark.shield.fill|true",
                "fileReview big.mov|/tmp/k|1000000000|archivebox.fill|true",
                "sounds [ClarifyDomain.SoundEvent.scanStarted, ClarifyDomain.SoundEvent.scanCompleted, "
                    + "ClarifyDomain.SoundEvent.cleanCompleted]",
                #"cleaned 0 [["/tmp/keep"]]"#,
            ]
        #expect(lines == expected)
    }

    @Test @MainActor func aScanWithEveryPillarOff() async {
        let lines = await Self.run(enabled: [])
        let expected: [String] = [
            "progress 0.06 Scanning system & AI caches...",
            "progress 0.24 Analyzing ~/Library/Caches & Xcode DerivedData...",
            "progress 0.26 Checking LaunchAgents, LaunchDaemons and their code signatures...",
            "progress 0.44000000000000006 Checking LaunchAgents, LaunchDaemons and their code signatures...",
            "progress 0.46 Preparing maintenance tasks.",
            "progress 0.64 Preparing maintenance tasks.",
            "progress 0.66 Comparing app versions with new releases.",
            "progress 0.81 Comparing app versions with new releases.",
            "progress 0.83 Looking for large files that take up space",
            "progress 0.98 Looking for large files that take up space", "progress 1.0 Checkup scan complete",
            "metrics off,-,-,-,-", "metrics off,off,-,-,-", "metrics off,off,off,-,-", "metrics off,off,off,off,-",
            "metrics off,off,off,off,off", "report - - - - -",
            "sounds [ClarifyDomain.SoundEvent.scanStarted, ClarifyDomain.SoundEvent.scanCompleted, "
                + "ClarifyDomain.SoundEvent.cleanCompleted]",
            "cleaned 0 []",
        ]
        #expect(lines == expected)
    }

    /// Each step lasts at least the least time it is given, from its first progress to the next step's and to the end.
    @Test @MainActor func eachStepLastsItsLeastTime() async {
        let useCase = CheckupUseCase(
            junkScanner: FakeJunkScanner(), performanceEngine: FakePerformanceMaintainer(),
            fileReviewEngine: FakeFileReviewScanner(), protectionScanner: FakePersistenceScanner(),
            applicationsEngine: FakeApplicationsManager(), settings: FakeSettings(enabledNodes: []),
            sounds: RecordingSoundFeedback())
        let starts = StepStarts()

        _ = await useCase.executeCheckupScan(minimumStepDurationNanoseconds: 30_000_000) { fraction, _ in
            starts.record(fraction)
        }

        let gaps = starts.gaps
        #expect(starts.fractions == [0.06, 0.26, 0.46, 0.66, 0.83, 1.0])
        #expect(gaps.count == 5)
        #expect(gaps.allSatisfy { $0 >= .milliseconds(25) }, "\(gaps)")
    }
}

/// When each step of a scan began, and when the scan ended.
private final class StepStarts: @unchecked Sendable {
    private static let marks: Set<Double> = [0.06, 0.26, 0.46, 0.66, 0.83, 1.0]
    private let lock = NSLock()
    private var stored: [(Double, ContinuousClock.Instant)] = []

    func record(_ fraction: Double) {
        let now = ContinuousClock.now
        guard Self.marks.contains(fraction) else { return }
        lock.withLock { stored.append((fraction, now)) }
    }

    var fractions: [Double] { lock.withLock { stored.map(\.0) } }

    /// The time from each step's start to the next one's, the last to the end.
    var gaps: [Duration] {
        lock.withLock { zip(stored, stored.dropFirst()).map { $1.1 - $0.1 } }
    }
}

/// Collects progress callbacks, which arrive from several tasks.
final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [(Double, String)] = []

    func append(_ fraction: Double, _ message: String) {
        lock.withLock { stored.append((fraction, message)) }
    }

    var entries: [(Double, String)] {
        lock.withLock { stored }
    }
}
