import AppKit
import ClarifyDomain
import QuartzCore
import SwiftUI

/// High-performance CoreAnimation dynamic background renderer for Clarify
public struct LiveBackgroundView: NSViewRepresentable {
    public let theme: ModuleTheme
    public var isPaused: Bool

    public init(theme: ModuleTheme, isPaused: Bool = false) {
        self.theme = theme
        self.isPaused = isPaused
    }

    public func makeNSView(context: Context) -> LiveBackgroundNSView {
        let view = LiveBackgroundNSView(frame: .zero)
        view.applyTheme(theme, animated: false)
        view.setPaused(isPaused)
        return view
    }

    public func updateNSView(_ nsView: LiveBackgroundNSView, context: Context) {
        nsView.applyTheme(theme, animated: true)
        nsView.setPaused(isPaused)
    }
}

public final class LiveBackgroundNSView: NSView {
    static var windowCanBeSeen: (NSWindow?) -> Bool = { $0?.occlusionState.contains(.visible) ?? false }

    var isLayersPaused: Bool {
        gradientLayers.allSatisfy { $0.speed == 0 }
    }

    private let containerLayer = CALayer()
    private var gradientLayers: [CAGradientLayer] = []
    private var currentTheme: ModuleTheme?
    private var explicitPaused: Bool = false
    private var occlusionObserver: NSObjectProtocol?
    private var reduceMotionObserver: NSObjectProtocol?

    // 16-stop radial falloff curve for smooth atmospheric glow
    private static let alphaMultipliers: [CGFloat] = [
        1.00, 0.99, 0.96, 0.92,
        0.85, 0.77, 0.67, 0.56,
        0.44, 0.33, 0.23, 0.15,
        0.08, 0.04, 0.01, 0.00,
    ]

    private struct LayerSpec {
        let anchorPoint: CGPoint
        let normalizedPos: CGPoint
        let normalizedSize: CGSize
        let startAngle: CGFloat
    }

    private static let layerSpecs: [LayerSpec] = [
        LayerSpec(
            anchorPoint: CGPoint(x: 1.0324, y: 0.5),
            normalizedPos: CGPoint(x: -0.1389, y: 0.5),
            normalizedSize: CGSize(width: 1.2, height: 2.1),
            startAngle: 0.2617993877991494
        ),
        LayerSpec(
            anchorPoint: CGPoint(x: 0.9933, y: 0.5),
            normalizedPos: CGPoint(x: 0.00664, y: 0.5),
            normalizedSize: CGSize(width: 1.0, height: 1.7),
            startAngle: -1.0471975511965976
        ),
        LayerSpec(
            anchorPoint: CGPoint(x: 0.8125, y: 0.5),
            normalizedPos: CGPoint(x: 0.0, y: 0.5),
            normalizedSize: CGSize(width: 1.6, height: 1.6),
            startAngle: 3.141592653589793
        ),
    ]

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonSetup()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonSetup()
    }

    isolated deinit {
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
    }

    private func commonSetup() {
        wantsLayer = true
        guard let rootLayer = self.layer else { return }
        rootLayer.masksToBounds = true

        containerLayer.frame = CGRect(x: 0, y: 0, width: 100.0, height: 100.0)
        containerLayer.position = .zero
        containerLayer.actions = [
            "bounds": NSNull(),
            "position": NSNull(),
            "transform": NSNull(),
            "frame": NSNull(),
        ]
        rootLayer.addSublayer(containerLayer)

        for spec in Self.layerSpecs {
            let grad = CAGradientLayer()
            grad.type = .radial
            grad.startPoint = CGPoint(x: 0.5, y: 0.5)
            grad.endPoint = CGPoint(x: 1.0, y: 1.0)
            grad.anchorPoint = spec.anchorPoint
            grad.position = .zero
            grad.setValue(spec.startAngle, forKeyPath: "transform.rotation.z")

            let posX = spec.normalizedPos.x * 100.0
            let posY = spec.normalizedPos.y * 100.0
            let w = spec.normalizedSize.width * 100.0
            let h = spec.normalizedSize.height * 100.0
            grad.frame = CGRect(
                x: posX - (w * 0.5),
                y: posY - (h * 0.5),
                width: w,
                height: h
            )
            grad.actions = [
                "bounds": NSNull(),
                "position": NSNull(),
            ]

            containerLayer.addSublayer(grad)
            gradientLayers.append(grad)
            startContinuousRotation(on: grad, startAngle: spec.startAngle)
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
            self.occlusionObserver = nil
        }
        if let win = window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncEffectivePause()
                }
            }
        }
        if let reduceMotionObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(reduceMotionObserver)
            self.reduceMotionObserver = nil
        }
        if window != nil {
            reduceMotionObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: LayerMotion.reduceMotionChanged, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.syncRotations()
                }
            }
        }
        syncRotations()
        syncEffectivePause()
    }

    /// Runs each lobe's turn, or rests it at its start angle while Reduce motion is on.
    private func syncRotations() {
        for (idx, grad) in gradientLayers.enumerated() where idx < Self.layerSpecs.count {
            if LayerMotion.reducesMotion || grad.animation(forKey: "rotationAnimation") == nil {
                startContinuousRotation(on: grad, startAngle: Self.layerSpecs[idx].startAngle)
            }
        }
    }

    public override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let w = max(bounds.width, 1.0)
        let h = max(bounds.height, 1.0)
        containerLayer.transform = CATransform3DMakeScale(w / 100.0, h / 100.0, 1.0)
        containerLayer.frame = self.bounds
        CATransaction.commit()
    }

    private func startContinuousRotation(on layer: CAGradientLayer, startAngle: CGFloat) {
        // With Reduce motion on, each lobe rests at its start angle (DS4).
        guard !LayerMotion.reducesMotion else {
            layer.removeAnimation(forKey: "rotationAnimation")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.transform = CATransform3DMakeRotation(startAngle, 0, 0, 1)
            CATransaction.commit()
            return
        }
        let anim = CABasicAnimation(keyPath: "transform.rotation.z")
        anim.fromValue = startAngle
        anim.toValue = startAngle + (.pi * 2.0)
        anim.duration = 20.0
        anim.repeatCount = .infinity
        anim.isRemovedOnCompletion = false
        anim.timingFunction = CAMediaTimingFunction(name: .linear)
        anim.preferredFrameRateRange = LayerMotion.frameRate
        layer.add(anim, forKey: "rotationAnimation")
    }

    private static func makeGradientColors(from hex: UInt32, baseAlpha: CGFloat = 1.0) -> [CGColor] {
        let rgb = Palette.components(hex: hex)
        return alphaMultipliers.map { mult in
            CGColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: baseAlpha * mult)
        }
    }

    public func applyTheme(_ theme: ModuleTheme, animated: Bool) {
        guard currentTheme != theme else { return }
        currentTheme = theme

        let bg = Palette.components(hex: theme.backgroundHex)
        let newBgColor = CGColor(srgbRed: bg.red, green: bg.green, blue: bg.blue, alpha: 1.0)
        let shouldAnimate = animated && !isLayersPaused

        if shouldAnimate {
            let bgAnim = CABasicAnimation(keyPath: "backgroundColor")
            bgAnim.fromValue = containerLayer.presentation()?.backgroundColor ?? containerLayer.backgroundColor
            bgAnim.toValue = newBgColor
            bgAnim.duration = 0.5
            bgAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            containerLayer.add(bgAnim, forKey: "bgColorTransition")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        containerLayer.backgroundColor = newBgColor
        CATransaction.commit()

        let layerHexes = theme.gradientLayerHexes
        for (idx, grad) in gradientLayers.enumerated() where idx < layerHexes.count {
            let newColors = Self.makeGradientColors(from: layerHexes[idx], baseAlpha: 1.0)
            if shouldAnimate {
                let colorAnim = CABasicAnimation(keyPath: "colors")
                colorAnim.fromValue = grad.presentation()?.colors ?? grad.colors
                colorAnim.toValue = newColors
                colorAnim.duration = 0.5
                colorAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                grad.add(colorAnim, forKey: "colorsTransition")
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            grad.colors = newColors
            CATransaction.commit()
        }
    }

    public func setPaused(_ paused: Bool) {
        explicitPaused = paused
        syncEffectivePause()
    }

    package var showcaseLayerAngles: [CGFloat] {
        gradientLayers.map { ($0.value(forKeyPath: "transform.rotation.z") as? CGFloat) ?? 0 }
    }

    package func setShowcaseTime(_ time: Double) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (idx, grad) in gradientLayers.enumerated() where idx < Self.layerSpecs.count {
            grad.removeAnimation(forKey: "rotationAnimation")
            let angle = Self.layerSpecs[idx].startAngle + CGFloat(time * .pi / 10.0)
            grad.setValue(angle, forKeyPath: "transform.rotation.z")
        }
        CATransaction.commit()
    }

    private func syncEffectivePause() {
        let shouldPause = explicitPaused || (window != nil && !Self.windowCanBeSeen(window))
        for grad in gradientLayers {
            if shouldPause && grad.speed > 0 {
                let pausedTime = grad.convertTime(CACurrentMediaTime(), from: nil)
                grad.speed = 0.0
                grad.timeOffset = pausedTime
            } else if !shouldPause && grad.speed == 0 {
                let pausedTime = grad.timeOffset
                grad.speed = 1.0
                grad.timeOffset = 0.0
                grad.beginTime = 0.0
                let timeSincePause = grad.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
                grad.beginTime = timeSincePause
            }
        }
    }
}
