import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

@MainActor
final class Hero3DTurntableNSView: NSView {
    var showcaseBobOffsetY: CGFloat {
        (bobLayer.value(forKeyPath: "transform.translation.y") as? CGFloat) ?? 0
    }

    func setShowcaseTime(_ time: Double, tilt: CGPoint) {
        stopPlayback()
        for sub in [haloBobLayer, haloLayer, bobLayer, pulseLayer] {
            sub.removeAllAnimations()
        }
        let bobY = CGFloat(5.0 * sin(1.8 * time))
        let haloBobY = CGFloat(2.0 * sin(1.8 * time))
        let pulseSpeed = isAnimatingMode ? 4.0 : 1.6
        let pulseDepth = isAnimatingMode ? 0.045 : 0.018
        let pulseScale = CGFloat(1.0 + pulseDepth * sin(pulseSpeed * time))

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bobLayer.transform = CATransform3DMakeTranslation(0, bobY, 0)
        haloBobLayer.transform = CATransform3DMakeTranslation(0, haloBobY, 0)
        pulseLayer.transform = CATransform3DMakeScale(pulseScale, pulseScale, 1)
        haloLayer.transform = CATransform3DMakeScale(pulseScale, pulseScale, 1)
        CATransaction.commit()

        currentX = min(max(tilt.x, -1.0), 1.0)
        currentY = min(max(tilt.y, -1.0), 1.0)
        appliedTilt = nil
        applyTilt()
    }
    // The bob and the pulse run as Core Animation animations on wrapper layers, in the render server, so the view
    // costs the main thread nothing per frame; the timer below only follows the pointer.
    private let haloBobLayer = CALayer()
    private let haloLayer = CALayer()
    private let bobLayer = CALayer()
    private let pulseLayer = CALayer()
    let tiltContainerLayer = CALayer()
    private let rimBevelLayer = CALayer()
    private let trayDishLayer = CALayer()
    private let centerpieceLayer = CALayer()

    private var currentAssetKey: String = ""
    private var isAnimatingMode: Bool = false
    private var isActiveScreen: Bool = true
    private var reduceMotionObserver: NSObjectProtocol?
    private var motionKey: String = ""
    private(set) var currentX: CGFloat = 0
    private(set) var currentY: CGFloat = 0
    private var appliedTilt: CGPoint?
    private var displayTimer: Timer?
    /// The tilt has reached the pointer, and the timer sleeps until the pointer, or the window under it, moves.
    private(set) var isSettled = false
    /// The window stopped being seen while this screen showed. The timer used to run on unseen and bring the tilt
    /// to the pointer, so on the way back the tilt goes there at once.
    private var wasUnseen = false
    private var windowObservers: [NSObjectProtocol] = []
    private var pointerMonitors: [Any] = []
    private var pointerTrackingArea: NSTrackingArea?
    private weak var pointerTrackedView: NSView?

    /// Whether `window` can be seen on screen now. The tests, whose windows are never on screen, stand in for it.
    static var windowCanBeSeen: (NSWindow) -> Bool = { window in
        window.occlusionState.contains(.visible)
    }

    /// Where the pointer is on screen. The tests stand in for it.
    static var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }

    /// Whether the timer follows the pointer now.
    var isFollowingPointer: Bool { displayTimer != nil }

    /// Whether the event monitors and the tracking area that wake the settled timer are installed.
    var isWatchingPointer: Bool { !pointerMonitors.isEmpty || pointerTrackingArea != nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    private var allLayers: [CALayer] {
        [
            haloBobLayer, haloLayer, bobLayer, pulseLayer, tiltContainerLayer, rimBevelLayer, trayDishLayer,
            centerpieceLayer,
        ]
    }

    private func setupLayers() {
        wantsLayer = true
        layer?.masksToBounds = false
        let noActions: [String: CAAction] = [
            "contents": NSNull(),
            "bounds": NSNull(),
            "position": NSNull(),
            "frame": NSNull(),
            "transform": NSNull(),
            "sublayerTransform": NSNull(),
        ]
        for sub in allLayers {
            sub.contentsGravity = .resizeAspect
            sub.magnificationFilter = .trilinear
            sub.minificationFilter = .trilinear
            sub.masksToBounds = false
            sub.actions = noActions
        }
        haloBobLayer.addSublayer(haloLayer)
        layer?.addSublayer(haloBobLayer)
        tiltContainerLayer.addSublayer(rimBevelLayer)
        tiltContainerLayer.addSublayer(trayDishLayer)
        tiltContainerLayer.addSublayer(centerpieceLayer)
        pulseLayer.addSublayer(tiltContainerLayer)
        bobLayer.addSublayer(pulseLayer)
        layer?.addSublayer(bobLayer)
    }

    override func layout() {
        super.layout()
        let b = bounds.isEmpty ? NSRect(x: 0, y: 0, width: 280, height: 280) : bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sub in allLayers {
            sub.bounds = b
            sub.position = CGPoint(x: b.midX, y: b.midY)
        }
        CATransaction.commit()
        appliedTilt = nil
        applyTilt()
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
                    self?.syncPlayback()
                }
            }
        }
        observeWindow()
        if let win = window {
            win.acceptsMouseMovedEvents = true
        }
        syncPlayback()
    }

    /// Follows what can change the tilt without the pointer moving: the window being seen or not, and the window
    /// moving, resizing or changing screens under a still pointer.
    private func observeWindow() {
        for observer in windowObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        windowObservers = []
        stopWatchingPointer()
        guard let window else { return }
        let center = NotificationCenter.default
        windowObservers.append(
            center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.syncPlayback() }
            })
        for name in [
            NSWindow.didMoveNotification, NSWindow.didResizeNotification, NSWindow.didChangeScreenNotification,
        ] {
            windowObservers.append(
                center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.wake() }
                })
        }
    }

    func configure(
        symbol: String,
        assetKey: String? = nil,
        assets: HeroBakedLayerSet,
        isAnimating: Bool,
        isScreenActive: Bool
    ) {
        isAnimatingMode = isAnimating
        isActiveScreen = isScreenActive
        let resolvedKey = assetKey ?? symbol
        if resolvedKey != currentAssetKey {
            currentAssetKey = resolvedKey
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            haloLayer.contents = assets.halo
            rimBevelLayer.contents = assets.rimBevel
            trayDishLayer.contents = assets.trayDish
            centerpieceLayer.contents = assets.centerpiece
            CATransaction.commit()
        }
        syncPlayback()
    }

    private func syncPlayback() {
        // With Reduce motion on, the hero neither bobs nor pulses nor follows the pointer (DS4).
        let running = isActiveScreen && window != nil && !LayerMotion.reducesMotion
        let key = running ? (isAnimatingMode ? "scanning" : "idle") : "stopped"
        if key != motionKey {
            motionKey = key
            restartMotion(running: running)
        }
        guard running, let window else {
            wasUnseen = false
            stopPlayback()
            return
        }
        // The bob and the pulse keep running unseen, so their phase never restarts; only the timer stops.
        guard Self.windowCanBeSeen(window) else {
            wasUnseen = true
            stopPlayback()
            return
        }
        if wasUnseen {
            wasUnseen = false
            jumpToPointer()
        }
        if !isSettled {
            startPlayback()
        }
    }

    /// The bob (5 · sin(1.8 t), 2 for the halo) and the pulse (faster and deeper while scanning), phase-aligned to
    /// `CACurrentMediaTime()`, the clock the timer computed them from.
    private func restartMotion(running: Bool) {
        for sub in [haloBobLayer, haloLayer, bobLayer, pulseLayer] {
            sub.removeAllAnimations()
        }
        guard running else { return }
        let clock = CACurrentMediaTime()
        let pulseSpeed = isAnimatingMode ? 4.0 : 1.6
        let pulseDepth = isAnimatingMode ? 0.045 : 0.018
        bobLayer.add(
            LayerMotion.sine("transform.translation.y", base: 0, amplitude: 5.0, speed: 1.8, clock: clock),
            forKey: "bob"
        )
        pulseLayer.add(
            LayerMotion.sine("transform.scale", base: 1, amplitude: pulseDepth, speed: pulseSpeed, clock: clock),
            forKey: "pulse"
        )
        haloBobLayer.add(
            LayerMotion.sine("transform.translation.y", base: 0, amplitude: 2.0, speed: 1.8, clock: clock),
            forKey: "bob"
        )
        haloLayer.add(
            LayerMotion.sine("transform.scale", base: 1, amplitude: pulseDepth, speed: pulseSpeed, clock: clock),
            forKey: "pulse"
        )
    }

    private func startPlayback() {
        watchPointer()
        guard displayTimer == nil else { return }
        isSettled = false
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        displayTimer = timer
    }

    func stopPlayback() {
        displayTimer?.invalidate()
        displayTimer = nil
        isSettled = false
        stopWatchingPointer()
    }

    /// The tilt reached the pointer: the timer stops, and what watches the pointer stays to wake it.
    private func settle() {
        displayTimer?.invalidate()
        displayTimer = nil
        isSettled = true
    }

    /// Starts the settled timer again, as the pointer or the window under it moves.
    private func wake() {
        guard isSettled else { return }
        startPlayback()
    }

    /// Watches the pointer move over the window's content and leave or enter it (a tracking area, whose events come
    /// here), and move over Clarify's other windows and other apps' (event monitors).
    private func watchPointer() {
        if pointerTrackingArea == nil, let contentView = window?.contentView {
            let area = NSTrackingArea(
                rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                owner: self, userInfo: nil)
            contentView.addTrackingArea(area)
            pointerTrackingArea = area
            pointerTrackedView = contentView
        }
        guard pointerMonitors.isEmpty else { return }
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: moves,
            handler: { [weak self] event in
                self?.wake()
                return event
            })
        {
            pointerMonitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: moves,
            handler: { [weak self] _ in
                Task { @MainActor in self?.wake() }
            })
        {
            pointerMonitors.append(global)
        }
    }

    private func stopWatchingPointer() {
        if let area = pointerTrackingArea {
            pointerTrackedView?.removeTrackingArea(area)
        }
        pointerTrackingArea = nil
        pointerTrackedView = nil
        for monitor in pointerMonitors {
            NSEvent.removeMonitor(monitor)
        }
        pointerMonitors = []
    }

    override func mouseMoved(with event: NSEvent) {
        wake()
    }

    override func mouseEntered(with event: NSEvent) {
        wake()
    }

    override func mouseExited(with event: NSEvent) {
        wake()
    }

    /// Follows the pointer. The layers change only while the tilt moves; once it has reached the pointer, the timer
    /// sleeps until the pointer or the window moves.
    func tick() {
        guard isActiveScreen, !LayerMotion.reducesMotion, let target = pointerTarget() else { return }
        let dx = target.x - currentX
        let dy = target.y - currentY
        currentX += min(max(dx * 0.22, -0.075), 0.075)
        currentY += min(max(dy * 0.22, -0.075), 0.075)
        if abs(target.x - currentX) < 0.0005 { currentX = target.x }
        if abs(target.y - currentY) < 0.0005 { currentY = target.y }
        applyTilt()
        if currentX == target.x && currentY == target.y {
            settle()
        }
    }

    /// Where the content beside the shell's sidebar starts, from the window's left edge: the shell's sidebar width
    /// as it is now (`EnvironmentValues.shellSidebarWidth`).
    var sidebarWidth: CGFloat = 252.0

    /// Where the tilt goes for the pointer: toward it over the content beside the sidebar, back to rest elsewhere.
    private func pointerTarget() -> CGPoint? {
        guard let win = window, let contentView = win.contentView else { return nil }
        let winPt = win.convertPoint(fromScreen: Self.pointerLocation())
        let cBounds = contentView.bounds
        let sidebarWidth = self.sidebarWidth
        if winPt.x >= sidebarWidth,
            winPt.x <= cBounds.maxX,
            winPt.y >= cBounds.minY,
            winPt.y <= cBounds.maxY,
            cBounds.width > sidebarWidth + 20,
            cBounds.height > 20
        {
            let rx = ((winPt.x - sidebarWidth) / (cBounds.width - sidebarWidth)) * 2.0 - 1.0
            let ry = (winPt.y / cBounds.height) * 2.0 - 1.0
            return CGPoint(x: min(max(rx * 1.25, -1.0), 1.0), y: min(max(ry * 1.25, -1.0), 1.0))
        }
        return .zero
    }

    /// Puts the tilt where the pointer is at once.
    private func jumpToPointer() {
        guard let target = pointerTarget() else { return }
        currentX = target.x
        currentY = target.y
        applyTilt()
    }

    /// Places the layers for the pointer's tilt. The bob and the pulse come from the wrapper layers' animations.
    private func applyTilt() {
        let tilt = CGPoint(x: currentX, y: currentY)
        guard tilt != appliedTilt else { return }
        appliedTilt = tilt
        let b = bounds.isEmpty ? NSRect(x: 0, y: 0, width: 280, height: 280) : bounds
        let cx = b.midX
        let cy = b.midY

        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, currentX * 4.5, currentY * 3.0, 0)
        transform = CATransform3DScale(transform, 1.0 - abs(currentX) * 0.045, 1.0 - abs(currentY) * 0.045, 1.0)
        transform = CATransform3DRotate(transform, -currentX * 0.085, 0, 0, 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        haloLayer.position = CGPoint(x: cx - currentX * 5.5, y: cy)
        tiltContainerLayer.transform = transform
        rimBevelLayer.position = CGPoint(x: cx - currentX * 5.5, y: cy - currentY * 3.5)
        trayDishLayer.position = CGPoint(x: cx, y: cy)
        centerpieceLayer.position = CGPoint(x: cx + currentX * 10.5, y: cy + currentY * 7.5)
        CATransaction.commit()
    }
}
