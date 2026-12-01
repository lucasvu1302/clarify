import AppKit
import QuartzCore
import SwiftUI

/// Core Animation 3-ring concentric hardware gauge (`CPU`, `Memory`, `Startup Disk`) for `LiveMonitorScreen`.
/// Updates `CAShapeLayer` ring tracks and measured `strokeEnd` arcs directly on the render server, running its 30 Hz
/// ambient reticle pulse only while its screen is active and its window is visible on screen.
struct MacStatusWaveLayerView<SnapshotView: View>: NSViewRepresentable {
    let diameter: CGFloat
    let isCompact: Bool
    let cpuFraction: CGFloat?
    let memoryFraction: CGFloat?
    let diskFraction: CGFloat?
    let isActive: Bool
    let snapshot: (Double) -> SnapshotView

    func makeNSView(context: Context) -> MacStatusWaveNSView {
        MacStatusWaveNSView()
    }

    func updateNSView(_ nsView: MacStatusWaveNSView, context: Context) {
        let snapshot = snapshot
        nsView.update(
            style: MacStatusWaveNSView.Style(
                diameter: diameter,
                isCompact: isCompact,
                cpuFraction: cpuFraction,
                memoryFraction: memoryFraction,
                diskFraction: diskFraction
            ),
            isActive: isActive,
            picture: { time, size, scale in
                let renderer = ImageRenderer(content: snapshot(time).frame(width: size.width, height: size.height))
                renderer.scale = scale
                return renderer.cgImage
            }
        )
    }

    static func dismantleNSView(_ nsView: MacStatusWaveNSView, coordinator: ()) {
        nsView.stop()
    }
}

final class MacStatusWaveNSView: NSView {
    func setShowcaseTime(_ time: Double) {
        link?.invalidate()
        link = nil
        refreshGeometry(at: time)
        ringLayer.setNeedsDisplay()
    }
    struct Style: Equatable {
        let diameter: CGFloat
        let isCompact: Bool
        let cpuFraction: CGFloat?
        let memoryFraction: CGFloat?
        let diskFraction: CGFloat?
    }

    static var windowCanBeSeen: (NSWindow) -> Bool = { window in
        window.occlusionState.contains(.visible)
    }

    static let minimumInterval = 1.0 / 30.0

    let ringLayer = MacStatusWaveLayer()
    let pulseHaloLayer = CAShapeLayer()
    private(set) var trackLayers: [CAShapeLayer] = []
    private(set) var arcLayers: [CAShapeLayer] = []

    private var style: Style?
    private var isActive = false
    private var link: CADisplayLink?
    private var lastFrame: CFTimeInterval = -.infinity
    private var occlusionObserver: NSObjectProtocol?
    private var reduceMotionObserver: NSObjectProtocol?

    var isMoving: Bool {
        link != nil
    }

    var arcStrokeEnds: [CGFloat] {
        arcLayers.map(\.strokeEnd)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private static let disabledActions: [String: CAAction] = [
        "contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "path": NSNull(),
        "strokeColor": NSNull(), "strokeEnd": NSNull(), "lineWidth": NSNull(), "opacity": NSNull(),
    ]

    private func setUp() {
        wantsLayer = true
        layer?.masksToBounds = false

        ringLayer.masksToBounds = false
        ringLayer.isGeometryFlipped = true
        ringLayer.actions = Self.disabledActions

        pulseHaloLayer.fillColor = nil
        pulseHaloLayer.actions = Self.disabledActions
        ringLayer.addSublayer(pulseHaloLayer)

        for _ in 0..<3 {
            let track = CAShapeLayer()
            track.fillColor = nil
            track.strokeColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.11)
            track.actions = Self.disabledActions
            ringLayer.addSublayer(track)
            trackLayers.append(track)

            let arc = CAShapeLayer()
            arc.fillColor = nil
            arc.lineCap = .round
            arc.strokeStart = 0
            arc.strokeEnd = 0
            arc.actions = Self.disabledActions
            ringLayer.addSublayer(arc)
            arcLayers.append(arc)
        }

        layer?.addSublayer(ringLayer)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func update(style: Style, isActive: Bool, picture: @escaping @MainActor (Double, CGSize, CGFloat) -> CGImage?) {
        self.style = style
        self.isActive = isActive
        ringLayer.picture = picture
        refresh()
    }

    func stop() {
        link?.invalidate()
        link = nil
        stopObservingOcclusion()
    }

    override func layout() {
        super.layout()
        refreshGeometry(at: ringLayer.time == 0 ? Date.timeIntervalSinceReferenceDate : ringLayer.time)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopObservingOcclusion()
        if let window {
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                }
            }
            // The pulse stops and starts with Reduce motion while the screen shows (DS4).
            reduceMotionObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: LayerMotion.reduceMotionChanged, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                }
            }
        }
        refresh()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refresh()
    }

    private func stopObservingOcclusion() {
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
        occlusionObserver = nil
        if let reduceMotionObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(reduceMotionObserver)
        }
        reduceMotionObserver = nil
    }

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private func refresh() {
        refreshGeometry(at: Date.timeIntervalSinceReferenceDate)
        animate()
    }

    private func refreshGeometry(at time: Double) {
        guard let style else { return }
        geometryRefreshCount += 1
        let scale = backingScale
        let canvasBounds =
            bounds.isEmpty
            ? CGRect(x: 0, y: 0, width: style.diameter * 1.35, height: style.diameter * 1.35)
            : bounds
        let center = CGPoint(x: canvasBounds.midX, y: canvasBounds.midY)
        let spec = MacStatusWaveStrands(
            center: center,
            baseRadius: style.diameter * 0.5,
            time: time,
            isCompact: style.isCompact,
            cpuFraction: style.cpuFraction,
            memoryFraction: style.memoryFraction,
            diskFraction: style.diskFraction
        )

        ringLayer.time = time
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ringLayer.frame = canvasBounds
        ringLayer.contentsScale = scale

        let outerHaloPath = MacStatusWaveStrands.circlePath(center: center, radius: style.diameter * 0.48).cgPath
        pulseHaloLayer.frame = canvasBounds
        pulseHaloLayer.path = outerHaloPath
        pulseHaloLayer.lineWidth = style.isCompact ? 1.2 : 1.8
        pulseHaloLayer.strokeColor = Palette.nsColor(hex: 0x2DD4BF).withAlphaComponent(spec.pulseOpacity).cgColor

        for (idx, ring) in spec.rings.enumerated() where idx < arcLayers.count {
            let cgCircle = MacStatusWaveStrands.circlePath(center: center, radius: ring.radius).cgPath
            trackLayers[idx].frame = canvasBounds
            trackLayers[idx].path = cgCircle
            trackLayers[idx].lineWidth = spec.lineWidth

            arcLayers[idx].frame = canvasBounds
            arcLayers[idx].path = cgCircle
            arcLayers[idx].lineWidth = spec.lineWidth
            arcLayers[idx].strokeColor = ring.nsColor.cgColor
            arcLayers[idx].strokeEnd = ring.fraction
        }
        CATransaction.commit()
    }

    func takesFrame(at timestamp: CFTimeInterval) -> Bool {
        guard timestamp - lastFrame >= Self.minimumInterval - 0.002 else { return false }
        lastFrame = timestamp
        return true
    }

    private func animate() {
        let visible = window.map(Self.windowCanBeSeen) ?? false
        if isActive && visible && !LayerMotion.reducesMotion {
            guard link == nil else { return }
            let link = displayLink(target: self, selector: #selector(step(_:)))
            link.preferredFrameRateRange = LayerMotion.frameRate
            link.add(to: .main, forMode: .common)
            self.link = link
        } else {
            link?.invalidate()
            link = nil
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        guard takesFrame(at: link.targetTimestamp) else { return }
        advance(to: Date.timeIntervalSinceReferenceDate + (link.targetTimestamp - CACurrentMediaTime()))
    }

    /// How many times the rings' geometry was laid out again.
    private(set) var geometryRefreshCount = 0

    /// A frame at `time`: only the halo's pulse moves; the rings' geometry is laid out again only when the layout,
    /// the style or the backing scale changes (SH10).
    func advance(to time: Double) {
        guard let style else { return }
        let spec = MacStatusWaveStrands(
            center: .zero,
            baseRadius: style.diameter * 0.5,
            time: time,
            isCompact: style.isCompact,
            cpuFraction: style.cpuFraction,
            memoryFraction: style.memoryFraction,
            diskFraction: style.diskFraction
        )
        ringLayer.time = time
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pulseHaloLayer.strokeColor = Palette.nsColor(hex: 0x2DD4BF).withAlphaComponent(spec.pulseOpacity).cgColor
        CATransaction.commit()
    }
}

nonisolated final class MacStatusWaveLayer: CALayer {
    var picture: (@MainActor (Double, CGSize, CGFloat) -> CGImage?)?
    var time: Double = 0

    override func render(in context: CGContext) {
        guard Thread.isMainThread, let picture else { return }
        let scale = hypot(context.ctm.a, context.ctm.b)
        let size = bounds.size
        let time = time
        guard let image = MainActor.assumeIsolated({ picture(time, size, scale) }) else { return }
        context.saveGState()
        if contentsAreFlipped() {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        context.restoreGState()
    }
}
