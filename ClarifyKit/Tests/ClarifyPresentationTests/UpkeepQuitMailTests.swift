import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Compact Mail Index never runs while Mail is open: Run asks to quit Mail first, through the shared quit step, or
/// skips that task and runs the others (spec 30-014, R3). No test asks a real app to quit.
@Suite("Performance quit Mail")
@MainActor
struct UpkeepQuitMailTests {
    /// A Run that skips Compact Mail Index runs the other tasks and reports it not done, as Mail was open (R3.b).
    @Test func aSkippedTaskIsReportedMailOpen() async {
        let engine = RecordingPerformanceMaintainer()

        let failures = await UpkeepScreen.runTasks(
            [.flushDNS, .rebuildSpotlight, .vacuumMailDatabase], skipping: [.vacuumMailDatabase], engine: engine,
            helperClient: FakeCommandRunner())

        #expect(engine.tasksRun == [.flushDNS, .rebuildSpotlight])
        #expect(failures == [.vacuumMailDatabase: .mailOpen])
    }
}

extension HostedViewTests {
    /// Upkeep's Run with Mail open, through the screen, a quitter that asks no real app anything, and an engine that
    /// records what it is asked to run.
    @Suite("Performance quit Mail flows")
    @MainActor
    struct UpkeepQuitMailFlows {
        private static let size = NSSize(width: 947, height: 720)
        private static let mail = RunningApp(bundleID: "com.apple.mail", name: "Mail", path: nil)
        /// The manager footer's Run.
        private static let run = NSPoint(x: 888, y: 720 - 684)

        /// Where Skip, Cancel and Quit All sit in the prompt Performance shows for Mail, centred over the screen: 31
        /// points above its bottom edge, Skip and Quit All 42 points in from its sides, in points from the window's
        /// bottom left.
        private static func promptButtons() -> (skip: NSPoint, cancel: NSPoint, quitAll: NSPoint) {
            let height = NSHostingView(
                rootView: QuitAppsPrompt(
                    apps: [mail], message: UpkeepScreen.quitMailMessage, ignoreTitle: Text("Skip"),
                    icon: { _ in NSImage(size: NSSize(width: 32, height: 32)) }, accent: .orange, isQuitting: false,
                    onQuit: { _ in }, onQuitAll: {}, onIgnore: {}, onCancel: {})
            ).fittingSize.height
            let left = (size.width - QuitAppsPrompt.width) / 2
            let bottom = (size.height - height) / 2
            return (
                NSPoint(x: left + 42, y: bottom + 31),
                NSPoint(x: left + QuitAppsPrompt.width - QuitAppsPromptFlows.cancelInset, y: bottom + 31),
                NSPoint(x: left + QuitAppsPrompt.width - 42, y: bottom + 31)
            )
        }

        /// The maintenance manager with the tasks of `ticked` ticked, every task unless told otherwise.
        private static func screen(
            _ engine: RecordingPerformanceMaintainer, _ quitter: FakeAppQuitter,
            ticked: Set<MaintenanceTaskType> = Set(MaintenanceTaskType.allCases)
        ) -> HostedView {
            let tasks = JunkSweepUpkeepFixtures.tasks.map { task in
                var task = task
                task.isSelected = ticked.contains(task.kind)
                return task
            }
            return HostedView(
                UpkeepScreen(
                    engine: engine, helperClient: FakeCommandRunner(), appQuitter: quitter,
                    initialStage: .focusedReview(.maintenance), tasks: tasks, startupItems: [],
                    icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })),
                size: size)
        }

        /// With "Spotlight" typed in the manager's search, Run runs only the ticked task the search shows (T11 review).
        @Test func runTakesOnlyTheTickedTasksTheSearchShows() async throws {
            try await preservingDefaults {
                let engine = RecordingPerformanceMaintainer()
                let tasks = JunkSweepUpkeepFixtures.tasks.map { task in
                    var task = task
                    task.isSelected = task.kind != .vacuumMailDatabase
                    return task
                }
                let window = HostedView(
                    UpkeepScreen(
                        engine: engine, helperClient: FakeCommandRunner(), appQuitter: FakeAppQuitter(),
                        initialStage: .focusedReview(.maintenance), tasks: tasks, startupItems: [],
                        icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) }),
                        showingSearch: true, searchText: "Spotlight"),
                    size: Self.size)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.run)
                try await window.wait { !engine.tasksRun.isEmpty }
                try await Task.sleep(for: .milliseconds(300))

                #expect(engine.tasksRun == [.rebuildSpotlight])
            }
        }

        /// With Mail open, Run runs no task before asking to quit Mail; Quit All asks Mail to quit, and once it has, every
        /// ticked task runs (R3.a).
        @Test func runAsksToQuitMailFirst() async throws {
            try await preservingDefaults {
                let engine = RecordingPerformanceMaintainer()
                let quitter = FakeAppQuitter(running: [Self.mail], quitting: ["com.apple.mail"])
                let window = Self.screen(engine, quitter)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.run)
                await window.settle()
                _ = try await window.settledPixels()
                let ranBeforeQuitting = engine.tasksRun
                window.click(at: Self.promptButtons().quitAll)
                try await window.wait { engine.tasksRun.count == 3 }

                #expect(ranBeforeQuitting.isEmpty, "\(ranBeforeQuitting)")
                #expect(quitter.quitRequests == ["com.apple.mail"])
                #expect(engine.tasksRun == [.flushDNS, .rebuildSpotlight, .vacuumMailDatabase])
            }
        }

        /// Skip runs the other ticked tasks and leaves Compact Mail Index, and asks Mail nothing (R3.b).
        @Test func skipRunsTheOtherTasks() async throws {
            try await preservingDefaults {
                let engine = RecordingPerformanceMaintainer()
                let quitter = FakeAppQuitter(running: [Self.mail], quitting: ["com.apple.mail"])
                let window = Self.screen(engine, quitter)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.run)
                await window.settle()
                _ = try await window.settledPixels()
                window.click(at: Self.promptButtons().skip)
                try await window.wait { engine.tasksRun.count >= 2 }

                #expect(engine.tasksRun == [.flushDNS, .rebuildSpotlight])
                #expect(quitter.quitRequests.isEmpty)
            }
        }

        /// Cancel drops the Run waiting on the prompt: no task runs and Mail is asked nothing, and once Mail has quit,
        /// Run runs every ticked task, as the ticks stayed (ADR-CLARIFY-2026-11-30-003).
        @Test func cancelRunsNothingAndKeepsTheTicks() async throws {
            try await preservingDefaults {
                let engine = RecordingPerformanceMaintainer()
                let quitter = FakeAppQuitter(running: [Self.mail], quitting: ["com.apple.mail"])
                let window = Self.screen(engine, quitter)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.run)
                await window.settle()
                _ = try await window.settledPixels()
                window.click(at: Self.promptButtons().cancel)
                await window.settle()
                _ = try await window.settledPixels()
                let ranAfterCancel = engine.tasksRun

                quitter.close("com.apple.mail")
                window.click(at: Self.run)
                try await window.wait { engine.tasksRun.count == 3 }

                #expect(ranAfterCancel.isEmpty, "\(ranAfterCancel)")
                #expect(quitter.quitRequests.isEmpty)
                #expect(engine.tasksRun == [.flushDNS, .rebuildSpotlight, .vacuumMailDatabase])
            }
        }

        /// While Mail stays open after Quit All, as with a dialog of its own, the prompt stays and nothing runs; Skip then
        /// runs the other tasks (R3.a).
        @Test func aMailThatStaysOpenKeepsThePrompt() async throws {
            try await preservingDefaults {
                let engine = RecordingPerformanceMaintainer()
                let quitter = FakeAppQuitter(running: [Self.mail])
                let window = Self.screen(engine, quitter)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.run)
                await window.settle()
                _ = try await window.settledPixels()
                window.click(at: Self.promptButtons().quitAll)
                try await window.wait { quitter.quitRequests.count == 1 }
                _ = try await window.settledPixels()
                let ranWhileOpen = engine.tasksRun
                window.click(at: Self.promptButtons().skip)
                try await window.wait { engine.tasksRun.count >= 2 }

                #expect(ranWhileOpen.isEmpty, "\(ranWhileOpen)")
                #expect(quitter.quitRequests == ["com.apple.mail"])
                #expect(engine.tasksRun == [.flushDNS, .rebuildSpotlight])
            }
        }

        /// With Mail open and Compact Mail Index not ticked, Run asks nothing and asks Mail nothing: it runs the ticked
        /// tasks at once (R3.c).
        @Test func withoutCompactMailIndexRunAsksNothing() async throws {
            try await preservingDefaults {
                let engine = RecordingPerformanceMaintainer()
                let quitter = FakeAppQuitter(running: [Self.mail], quitting: ["com.apple.mail"])
                let window = Self.screen(engine, quitter, ticked: [.flushDNS, .rebuildSpotlight])
                defer { window.close() }
                await window.settle()

                window.click(at: Self.run)
                try await window.wait { engine.tasksRun.count == 2 }

                #expect(engine.tasksRun == [.flushDNS, .rebuildSpotlight])
                #expect(quitter.quitRequests.isEmpty)
            }
        }

        /// With Mail closed, Run asks nothing and runs every ticked task.
        @Test func withMailClosedRunAsksNothing() async throws {
            try await preservingDefaults {
                let engine = RecordingPerformanceMaintainer()
                let quitter = FakeAppQuitter()
                let window = Self.screen(engine, quitter)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.run)
                try await window.wait { engine.tasksRun.count == 3 }

                #expect(engine.tasksRun == [.flushDNS, .rebuildSpotlight, .vacuumMailDatabase])
                #expect(quitter.quitRequests.isEmpty)
            }
        }
    }
}
