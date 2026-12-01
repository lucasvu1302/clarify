import AppKit
import ClarifyDomain
import Combine
import SwiftUI

@MainActor
public final class OnboardingCoordinator: ObservableObject {
    public enum Step: Equatable {
        case introVideo
        case requestFullDiskAccess
        case fullDiskAccessGranted
        case completed
    }

    private static let completedWithFDAKey = "clarify.onboarding.fdaConfirmed.v2"
    private static let introVideoSeenKey = "clarify.onboarding.introVideoSeen.v2"

    @Published public var currentStep: Step = .introVideo {
        didSet { syncPolling() }
    }
    /// Checks every 0.45 s, while onboarding shows, whether Full Disk Access was granted or taken back. Once
    /// onboarding is completed, a grant taken back is noticed as Clarify becomes active instead (owner, 2026-10-27).
    private(set) var fdaPollTimer: Timer?
    /// Asks each time Clarify becomes active.
    private(set) var activationObserver: NSObjectProtocol?
    private var skippedInCurrentSession: Bool = false
    private let probe: any PermissionProbing

    public init(probe: any PermissionProbing) {
        self.probe = probe
        let hasFDA = probe.onboardingHasFullDiskAccess()
        let completedWithFDA = UserDefaults.standard.bool(forKey: Self.completedWithFDAKey)
        let videoSeen = UserDefaults.standard.bool(forKey: Self.introVideoSeenKey)

        if hasFDA && completedWithFDA {
            // Already granted Full Disk Access and clicked "Begin"
            self.currentStep = .completed
        } else if hasFDA && videoSeen {
            // User just granted Full Disk Access in System Settings (including after macOS "Quit & Reopen") -> show UI 2 ("Full Disk Access Granted!" + "Begin")
            self.currentStep = .fullDiskAccessGranted
        } else if videoSeen {
            // Video already played, but Full Disk Access is NOT granted yet -> show UI 1 ("Grant Full Disk Access")
            UserDefaults.standard.set(false, forKey: Self.completedWithFDAKey)
            self.currentStep = .requestFullDiskAccess
        } else {
            // Fresh launch -> play IntroVideo.mp4 first, then go to UI 1 (or UI 2 if already granted)
            self.currentStep = .introVideo
        }

        startFDAMonitoring()
    }

    isolated deinit {
        fdaPollTimer?.invalidate()
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    private func startFDAMonitoring() {
        syncPolling()

        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncLiveFDAStatus()
            }
        }
    }

    private func syncPolling() {
        guard currentStep != .completed else {
            fdaPollTimer?.invalidate()
            fdaPollTimer = nil
            return
        }
        guard fdaPollTimer == nil else { return }
        fdaPollTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncLiveFDAStatus()
            }
        }
    }

    /// Asks only where the answer is used: not while the intro video plays, nor once onboarding was skipped.
    public func syncLiveFDAStatus() {
        switch currentStep {
        case .introVideo:
            break
        case .requestFullDiskAccess:
            // Only transition to UI 2 ("Full Disk Access Granted!") when macOS TCC actually grants access!
            if probe.onboardingHasFullDiskAccess() {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                    currentStep = .fullDiskAccessGranted
                }
            }
        case .fullDiskAccessGranted:
            // If the user turns OFF the toggle in System Settings before clicking Begin, revert immediately to UI 1!
            if !probe.onboardingHasFullDiskAccess() {
                UserDefaults.standard.set(false, forKey: Self.completedWithFDAKey)
                withAnimation(.spring(response: 0.38, dampingFraction: 0.84)) {
                    currentStep = .requestFullDiskAccess
                }
            }
        case .completed:
            // If the user did not skip in this session and revoked Full Disk Access in System Settings, return to UI 1
            if !skippedInCurrentSession && !probe.onboardingHasFullDiskAccess() {
                UserDefaults.standard.set(false, forKey: Self.completedWithFDAKey)
                withAnimation(.easeInOut(duration: 0.32)) {
                    currentStep = .requestFullDiskAccess
                }
            }
        }
    }

    public func advanceFromVideo() {
        guard currentStep == .introVideo else { return }
        UserDefaults.standard.set(true, forKey: Self.introVideoSeenKey)
        let granted = probe.onboardingHasFullDiskAccess()
        withAnimation(.easeInOut(duration: 0.38)) {
            currentStep = granted ? .fullDiskAccessGranted : .requestFullDiskAccess
        }
    }

    public func grantFullDiskAccessTapped() {
        probe.touchSafariFolderForFullDiskAccess()

        // Open macOS System Settings -> Privacy & Security -> Full Disk Access
        // IMPORTANT: Stay on .requestFullDiskAccess (UI 1) until Self.hasFullDiskAccess() actually becomes true!
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
        }
        syncLiveFDAStatus()
    }

    /// Plays the intro's wipe sound, when Clarify has it.
    private func playWipeSound() {
        if let soundURL = AssetLoader.shared.introWipeSoundURL,
            let sound = NSSound(contentsOf: soundURL, byReference: true)
        {
            sound.play()
        }
    }

    public func skipForNowTapped() {
        skippedInCurrentSession = true
        playWipeSound()
        withAnimation(.easeInOut(duration: 0.36)) {
            currentStep = .completed
        }
    }

    public func beginAfterGrantTapped() {
        guard probe.onboardingHasFullDiskAccess() else {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                currentStep = .requestFullDiskAccess
            }
            return
        }
        UserDefaults.standard.set(true, forKey: Self.completedWithFDAKey)
        playWipeSound()
        withAnimation(.easeInOut(duration: 0.36)) {
            currentStep = .completed
        }
    }

    public func replayOnboarding() {
        skippedInCurrentSession = false
        UserDefaults.standard.set(false, forKey: Self.completedWithFDAKey)
        UserDefaults.standard.set(false, forKey: Self.introVideoSeenKey)
        withAnimation(.easeInOut(duration: 0.30)) {
            currentStep = .introVideo
        }
    }
}
