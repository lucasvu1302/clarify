import AppKit
import SwiftUI

/// One blurred lobe of the Scan button's aurora: its SwiftUI shape, the size and offset it was laid out with, and
/// its blur.
struct AuroraLobe<Shape: View> {
    let shape: Shape
    let size: CGSize
    let offset: CGSize
    let blur: CGFloat
}

/// The Scan button's aurora glow: two blurred lobes that turn against each other and breathe. Each lobe is drawn
/// once into an image from its SwiftUI shape, and Core Animation turns and scales the images in the render server,
/// so the glow costs the main thread nothing per frame. The lobes are drawn again only when `look` changes.
struct AuroraGlowLayerView<Shape1: View, Shape2: View>: NSViewRepresentable {
    /// Names what the lobes look like (their colors); a new value draws them again.
    let look: String
    let lobe1: AuroraLobe<Shape1>
    let lobe2: AuroraLobe<Shape2>
    /// Radians a second, turning as SwiftUI does: the first lobe at `spinSpeed`, the second the other way at
    /// `spinSpeed · lobe2SpeedRatio`, starting `lobe2Phase` radians in.
    let spinSpeed: Double
    let lobe2SpeedRatio: Double
    let lobe2Phase: Double
    /// The glow scales by `1 + breatheAmplitude · sin(breatheSpeed · t)`.
    let breatheSpeed: Double
    let breatheAmplitude: Double
    /// False while the glow's screen is hidden: nothing moves.
    let isActive: Bool

    func makeNSView(context: Context) -> AuroraGlowNSView {
        AuroraGlowNSView()
    }

    func updateNSView(_ nsView: AuroraGlowNSView, context: Context) {
        let lobe1 = lobe1
        let lobe2 = lobe2
        nsView.update(
            look: look,
            lobes: [AuroraGlowNSView.LobeGeometry(lobe1), AuroraGlowNSView.LobeGeometry(lobe2)],
            render: { scale in [Self.image(of: lobe1, scale: scale), Self.image(of: lobe2, scale: scale)] },
            motion: AuroraGlowNSView.Motion(
                spinSpeed: spinSpeed, lobe2SpeedRatio: lobe2SpeedRatio, lobe2Phase: lobe2Phase,
                breatheSpeed: breatheSpeed, breatheAmplitude: breatheAmplitude),
            isActive: isActive)
    }

    static func dismantleNSView(_ nsView: AuroraGlowNSView, coordinator: ()) {
        nsView.stop()
    }

    /// The lobe blurred into an image, with room around it for the blur, which `ImageRenderer` would cut at the
    /// shape's frame.
    private static func image<S: View>(of lobe: AuroraLobe<S>, scale: CGFloat) -> CGImage? {
        let margin = AuroraGlowNSView.margin(forBlur: lobe.blur)
        let renderer = ImageRenderer(
            content: lobe.shape
                .frame(width: lobe.size.width, height: lobe.size.height)
                .blur(radius: lobe.blur)
                .frame(width: lobe.size.width + 2 * margin, height: lobe.size.height + 2 * margin))
        renderer.scale = scale
        return renderer.cgImage
    }
}

/// The layers behind `AuroraGlowLayerView`: a breathing layer holding one turning layer per lobe image.
final class AuroraGlowNSView: NSView {
    func setShowcaseTime(_ time: Double) {
        removeMotion()
        runningMotion = nil
        guard let m = motion else { return }
        let angle0 = -CGFloat(time * m.spinSpeed)
        let angle1 = CGFloat(time * m.spinSpeed * m.lobe2SpeedRatio - m.lobe2Phase)
        let breathe = CGFloat(1.0 + m.breatheAmplitude * sin(time * m.breatheSpeed))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if lobeLayers.count >= 2 {
            lobeLayers[0].setAffineTransform(CGAffineTransform(rotationAngle: angle0))
            lobeLayers[1].setAffineTransform(CGAffineTransform(rotationAngle: angle1))
        }
        breatheLayer.setAffineTransform(CGAffineTransform(scaleX: breathe, y: breathe))
        CATransaction.commit()
    }
    struct LobeGeometry: Equatable {
        let size: CGSize
        let offset: CGSize
        let blur: CGFloat

        init<S: View>(_ lobe: AuroraLobe<S>) {
            size = lobe.size
            offset = lobe.offset
            blur = lobe.blur
        }
    }

    struct Motion: Equatable {
        let spinSpeed: Double
        let lobe2SpeedRatio: Double
        let lobe2Phase: Double
        let breatheSpeed: Double
        let breatheAmplitude: Double
    }

    /// Room around a lobe for its blur to fade out.
    static func margin(forBlur blur: CGFloat) -> CGFloat {
        (blur * 3).rounded(.up)
    }

    let breatheLayer = CALayer()
    let lobeLayers = [CALayer(), CALayer()]
    private var look = ""
    private var lobes: [LobeGeometry] = []
    private var render: ((CGFloat) -> [CGImage?])?
    private var renderedScale: CGFloat = 0
    /// The lobes drawn for the last two looks, at their scale. The look changes as the pointer comes and goes over
    /// the button, and drawing the two blurred lobes again each time took the main thread a few milliseconds.
    private var drawnLooks: [(look: String, lobes: [LobeGeometry], scale: CGFloat, images: [CGImage?])] = []
    private var motion: Motion?
    private var isActive = false
    /// The motion the layers run now; nil while still.
    private var runningMotion: Motion?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        wantsLayer = true
        layer?.masksToBounds = false
        let still: [String: CAAction] = [
            "contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "transform": NSNull(),
        ]
        breatheLayer.actions = still
        breatheLayer.masksToBounds = false
        for lobe in lobeLayers {
            lobe.actions = still
            lobe.contentsGravity = .resize
            breatheLayer.addSublayer(lobe)
        }
        layer?.addSublayer(breatheLayer)
    }

    /// The glow never takes a click; the button above it does.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func update(
        look: String, lobes: [LobeGeometry], render: @escaping (CGFloat) -> [CGImage?], motion: Motion,
        isActive: Bool
    ) {
        if look != self.look || lobes != self.lobes {
            renderedScale = 0
        }
        self.look = look
        self.lobes = lobes
        self.render = render
        self.motion = motion
        self.isActive = isActive
        refresh()
    }

    func stop() {
        removeMotion()
        runningMotion = nil
    }

    override func layout() {
        super.layout()
        place()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let reduceMotionObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(reduceMotionObserver)
            self.reduceMotionObserver = nil
        }
        if window != nil {
            reduceMotionObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: LayerMotion.reduceMotionChanged, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.animate()
                }
            }
        }
        refresh()
    }

    private var reduceMotionObserver: NSObjectProtocol?

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refresh()
    }

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private func refresh() {
        let scale = backingScale
        if scale != renderedScale, let render {
            renderedScale = scale
            let images: [CGImage?]
            if let index = drawnLooks.firstIndex(where: { $0.look == look && $0.lobes == lobes && $0.scale == scale }) {
                images = drawnLooks.remove(at: index).images
            } else {
                images = render(scale)
            }
            drawnLooks.append((look, lobes, scale, images))
            if drawnLooks.count > 2 {
                drawnLooks.removeFirst()
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (lobe, image) in zip(lobeLayers, images) {
                lobe.contents = image
                lobe.contentsScale = scale
            }
            CATransaction.commit()
        }
        place()
        animate()
    }

    private func place() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        breatheLayer.bounds = bounds
        breatheLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        for (lobe, geometry) in zip(lobeLayers, lobes) {
            let margin = Self.margin(forBlur: geometry.blur)
            lobe.bounds = CGRect(
                x: 0, y: 0, width: geometry.size.width + 2 * margin, height: geometry.size.height + 2 * margin)
            // A SwiftUI offset points down; this layer's y points up.
            lobe.position = CGPoint(x: bounds.midX + geometry.offset.width, y: bounds.midY - geometry.offset.height)
        }
        CATransaction.commit()
    }

    /// The turns and the breath, phase-aligned to the reference date as the `TimelineView` was. The lobes' angles
    /// change sign: see `LayerMotion.spin`.
    private func animate() {
        // With Reduce motion on, the lobes neither turn nor breathe (DS4).
        let wanted = isActive && window != nil && !LayerMotion.reducesMotion ? motion : nil
        guard wanted != runningMotion else { return }
        runningMotion = wanted
        removeMotion()
        guard let wanted else { return }
        let clock = Date.timeIntervalSinceReferenceDate
        lobeLayers[0].add(LayerMotion.spin(speed: -wanted.spinSpeed, phase: 0, clock: clock), forKey: "spin")
        lobeLayers[1].add(
            LayerMotion.spin(
                speed: wanted.spinSpeed * wanted.lobe2SpeedRatio, phase: -wanted.lobe2Phase, clock: clock),
            forKey: "spin")
        breatheLayer.add(
            LayerMotion.sine(
                "transform.scale", base: 1, amplitude: wanted.breatheAmplitude, speed: wanted.breatheSpeed,
                clock: clock),
            forKey: "breathe")
    }

    private func removeMotion() {
        breatheLayer.removeAllAnimations()
        for lobe in lobeLayers {
            lobe.removeAllAnimations()
        }
    }
}
