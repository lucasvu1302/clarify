import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// What the Permissions tab's requests do, through a fake probe and a recording pane opener, with sounds off: no
    /// prompt, pane or sound reaches the Mac.
    @Suite("Permission requests")
    @MainActor
    struct PermissionRequestTests {
        /// The panes a monitor opened, in order.
        private final class Panes {
            var opened: [String] = []
        }

        private static func monitor(_ probe: FakePermissionProbe, panes: Panes) -> PermissionMonitor {
            PermissionMonitor(settings: FakeSettings(enabledNodes: []), probe: probe) { panes.opened.append($0) }
        }

        /// The Automation request runs its AppleScript on the main thread, as `NSAppleScript` asks (owner, 2026-10-29).
        @Test func theAppleScriptPromptsRunOnTheMainThread() async throws {
            try await preservingDefaults {
                UserDefaults.standard.set(false, forKey: InterfacePreferenceKey.playSounds)
                let probe = FakePermissionProbe()
                let monitor = Self.monitor(probe, panes: Panes())

                _ = monitor.requestAutomation()

                #expect(probe.requests.map(\.request) == ["runSystemEventsAutomationProbe()"])
                #expect(probe.requests.allSatisfy { $0.onMainThread })
            }
        }

        /// What a click the run loop handled while an AppleScript waited saw and got back.
        private final class Meanwhile: Sendable {
            nonisolated(unsafe) var ran = false
            nonisolated(unsafe) var isRequesting = false
            nonisolated(unsafe) var lines: [String?] = []
        }

        /// While a prompt runs, the monitor says so, and a request made meanwhile, as a click the run loop handles
        /// while the AppleScript waits, does nothing: the probe is asked once.
        @Test func aRequestWhileAPromptRunsDoesNothing() async throws {
            try await preservingDefaults {
                UserDefaults.standard.set(false, forKey: InterfacePreferenceKey.playSounds)
                let probe = FakePermissionProbe()
                let monitor = Self.monitor(probe, panes: Panes())
                let meanwhile = Meanwhile()
                probe.duringAutomationRequest = {
                    // A request that wrongly ran meanwhile reaches the probe again: answer only the first, so a broken
                    // guard fails the test instead of recursing until it crashes.
                    guard !meanwhile.ran else { return }
                    meanwhile.ran = true
                    meanwhile.isRequesting = monitor.isRequesting
                    meanwhile.lines = [monitor.requestAutomation()]
                }

                let line = monitor.requestAutomation()

                #expect(meanwhile.isRequesting)
                #expect(meanwhile.lines == [nil])
                #expect(line != nil)
                #expect(probe.requests.map(\.request) == ["runSystemEventsAutomationProbe()"])
                #expect(!monitor.isRequesting)
            }
        }

        /// What the monitor's click dropping saw each time it ran: how many prompts had run, and whether a request was
        /// still marked as running.
        private final class Drops {
            weak var monitor: PermissionMonitor?
            var prompts: [Int] = []
            var requesting: [Bool] = []
        }

        /// The clicks a prompt held back are dropped as it ends, while the request still runs, so AppKit does not
        /// deliver them afterwards to start the request again.
        @Test func theClicksAPromptHeldBackAreDropped() async throws {
            try await preservingDefaults {
                UserDefaults.standard.set(false, forKey: InterfacePreferenceKey.playSounds)
                let probe = FakePermissionProbe()
                let drops = Drops()
                let monitor = PermissionMonitor(
                    settings: FakeSettings(enabledNodes: []), probe: probe, openPane: { _ in },
                    dropQueuedClicks: {
                        drops.prompts.append(probe.requests.count)
                        drops.requesting.append(drops.monitor?.isRequesting == true)
                    })
                drops.monitor = monitor

                _ = monitor.requestAutomation()

                #expect(drops.prompts == [1])
                #expect(drops.requesting == [true])
            }
        }
    }
}
