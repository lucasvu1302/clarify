import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Combine
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    @Suite("TrashWatchController & DeepLink Presentation")
    @MainActor
    struct TrashWatchAndSettingsMergeTests {
        private static let bundle = URL(fileURLWithPath: "/Users/test/.Trash/Studio.app")
        private static let other = URL(fileURLWithPath: "/Users/test/.Trash/Tool.app")
        private static let support = URL(fileURLWithPath: "/Users/test/Library/Application Support/Studio")
        private static let prefs = URL(fileURLWithPath: "/Users/test/Library/Preferences/com.example.Studio.plist")
        private static let caches = URL(fileURLWithPath: "/Users/test/Library/Caches/com.example.Studio")
        private static let toolPrefs = URL(fileURLWithPath: "/Users/test/Library/Preferences/com.example.Tool.plist")
        private static let third = URL(fileURLWithPath: "/Users/test/.Trash/Editor.app")
        private static let editorPrefs = URL(
            fileURLWithPath: "/Users/test/Library/Preferences/com.example.Editor.plist")

        private static var studio: TrashedAppCandidate {
            TrashedAppCandidate(
                bundleURL: bundle, bundleIdentifier: "com.example.Studio", displayName: "Studio",
                leftovers: [
                    TrashedLeftover(url: support, sizeBytes: 8_192), TrashedLeftover(url: prefs, sizeBytes: 512),
                    TrashedLeftover(url: caches, sizeBytes: 4_096),
                ])
        }

        private static var tool: TrashedAppCandidate {
            TrashedAppCandidate(
                bundleURL: other, bundleIdentifier: "com.example.Tool", displayName: "Tool",
                leftovers: [TrashedLeftover(url: toolPrefs, sizeBytes: 256)])
        }

        private static var editor: TrashedAppCandidate {
            TrashedAppCandidate(
                bundleURL: third, bundleIdentifier: "com.example.Editor", displayName: "Editor",
                leftovers: [TrashedLeftover(url: editorPrefs, sizeBytes: 128)])
        }

        private static func controller(
            _ watcher: FakeTrashWatcher, settings: FakeSettings = FakeSettings(enabledNodes: []),
            sounds: RecordingSoundFeedback = RecordingSoundFeedback(), presenter: RecordingPromptPresenter,
            lifetime: Duration = .seconds(30), presence: Duration = .seconds(30)
        ) -> TrashWatchController {
            TrashWatchController(
                watcher: watcher, settings: settings, sounds: sounds,
                debouncer: TrashEventDebouncer(quietPeriod: 0.02, maximumWait: 0.05, memory: 300),
                presenter: presenter, promptLifetime: lifetime, presenceInterval: presence)
        }

        /// Polls `condition` for about two and a half seconds at most.
        private static func wait(until condition: () -> Bool) async throws {
            for _ in 0..<250 where !condition() {
                try await Task.sleep(for: .milliseconds(10))
            }
        }

        /// The prompt lists every leftover ticked; Move to Trash moves only the ticked ones, shows what moved, and
        /// plays the completion sound as every ticked one moved (R2.a).
        @Test func thePromptMovesOnlyTheTickedLeftoversAndSaysWhatMoved() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio])
            let presenter = RecordingPromptPresenter()
            let sounds = RecordingSoundFeedback()
            let controller = Self.controller(watcher, sounds: sounds, presenter: presenter)
            controller.syncEnabled(true)
            defer { controller.syncEnabled(false) }

            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_000))
            try await Self.wait { presenter.current != nil }
            let prompt = try #require(presenter.current)
            #expect(prompt.selected == [Self.support, Self.prefs, Self.caches])
            prompt.toggle(Self.prefs)
            prompt.moveSelected()
            try await Self.wait { prompt.phase != .moving && prompt.phase != .review }

            #expect(watcher.cleanedSelections == [[Self.support, Self.caches]])
            guard case .result(let result) = prompt.phase else {
                Issue.record("the prompt shows no result")
                return
            }
            #expect(result.movedCount == 2)
            #expect(result.stayed.isEmpty)
            #expect(sounds.events == [.cleanCompleted])
        }

        /// A leftover that stays turns the prompt into an error with the reason, plays no completion sound, and the
        /// app is asked about again when it next lands in the Trash (R2.c).
        @Test func aLeftoverThatStaysTurnsThePromptIntoAnErrorAndPromptsAgainLater() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio])
            let caches = Self.caches
            watcher.status = { $0 == caches ? .failed(.noPermission) : .moved(bytes: 1_024) }
            let presenter = RecordingPromptPresenter()
            let sounds = RecordingSoundFeedback()
            let controller = Self.controller(watcher, sounds: sounds, presenter: presenter)
            controller.syncEnabled(true)
            defer { controller.syncEnabled(false) }

            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_000))
            try await Self.wait { presenter.current != nil }
            let prompt = try #require(presenter.current)
            prompt.moveSelected()
            try await Self.wait { prompt.phase != .moving && prompt.phase != .review }
            guard case .result(let result) = prompt.phase else {
                Issue.record("the prompt shows no result")
                return
            }
            prompt.done()
            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_010))
            try await Self.wait { presenter.shown.count == 2 }

            #expect(result.movedCount == 2)
            #expect(result.stayed.map(\.url) == [Self.caches])
            #expect(result.stayed.first?.note == RemovalNotes.note(for: .failed(.noPermission)))
            #expect(sounds.events.isEmpty)
            #expect(presenter.dismissCount == 1)
            #expect(presenter.shown.count == 2)
        }

        /// A prompt closes after its lifetime and moves nothing (R3.a).
        @Test func thePromptClosesAfterItsLifetimeAndMovesNothing() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio])
            let presenter = RecordingPromptPresenter()
            let controller = Self.controller(watcher, presenter: presenter, lifetime: .milliseconds(150))
            controller.syncEnabled(true)
            defer { controller.syncEnabled(false) }

            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_000))
            try await Self.wait { presenter.current != nil }
            try await Self.wait { presenter.dismissCount == 1 }

            #expect(presenter.shown.count == 1)
            #expect(presenter.dismissCount == 1)
            #expect(watcher.cleanedBatches.isEmpty)
        }

        /// The prompt drops an app whose bundle left the Trash, and closes, moving nothing, once none is left (R3.b).
        @Test func thePromptDropsAppsThatLeftTheTrashAndClosesWhenNoneIsLeft() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio, Self.tool])
            let presenter = RecordingPromptPresenter()
            let controller = Self.controller(watcher, presenter: presenter, presence: .milliseconds(30))
            controller.syncEnabled(true)
            defer { controller.syncEnabled(false) }

            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_000))
            controller.handleArrival(Self.other, now: Date(timeIntervalSince1970: 1_000.01))
            try await Self.wait { presenter.current?.candidates.count == 2 }
            let prompt = try #require(presenter.current)
            watcher.bundlesInTrash = [Self.bundle]
            try await Self.wait { prompt.candidates.count == 1 }
            let afterOneLeft = prompt.candidates.map(\.bundleIdentifier)
            let ticksAfterOneLeft = prompt.selected
            watcher.bundlesInTrash = []
            try await Self.wait { presenter.dismissCount == 1 }

            #expect(afterOneLeft == ["com.example.Studio"])
            #expect(ticksAfterOneLeft == [Self.support, Self.prefs, Self.caches])
            #expect(presenter.dismissCount == 1)
            #expect(watcher.cleanedBatches.isEmpty)
        }

        /// Turning Watch Trash off stops a prompt still waiting for its quiet period and any arrival after it, and
        /// turning it on again brings back none of them (R3.c).
        @Test func turningWatchTrashOffStopsEveryPendingPrompt() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio])
            let presenter = RecordingPromptPresenter()
            let controller = TrashWatchController(
                watcher: watcher, settings: FakeSettings(enabledNodes: []), sounds: RecordingSoundFeedback(),
                debouncer: TrashEventDebouncer(quietPeriod: 0.15, maximumWait: 5, memory: 300),
                presenter: presenter)

            controller.syncEnabled(true)
            controller.handleArrival(Self.bundle, now: Date())
            controller.syncEnabled(false)
            controller.handleArrival(Self.bundle, now: Date())
            controller.syncEnabled(true)
            await controller.flushPendingBatch()
            try await Task.sleep(for: .milliseconds(400))
            controller.syncEnabled(false)

            #expect(presenter.shown.isEmpty)
            #expect(watcher.inspectsOnMainThread.isEmpty)
        }

        /// Keep forgets the app so it may prompt again later, and Don't Ask Again saves it in Settings.
        @Test func keepForgetsTheAppAndDontAskAgainSavesIt() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio])
            let settings = FakeSettings(enabledNodes: [])
            let presenter = RecordingPromptPresenter()
            let controller = Self.controller(watcher, settings: settings, presenter: presenter)
            controller.syncEnabled(true)
            defer { controller.syncEnabled(false) }

            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_000))
            try await Self.wait { presenter.shown.count == 1 }
            presenter.current?.keep()
            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_010))
            try await Self.wait { presenter.shown.count == 2 }
            presenter.current?.dontAskAgain()

            #expect(presenter.dismissCount == 2)
            #expect(settings.loadIgnoredTrashPromptBundleIDs() == ["com.example.studio"])
            #expect(watcher.cleanedBatches.isEmpty)
        }

        /// Settings' Ask Again lets an app silenced with Don't Ask Again prompt again the next time it lands in the
        /// Trash (R4.b).
        @Test func askAgainLetsASilencedAppPromptAgain() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio])
            let settings = FakeSettings(enabledNodes: [])
            settings.ignoreInTrashPrompt(bundleID: "com.example.Studio")
            let presenter = RecordingPromptPresenter()
            let controller = Self.controller(watcher, settings: settings, presenter: presenter)
            controller.syncEnabled(true)
            defer { controller.syncEnabled(false) }

            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_000))
            try await Self.wait { watcher.inspectsOnMainThread.count == 1 }
            let silencedShown = presenter.shown.count
            settings.askAgainInTrashPrompt(bundleID: "com.example.studio")
            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_400))
            try await Self.wait { presenter.shown.count == 1 }

            #expect(silencedShown == 0)
            #expect(presenter.shown.count == 1)
        }

        /// An app that lands in the Trash while the first app's inspection still runs loses neither app: both reach the
        /// prompt (review F1).
        @Test func aSecondArrivalDuringAnInspectionLosesNoApp() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio, Self.tool])
            let gate = CallGate(shut: true)
            watcher.inspectGate = gate
            let presenter = RecordingPromptPresenter()
            let controller = Self.controller(watcher, presenter: presenter)
            controller.syncEnabled(true)
            defer { controller.syncEnabled(false) }

            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_000))
            try await Self.wait { gate.heldCount == 1 }
            controller.handleArrival(Self.other, now: Date(timeIntervalSince1970: 1_005))
            try await Self.wait { gate.heldCount == 2 }
            gate.open()
            try await Self.wait { presenter.current?.candidates.count == 2 }

            #expect(
                Set(presenter.current?.candidates.map(\.bundleIdentifier) ?? [])
                    == ["com.example.Studio", "com.example.Tool"])
            #expect(gate.cancelledCount == 0)
        }

        /// Turning Watch Trash off while an inspection runs drops what it finds, even when watching is back on by the
        /// time it answers (review F1).
        @Test func anInspectionThatOutlivesItsWatchShowsNothing() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio])
            let gate = CallGate(shut: true)
            watcher.inspectGate = gate
            let presenter = RecordingPromptPresenter()
            let controller = Self.controller(watcher, presenter: presenter)
            controller.syncEnabled(true)
            defer { controller.syncEnabled(false) }

            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_000))
            try await Self.wait { gate.heldCount == 1 }
            controller.syncEnabled(false)
            controller.syncEnabled(true)
            gate.open()
            try await Self.wait { watcher.inspectsOnMainThread.count == 1 }
            try await Task.sleep(for: .milliseconds(100))

            #expect(watcher.inspectsOnMainThread.count == 1)
            #expect(presenter.shown.isEmpty)
        }

        /// An app that joins the list while a check for bundles that left the Trash runs stays listed (review F2).
        @Test func anAppThatJoinsDuringAPresenceCheckStaysListed() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio, Self.tool])
            let gate = CallGate(shut: true)
            watcher.presenceGate = gate
            let presenter = RecordingPromptPresenter()
            let controller = Self.controller(watcher, presenter: presenter, presence: .milliseconds(30))
            controller.syncEnabled(true)
            defer { controller.syncEnabled(false) }

            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_000))
            try await Self.wait { presenter.current != nil }
            let prompt = try #require(presenter.current)
            try await Self.wait { gate.heldCount == 1 }
            controller.handleArrival(Self.other, now: Date(timeIntervalSince1970: 1_010))
            try await Self.wait { prompt.candidates.count == 2 }
            gate.open()
            try await Self.wait { watcher.presenceChecks.count >= 2 }

            #expect(watcher.presenceChecks.first == [Self.bundle])
            #expect(Set(watcher.presenceChecks.dropFirst().first ?? []) == [Self.bundle, Self.other])
            #expect(prompt.candidates.map(\.bundleIdentifier) == ["com.example.Studio", "com.example.Tool"])
        }

        /// An app that waited behind a move still reaches the prompt when another app lands in the Trash while the
        /// move's result shows (review F3).
        @Test func appsThatWaitedBehindAMoveSurviveAnArrivalDuringItsResult() async throws {
            let watcher = FakeTrashWatcher(candidates: [Self.studio, Self.tool, Self.editor])
            let gate = CallGate(shut: true)
            watcher.cleanGate = gate
            let presenter = RecordingPromptPresenter()
            let controller = Self.controller(watcher, presenter: presenter)
            controller.syncEnabled(true)
            defer { controller.syncEnabled(false) }

            controller.handleArrival(Self.bundle, now: Date(timeIntervalSince1970: 1_000))
            try await Self.wait { presenter.current != nil }
            let prompt = try #require(presenter.current)
            prompt.moveSelected()
            try await Self.wait { gate.heldCount == 1 }
            controller.handleArrival(Self.other, now: Date(timeIntervalSince1970: 1_010))
            try await Self.wait { controller.waiting.count == 1 }
            gate.open()
            try await Self.wait { prompt.phase != .moving }
            controller.handleArrival(Self.third, now: Date(timeIntervalSince1970: 1_020))
            try await Self.wait { presenter.current !== prompt && presenter.current?.candidates.count == 2 }

            #expect(presenter.shown.count == 2)
            #expect(
                Set(presenter.current?.candidates.map(\.bundleIdentifier) ?? [])
                    == ["com.example.Tool", "com.example.Editor"])
            #expect(controller.waiting.isEmpty)
        }

        /// A new leftover joins ticked, one still listed keeps its tick, and one no longer listed leaves with its
        /// tick; nothing moves once the list is empty of ticks (R2.a).
        @Test func theModelKeepsTicksAcrossUpdatesAndMovesOnce() {
            var choices: [TrashPromptPanel.Choice] = []
            let model = TrashPromptModel(candidates: [Self.studio])
            model.onChoice = { choices.append($0) }

            model.toggle(Self.prefs)
            model.toggle(URL(fileURLWithPath: "/Users/test/Documents"))
            model.update(candidates: [Self.studio, Self.tool])
            let afterJoin = model.selected
            model.update(candidates: [Self.tool])
            let afterLeave = model.selected
            model.toggle(Self.toolPrefs)
            model.moveSelected()
            model.toggle(Self.toolPrefs)
            model.moveSelected()
            model.moveSelected()

            #expect(afterJoin == [Self.support, Self.caches, Self.toolPrefs])
            #expect(afterLeave == [Self.toolPrefs])
            #expect(choices == [.moveToTrash([Self.toolPrefs])])
            #expect(model.phase == .moving)
        }

        /// The panel hides at once when a button closes it, and lets go of its view only on the next turn of the main
        /// actor, after the click that closed it is handled.
        @Test func thePanelHidesAtOnceAndReleasesItsViewOnTheNextTurn() async throws {
            let panel = TrashPromptPanel(screenFrame: { NSRect(x: -20_000, y: -20_000, width: 800, height: 600) })
            panel.show(TrashPromptModel(candidates: [Self.studio]))
            let window = try #require(panel.window)
            let shown = window.isVisible

            panel.dismiss()
            let hiddenAtOnce = !window.isVisible
            let viewKept = window.contentView != nil
            for _ in 0..<10 {
                await Task.yield()
            }

            #expect(shown)
            #expect(hiddenAtOnce)
            #expect(viewKept)
            #expect(window.contentView == nil)
            #expect(panel.window == nil)
        }

        /// The shell's dependencies on fakes that record each call in `log`.
        private static func dependencies(_ log: PortCallLog) -> ClarifyDependencies {
            let settings = FakeSettings(enabledNodes: ["junkSweep"], log: log)
            return ClarifyDependencies(
                makeCheckup: {
                    CheckupUseCase(
                        junkScanner: FakeJunkScanner(log: log),
                        performanceEngine: FakePerformanceMaintainer(log: log),
                        fileReviewEngine: FakeFileReviewScanner(log: log),
                        protectionScanner: FakePersistenceScanner(log: log),
                        applicationsEngine: FakeApplicationsManager(log: log),
                        settings: settings,
                        sounds: RecordingSoundFeedback()
                    )
                },
                makeJunkScanner: { FakeJunkScanner(log: log) },
                makePersistenceScanner: { FakePersistenceScanner(log: log) },
                makePerformanceMaintainer: { FakePerformanceMaintainer(log: log) },
                makePrivilegedRunner: { FakeCommandRunner(log: log) },
                makeApplicationsManager: { FakeApplicationsManager(log: log) },
                makeFileReviewScanner: { FakeFileReviewScanner(log: log) },
                makeStorageMapScanner: { FakeStorageMapScanner(log: log) },
                makePrivacyScanner: { FakePrivacyScanner(log: log) },
                makeTelemetry: { FakeTelemetry(log: log) },
                cloudFiles: FakeCloudFiles(log: log),
                fileSystem: FakeFileSystem(log: log),
                appQuitter: FakeAppQuitter(log: log),
                settings: settings,
                permissions: FakePermissionProbe(log: log),
                languages: FakeInterfaceLanguages(),
                relauncher: FakeRelauncher()
            )
        }

        private static func scans(_ log: PortCallLog) -> Int {
            log.calls.filter { $0 == "scanAllJunk(onProgress:)" }.count
        }

        /// With two shells on screen, a link reaches one of them, whose window comes forward (R5.c).
        @Test func aLinkReachesOneShellAndFrontsItsWindow() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                var fronted: [NSWindow] = []
                let savedFront = MainShellView.frontWindow
                MainShellView.frontWindow = { fronted.append($0) }
                defer { MainShellView.frontWindow = savedFront }
                let first = HostedView(
                    MainShellView(dependencies: Self.dependencies(log)), size: NSSize(width: 1_200, height: 720))
                let second = HostedView(
                    MainShellView(dependencies: Self.dependencies(log)), size: NSSize(width: 1_200, height: 720))
                defer {
                    first.close()
                    second.close()
                }
                await first.settle()
                await second.settle()

                MainShellView.requestDeepLink(.section(.checkup, startScan: true))
                try await first.wait { Self.scans(log) > 0 }
                try await Task.sleep(for: .milliseconds(300))

                #expect(Self.scans(log) == 1)
                #expect(fronted.count == 1)
            }
        }

        /// A link that waited longer than ten seconds for a shell is dropped when one mounts, and while none shows,
        /// the app is asked to open its window (R5.b).
        @Test func aLinkThatWaitedLongerThanTenSecondsIsDropped() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                var opened = 0
                let savedOpen = MainShellView.openMainWindow
                MainShellView.openMainWindow = { opened += 1 }
                defer { MainShellView.openMainWindow = savedOpen }

                MainShellView.requestDeepLink(
                    .section(.checkup, startScan: true), now: Date(timeIntervalSinceNow: -11))
                let window = HostedView(
                    MainShellView(dependencies: Self.dependencies(log)), size: NSSize(width: 1_200, height: 720))
                defer { window.close() }
                await window.settle()
                try await Task.sleep(for: .milliseconds(400))

                #expect(opened == 1)
                #expect(Self.scans(log) == 0)
            }
        }

        /// A scan link starts Checkup's scan from its intro, and leaves its results and their ticks as they are once
        /// a scan has shown them (R5.a). The scans are counted as the results come to show, so a slow run cannot read
        /// the count before the scan has reached its port.
        @Test func aScanLinkStartsCheckupOnlyFromItsIntro() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let savedStep = CheckupScreen.showcaseStepDurationNanoseconds
                CheckupScreen.showcaseStepDurationNanoseconds = 1_000_000
                defer { CheckupScreen.showcaseStepDurationNanoseconds = savedStep }
                let box = ScanRequestBox()
                var scansAtResults: Int?
                box.onShowResults = { scansAtResults = Self.scans(log) }
                let window = HostedView(
                    CheckupScanHarness(box: box, useCase: Self.dependencies(log).makeCheckup()),
                    size: NSSize(width: 947, height: 720))
                defer { window.close() }
                await window.settle()

                box.value += 1
                try await window.wait { box.showsResults }
                box.value += 1
                try await Task.sleep(for: .milliseconds(400))

                #expect(scansAtResults == 1)
                #expect(Self.scans(log) == 1)
                #expect(box.showsResults)
            }
        }

        @Test func deepLinkRoutesApplicationsTabInHostedView() async throws {
            try await preservingDefaults {
                let engine = RecordingApplicationsManager()
                let window = HostedView(
                    AppsScreen(
                        engine: engine,
                        initialStage: .bentoSummary,
                        apps: AppsFixtures.apps,
                        icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
                    ),
                    size: NSSize(width: 947, height: 720)
                )
                defer { window.close() }
                await window.settle()

                NotificationCenter.default.post(
                    name: MainShellView.appsDeepLinkNotification,
                    object: DeepLink.appsTab(.defaultApps)
                )
                try await window.wait { engine.calls.contains("loadDefaultAppBindings()") }
                #expect(engine.calls.contains("loadDefaultAppBindings()"))
            }
        }

        @Test func coldLaunchDeepLinksQueueUntilShellMountsAndScanLinkStartsCheckup() async throws {
            try await preservingDefaults {
                let log = PortCallLog()
                let deps = Self.dependencies(log)
                // Queue deep link BEFORE MainShellView is mounted (cold-launch scenario)
                let link = try #require(DeepLink.parse(URL(string: "clarify://scan")!))
                MainShellView.requestDeepLink(link)

                let window = HostedView(MainShellView(dependencies: deps), size: NSSize(width: 1_200, height: 720))
                defer { window.close() }
                try await window.wait { log.calls.contains("scanAllJunk(onProgress:)") }
                #expect(log.calls.contains("scanAllJunk(onProgress:)"))
            }
        }
    }
}

/// Records the Trash prompts a controller shows and how often it closes them.
@MainActor
final class RecordingPromptPresenter: TrashPromptPresenting {
    private(set) var shown: [TrashPromptModel] = []
    private(set) var dismissCount = 0

    var current: TrashPromptModel? { shown.last }

    func show(_ model: TrashPromptModel) {
        shown.append(model)
    }

    func dismiss() {
        dismissCount += 1
    }
}

/// The scan requests a test sends Checkup, and whether the screen shows its results.
@MainActor
final class ScanRequestBox: ObservableObject {
    @Published var value = 0
    var showsResults = false {
        didSet {
            if showsResults && !oldValue { onShowResults?() }
        }
    }
    /// Runs as the screen comes to show its results.
    var onShowResults: (() -> Void)?
}

/// Checkup with its scan request taken from `box`, as the shell passes it.
struct CheckupScanHarness: View {
    @ObservedObject var box: ScanRequestBox
    let useCase: CheckupUseCase

    var body: some View {
        // The screen says it left its intro as soon as a scan starts, with the scan's progress; its results have none.
        CheckupScreen(orchestrator: useCase, startScanRequest: box.value) { inResults, progress in
            box.showsResults = inResults && progress == nil
        }
    }
}
