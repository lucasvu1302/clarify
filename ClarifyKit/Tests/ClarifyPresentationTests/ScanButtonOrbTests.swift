import AppKit
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// In the app's titled window, the Scan button floats its orb in a child window that every screen shares, and
    /// while a scan runs a timer redraws the orb's progress ring 60 times a second. When a scan ends, the screen hides
    /// the orb to show its results. On 2026-10-26 the hidden orb kept that timer, and Clarify stayed at about 30% CPU
    /// on Storage Map's results with nothing moving (seam P27).
    @Suite("Scan button orb")
    @MainActor
    struct ScanButtonOrb {
        /// A titled window like the app's, far from every screen: the orb's window follows it there. It is never
        /// ordered in.
        private func titledWindow(showing content: some View) -> NSWindow {
            let frame = NSRect(x: -20_000, y: -20_000, width: 420, height: 300)
            let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: content.frame(width: 420, height: 300))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            return window
        }

        @Test func theScanBeamStopsWhileTheOrbIsHiddenAndRunsAgainWhenItShows() {
            let coordinator = UbiquitousWindowCoordinator.shared
            let window = titledWindow(
                showing: UbiquitousButton(mode: .progress(fraction: 0.4), theme: .storageMap) {})
            defer {
                window.contentView = nil
                coordinator.setActiveTheme(.checkup, isHidden: false)
            }
            coordinator.setActiveTheme(.storageMap, isHidden: false)
            let capsule = Self.anchor(in: window.contentView)?.inlineCapsuleView
            #expect(coordinator.isScanBeamRunning)
            #expect(capsule?.isScanBeamRunning == true)

            // What Storage Map does when its scan ends and its map shows: the hidden capsule's own timer stops, not
            // only the coordinator's answer (DS7).
            coordinator.hide(for: .storageMap)
            #expect(!coordinator.isScanBeamRunning)
            #expect(capsule?.isScanBeamRunning == false)
            #expect(capsule?.isScanBeamTicking == false)

            coordinator.setActiveTheme(.storageMap, isHidden: false)
            #expect(coordinator.isScanBeamRunning)
            #expect(capsule?.isScanBeamRunning == true)
        }

        private static func anchor(in view: NSView?) -> UbiquitousAnchorNSView? {
            guard let view else { return nil }
            if let anchor = view as? UbiquitousAnchorNSView { return anchor }
            for sub in view.subviews {
                if let found = anchor(in: sub) { return found }
            }
            return nil
        }

        @Test func aButtonThatIsNotScanningRunsNoScanBeam() {
            let coordinator = UbiquitousWindowCoordinator.shared
            let window = titledWindow(showing: UbiquitousButton(mode: .action(title: "Scan"), theme: .storageMap) {})
            defer {
                window.contentView = nil
                coordinator.setActiveTheme(.checkup, isHidden: false)
            }
            coordinator.setActiveTheme(.storageMap, isHidden: false)
            #expect(!coordinator.isScanBeamRunning)
        }
    }
}
