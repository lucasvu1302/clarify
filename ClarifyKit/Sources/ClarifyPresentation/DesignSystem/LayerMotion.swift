import AppKit
import QuartzCore

/// Continuous motions that Core Animation runs in the render server, so an animated view costs the main thread
/// nothing per frame. Each follows a function of the time, phase-aligned to `clock` (the time, in seconds, the
/// motion starts at), as the `TimelineView`s these replace computed theirs.
enum LayerMotion {
    /// Slow ambient motion moves smoothly at 30 frames a second, the rate the prototype's Scan glow redrew at. Left
    /// to the display's own rate (120 on a ProMotion screen), each motion has WindowServer draw the whole window
    /// again that often: on 2026-10-25 the background's turn alone cost it 38% of a core. The maximum stays at the
    /// display's rate, because an animation's maximum caps the whole window, scrolling included: on 2026-10-26 a
    /// maximum of 30 held scrolling in Quick Tools to 30 frames a second.
    static let frameRate = CAFrameRateRange(minimum: 15, maximum: 120, preferred: 30)

    /// The `keyPath` follows `base + amplitude · sin(speed · t)`, sampled `samples` times a period.
    static func sine(
        _ keyPath: String, base: Double, amplitude: Double, speed: Double, clock: Double, samples: Int = 48
    ) -> CAKeyframeAnimation {
        let period = 2 * Double.pi / abs(speed)
        let direction: Double = speed < 0 ? -1 : 1
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = (0...samples).map { index in
            base + amplitude * sin(direction * 2 * Double.pi * Double(index) / Double(samples))
        }
        animation.keyTimes = (0...samples).map { index in NSNumber(value: Double(index) / Double(samples)) }
        animation.calculationMode = .linear
        return repeating(animation, period: period, offset: clock)
    }

    /// The layer turns `speed · t + phase` radians: a full turn every `2π / |speed|` seconds. A positive angle turns
    /// a layer counter-clockwise on screen, and a SwiftUI rotation clockwise, so a SwiftUI turn passes both negated.
    static func spin(speed: Double, phase: Double, clock: Double) -> CABasicAnimation {
        let period = 2 * Double.pi / abs(speed)
        let direction: Double = speed < 0 ? -1 : 1
        let animation = CABasicAnimation(keyPath: "transform.rotation.z")
        animation.fromValue = 0
        animation.toValue = direction * 2 * Double.pi
        // The angle at `clock + e` is direction · |speed| · (offset + e); this offset makes it speed · (clock + e) +
        // phase, a whole number of turns apart.
        return repeating(animation, period: period, offset: clock + direction * phase / abs(speed))
    }

    /// Repeats `animation` forever, one period long, starting `offset` seconds into its period.
    private static func repeating<A: CAPropertyAnimation>(_ animation: A, period: Double, offset: Double) -> A {
        animation.duration = period
        animation.repeatCount = .infinity
        animation.timeOffset = offset - period * (offset / period).rounded(.down)
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = frameRate
        return animation
    }
}

extension LayerMotion {
    /// Whether macOS asks for reduced motion (Accessibility › Display › Reduce motion): the views then run no
    /// repeating animation and follow no pointer, each showing its resting pose (DS4). Tests set
    /// `reduceMotionOverride`.
    @MainActor static var reducesMotion: Bool {
        reduceMotionOverride ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    @MainActor static var reduceMotionOverride: Bool?

    /// Posted on NSWorkspace's center when the display's accessibility options, Reduce motion among them, change.
    static let reduceMotionChanged = NSWorkspace.accessibilityDisplayOptionsDidChangeNotification
}
