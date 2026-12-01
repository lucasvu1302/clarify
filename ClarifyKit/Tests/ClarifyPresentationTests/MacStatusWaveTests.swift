import AppKit
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// Live Monitor's 3-ring concentric hardware gauge (`MacStatusWaveRingView`) renders `CAShapeLayer` tracks and
    /// measured `strokeEnd` arcs on the Core Animation render server, renders matching SwiftUI snapshots off-screen,
    /// and runs its 30 Hz pulse link only while the screen is active and the window is visible.
    @Suite("Concentric hardware gauge")
    @MainActor
    struct WaveRing {
        private func bytes(of image: CGImage, width: Int, height: Int) throws -> [UInt8] {
            var data = [UInt8](repeating: 0, count: width * height * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
                guard
                    let context = CGContext(
                        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                        bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            #expect(drawn)
            return data
        }

        private func picture<V: View>(_ view: V, size: CGSize, scale: CGFloat = 2) throws -> CGImage {
            let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
            renderer.scale = scale
            return try #require(renderer.cgImage)
        }

        private func difference(_ old: [UInt8], _ new: [UInt8]) -> (mean: Double, largest: Int) {
            var total = 0
            var largest = 0
            for (a, b) in zip(old, new) {
                total += abs(Int(a) - Int(b))
                largest = max(largest, abs(Int(a) - Int(b)))
            }
            return (Double(total) / Double(max(old.count, 1)), largest)
        }

        private func waveView(in view: NSView) -> MacStatusWaveNSView? {
            if let wave = view as? MacStatusWaveNSView { return wave }
            return view.subviews.lazy.compactMap(waveView(in:)).first
        }

        @Test(arguments: [(CGFloat(248), false), (CGFloat(116), true)])
        func theLayersConfigureThreeConcentricTracksAndArcs(diameter: CGFloat, isCompact: Bool) throws {
            let size = NSSize(width: diameter * 1.35, height: diameter * 1.35)
            let hosted = HostedView(
                MacStatusWaveRingView(
                    diameter: diameter,
                    isCompact: isCompact,
                    cpuFraction: 0.35,
                    memoryFraction: 0.72,
                    diskFraction: 0.50
                ),
                size: size
            )
            defer { hosted.close() }
            let wave = try #require(waveView(in: hosted.host))

            #expect(wave.trackLayers.count == 3)
            #expect(wave.arcLayers.count == 3)
            #expect(wave.ringLayer.isGeometryFlipped)
            #expect(abs(wave.arcStrokeEnds[0] - 0.35) < 0.001)
            #expect(abs(wave.arcStrokeEnds[1] - 0.72) < 0.001)
            #expect(abs(wave.arcStrokeEnds[2] - 0.50) < 0.001)
            for idx in 0..<3 {
                #expect(wave.trackLayers[idx].path != nil)
                #expect(wave.arcLayers[idx].path != nil)
                #expect(wave.arcLayers[idx].lineWidth == (isCompact ? 5.5 : 9.5))
                #expect(wave.arcLayers[idx].lineCap == .round)
            }
        }

        /// Each track and arc lies on its ring's circle, each arc in its ring's color, the halo on its circle, as the
        /// strands lay them out (SH11).
        @Test func theLayersLieOnTheStrandsCircles() throws {
            let diameter: CGFloat = 248
            let size = NSSize(width: diameter * 1.35, height: diameter * 1.35)
            let hosted = HostedView(
                MacStatusWaveLayerView(
                    diameter: diameter, isCompact: false, cpuFraction: 0.35, memoryFraction: 0.72, diskFraction: 0.5,
                    isActive: false,
                    snapshot: { _ in Color.clear }),
                size: size)
            defer { hosted.close() }
            let wave = try #require(waveView(in: hosted.host))
            wave.layoutSubtreeIfNeeded()
            let center = CGPoint(x: wave.bounds.midX, y: wave.bounds.midY)
            let spec = MacStatusWaveStrands(
                center: center, baseRadius: diameter * 0.5, time: wave.ringLayer.time, isCompact: false,
                cpuFraction: 0.35, memoryFraction: 0.72, diskFraction: 0.5)

            for (idx, ring) in spec.rings.enumerated() {
                let circle = MacStatusWaveStrands.circlePath(center: center, radius: ring.radius).cgPath
                #expect(wave.trackLayers[idx].path == circle)
                #expect(wave.arcLayers[idx].path == circle)
                #expect(wave.arcLayers[idx].strokeColor == ring.nsColor.cgColor)
                #expect(wave.arcLayers[idx].strokeStart == 0)
            }
            #expect(
                wave.pulseHaloLayer.path
                    == MacStatusWaveStrands.circlePath(center: center, radius: diameter * 0.48).cgPath)
        }

        /// Between frames only the halo's pulse changes: a frame lays out no ring again (SH10).
        @Test func aFrameChangesOnlyThePulse() throws {
            let diameter: CGFloat = 248
            let hosted = HostedView(
                MacStatusWaveLayerView(
                    diameter: diameter, isCompact: false, cpuFraction: 0.35, memoryFraction: 0.72, diskFraction: 0.5,
                    isActive: false,
                    snapshot: { _ in Color.clear }),
                size: NSSize(width: diameter * 1.35, height: diameter * 1.35))
            defer { hosted.close() }
            let wave = try #require(waveView(in: hosted.host))
            wave.layoutSubtreeIfNeeded()
            let laidOut = wave.geometryRefreshCount
            let trackPath = wave.trackLayers[0].path

            for frame in 1...5 {
                wave.advance(to: Double(frame) * 0.4)
            }

            #expect(wave.geometryRefreshCount == laidOut)
            #expect(wave.trackLayers[0].path === trackPath)
        }

        @Test func offScreenTheGaugeDrawsItsSnapshotPicture() throws {
            let ring = MacStatusWaveRingView(
                diameter: 248,
                isCompact: false,
                cpuFraction: 0.45,
                memoryFraction: 0.62,
                diskFraction: 0.54
            )
            let size = NSSize(width: 335, height: 335)
            let hosted = HostedView(
                MacStatusWaveLayerView(
                    diameter: 248,
                    isCompact: false,
                    cpuFraction: 0.45,
                    memoryFraction: 0.62,
                    diskFraction: 0.54,
                    isActive: true,
                    snapshot: ring.strands(at:)
                ),
                size: size
            )
            defer { hosted.close() }
            let wave = try #require(waveView(in: hosted.host))
            let shown = try #require(hosted.host.bitmapImageRepForCachingDisplay(in: hosted.host.bounds))
            hosted.host.cacheDisplay(in: hosted.host.bounds, to: shown)
            let width = shown.pixelsWide
            let height = shown.pixelsHigh
            let expected = try picture(ring.strands(at: wave.ringLayer.time), size: size, scale: CGFloat(width) / 335)
            let change = difference(
                try bytes(of: expected, width: width, height: height),
                try bytes(of: try #require(shown.cgImage), width: width, height: height)
            )
            #expect(change.mean < 0.5, "\(change)")
            #expect(change.largest <= 16, "\(change)")
        }

        @Test(arguments: [false, true])
        func theGaugePulsesOnlyWhileItsScreenIsShown(isScreenActive: Bool) throws {
            let canBeSeen = MacStatusWaveNSView.windowCanBeSeen
            MacStatusWaveNSView.windowCanBeSeen = { _ in true }
            defer { MacStatusWaveNSView.windowCanBeSeen = canBeSeen }
            let hosted = HostedView(
                MacStatusWaveRingView(diameter: 248).environment(\.isScreenActive, isScreenActive),
                size: NSSize(width: 335, height: 335)
            )
            let wave = try #require(waveView(in: hosted.host))
            #expect(wave.isMoving == isScreenActive)
            #expect(wave.arcLayers.allSatisfy { $0.path != nil })
            hosted.close()
            #expect(!wave.isMoving)
        }

        @Test func theGaugeStandsStillInAWindowThatCannotBeSeen() throws {
            let hosted = HostedView(
                MacStatusWaveRingView(diameter: 248).environment(\.isScreenActive, true),
                size: NSSize(width: 335, height: 335)
            )
            defer { hosted.close() }
            let wave = try #require(waveView(in: hosted.host))
            #expect(!wave.isMoving)
        }

        @Test func theGaugeFollowsItsWindowInAndOutOfView() async throws {
            let canBeSeen = MacStatusWaveNSView.windowCanBeSeen
            var inView = false
            MacStatusWaveNSView.windowCanBeSeen = { _ in inView }
            defer { MacStatusWaveNSView.windowCanBeSeen = canBeSeen }
            let hosted = HostedView(MacStatusWaveRingView(diameter: 248), size: NSSize(width: 335, height: 335))
            defer { hosted.close() }
            let wave = try #require(waveView(in: hosted.host))
            let window = try #require(wave.window)
            #expect(!wave.isMoving)
            let shownBefore = wave.ringLayer.time

            inView = true
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
            try await hosted.wait { wave.isMoving }
            #expect(wave.isMoving)
            #expect(wave.ringLayer.time > shownBefore)

            inView = false
            NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
            try await hosted.wait { !wave.isMoving }
            #expect(!wave.isMoving)
        }

        /// The pulse stops when Reduce motion turns on while the screen shows, and starts again when it turns off
        /// (review F5, DS4).
        @Test func theGaugeFollowsReduceMotionWhileShown() async throws {
            let canBeSeen = MacStatusWaveNSView.windowCanBeSeen
            MacStatusWaveNSView.windowCanBeSeen = { _ in true }
            LayerMotion.reduceMotionOverride = false
            defer {
                MacStatusWaveNSView.windowCanBeSeen = canBeSeen
                LayerMotion.reduceMotionOverride = nil
            }
            let hosted = HostedView(
                MacStatusWaveRingView(diameter: 248).environment(\.isScreenActive, true),
                size: NSSize(width: 335, height: 335)
            )
            defer { hosted.close() }
            let wave = try #require(waveView(in: hosted.host))
            let movingAtFirst = wave.isMoving

            LayerMotion.reduceMotionOverride = true
            NSWorkspace.shared.notificationCenter.post(name: LayerMotion.reduceMotionChanged, object: nil)
            try await hosted.wait { !wave.isMoving }
            let movingWithReduceMotion = wave.isMoving

            LayerMotion.reduceMotionOverride = false
            NSWorkspace.shared.notificationCenter.post(name: LayerMotion.reduceMotionChanged, object: nil)
            try await hosted.wait { wave.isMoving }

            #expect(movingAtFirst)
            #expect(!movingWithReduceMotion)
            #expect(wave.isMoving)
        }

        @Test(arguments: [30.0, 60.0, 120.0])
        func theGaugePulsesAtMostThirtyTimesASecond(displayRate: Double) {
            let wave = MacStatusWaveNSView()
            let start = 1_000.0
            let frames = (0..<Int(displayRate)).filter { index in
                wave.takesFrame(at: start + Double(index) / displayRate)
            }
            #expect(frames.count == 30)
        }
    }
}
