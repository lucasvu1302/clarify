import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// Each screen is built with fakes and hosted as the shell shows it, so its `body` and `onAppear` run. A screen
    /// opens on its intro: it shows its Scan button, tells the shell it shows no results, and asks its ports for
    /// nothing. Nothing here presses a button.
    @Suite("Screen bodies")
    @MainActor
    struct ScreenBodies {
        static let screenSize = NSSize(width: 947, height: 720)

        /// Records what a screen reports through `onResultsStateChanged`.
        final class ResultsLog {
            var states: [Bool] = []

            func record(_ inResults: Bool) {
                states.append(inResults)
            }
        }

        /// What every intro shows on opening: the module's Scan button and a drawn picture.
        private func expectIntro(
            _ screen: HostedView, theme: ModuleTheme, sourceLocation: SourceLocation = #_sourceLocation
        ) {
            #expect(screen.scanButtons.map(\.mode) == [.action(title: "Scan")], sourceLocation: sourceLocation)
            #expect(screen.scanButtons.map(\.theme) == [theme], sourceLocation: sourceLocation)
            #expect(screen.drawnColorCount() > HostedView.minimumColors, sourceLocation: sourceLocation)
        }

        @Test func checkup() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let sounds = RecordingSoundFeedback()
                let useCase = CheckupUseCase(
                    junkScanner: FakeJunkScanner(log: log), performanceEngine: FakePerformanceMaintainer(log: log),
                    fileReviewEngine: FakeFileReviewScanner(log: log),
                    protectionScanner: FakePersistenceScanner(log: log),
                    applicationsEngine: FakeApplicationsManager(log: log),
                    settings: FakeSettings(enabledNodes: [], log: log), sounds: sounds)
                let screen = HostedView(CheckupScreen(orchestrator: useCase), size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                expectIntro(screen, theme: .checkup)
                #expect(log.calls.isEmpty)
                #expect(sounds.events.isEmpty)
            }
        }

        @Test func cleanup() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let results = ResultsLog()
                let screen = HostedView(
                    JunkSweepScreen(engine: FakeJunkScanner(log: log), onResultsStateChanged: results.record),
                    size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                expectIntro(screen, theme: .junkSweep)
                #expect(results.states == [false])
                #expect(log.calls.isEmpty)
            }
        }

        @Test func protection() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let results = ResultsLog()
                let screen = HostedView(
                    SecurityScreen(
                        scanner: FakePersistenceScanner(log: log), fileSystem: FakeFileSystem(log: log),
                        appQuitter: FakeAppQuitter(log: log), onResultsStateChanged: results.record),
                    size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                expectIntro(screen, theme: .security)
                #expect(results.states == [false])
                #expect(log.calls.isEmpty)
            }
        }

        @Test func performance() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let results = ResultsLog()
                let screen = HostedView(
                    UpkeepScreen(
                        engine: FakePerformanceMaintainer(log: log), helperClient: FakeCommandRunner(log: log),
                        appQuitter: FakeAppQuitter(),
                        onResultsStateChanged: results.record),
                    size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                expectIntro(screen, theme: .upkeep)
                #expect(results.states == [false])
                #expect(log.calls.isEmpty)
            }
        }

        @Test func applications() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let results = ResultsLog()
                let screen = HostedView(
                    AppsScreen(
                        engine: FakeApplicationsManager(log: log), onResultsStateChanged: results.record),
                    size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                expectIntro(screen, theme: .apps)
                #expect(results.states == [false])
                #expect(log.calls.isEmpty)
            }
        }

        @Test func fileReview() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let results = ResultsLog()
                let screen = HostedView(
                    FileReviewScreen(engine: FakeFileReviewScanner(log: log), onResultsStateChanged: results.record),
                    size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                expectIntro(screen, theme: .fileReview)
                #expect(results.states == [false])
                #expect(log.calls.isEmpty)
            }
        }

        @Test func storageMap() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let results = ResultsLog()
                let screen = HostedView(
                    StorageMapScreen(engine: FakeStorageMapScanner(log: log), onResultsStateChanged: results.record),
                    size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                expectIntro(screen, theme: .storageMap)
                #expect(results.states == [false])
                #expect(log.calls.isEmpty)
            }
        }

        @Test func cloudFiles() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let screen = HostedView(CloudFilesScreen(cloudFiles: FakeCloudFiles(log: log)), size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                expectIntro(screen, theme: .cloudFiles)
                #expect(log.calls.isEmpty)
            }
        }

        @Test func privacy() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let screen = HostedView(PrivacyScreen(engine: FakePrivacyScanner(log: log)), size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                expectIntro(screen, theme: .privacy)
                #expect(log.calls.isEmpty)
            }
        }

        @Test func quickTools() async throws {
            try await preservingDefaults {
                var selected: [NavigationSection] = []
                let screen = HostedView(QuickToolsScreen { selected.append($0) }, size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                #expect(screen.scanButtons.isEmpty)
                #expect(screen.drawnColorCount() > HostedView.minimumColors)
                #expect(selected.isEmpty)
            }
        }

        @Test func liveMonitorSamplesTelemetryOnce() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                var selected: [NavigationSection] = []
                let screen = HostedView(
                    LiveMonitorScreen(service: FakeTelemetry(log: log)) { selected.append($0) }, size: Self.screenSize)
                defer { screen.close() }
                await screen.settle()

                try await screen.wait { log.calls == ["sampleCurrentTelemetry()"] }
                #expect(screen.scanButtons.isEmpty)
                #expect(screen.drawnColorCount() > HostedView.minimumColors)
                #expect(log.calls == ["sampleCurrentTelemetry()"])
                #expect(selected.isEmpty)
            }
        }

        /// The shell mounts its ten screens at once, each with an engine from its own factory, and opens on Smart
        /// Care. With the menu bar item turned off in Settings, it leaves the menu bar alone.
        @Test func shellMountsEveryScreenAndStartsNothing() async throws {
            try await preservingDefaults {
                UserDefaults.standard.set(false, forKey: "clarify.settings.enableMenu")
                let log = PortCallLog()
                let made = FactoryLog()
                let shell = HostedView(
                    MainShellView(dependencies: fakeDependencies(log: log, made: made)),
                    size: NSSize(width: 1200, height: 720))
                defer { shell.close() }
                await shell.settle()

                #expect(
                    Set(shell.scanButtons.map(\.theme)) == [
                        .checkup, .junkSweep, .security, .upkeep, .apps, .fileReview, .storageMap, .cloudFiles,
                    ])
                #expect(shell.scanButtons.allSatisfy { $0.mode == .action(title: "Scan") })
                #expect(
                    made.names == [
                        "checkup", "junk", "persistence", "performance", "runner", "applications", "fileReview",
                        "storageMap", "telemetry",
                    ])
                // Live Monitor, hidden, takes no sample until it is shown.
                #expect(log.calls.isEmpty)
                #expect(UserDefaults.standard.object(forKey: "NSStatusItem Visible Item-0") == nil)
                #expect(shell.drawnColorCount() > HostedView.minimumColors)
            }
        }

        /// Asked from outside its window to show Live Monitor, as the menu bar panel's Open buttons ask for their
        /// screens, the shell shows it, and Live Monitor, shown, samples the telemetry.
        @Test func theShellShowsTheScreenItIsAskedFor() async throws {
            try await preservingDefaults {
                UserDefaults.standard.set(false, forKey: "clarify.settings.enableMenu")
                let log = PortCallLog()
                let shell = HostedView(
                    MainShellView(dependencies: fakeDependencies(log: log, made: FactoryLog())),
                    size: NSSize(width: 1200, height: 720))
                defer { shell.close() }
                await shell.settle()
                #expect(log.calls.isEmpty)

                MainShellView.requestSection(.liveMonitor)
                try await shell.wait { log.calls == ["sampleCurrentTelemetry()"] }
                #expect(log.calls == ["sampleCurrentTelemetry()"])
            }
        }

        /// The factories the shell called, by name.
        final class FactoryLog {
            var names: Set<String> = []
        }

        private func fakeDependencies(log: PortCallLog, made: FactoryLog) -> ClarifyDependencies {
            let settings = FakeSettings(enabledNodes: [], log: log)
            return ClarifyDependencies(
                makeCheckup: {
                    made.names.insert("checkup")
                    return CheckupUseCase(
                        junkScanner: FakeJunkScanner(log: log),
                        performanceEngine: FakePerformanceMaintainer(log: log),
                        fileReviewEngine: FakeFileReviewScanner(log: log),
                        protectionScanner: FakePersistenceScanner(log: log),
                        applicationsEngine: FakeApplicationsManager(log: log), settings: settings,
                        sounds: RecordingSoundFeedback())
                },
                makeJunkScanner: {
                    made.names.insert("junk")
                    return FakeJunkScanner(log: log)
                },
                makePersistenceScanner: {
                    made.names.insert("persistence")
                    return FakePersistenceScanner(log: log)
                },
                makePerformanceMaintainer: {
                    made.names.insert("performance")
                    return FakePerformanceMaintainer(log: log)
                },
                makePrivilegedRunner: {
                    made.names.insert("runner")
                    return FakeCommandRunner(log: log)
                },
                makeApplicationsManager: {
                    made.names.insert("applications")
                    return FakeApplicationsManager(log: log)
                },
                makeFileReviewScanner: {
                    made.names.insert("fileReview")
                    return FakeFileReviewScanner(log: log)
                },
                makeStorageMapScanner: {
                    made.names.insert("storageMap")
                    return FakeStorageMapScanner(log: log)
                },
                makePrivacyScanner: {
                    made.names.insert("privacy")
                    return FakePrivacyScanner(log: log)
                },
                makeTelemetry: {
                    made.names.insert("telemetry")
                    return FakeTelemetry(log: log)
                },
                cloudFiles: FakeCloudFiles(log: log),
                fileSystem: FakeFileSystem(log: log),
                appQuitter: FakeAppQuitter(log: log),
                settings: settings,
                permissions: FakePermissionProbe(log: log),
                languages: FakeInterfaceLanguages(),
                relauncher: FakeRelauncher()
            )
        }
    }
}
