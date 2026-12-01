import AppKit
import SwiftUI

/// Pure geometry and color specification for Live Monitor's 3-ring concentric hardware gauge (CPU, Memory, Startup Disk).
struct MacStatusWaveStrands {
    struct RingSpec {
        let radius: CGFloat
        let fraction: CGFloat
        let color: Color
        let nsColor: NSColor
    }

    let center: CGPoint
    let baseRadius: CGFloat
    let time: Double
    let lineWidth: CGFloat
    let pulseOpacity: Double
    let rings: [RingSpec]

    static let ringHexes: [UInt32] = [
        0x2DD4BF,  // Outer: CPU (Bioluminescent Teal)
        0x3898FF,  // Middle: Memory (Sapphire Optical)
        0x8B64FF,  // Inner: Startup Disk (Amethyst Prism)
    ]

    static let radiusRatios: [CGFloat] = [0.88, 0.69, 0.50]

    init(
        center: CGPoint,
        baseRadius: CGFloat,
        time: Double,
        isCompact: Bool = false,
        cpuFraction: CGFloat? = nil,
        memoryFraction: CGFloat? = nil,
        diskFraction: CGFloat? = nil
    ) {
        self.center = center
        self.baseRadius = baseRadius
        self.time = time
        self.lineWidth = isCompact ? 5.5 : 9.5
        self.pulseOpacity = 0.24 + 0.08 * sin(time * 1.8)

        let rawFractions = [cpuFraction, memoryFraction, diskFraction]
        self.rings = zip(Self.radiusRatios, zip(rawFractions, Self.ringHexes)).map { ratio, pair in
            let clamped = pair.0.map { min(max($0, 0), 1) } ?? 0
            return RingSpec(
                radius: baseRadius * ratio,
                fraction: clamped,
                color: Palette.hex(pair.1),
                nsColor: Palette.nsColor(hex: pair.1)
            )
        }
    }

    /// Clockwise circle path starting at 12 o'clock (`-π/2` in top-down coordinates).
    static func circlePath(center: CGPoint, radius: CGFloat) -> Path {
        var path = Path()
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(-90),
            endAngle: .degrees(270),
            clockwise: false
        )
        return path
    }
}
