import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import Testing

@testable import ClarifyPresentation

/// A permission probe whose Full Disk Access answer a test can change while a coordinator holds it. Every other
/// answer is `FakePermissionProbe`'s.
nonisolated final class SwitchableFullDiskAccessProbe: PermissionProbing, @unchecked Sendable {
    let log = PortCallLog()
    private let lock = NSLock()
    private var answer: Bool
    private let fake = FakePermissionProbe()

    init(granted: Bool) {
        answer = granted
    }

    var granted: Bool {
        get { lock.withLock { answer } }
        set { lock.withLock { answer = newValue } }
    }

    /// How many times the coordinator asked whether Clarify has Full Disk Access.
    var asked: Int {
        log.calls.filter { $0 == "onboardingHasFullDiskAccess()" }.count
    }

    func onboardingHasFullDiskAccess() -> Bool {
        log.record()
        return granted
    }

    func touchSafariFolderForFullDiskAccess() {
        log.record()
    }

    func checkAutomationPermission() -> Bool { fake.checkAutomationPermission() }
    func checkAppManagementPermission(hasFDA: Bool) -> Bool { fake.checkAppManagementPermission(hasFDA: hasFDA) }
    func checkBackgroundHelperStatus() -> HelperStatus { fake.checkBackgroundHelperStatus() }
    func touchProtectedPathsForFullDiskAccess() { fake.touchProtectedPathsForFullDiskAccess() }
    func runSystemEventsAutomationProbe() { fake.runSystemEventsAutomationProbe() }
    func probeAppManagementAccess() { fake.probeAppManagementAccess() }
    func registerBackgroundHelper() throws { try fake.registerBackgroundHelper() }
}

extension HostedViewTests {
    /// Onboarding asks whether Clarify has Full Disk Access when it starts, every 0.45 seconds while it shows and each
    /// time Clarify becomes active, and the answer moves it between its steps. It asks only where the answer is used,
    /// and once onboarding is completed it asks only as Clarify becomes active (owner, 2026-10-27).
    @Suite("Onboarding Full Disk Access")
    @MainActor
    struct OnboardingFullDiskAccess {
        private static let completedKey = "clarify.onboarding.fdaConfirmed.v2"

        /// A coordinator moved to `step` once it started, with the completed flag set so a test sees whether the
        /// step clears it.
        private static func coordinator(
            on step: OnboardingCoordinator.Step, probe: SwitchableFullDiskAccessProbe
        ) -> OnboardingCoordinator {
            let coordinator = OnboardingCoordinator(probe: probe)
            coordinator.currentStep = step
            UserDefaults.standard.set(true, forKey: completedKey)
            return coordinator
        }

        /// A coordinator that starts on completed onboarding, as Clarify does once Full Disk Access was granted and
        /// Begin clicked.
        private static func completedCoordinator(probe: SwitchableFullDiskAccessProbe) -> OnboardingCoordinator {
            UserDefaults.standard.set(true, forKey: completedKey)
            return OnboardingCoordinator(probe: probe)
        }

        private static var completedFlag: Bool {
            UserDefaults.standard.bool(forKey: completedKey)
        }

        @Test func aGrantMovesTheRequestStepOn() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: false)
                let coordinator = Self.coordinator(on: .requestFullDiskAccess, probe: probe)
                probe.granted = true
                let asked = probe.asked

                coordinator.syncLiveFDAStatus()

                #expect(coordinator.currentStep == .fullDiskAccessGranted)
                #expect(Self.completedFlag)
                #expect(probe.asked == asked + 1)
            }
        }

        @Test func withoutAGrantTheRequestStepStays() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: false)
                let coordinator = Self.coordinator(on: .requestFullDiskAccess, probe: probe)
                let asked = probe.asked

                coordinator.syncLiveFDAStatus()

                #expect(coordinator.currentStep == .requestFullDiskAccess)
                #expect(Self.completedFlag)
                #expect(probe.asked == asked + 1)
            }
        }

        @Test func aGrantTakenBackBeforeBeginReturnsToTheRequest() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: false)
                let coordinator = Self.coordinator(on: .fullDiskAccessGranted, probe: probe)
                let asked = probe.asked

                coordinator.syncLiveFDAStatus()

                #expect(coordinator.currentStep == .requestFullDiskAccess)
                #expect(!Self.completedFlag)
                #expect(probe.asked == asked + 1)
            }
        }

        @Test func aGrantTakenBackAfterOnboardingReturnsToTheRequest() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: true)
                let coordinator = Self.completedCoordinator(probe: probe)
                #expect(coordinator.currentStep == .completed)
                probe.granted = false
                let asked = probe.asked

                coordinator.syncLiveFDAStatus()

                #expect(coordinator.currentStep == .requestFullDiskAccess)
                #expect(!Self.completedFlag)
                #expect(probe.asked == asked + 1)
            }
        }

        /// Once onboarding was skipped, the answer changes nothing, so it is not asked.
        @Test func skippedOnboardingStaysCompletedWithoutAsking() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: false)
                let coordinator = Self.coordinator(on: .requestFullDiskAccess, probe: probe)
                coordinator.skipForNowTapped()
                let asked = probe.asked

                coordinator.syncLiveFDAStatus()

                #expect(coordinator.currentStep == .completed)
                #expect(Self.completedFlag)
                #expect(probe.asked == asked)
            }
        }

        /// The intro video plays to its end whatever the answer, so it is not asked.
        @Test func theIntroVideoStaysWithoutAsking() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: true)
                let coordinator = OnboardingCoordinator(probe: probe)
                #expect(coordinator.currentStep == .introVideo)
                let asked = probe.asked

                coordinator.syncLiveFDAStatus()

                #expect(coordinator.currentStep == .introVideo)
                #expect(probe.asked == asked)
            }
        }

        @Test func thePollMovesTheRequestStepOnByItself() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: false)
                let coordinator = Self.coordinator(on: .requestFullDiskAccess, probe: probe)
                #expect(coordinator.fdaPollTimer?.isValid == true)
                // Clarify becoming active moves the step as well: the poll moved it only if no activation came.
                let activations = ActivationCount()
                defer { activations.stop() }
                probe.granted = true

                try await Self.waitUntil { coordinator.currentStep == .fullDiskAccessGranted }

                #expect(coordinator.currentStep == .fullDiskAccessGranted)
                #expect(activations.value == 0, "Clarify became active while the test waited for the poll")
            }
        }

        @Test func onboardingCompletedAtLaunchDoesNotPoll() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: true)
                let coordinator = Self.completedCoordinator(probe: probe)

                #expect(coordinator.currentStep == .completed)
                #expect(coordinator.fdaPollTimer == nil, "completed onboarding polled Full Disk Access")
            }
        }

        @Test func beginStopsThePoll() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: true)
                let coordinator = Self.coordinator(on: .fullDiskAccessGranted, probe: probe)
                let poll = try #require(coordinator.fdaPollTimer)

                coordinator.beginAfterGrantTapped()

                #expect(coordinator.currentStep == .completed)
                #expect(
                    !poll.isValid && coordinator.fdaPollTimer == nil, "completed onboarding polled Full Disk Access")
            }
        }

        @Test func leavingCompletedOnboardingPollsAgain() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: true)
                let revoked = Self.completedCoordinator(probe: probe)
                probe.granted = false
                revoked.syncLiveFDAStatus()
                #expect(revoked.currentStep == .requestFullDiskAccess)
                #expect(revoked.fdaPollTimer?.isValid == true)

                probe.granted = true
                let replayed = Self.completedCoordinator(probe: probe)
                replayed.replayOnboarding()
                #expect(replayed.currentStep == .introVideo)
                #expect(replayed.fdaPollTimer?.isValid == true)
            }
        }

        /// A grant taken back while onboarding is completed is noticed as Clarify becomes active.
        @Test func becomingActiveTakesCompletedOnboardingBack() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: true)
                let coordinator = Self.completedCoordinator(probe: probe)
                probe.granted = false

                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
                try await Self.waitUntil { coordinator.currentStep != .completed }

                #expect(coordinator.currentStep == .requestFullDiskAccess)
                #expect(!Self.completedFlag)
            }
        }

        @Test func aCoordinatorLetGoStopsItsPollAndObserver() async throws {
            try await preservingDefaults {
                let probe = SwitchableFullDiskAccessProbe(granted: false)
                var coordinator: OnboardingCoordinator? = OnboardingCoordinator(probe: probe)
                let poll = try #require(coordinator?.fdaPollTimer)
                weak let observer = coordinator?.activationObserver
                #expect(observer != nil)

                autoreleasepool { coordinator = nil }
                try await Self.waitUntil { !poll.isValid && observer == nil }

                #expect(!poll.isValid, "the poll outlived its coordinator")
                #expect(observer == nil, "the activation observer outlived its coordinator")
                let asked = probe.asked
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
                try await Task.sleep(for: .milliseconds(100))
                #expect(probe.asked == asked)
            }
        }

        private static func waitUntil(_ condition: () -> Bool) async throws {
            var attempts = 0
            while !condition() && attempts < 200 {
                attempts += 1
                try await Task.sleep(for: .milliseconds(20))
            }
        }
    }
}
