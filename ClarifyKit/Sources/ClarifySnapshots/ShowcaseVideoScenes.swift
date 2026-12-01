import AppKit
import ClarifyComposition
import ClarifyDomain
import ClarifyPresentation
import ClarifyTestSupport
import SwiftUI

@MainActor
enum ShowcaseVideoScenes {
    static func renderAll(to outputDirectory: URL) throws {
        CheckupScreen.showcaseStepDurationNanoseconds = 0
        defer { CheckupScreen.showcaseStepDurationNanoseconds = nil }
        try ShowcaseFixtures.prepareSyntheticApps()
        try ShowcaseFixtures.validatePaths()

        try renderHero(to: outputDirectory)
        try renderCheckup(to: outputDirectory)
        try renderScannableModule(
            slug: "junk-sweep",
            section: .junkSweep,
            releaseGate: { harness, frame in try release(harness.junkGate, "junk", slug: "junk-sweep", frame: frame) },
            to: outputDirectory
        )
        try renderProtection(to: outputDirectory)
        try renderScannableModule(
            slug: "upkeep",
            section: .upkeep,
            releaseGate: { harness, frame in
                try release(harness.performanceGate, "upkeep", slug: "upkeep", frame: frame)
            },
            to: outputDirectory
        )
        try renderScannableModule(
            slug: "storage-map",
            section: .storageMap,
            releaseGate: { harness, frame in
                try release(harness.storageMapGate, "storage map", slug: "storage-map", frame: frame)
            },
            to: outputDirectory
        )
        try renderScannableModule(
            slug: "apps",
            section: .apps,
            releaseGate: { harness, frame in
                try release(harness.applicationsGate, "apps", slug: "apps", frame: frame)
            },
            to: outputDirectory
        )
        try renderScannableModule(
            slug: "file-review",
            section: .fileReview,
            releaseGate: { harness, frame in
                try release(harness.fileReviewGate, "file review", slug: "file-review", frame: frame)
            },
            to: outputDirectory
        )
        try renderScannableModule(
            slug: "cloud-files",
            section: .cloudFiles,
            releaseGate: { harness, frame in try finishCloudScan(harness.cloudFiles, frame: frame) },
            to: outputDirectory
        )
        try renderMenuBarCompanion(to: outputDirectory)
        try renderLiveMonitorAndTools(to: outputDirectory)
    }

    /// Presses the active scan orb; throws when the stage shows none to press.
    private static func pressScan(
        _ session: ShowcaseVideoRenderer.OffscreenStageSession, slug: String, frame: Int
    ) throws {
        guard ShowcaseViewPose.triggerActiveScan(in: session.hostView) else {
            throw ShowcaseVideoError.beatFailed(slug, frame, "no active scan orb to press")
        }
    }

    /// Opens `gate` once a scan waits at it; throws when none arrives in time, so a clip whose scan never ran fails.
    private static func release(_ gate: CallGate, _ name: String, slug: String, frame: Int) throws {
        guard ShowcaseVideoRenderer.waitUntil({ gate.heldCount > 0 }) else {
            throw ShowcaseVideoError.beatFailed(slug, frame, "no scan waited at the \(name) gate")
        }
        gate.open()
    }

    /// Checkup runs several scanners and not every gate here is one it passes: opens them all once a scan waits
    /// at any of them, and throws when none holds one in time.
    private static func releaseAny(_ gates: [CallGate], slug: String, frame: Int) throws {
        guard ShowcaseVideoRenderer.waitUntil({ gates.contains { $0.heldCount > 0 } }) else {
            throw ShowcaseVideoError.beatFailed(slug, frame, "no Checkup scan waited at any gate of this beat")
        }
        gates.forEach { $0.open() }
    }

    private static func finishCloudScan(_ cloudFiles: FakeCloudFiles, frame: Int) throws {
        guard ShowcaseVideoRenderer.waitUntil({ cloudFiles.isHoldingScan }) else {
            throw ShowcaseVideoError.beatFailed("cloud-files", frame, "no cloud scan waited")
        }
        cloudFiles.finishScan()
    }

    /// The word the junk tools' titles share in the language the run uses ("Junk" in English, "Rác" in
    /// Vietnamese), so the Quick Tools search beat finds them in every locale.
    private static var junkSearchTerm: String {
        let words = { (key: String) in Set(key.translated.split(separator: " ").map(String.init)) }
        return words("Junk Files").intersection(words("Xcode Data")).sorted().first ?? "Junk"
    }

    private static func smoothTilt(at time: Double) -> CGPoint {
        CGPoint(
            x: CGFloat(0.46 * sin(time * 1.25)),
            y: CGFloat(0.34 * cos(time * 0.92))
        )
    }

    // MARK: - 1. Hero (240 frames = 8.0s, poster at frame 165)

    private static func renderHero(to outputDirectory: URL) throws {
        let harness = ShowcaseFixtures.makeHarness(shutGates: true)
        ClarifyRuntime.configure(harness.dependencies)
        let session = ShowcaseVideoRenderer.OffscreenStageSession(
            rootView: ShowcaseShellStage(section: .checkup, dependencies: harness.dependencies)
        )
        defer { session.close() }

        let triggers: [ShowcaseVideoRenderer.BeatTrigger] = [
            .init(frame: 55) {
                try pressScan(session, slug: "hero", frame: 55)
                SnapshotRenderer.settle(0.85)
            },
            .init(frame: 74) {
                try releaseAny([harness.junkGate, harness.persistenceGate], slug: "hero", frame: 74)
                SnapshotRenderer.settle(0.60)
            },
            .init(frame: 100) {
                try releaseAny([harness.performanceGate, harness.applicationsGate], slug: "hero", frame: 100)
                SnapshotRenderer.settle(0.60)
            },
            .init(frame: 128) {
                try releaseAny([harness.fileReviewGate], slug: "hero", frame: 128)
                SnapshotRenderer.settle(1.15)
            },
            .init(frame: 186) {
                let spaceHarness = ShowcaseFixtures.makeHarness(shutGates: false)
                session.replaceRoot(
                    ShowcaseShellStage(section: .storageMap, dependencies: spaceHarness.dependencies)
                        .id(NavigationSection.storageMap),
                    settleSeconds: 0.45
                )
                try pressScan(session, slug: "hero", frame: 186)
                SnapshotRenderer.settle(1.15)
            },
        ]

        try ShowcaseVideoRenderer.recordClip(
            slug: "hero",
            outputDirectory: outputDirectory,
            totalFrames: 240,
            posterFrame: 165,
            session: session,
            triggers: triggers
        ) { frame, time, hostView in
            let scanProgress: CGFloat? =
                (55..<128).contains(frame)
                ? CGFloat(0.08 + 0.90 * Double(frame - 55) / 73.0)
                : nil
            ShowcaseViewPose.step(
                in: hostView,
                time: time,
                tilt: smoothTilt(at: time),
                progressOverride: scanProgress
            )
        }
    }

    // MARK: - 2. Checkup (180 frames = 6.0s, poster at frame 138)

    private static func renderCheckup(to outputDirectory: URL) throws {
        let harness = ShowcaseFixtures.makeHarness(shutGates: true)
        ClarifyRuntime.configure(harness.dependencies)
        let session = ShowcaseVideoRenderer.OffscreenStageSession(
            rootView: ShowcaseShellStage(section: .checkup, dependencies: harness.dependencies)
        )
        defer { session.close() }

        let triggers: [ShowcaseVideoRenderer.BeatTrigger] = [
            .init(frame: 54) {
                try pressScan(session, slug: "checkup", frame: 54)
                SnapshotRenderer.settle(0.85)
            },
            .init(frame: 78) {
                try releaseAny(
                    [harness.junkGate, harness.persistenceGate, harness.performanceGate], slug: "checkup", frame: 78)
                SnapshotRenderer.settle(0.60)
            },
            .init(frame: 106) {
                try releaseAny([harness.applicationsGate, harness.fileReviewGate], slug: "checkup", frame: 106)
                SnapshotRenderer.settle(1.15)
            },
        ]

        try ShowcaseVideoRenderer.recordClip(
            slug: "checkup",
            outputDirectory: outputDirectory,
            totalFrames: 180,
            posterFrame: 138,
            session: session,
            triggers: triggers
        ) { frame, time, hostView in
            let scanProgress: CGFloat? =
                (54..<106).contains(frame)
                ? CGFloat(0.08 + 0.90 * Double(frame - 54) / 52.0)
                : nil
            ShowcaseViewPose.step(
                in: hostView,
                time: time,
                tilt: smoothTilt(at: time),
                progressOverride: scanProgress
            )
        }
    }

    // MARK: - 3. Protection (180 frames = 6.0s, poster at frame 138)

    private static func renderProtection(to outputDirectory: URL) throws {
        let harness = ShowcaseFixtures.makeHarness(shutGates: true)
        ClarifyRuntime.configure(harness.dependencies)
        let session = ShowcaseVideoRenderer.OffscreenStageSession(
            rootView: ShowcaseShellStage(section: .security, dependencies: harness.dependencies)
        )
        defer { session.close() }

        let triggers: [ShowcaseVideoRenderer.BeatTrigger] = [
            .init(frame: 54) {
                try pressScan(session, slug: "security", frame: 54)
                SnapshotRenderer.settle(0.85)
            },
            .init(frame: 108) {
                try release(harness.persistenceGate, "persistence", slug: "security", frame: 108)
                // The screen starts the deep scan only after it streams its preview items; wait for it rather than
                // a fixed time, since finishing a deep scan that has not started does nothing.
                guard ShowcaseVideoRenderer.waitUntil({ harness.persistenceScanner.onFileInspected != nil }) else {
                    throw ShowcaseVideoError.beatFailed("security", 108, "the deep scan never started")
                }
                harness.persistenceScanner.finishDeepScan(scannedFilesCount: 418_500, threats: [])
                SnapshotRenderer.settle(1.10)
            },
        ]

        try ShowcaseVideoRenderer.recordClip(
            slug: "security",
            outputDirectory: outputDirectory,
            totalFrames: 180,
            posterFrame: 138,
            session: session,
            triggers: triggers
        ) { frame, time, hostView in
            let scanProgress: CGFloat? =
                (54..<108).contains(frame)
                ? CGFloat(0.08 + 0.90 * Double(frame - 54) / 54.0)
                : nil
            ShowcaseViewPose.step(
                in: hostView,
                time: time,
                tilt: smoothTilt(at: time),
                progressOverride: scanProgress
            )
        }
    }

    // MARK: - 4. Scannable Feature Modules (180 frames = 6.0s, poster at frame 138)

    private static func renderScannableModule(
        slug: String,
        section: NavigationSection,
        releaseGate: @escaping (ShowcaseFixtures.Harness, Int) throws -> Void,
        to outputDirectory: URL
    ) throws {
        let harness = ShowcaseFixtures.makeHarness(shutGates: true)
        ClarifyRuntime.configure(harness.dependencies)
        let session = ShowcaseVideoRenderer.OffscreenStageSession(
            rootView: ShowcaseShellStage(section: section, dependencies: harness.dependencies)
        )
        defer { session.close() }

        let triggers: [ShowcaseVideoRenderer.BeatTrigger] = [
            .init(frame: 54) {
                try pressScan(session, slug: slug, frame: 54)
                SnapshotRenderer.settle(0.85)
            },
            .init(frame: 108) {
                try releaseGate(harness, 108)
                SnapshotRenderer.settle(1.15)
            },
        ]

        try ShowcaseVideoRenderer.recordClip(
            slug: slug,
            outputDirectory: outputDirectory,
            totalFrames: 180,
            posterFrame: 138,
            session: session,
            triggers: triggers
        ) { frame, time, hostView in
            let scanProgress: CGFloat? =
                (54..<108).contains(frame)
                ? CGFloat(0.06 + 0.92 * Double(frame - 54) / 54.0)
                : nil
            ShowcaseViewPose.step(
                in: hostView,
                time: time,
                tilt: smoothTilt(at: time),
                progressOverride: scanProgress
            )
        }
    }

    // MARK: - 5. Menu Bar Companion (180 frames = 6.0s, poster at frame 138)

    private static func renderMenuBarCompanion(to outputDirectory: URL) throws {
        let harness = ShowcaseFixtures.makeHarness(shutGates: false)
        let driver = ShowcaseMenuBarStage.Driver(
            history: ShowcaseFixtures.cpuSparklineHistory, initial: ShowcaseFixtures.primaryTelemetrySample)

        let session = ShowcaseVideoRenderer.OffscreenStageSession(
            rootView: ShowcaseMenuBarStage.makeView(
                detailSection: 0,
                driver: driver,
                settings: harness.settings
            ),
            settleSeconds: 0.65
        )
        defer { session.close() }

        let triggers: [ShowcaseVideoRenderer.BeatTrigger] = [
            .init(frame: 54) {
                session.replaceRoot(
                    ShowcaseMenuBarStage.makeView(
                        detailSection: 1,
                        driver: driver,
                        settings: harness.settings
                    ),
                    settleSeconds: 0.65
                )
            },
            .init(frame: 118) {
                session.replaceRoot(
                    ShowcaseMenuBarStage.makeView(
                        detailSection: 2,
                        driver: driver,
                        settings: harness.settings
                    ),
                    settleSeconds: 0.65
                )
            },
        ]

        try ShowcaseVideoRenderer.recordClip(
            slug: "menu-bar-companion",
            outputDirectory: outputDirectory,
            totalFrames: 180,
            posterFrame: 138,
            session: session,
            triggers: triggers
        ) { frame, time, hostView in
            if frame > 0 && frame % 15 == 0 {
                let wave = 31.0 + 11.0 * sin(time * 1.6)
                let down = 18_400.0 + 4_200.0 * cos(time * 1.3)
                driver.push(ShowcaseFixtures.telemetrySample(cpu: wave, downKBps: down))
                SnapshotRenderer.settle(0.02)
            }
            ShowcaseViewPose.step(
                in: hostView,
                time: time,
                tilt: .zero,
                progressOverride: nil
            )
        }
    }

    // MARK: - 6. Live Monitor & Quick Tools (180 frames = 6.0s, poster at frame 80)

    private static func renderLiveMonitorAndTools(to outputDirectory: URL) throws {
        let harness = ShowcaseFixtures.makeHarness(shutGates: false)
        ClarifyRuntime.configure(harness.dependencies)
        let session = ShowcaseVideoRenderer.OffscreenStageSession(
            rootView: ShowcaseShellStage(section: .liveMonitor, dependencies: harness.dependencies)
        )
        defer { session.close() }

        let triggers: [ShowcaseVideoRenderer.BeatTrigger] = [
            .init(frame: 52) {
                ShowcaseViewPose.setLiveMonitorRecommendationIndex(1)
                SnapshotRenderer.settle(0.75)
            },
            .init(frame: 104) {
                session.replaceRoot(
                    ShowcaseShellStage(section: .quickTools, dependencies: harness.dependencies)
                        .id(NavigationSection.quickTools),
                    settleSeconds: 0.85
                )
            },
            .init(frame: 144) {
                ShowcaseViewPose.setQuickToolsState(
                    favorites: ["ai_files", "xcode_data", "duplicates"],
                    searchText: junkSearchTerm
                )
                SnapshotRenderer.settle(0.75)
            },
        ]

        try ShowcaseVideoRenderer.recordClip(
            slug: "monitor-tools",
            outputDirectory: outputDirectory,
            totalFrames: 180,
            posterFrame: 80,
            session: session,
            triggers: triggers
        ) { _, time, hostView in
            ShowcaseViewPose.step(
                in: hostView,
                time: time,
                tilt: smoothTilt(at: time),
                progressOverride: nil
            )
        }
    }
}
