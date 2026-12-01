import AppKit
import ClarifyDomain
import QuartzCore
import SwiftUI
import Testing

@testable import ClarifyPresentation

@Suite("Showcase offscreen pose stepping and CLI argument parsing")
@MainActor
struct ShowcasePoseTests {
    @Test("ShowcaseLaunchMode parses snapshots vs showcase-videos and rejects missing output directory")
    func parsesLaunchModeAndRejectsInvalidArguments() throws {
        // parse turns the showcase hooks on; the other suites, ShowcaseInertTests among them, expect them off.
        let wasActive = ShowcaseLaunchMode.isActive
        defer { ShowcaseLaunchMode.isActive = wasActive }
        let snap = try ShowcaseLaunchMode.parse(
            arguments: ["ClarifySnapshots", "/tmp/clarify-snaps", "-AppleLanguages", "(vi)"]
        )
        #expect(snap == .snapshots(outputDir: "/tmp/clarify-snaps"))

        let video = try ShowcaseLaunchMode.parse(
            arguments: ["ClarifySnapshots", "--showcase-videos", "/tmp/clarify-videos", "-AppleLanguages", "(en)"]
        )
        #expect(video == .showcaseVideos(outputDir: "/tmp/clarify-videos"))

        #expect(throws: ShowcaseLaunchModeError.self) {
            try ShowcaseLaunchMode.parse(arguments: ["ClarifySnapshots"])
        }
        #expect(throws: ShowcaseLaunchModeError.self) {
            try ShowcaseLaunchMode.parse(arguments: ["ClarifySnapshots", "--showcase-videos"])
        }
        #expect(throws: ShowcaseLaunchModeError.self) {
            try ShowcaseLaunchMode.parse(
                arguments: ["ClarifySnapshots", "--showcase-videos", "-AppleLanguages", "(vi)"]
            )
        }
    }

    @Test("The menu bar stage's clock reads 9:41 in the run's language")
    func menuBarStageClockFollowsTheLanguage() {
        #expect(ShowcaseMenuBarStage.showcaseClockText(language: "en").contains("9:41"))
        #expect(ShowcaseMenuBarStage.showcaseClockText(language: "en").uppercased().contains("AM"))
        #expect(ShowcaseMenuBarStage.showcaseClockText(language: "vi") == "09:41")
    }

    @Test("The menu bar stage's sampler hands back the sample the driver showed last, never one of its own")
    func menuBarStageSamplerEchoesTheDriver() {
        let first = Self.telemetry(cpu: 12)
        let driver = ShowcaseMenuBarStage.Driver(history: [first], initial: Self.telemetry(cpu: 99))
        #expect(driver.echo.sampleCurrentTelemetry().cpuUsagePercent == 12)
        driver.push(Self.telemetry(cpu: 31))
        #expect(driver.echo.sampleCurrentTelemetry().cpuUsagePercent == 31)
        let empty = ShowcaseMenuBarStage.Driver(history: [], initial: Self.telemetry(cpu: 7))
        #expect(empty.echo.sampleCurrentTelemetry().cpuUsagePercent == 7)
    }

    private static func telemetry(cpu: Double) -> SystemTelemetry {
        SystemTelemetry(
            cpuUsagePercent: cpu, memoryUsedBytes: 1, memoryTotalBytes: 2, diskFreeBytes: 1, diskTotalBytes: 2,
            batteryLevelPercent: nil, isCharging: nil, downloadSpeedKBps: nil, uploadSpeedKBps: nil)
    }

    @Test("Model-layer pose hooks deterministically advance offscreen Core Animation & AppKit views")
    func advancesModelLayerPosesOffscreen() {
        let bg = LiveBackgroundNSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        bg.applyTheme(.security, animated: false)
        bg.setShowcaseTime(0.0)
        let angle0 = (bg.showcaseLayerAngles.first ?? 0)
        bg.setShowcaseTime(5.0)
        let angle5 = (bg.showcaseLayerAngles.first ?? 0)
        #expect(abs((angle5 - angle0) - (.pi * 0.5)) < 0.001)

        let turntable = Hero3DTurntableNSView(frame: NSRect(x: 0, y: 0, width: 280, height: 280))
        turntable.layout()
        turntable.setShowcaseTime(0.0, tilt: .zero)
        let bob0 = turntable.showcaseBobOffsetY
        turntable.setShowcaseTime(0.87, tilt: CGPoint(x: 0.4, y: -0.3))
        let bob1 = turntable.showcaseBobOffsetY
        #expect(abs(bob1 - bob0) > 1.0)
        #expect(abs(turntable.currentX - 0.4) < 0.001)
        #expect(abs(turntable.currentY - (-0.3)) < 0.001)

        let aurora = AuroraGlowNSView(frame: NSRect(x: 0, y: 0, width: 192, height: 156))
        aurora.update(
            look: "test",
            lobes: [
                AuroraGlowNSView.LobeGeometry(
                    AuroraLobe(shape: Circle(), size: CGSize(width: 80, height: 80), offset: .zero, blur: 8)
                ),
                AuroraGlowNSView.LobeGeometry(
                    AuroraLobe(shape: Circle(), size: CGSize(width: 80, height: 80), offset: .zero, blur: 8)
                ),
            ],
            render: { _ in [nil, nil] },
            motion: AuroraGlowNSView.Motion(
                spinSpeed: 1.5,
                lobe2SpeedRatio: 0.78,
                lobe2Phase: 1.4,
                breatheSpeed: 2.0,
                breatheAmplitude: 0.04
            ),
            isActive: true
        )
        aurora.setShowcaseTime(0.0)
        let m0 = aurora.lobeLayers[0].affineTransform()
        aurora.setShowcaseTime(1.2)
        let m1 = aurora.lobeLayers[0].affineTransform()
        #expect(abs(m0.a - m1.a) > 0.1)

        let orb = NativeOrbNSView(frame: NSRect(x: 0, y: 0, width: 304, height: 64))
        orb.mode = .scanning(progress: 0.68)
        orb.setShowcaseDisplayedProgress(0.68)
        #expect(abs(orb.displayedProgress - 0.68) < 0.001)

        let gauge = MacStatusWaveNSView(frame: NSRect(x: 0, y: 0, width: 200, height: 200))
        gauge.update(
            style: MacStatusWaveNSView.Style(
                diameter: 148,
                isCompact: false,
                cpuFraction: 0.34,
                memoryFraction: 0.58,
                diskFraction: 0.64
            ),
            isActive: true,
            picture: { _, _, _ in nil }
        )
        gauge.setShowcaseTime(0.0)
        let t0 = gauge.ringLayer.time
        gauge.setShowcaseTime(2.5)
        #expect(abs(gauge.ringLayer.time - 2.5) < 0.001)
        #expect(t0 != gauge.ringLayer.time)
    }
}
