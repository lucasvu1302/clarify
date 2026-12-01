import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

@testable import ClarifyPresentation

/// What Upkeep's Run does with a task that fails, through a recording engine and a runner that runs nothing.
@Suite("Performance run")
@MainActor
struct UpkeepRunTests {
    /// A failed task does not stop the Run: every task runs, in order, and the failed one comes back, as a failed
    /// command.
    @Test func aRunGoesOnPastAFailedTaskAndNamesIt() async {
        let engine = RecordingPerformanceMaintainer(failing: .rebuildSpotlight)

        let failed = await UpkeepScreen.runTasks(
            [.flushDNS, .rebuildSpotlight, .vacuumMailDatabase], engine: engine, helperClient: FakeCommandRunner())

        #expect(failed == [.rebuildSpotlight: .commandFailed])
        #expect(engine.tasksRun == [.flushDNS, .rebuildSpotlight, .vacuumMailDatabase])
    }

    /// A task that did not finish for a reason the engine gives keeps that reason: Compact Mail Index with Mail open
    /// comes back as Mail open, not as a failed command (spec 30-014, R2).
    @Test func aRunKeepsWhyATaskDidNotFinish() async {
        let engine = RecordingPerformanceMaintainer(failing: .vacuumMailDatabase, failure: .mailOpen)

        let failed = await UpkeepScreen.runTasks(
            [.flushDNS, .vacuumMailDatabase], engine: engine, helperClient: FakeCommandRunner())

        #expect(failed == [.vacuumMailDatabase: .mailOpen])
    }

    /// Under the line that names the tasks that did not finish, a line says why for each reason Clarify knows; a
    /// failed command gets none (spec 30-014, R2.e).
    @Test(arguments: [
        (MaintenanceTaskFailure.passwordNotGiven, "The administrator's password was not given"),
        (.mailOpen, "Mail was open"),
        (.mailUnreadable, "Clarify could not read Mail's folder"),
        (.noMailIndex, "Mail has no index to compact"),
    ])
    func theCompletionSaysWhyATaskDidNotFinish(_ reason: MaintenanceTaskFailure, _ line: String) {
        let completion = UpkeepScreen.runCompletion(
            finished: [.flushDNS], failed: [.rebuildSpotlight, .vacuumMailDatabase],
            reasons: [.rebuildSpotlight: .commandFailed, .vacuumMailDatabase: reason])

        #expect(
            completion.details.map { "\($0.label)|\($0.value)" } == [
                "2 tasks did not finish|Reindex Spotlight, Compact Mail Index", "\(line)|Compact Mail Index",
            ])
    }

    /// The completion names the tasks that did not finish; with none, it has no line (spec 025, R2).
    @Test func theCompletionNamesTheTasksThatDidNotFinish() {
        func lines(_ failed: [MaintenanceTaskType]) -> [(label: String, value: String)] {
            UpkeepScreen.runCompletion(finished: [.vacuumMailDatabase], failed: failed, reasons: [:]).details
        }

        let one = lines([.rebuildSpotlight])
        let two = lines([.flushDNS, .rebuildSpotlight])
        let none = lines([])

        #expect(one.map { "\($0.label)|\($0.value)" } == ["One task did not finish|Reindex Spotlight"])
        #expect(two.map { "\($0.label)|\($0.value)" } == ["2 tasks did not finish|Flush DNS Cache, Reindex Spotlight"])
        #expect(none.isEmpty)
    }
}
