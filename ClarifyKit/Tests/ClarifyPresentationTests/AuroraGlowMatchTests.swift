import AppKit
import CoreGraphics
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// The Scan button's glow drawn by `AuroraGlowNSView` from its baked images looks as the prototype's
    /// `TimelineView` glow did at the same moment. The prototype's glow is rendered with `ImageRenderer`, which
    /// applies SwiftUI's blur; `cacheDisplay`, which `make snapshots` uses, leaves that blur out, so the snapshots
    /// cannot show this.
    @Suite("Aurora glow")
    @MainActor
    struct AuroraGlow {
        private func lobe1Shape(_ theme: ModuleTheme, _ hovered: Bool) -> some View {
            Ellipse()
                .fill(
                    RadialGradient(
                        colors: [
                            theme.auroraGlowAccent.opacity(hovered ? 0.68 : 0.52),
                            theme.primaryAccent.opacity(0.28),
                            Color.clear,
                        ],
                        center: .center, startRadius: 4, endRadius: 86))
        }

        private func lobe2Shape(_ theme: ModuleTheme, _ hovered: Bool) -> some View {
            Ellipse()
                .fill(
                    RadialGradient(
                        colors: [
                            theme.primaryAccent.opacity(hovered ? 0.72 : 0.56),
                            theme.secondaryAccent.opacity(0.32),
                            Color.clear,
                        ],
                        center: .center, startRadius: 6, endRadius: 90))
        }

        /// The prototype's glow (`UbiquitousButton`, before seam P20) at the moment its angles and breath name.
        private func timelineGlow(
            _ theme: ModuleTheme, _ hovered: Bool, angle1: Double, angle2: Double, breathe: CGFloat
        ) -> some View {
            ZStack {
                lobe1Shape(theme, hovered)
                    .frame(width: 184, height: 152)
                    .rotationEffect(.radians(angle1))
                    .offset(x: -10, y: 18)
                    .blur(radius: 16)
                lobe2Shape(theme, hovered)
                    .frame(width: 192, height: 156)
                    .rotationEffect(.radians(angle2))
                    .offset(x: 8, y: 22)
                    .blur(radius: 18)
            }
            .scaleEffect(breathe)
        }

        /// The glow as `UbiquitousButton` builds it now, standing still.
        private func layerGlow(_ theme: ModuleTheme, _ hovered: Bool) -> some View {
            AuroraGlowLayerView(
                look: "\(theme.rawValue)-\(hovered)",
                lobe1: AuroraLobe(
                    shape: lobe1Shape(theme, hovered), size: CGSize(width: 184, height: 152),
                    offset: CGSize(width: -10, height: 18), blur: 16),
                lobe2: AuroraLobe(
                    shape: lobe2Shape(theme, hovered), size: CGSize(width: 192, height: 156),
                    offset: CGSize(width: 8, height: 22), blur: 18),
                spinSpeed: 0.65, lobe2SpeedRatio: 0.78, lobe2Phase: 1.4, breatheSpeed: 1.8,
                breatheAmplitude: 0.025, isActive: false
            )
            .frame(width: 192, height: 156)
        }

        private func glowView(in view: NSView) -> AuroraGlowNSView? {
            if let glow = view as? AuroraGlowNSView { return glow }
            return view.subviews.lazy.compactMap(glowView(in:)).first
        }

        /// `image` as premultiplied 8-bit sRGB bytes, `width` by `height` pixels.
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

        @Test(arguments: [
            (ModuleTheme.checkup, false, 0.7),
            (ModuleTheme.checkup, false, 3.1),
            (ModuleTheme.security, true, 5.9),
            (ModuleTheme.upkeep, false, 9.4),
        ])
        func theLayersDrawWhatTheTimelineViewDrew(theme: ModuleTheme, hovered: Bool, t: Double) throws {
            let spinSpeed = hovered ? 1.3 : 0.65
            let angle1 = t * spinSpeed
            let angle2 = -t * (spinSpeed * 0.78) + 1.4
            let breathe = 1.0 + CGFloat(sin(t * 1.8) * (hovered ? 0.05 : 0.025))
            // Room for the blurred lobes, which reach past the glow's 192 x 156 frame.
            let canvas = NSSize(width: 400, height: 400)

            let hosted = HostedView(layerGlow(theme, hovered), size: canvas)
            let glow = try #require(glowView(in: hosted.host))
            // The pose the animations reach at `t`; a layer's angle has the opposite sign of SwiftUI's.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            glow.lobeLayers[0].setAffineTransform(CGAffineTransform(rotationAngle: -angle1))
            glow.lobeLayers[1].setAffineTransform(CGAffineTransform(rotationAngle: -angle2))
            glow.breatheLayer.setAffineTransform(CGAffineTransform(scaleX: breathe, y: breathe))
            CATransaction.commit()
            hosted.host.layoutSubtreeIfNeeded()
            let picture = try #require(hosted.host.bitmapImageRepForCachingDisplay(in: hosted.host.bounds))
            hosted.host.cacheDisplay(in: hosted.host.bounds, to: picture)
            let width = picture.pixelsWide
            let height = picture.pixelsHigh

            let renderer = ImageRenderer(
                content: timelineGlow(theme, hovered, angle1: angle1, angle2: angle2, breathe: breathe)
                    .frame(width: canvas.width, height: canvas.height))
            renderer.scale = CGFloat(width) / canvas.width
            let expected = try bytes(of: try #require(renderer.cgImage), width: width, height: height)
            let drawn = try bytes(of: try #require(picture.cgImage), width: width, height: height)

            var total = 0
            var largest = 0
            for (old, new) in zip(expected, drawn) {
                let difference = abs(Int(old) - Int(new))
                total += difference
                largest = max(largest, difference)
            }
            // On 2026-10-25 the two differed by 0.13 of 255 on average and by 8 at most, from resampling.
            let mean = Double(total) / Double(expected.count)
            #expect(mean < 0.5, "mean difference \(mean)")
            #expect(largest <= 16, "largest difference \(largest)")
        }
    }
}
