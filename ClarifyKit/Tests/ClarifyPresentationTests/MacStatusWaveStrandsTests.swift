import SwiftUI
import Testing

@testable import ClarifyPresentation

/// Pins the pure 3-ring concentric geometry (`CPU`, `Memory`, `Startup Disk`) of `MacStatusWaveStrands`.
@Suite("Concentric arc ring geometry")
@MainActor
struct MacStatusWaveStrandsTests {
    @Test(arguments: [(CGFloat(248), false), (CGFloat(116), true)])
    func threeConcentricRingsClampMeasuredFractionsAndStayZeroWhenNil(diameter: CGFloat, isCompact: Bool) {
        let center = CGPoint(x: diameter * 0.675, y: diameter * 0.675)

        let unmeasured = MacStatusWaveStrands(
            center: center,
            baseRadius: diameter * 0.5,
            time: 0,
            isCompact: isCompact
        )
        #expect(unmeasured.rings.count == 3)
        #expect(unmeasured.rings.map(\.fraction) == [0, 0, 0])

        let measured = MacStatusWaveStrands(
            center: center,
            baseRadius: diameter * 0.5,
            time: 12.5,
            isCompact: isCompact,
            cpuFraction: 1.4,
            memoryFraction: 0.64,
            diskFraction: -0.2
        )
        #expect(measured.rings.count == 3)
        #expect(measured.rings[0].fraction == 1.0)
        #expect(abs(measured.rings[1].fraction - 0.64) < 1e-6)
        #expect(measured.rings[2].fraction == 0.0)
        #expect(measured.rings[0].radius > measured.rings[1].radius)
        #expect(measured.rings[1].radius > measured.rings[2].radius)
        #expect(measured.lineWidth == (isCompact ? 5.5 : 9.5))
    }
}
