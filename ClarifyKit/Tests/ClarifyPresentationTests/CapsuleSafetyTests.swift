import AppKit
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// The action capsule acts only on a press and release inside its action pill or on one ⌘⏎ that is no key
    /// repeat while no scan runs; VoiceOver reads and presses it; a theme's hidden state ends with its last capsule;
    /// and its shadow is the layer's, never cut by the view's bounds (R6).
    @Suite("Action capsule safety")
    @MainActor
    struct CapsuleSafetyTests {
        /// A titled window like the app's, far from every screen, showing `button`; it is never ordered in.
        private static func host(_ button: UbiquitousButton) -> (NSWindow, UbiquitousAnchorNSView?) {
            let frame = NSRect(x: -20_000, y: -20_000, width: 520, height: 220)
            let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: button.frame(width: 520, height: 220))
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            return (window, anchor(in: host))
        }

        private static func anchor(in view: NSView) -> UbiquitousAnchorNSView? {
            if let anchor = view as? UbiquitousAnchorNSView { return anchor }
            for sub in view.subviews {
                if let found = anchor(in: sub) { return found }
            }
            return nil
        }

        private static func key(
            _ window: NSWindow, repeat isARepeat: Bool, keyCode: UInt16 = 36,
            flags: NSEvent.ModifierFlags = [.command]
        ) -> NSEvent? {
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: isARepeat, keyCode: keyCode)
        }

        private static func mouse(_ type: NSEvent.EventType, at point: NSPoint, in view: NSView) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: view.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: view.window?.windowNumber ?? 0,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }

        /// A held ⌘⏎ fires once: its key repeats are swallowed and do nothing, as does ⌘⏎ while a scan runs; the
        /// keypad's Enter with ⌘ counts (R6.a).
        @Test func heldOrScanningCommandReturnDoesNothing() throws {
            let coordinator = UbiquitousWindowCoordinator.shared
            var count = 0
            let (window, found) = Self.host(
                UbiquitousButton(mode: .action(title: "Run"), theme: .junkSweep) { count += 1 })
            defer {
                window.contentView = nil
                coordinator.setActiveTheme(.checkup, isHidden: false)
            }
            coordinator.setActiveTheme(.junkSweep, isHidden: false)
            let anchor = try #require(found)

            let repeated = anchor.performKeyEquivalent(with: try #require(Self.key(window, repeat: true)))
            let keypad = anchor.performKeyEquivalent(
                with: try #require(Self.key(window, repeat: false, keyCode: 76, flags: [.command, .numericPad])))
            let (scanningWindow, scanningFound) = Self.host(
                UbiquitousButton(mode: .scanning(progress: 0.4), theme: .junkSweep) { count += 1 })
            defer { scanningWindow.contentView = nil }
            let scanning = try #require(scanningFound)
            let duringScan = scanning.performKeyEquivalent(with: try #require(Self.key(scanningWindow, repeat: false)))

            #expect(repeated)
            #expect(keypad)
            #expect(!duringScan)
            #expect(count == 1)
        }

        /// A press in the band around the capsule, or on its status readout, does nothing; a press and release in the
        /// action pill acts once (R6.b).
        @Test func onlyAPressAndReleaseInTheActionPillActs() throws {
            let coordinator = UbiquitousWindowCoordinator.shared
            var count = 0
            let (window, found) = Self.host(
                UbiquitousButton(mode: .action(title: "Run", subtitleBadge: "1.2 GB"), theme: .junkSweep) { count += 1 }
            )
            defer {
                window.contentView = nil
                coordinator.setActiveTheme(.checkup, isHidden: false)
            }
            coordinator.setActiveTheme(.junkSweep, isHidden: false)
            let anchor = try #require(found)
            let capsule = try #require(anchor.inlineCapsuleView)
            let band = NSPoint(x: anchor.bounds.maxX - 3, y: anchor.bounds.midY)
            let status = NSPoint(x: capsule.capsuleBounds.minX + 30, y: capsule.capsuleBounds.midY)
            let pill = NSPoint(x: capsule.actionPillBounds.midX, y: capsule.actionPillBounds.midY)

            anchor.mouseDown(with: try #require(Self.mouse(.leftMouseDown, at: band, in: anchor)))
            let bandHit = anchor.hitTest(anchor.convert(band, to: anchor.superview))
            for point in [status, pill] {
                capsule.mouseDown(with: try #require(Self.mouse(.leftMouseDown, at: point, in: capsule)))
                capsule.mouseUp(with: try #require(Self.mouse(.leftMouseUp, at: point, in: capsule)))
            }

            #expect(bandHit == nil)
            #expect(count == 1)
        }

        /// VoiceOver finds the capsule as a button named by its action and presses it once; a turned-off capsule
        /// does nothing when pressed (R6.c).
        @Test func voiceOverReadsAndPressesTheCapsule() throws {
            let coordinator = UbiquitousWindowCoordinator.shared
            var count = 0
            let (window, found) = Self.host(
                UbiquitousButton(mode: .action(title: "Scan"), theme: .junkSweep) { count += 1 })
            let (offWindow, offFound) = Self.host(
                UbiquitousButton(mode: .action(title: "Clean"), theme: .junkSweep, isEnabled: false) { count += 1 })
            defer {
                window.contentView = nil
                offWindow.contentView = nil
                coordinator.setActiveTheme(.checkup, isHidden: false)
            }
            let capsule = try #require(found?.inlineCapsuleView)
            let off = try #require(offFound?.inlineCapsuleView)

            #expect(capsule.isAccessibilityElement())
            #expect(capsule.accessibilityRole() == .button)
            #expect(capsule.accessibilityLabel() == "Scan")
            #expect(capsule.accessibilityPerformPress())
            #expect(!off.accessibilityPerformPress())
            #expect(count == 1)
        }

        /// A theme hidden for its results is no longer hidden once its last capsule has left, so a capsule of that
        /// theme that appears later shows (DS9).
        @Test func aHiddenThemeEndsWithItsLastCapsule() throws {
            let coordinator = UbiquitousWindowCoordinator.shared
            let (window, _) = Self.host(UbiquitousButton(mode: .action(title: "Scan"), theme: .security) {})
            coordinator.hide(for: .security)
            let hiddenWhileShown = coordinator.isHidden(theme: .security)
            window.contentView = nil
            let (later, laterFound) = Self.host(UbiquitousButton(mode: .action(title: "Scan"), theme: .security) {})
            defer {
                later.contentView = nil
                coordinator.setActiveTheme(.checkup, isHidden: false)
            }

            #expect(hiddenWhileShown)
            #expect(!coordinator.isHidden(theme: .security))
            #expect(laterFound?.isHidden == false)
        }

        /// The capsule's shadow is its layer's, outside its bounds, so its drawing leaves the bottom row of the view
        /// clear instead of cutting a shadow there (DS10).
        @Test func theShadowIsTheLayersAndTheDrawingLeavesTheEdgesClear() throws {
            let (window, found) = Self.host(UbiquitousButton(mode: .action(title: "Scan"), theme: .junkSweep) {})
            defer {
                window.contentView = nil
                UbiquitousWindowCoordinator.shared.setActiveTheme(.checkup, isHidden: false)
            }
            let capsule = try #require(found?.inlineCapsuleView)
            capsule.layoutSubtreeIfNeeded()
            // The view's own drawing, without its layer's shadow, into a clear bitmap of its size.
            let picture = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(capsule.bounds.width),
                    pixelsHigh: Int(capsule.bounds.height),
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                    bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
            capsule.draw(capsule.bounds)
            NSGraphicsContext.restoreGraphicsState()
            var alpha = 0
            for x in 0..<picture.pixelsWide {
                alpha = max(alpha, Int((picture.colorAt(x: x, y: picture.pixelsHigh - 1)?.alphaComponent ?? 0) * 255))
            }

            #expect(capsule.layer?.shadowOpacity ?? 0 > 0)
            #expect(capsule.layer?.shadowPath != nil)
            #expect(capsule.layer?.masksToBounds == false)
            #expect(alpha == 0)
        }
    }
}
