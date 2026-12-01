import AppKit
import CoreGraphics
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// While a scan runs, the Scan button's ring eases toward the scan's progress on a 60 Hz timer, and its aurora glow
/// draws its two blurred lobes for each look (the theme, and whether the pointer is over the button).
@Suite("Scan button ring")
@MainActor
struct ScanButtonRingTests {
    private static func close(_ a: CGFloat, _ b: CGFloat) -> Bool {
        abs(a - b) < 1e-9
    }

    private static func orb() -> NativeOrbNSView {
        NativeOrbNSView(frame: NSRect(x: 0, y: 0, width: 240, height: 70))
    }

    @Test func theRingEasesTowardTheScansProgressByItsOldSteps() {
        let orb = Self.orb()
        defer { orb.mode = .action(title: "Scan") }
        // A scan starts with the ring at its progress.
        orb.mode = .progress(fraction: 0.4)
        #expect(orb.displayedProgress == 0.4)

        // 12% of the way, at least 0.0025 a step.
        orb.mode = .progress(fraction: 0.9)
        orb.stepScanBeam()
        #expect(Self.close(orb.displayedProgress, 0.46))
        orb.stepScanBeam()
        #expect(Self.close(orb.displayedProgress, 0.5128))
        orb.stepScanBeam()
        #expect(Self.close(orb.displayedProgress, 0.559264))

        // A progress less than 0.25 below the last one leaves the ring where it is; one further below is a new
        // scan, which starts the ring there.
        orb.mode = .progress(fraction: 0.8)
        #expect(Self.close(orb.displayedProgress, 0.559264))
        orb.mode = .progress(fraction: 0.5)
        #expect(orb.displayedProgress == 0.5)
        orb.mode = .progress(fraction: 0.1)
        #expect(orb.displayedProgress == 0.1)

        orb.mode = .action(title: "Scan")
        #expect(orb.displayedProgress == 0)
    }

    /// The beam stays on for the whole scan, but its timer runs only while the ring is behind the progress.
    @Test func theRingsTimerRunsOnlyWhileTheRingIsBehind() {
        let orb = Self.orb()
        defer { orb.mode = .action(title: "Scan") }
        orb.mode = .progress(fraction: 0.4)
        #expect(orb.isScanBeamRunning && !orb.isScanBeamTicking)

        orb.mode = .progress(fraction: 0.9)
        #expect(orb.isScanBeamTicking)
        for _ in 0..<500 where orb.isScanBeamTicking {
            orb.stepScanBeam()
        }
        #expect(orb.displayedProgress == 0.9)
        #expect(orb.isScanBeamRunning && !orb.isScanBeamTicking)

        orb.pauseScanBeam()
        #expect(!orb.isScanBeamRunning && !orb.isScanBeamTicking)
        orb.mode = .progress(fraction: 0.95)
        #expect(orb.isScanBeamRunning && orb.isScanBeamTicking)

        // Hidden while the ring is still behind: the timer stops with the beam, and showing the orb (which sets its
        // mode again) starts both.
        orb.pauseScanBeam()
        #expect(!orb.isScanBeamRunning && !orb.isScanBeamTicking)
        orb.mode = .progress(fraction: 0.95)
        #expect(orb.isScanBeamRunning && orb.isScanBeamTicking)

        orb.mode = .action(title: "Scan")
        #expect(!orb.isScanBeamRunning && !orb.isScanBeamTicking)
    }

    /// The pointer coming and going over the button switches between two looks; the lobes of the last two looks are
    /// kept, so neither is drawn again.
    @Test func aLookDrawnRecentlyIsNotDrawnAgain() throws {
        let glow = AuroraGlowNSView()
        let lobes = [
            AuroraGlowNSView.LobeGeometry(
                AuroraLobe(shape: Color.red, size: CGSize(width: 184, height: 152), offset: .zero, blur: 16)),
            AuroraGlowNSView.LobeGeometry(
                AuroraLobe(shape: Color.blue, size: CGSize(width: 192, height: 156), offset: .zero, blur: 18)),
        ]
        let motion = AuroraGlowNSView.Motion(
            spinSpeed: 0.65, lobe2SpeedRatio: 0.78, lobe2Phase: 1.4, breatheSpeed: 1.8, breatheAmplitude: 0.04)
        // Each drawing of a look gets images of its own, so the layers show which drawing they hold.
        func newImage() throws -> CGImage {
            let context = CGContext(
                data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            return try #require(context?.makeImage())
        }
        var drawn: [String] = []
        var images: [String: [CGImage]] = [:]
        func show(_ look: String) throws {
            let lobeImages = [try newImage(), try newImage()]
            glow.update(
                look: look, lobes: lobes,
                render: { _ in
                    drawn.append(look)
                    images[look] = lobeImages
                    return lobeImages
                }, motion: motion, isActive: false)
            let shown = try #require(images[look])
            #expect((glow.lobeLayers[0].contents as AnyObject?) === shown[0], "\(look)")
            #expect((glow.lobeLayers[1].contents as AnyObject?) === shown[1], "\(look)")
        }

        try show("protection-false")
        try show("protection-true")
        try show("protection-false")
        try show("protection-true")
        #expect(drawn == ["protection-false", "protection-true"])

        // A third look pushes out the one used longest ago.
        try show("checkup-false")
        try show("protection-false")
        #expect(drawn == ["protection-false", "protection-true", "checkup-false", "protection-false"])
    }
}
