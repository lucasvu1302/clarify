import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Clarify Optical Aperture Hero Artwork (Core Animation 4-Layer Precision Lens)

public struct HeroArtworkView: View {
    public let symbol: String
    public let primaryColor: Color
    public let secondaryColor: Color
    public var isAnimating: Bool
    public var size: CGFloat
    @Environment(\.isScreenActive) private var isScreenActive

    public init(
        symbol: String,
        primaryColor: Color,
        secondaryColor: Color,
        isAnimating: Bool = false,
        size: CGFloat = 280
    ) {
        self.symbol = symbol
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.isAnimating = isAnimating
        self.size = size
    }

    public var body: some View {
        let key = Self.cacheKey(symbol: symbol, primaryColor: primaryColor, secondaryColor: secondaryColor)
        // Driven by Core Animation (`Hero3DTurntableNSView`), never `TimelineView`.
        Hero3DTurntableRepresentable(
            symbol: symbol,
            assetKey: key,
            isAnimating: isAnimating,
            isScreenActive: isScreenActive,
            assets: Self.bakedAssets(
                symbol: symbol,
                primaryColor: primaryColor,
                secondaryColor: secondaryColor
            )
        )
        .frame(width: size, height: size)
    }

    @MainActor
    @ViewBuilder
    public static func staticArtwork(
        symbol: String,
        primaryColor: Color,
        secondaryColor: Color,
        size: CGFloat
    ) -> some View {
        let assets = bakedAssets(
            symbol: symbol,
            primaryColor: primaryColor,
            secondaryColor: secondaryColor
        )
        ZStack {
            if let halo = assets.halo {
                Image(decorative: halo, scale: 2.0)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            }
            if let rim = assets.rimBevel {
                Image(decorative: rim, scale: 2.0)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            }
            if let tray = assets.trayDish {
                Image(decorative: tray, scale: 2.0)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            }
            if let center = assets.centerpiece {
                Image(decorative: center, scale: 2.0)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: size, height: size)
    }

    @MainActor
    static func bakedAssets(
        symbol: String,
        primaryColor: Color,
        secondaryColor: Color
    ) -> HeroBakedLayerSet {
        let key = cacheKey(symbol: symbol, primaryColor: primaryColor, secondaryColor: secondaryColor)
        if let cached = HeroBakedAssetsCache.shared.storage[key] {
            return cached
        }
        let sample = HeroArtworkView(
            symbol: symbol,
            primaryColor: primaryColor,
            secondaryColor: secondaryColor,
            isAnimating: false
        )
        let built = HeroBakedLayerSet(
            halo: renderCGImage(size: 280) { sample.bakeOpticalHaloLayer },
            rimBevel: renderCGImage(size: 280) { sample.bakeApertureBezelLayer },
            trayDish: renderCGImage(size: 280) { sample.bakeRefractionLensLayer },
            centerpiece: renderCGImage(size: 280) { sample.bakeFocalPrismCenterpiece }
        )
        HeroBakedAssetsCache.shared.storage[key] = built
        return built
    }

    static func cacheKey(symbol: String, primaryColor: Color, secondaryColor: Color) -> String {
        "\(symbol)|\(hexSignature(of: primaryColor))|\(hexSignature(of: secondaryColor))"
    }

    private static func hexSignature(of color: Color) -> String {
        guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return "000000" }
        let r = Int(round(min(max(srgb.redComponent, 0), 1) * 255))
        let g = Int(round(min(max(srgb.greenComponent, 0), 1) * 255))
        let b = Int(round(min(max(srgb.blueComponent, 0), 1) * 255))
        let a = Int(round(min(max(srgb.alphaComponent, 0), 1) * 255))
        return String(format: "%02X%02X%02X%02X", r, g, b, a)
    }

    @MainActor
    private static func renderCGImage<V: View>(size: CGFloat, @ViewBuilder content: () -> V) -> CGImage? {
        let renderer = ImageRenderer(content: content().frame(width: size, height: size))
        renderer.scale = 2.0
        return renderer.cgImage
    }

    // Layer 1: Atmospheric optical aura & floating depth shadow
    private var bakeOpticalHaloLayer: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            primaryColor.opacity(0.44),
                            secondaryColor.opacity(0.22),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: 18,
                        endRadius: 136
                    )
                )
                .frame(width: 272, height: 272)
                .blur(radius: 16)

            Circle()
                .fill(Color.black.opacity(0.36))
                .frame(width: 214, height: 214)
                .offset(y: 12)
                .blur(radius: 14)
        }
    }

    // Layer 2: Precision anodized optical bezel + 36-step degree dial ticks
    private var bakeApertureBezelLayer: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.14),
                            Color(red: 0.05, green: 0.07, blue: 0.12).opacity(0.86),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 228, height: 228)
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.46),
                                    primaryColor.opacity(0.42),
                                    Color.white.opacity(0.12),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.6
                        )
                )

            Canvas { context, canvasSize in
                let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
                let outerR: CGFloat = 104
                for idx in 0..<36 {
                    let isMajor = idx.isMultiple(of: 3)
                    let innerR: CGFloat = isMajor ? 95.5 : 99.0
                    let angle = Double(idx) * (.pi / 18.0) - (.pi * 0.5)
                    let p0 = CGPoint(
                        x: center.x + CGFloat(cos(angle)) * innerR,
                        y: center.y + CGFloat(sin(angle)) * innerR
                    )
                    let p1 = CGPoint(
                        x: center.x + CGFloat(cos(angle)) * outerR,
                        y: center.y + CGFloat(sin(angle)) * outerR
                    )
                    var tick = Path()
                    tick.move(to: p0)
                    tick.addLine(to: p1)
                    context.stroke(
                        tick,
                        with: .color(isMajor ? primaryColor.opacity(0.85) : Color.white.opacity(0.24)),
                        style: StrokeStyle(lineWidth: isMajor ? 1.6 : 1.0, lineCap: .round)
                    )
                }
            }
            .frame(width: 228, height: 228)
        }
    }

    // Layer 3: Frosted dark-glass optical lens chamber + concentric reticle + prism caustic arc
    private var bakeRefractionLensLayer: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            primaryColor.opacity(0.26),
                            secondaryColor.opacity(0.18),
                            Color(red: 0.04, green: 0.06, blue: 0.11).opacity(0.92),
                        ],
                        center: .center,
                        startRadius: 12,
                        endRadius: 94
                    )
                )
                .frame(width: 186, height: 186)
                .overlay(
                    Circle()
                        .strokeBorder(
                            AngularGradient(
                                colors: [
                                    primaryColor.opacity(0.75),
                                    Color.white.opacity(0.16),
                                    secondaryColor.opacity(0.65),
                                    Color.white.opacity(0.32),
                                    primaryColor.opacity(0.75),
                                ],
                                center: .center
                            ),
                            lineWidth: 1.8
                        )
                )

            // Inner dashed focus reticle
            Circle()
                .strokeBorder(
                    style: StrokeStyle(lineWidth: 1.1, dash: [4, 6])
                )
                .foregroundColor(Color.white.opacity(0.26))
                .frame(width: 146, height: 146)

            // Specular upper lens reflection crescent
            Ellipse()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.24),
                            Color.clear,
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 138, height: 68)
                .offset(y: -42)
                .blur(radius: 2)

            // Orbital satellite node on the focus ring
            Circle()
                .fill(primaryColor)
                .frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.2))
                .shadow(color: primaryColor.opacity(0.8), radius: 5)
                .offset(x: 52, y: -52)
        }
    }

    // Layer 4: Elevated squircle focal prism housing the module's signature SF Symbol
    private var bakeFocalPrismCenterpiece: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.black.opacity(0.42))
                .frame(width: 104, height: 104)
                .offset(y: 8)
                .blur(radius: 10)

            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [primaryColor, secondaryColor],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 104, height: 104)
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(0.26), Color.clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.62), Color.white.opacity(0.16)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.5
                        )
                )

            Image(systemName: symbol)
                .font(.system(size: 44, weight: .semibold))
                .foregroundColor(.white)
                .shadow(color: Color.black.opacity(0.24), radius: 4, x: 0, y: 2)
        }
    }
}

struct HeroBakedLayerSet {
    let halo: CGImage?
    let rimBevel: CGImage?
    let trayDish: CGImage?
    let centerpiece: CGImage?
}

@MainActor
fileprivate final class HeroBakedAssetsCache {
    static let shared = HeroBakedAssetsCache()
    var storage: [String: HeroBakedLayerSet] = [:]
}

private struct Hero3DTurntableRepresentable: NSViewRepresentable {
    let symbol: String
    let assetKey: String
    let isAnimating: Bool
    let isScreenActive: Bool
    let assets: HeroBakedLayerSet

    func makeNSView(context: Context) -> Hero3DTurntableNSView {
        let view = Hero3DTurntableNSView(frame: NSRect(x: 0, y: 0, width: 280, height: 280))
        view.sidebarWidth = context.environment.shellSidebarWidth
        view.configure(
            symbol: symbol, assetKey: assetKey, assets: assets, isAnimating: isAnimating, isScreenActive: isScreenActive
        )
        return view
    }

    func updateNSView(_ nsView: Hero3DTurntableNSView, context: Context) {
        nsView.sidebarWidth = context.environment.shellSidebarWidth
        nsView.configure(
            symbol: symbol, assetKey: assetKey, assets: assets, isAnimating: isAnimating, isScreenActive: isScreenActive
        )
    }

    static func dismantleNSView(_ nsView: Hero3DTurntableNSView, coordinator: ()) {
        nsView.stopPlayback()
    }
}
