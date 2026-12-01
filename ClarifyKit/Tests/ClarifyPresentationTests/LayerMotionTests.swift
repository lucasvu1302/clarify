import AppKit
import Foundation
import QuartzCore
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// The hero artwork and the Scan button's glow move through Core Animation, so the main thread does no work per
/// frame: on 2026-10-25 their `TimelineView`s held the app at 30% CPU and more. These pin the motions' math.
@Suite("Layer motion")
@MainActor
struct LayerMotionTests {
    @Test func aSineFollowsItsFormulaFromTheClocksPhase() throws {
        let motion = LayerMotion.sine("transform.scale", base: 1, amplitude: 0.5, speed: .pi, clock: 7.5, samples: 4)
        // A period of 2 s, entered 1.5 s in, where sin(π · 7.5) is at its trough.
        #expect(motion.duration == 2)
        #expect(motion.timeOffset == 1.5)
        #expect(motion.repeatCount == .infinity)
        let values = try #require(motion.values as? [Double])
        #expect(values.count == 5)
        #expect(abs(values[0] - 1) < 1e-9)
        #expect(abs(values[1] - 1.5) < 1e-9)
        #expect(abs(values[2] - 1) < 1e-9)
        #expect(abs(values[3] - 0.5) < 1e-9)
    }

    @Test func aSpinTurnsAtItsSpeedFromItsPhase() throws {
        let spin = LayerMotion.spin(speed: 0.5, phase: -1, clock: 10)
        #expect(abs(spin.duration - 4 * .pi) < 1e-9)
        #expect(try #require(spin.toValue as? Double) == 2 * .pi)
        // At clock 10 the angle is 0.5 · 10 - 1 = 4 rad, which the turn reaches 8 s into its 4π s period.
        #expect(abs(spin.timeOffset - 8) < 1e-9)
    }

    @Test func aNegativeSpeedTurnsTheOtherWay() throws {
        let spin = LayerMotion.spin(speed: -2, phase: 0, clock: 1)
        #expect(try #require(spin.toValue as? Double) == -2 * .pi)
        // A period of π s; at clock 1 the angle is -2 rad, 1 s into the backward turn.
        #expect(abs(spin.timeOffset - 1) < 1e-9)
    }

    /// Each frame of a motion has WindowServer draw the whole window again. Left to a ProMotion screen's 120 frames
    /// a second, the background's turn alone held it at 38% of a core on 2026-10-25. The maximum stays at 120: an
    /// animation's maximum caps the whole window, scrolling included, and on 2026-10-26 a maximum of 30 held scrolling
    /// in Quick Tools to 30 frames a second.
    @Test func everyMotionPrefersThirtyFramesASecondAndAllowsTheScreensRate() {
        let motions: [CAAnimation] = [
            LayerMotion.sine("transform.scale", base: 1, amplitude: 0.1, speed: 1.8, clock: 3),
            LayerMotion.spin(speed: -0.65, phase: 1.4, clock: 3),
        ]
        for motion in motions {
            #expect(motion.preferredFrameRateRange.preferred == 30)
            #expect(motion.preferredFrameRateRange.maximum == 120)
        }
    }
}

extension HostedViewTests {
    /// The hero artwork and the Scan button's glow run their Core Animation motion on the shown screen, and none on
    /// a hidden one; the live background turns at thirty frames a second. They read Reduce Motion, so they run here.
    @Suite("Ambient motion")
    @MainActor
    struct AmbientMotion {
        private static let motionKeys: Set<String> = ["bob", "pulse", "spin", "breathe"]

        /// The motions running in any layer of `view` or of the views under it. The host itself may draw without a
        /// layer, so the walk goes through the views.
        private func runningMotions(in view: NSView) -> Set<String> {
            var keys = runningMotions(inLayer: view.layer)
            for subview in view.subviews {
                keys.formUnion(runningMotions(in: subview))
            }
            return keys
        }

        private func runningMotions(inLayer layer: CALayer?) -> Set<String> {
            guard let layer else { return [] }
            var keys = Set(layer.animationKeys() ?? []).intersection(Self.motionKeys)
            for sublayer in layer.sublayers ?? [] {
                keys.formUnion(runningMotions(inLayer: sublayer))
            }
            return keys
        }

        /// The layer-drawn views under `view`: the hero artwork's (a private class, known by name) and the Scan
        /// glow's. SwiftUI's own hosts around them are not counted.
        private func motionViewCount(in view: NSView) -> Int {
            let own = view is AuroraGlowNSView || String(describing: type(of: view)) == "Hero3DTurntableNSView" ? 1 : 0
            return own + view.subviews.map(motionViewCount(in:)).reduce(0, +)
        }

        private func heroAndScanButton(active: Bool) -> HostedView {
            HostedView(
                VStack {
                    HeroArtworkView(symbol: "hand.raised.fill", primaryColor: .pink, secondaryColor: .purple)
                    UbiquitousButton(mode: .action(title: "Scan"), theme: .security) {}
                }
                .environment(\.isScreenActive, active),
                size: NSSize(width: 420, height: 560))
        }

        @Test func theShownScreenMoves() {
            let view = heroAndScanButton(active: true)
            #expect(motionViewCount(in: view.host) == 2)
            #expect(runningMotions(in: view.host) == ["bob", "pulse", "spin", "breathe"])
        }

        @Test func aHiddenScreenStaysStill() {
            let view = heroAndScanButton(active: false)
            // Both views are there, so finding no motion means they stand still, not that the walk missed them.
            #expect(motionViewCount(in: view.host) == 2)
            #expect(runningMotions(in: view.host).isEmpty)
        }

        @Test func theBackgroundPrefersThirtyFramesASecond() {
            let background = LiveBackgroundNSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
            let turns = (background.layer?.sublayers ?? []).flatMap { $0.sublayers ?? [] }
                .compactMap { $0.animation(forKey: "rotationAnimation") }
            #expect(turns.count == 3)
            for turn in turns {
                #expect(turn.preferredFrameRateRange == LayerMotion.frameRate)
            }
        }

        /// The animations under `key` in any layer of `view` or of the views under it.
        private func animations(forKey key: String, in view: NSView) -> [CAAnimation] {
            func walk(_ layer: CALayer?) -> [CAAnimation] {
                guard let layer else { return [] }
                return (layer.animation(forKey: key).map { [$0] } ?? []) + (layer.sublayers ?? []).flatMap(walk)
            }
            return walk(view.layer) + view.subviews.flatMap { animations(forKey: key, in: $0) }
        }

        private func glowView(in view: NSView) -> AuroraGlowNSView? {
            if let glow = view as? AuroraGlowNSView { return glow }
            return view.subviews.lazy.compactMap(glowView(in:)).first
        }

        /// The prototype turned the lobes `t · spinSpeed` and `-t · spinSpeed · 0.78 + 1.4` radians in SwiftUI, which
        /// a layer turns negated, and breathed them `1 + 0.025 · sin(1.8 t)`, all from the reference date.
        @Test func theGlowTurnsAndBreathesAsThePrototypeDid() throws {
            let before = Date.timeIntervalSinceReferenceDate
            let view = HostedView(
                UbiquitousButton(mode: .action(title: "Scan"), theme: .security) {},
                size: NSSize(width: 420, height: 300))
            let after = Date.timeIntervalSinceReferenceDate
            let glow = try #require(glowView(in: view.host))
            let expected = [(speed: -0.65, phase: 0.0), (speed: 0.65 * 0.78, phase: -1.4)]
            for (lobe, motion) in zip(glow.lobeLayers, expected) {
                let spin = try #require(lobe.animation(forKey: "spin") as? CABasicAnimation)
                let early = LayerMotion.spin(speed: motion.speed, phase: motion.phase, clock: before)
                #expect(spin.toValue as? Double == early.toValue as? Double)
                #expect(abs(spin.duration - early.duration) < 1e-9)
                // Started between `before` and `after`, so its phase runs that much past the early one's.
                let lead = (spin.timeOffset - early.timeOffset).truncatingRemainder(dividingBy: spin.duration)
                #expect((lead < 0 ? lead + spin.duration : lead) <= after - before + 0.001)
            }
            let breathe = try #require(glow.breatheLayer.animation(forKey: "breathe") as? CAKeyframeAnimation)
            let values = try #require(breathe.values as? [Double])
            #expect(abs((values.max() ?? 0) - 1.025) < 1e-6)
            #expect(abs((values.min() ?? 0) - 0.975) < 1e-6)
            #expect(abs(breathe.duration - 2 * .pi / 1.8) < 1e-9)
        }

        /// The owner's timer bobbed the artwork `5 · sin(1.8 t)` points and its halo 2, and pulsed both
        /// `1 + 0.018 · sin(1.6 t)` while idle.
        @Test func theHeroBobsAndPulsesAsItsTimerDid() throws {
            let before = CACurrentMediaTime()
            let view = HostedView(
                HeroArtworkView(symbol: "hand.raised.fill", primaryColor: .pink, secondaryColor: .purple),
                size: NSSize(width: 320, height: 320))
            let after = CACurrentMediaTime()
            let bobs = animations(forKey: "bob", in: view.host).compactMap { $0 as? CAKeyframeAnimation }
            let pulses = animations(forKey: "pulse", in: view.host).compactMap { $0 as? CAKeyframeAnimation }
            // The crests below are read by place, so a missing motion stops the test here instead of the whole run.
            try #require(bobs.count == 2)
            try #require(pulses.count == 2)
            // A quarter period in, each sine is at its crest: base plus amplitude, with the timer's sign.
            let crests = try (bobs + pulses).map { animation -> Double in
                let values = try #require(animation.values as? [Double])
                return values[(values.count - 1) / 4]
            }
            #expect(zip(crests[0..<2].sorted(), [2.0, 5.0]).allSatisfy { abs($0 - $1) < 1e-6 })
            #expect(crests[2...].allSatisfy { abs($0 - 1.018) < 1e-6 })
            #expect(bobs.allSatisfy { abs($0.duration - 2 * .pi / 1.8) < 1e-9 })
            #expect(pulses.allSatisfy { abs($0.duration - 2 * .pi / 1.6) < 1e-9 })
            // Started between `before` and `after` on the timer's clock, so `sin(1.8 t)` there.
            for motion in bobs + pulses {
                let early = LayerMotion.sine(
                    "transform.scale", base: 0, amplitude: 1, speed: 2 * .pi / motion.duration, clock: before)
                let lead = (motion.timeOffset - early.timeOffset).truncatingRemainder(dividingBy: motion.duration)
                #expect((lead < 0 ? lead + motion.duration : lead) <= after - before + 0.001)
            }
        }
    }
}
