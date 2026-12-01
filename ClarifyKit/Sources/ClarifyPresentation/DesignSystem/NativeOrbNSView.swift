import AppKit
import ClarifyDomain
import QuartzCore
import SwiftUI

// MARK: - In-Window Frosted `ActionCapsuleBar` AppKit View (Perimeter Progress Ring + `⌘⏎` Hint)

final class NativeOrbNSView: NSView {
    func setShowcaseDisplayedProgress(_ progress: CGFloat) {
        stopScanBeamTimer()
        displayedProgress = min(max(progress, 0.02), 1.0)
        needsDisplay = true
    }
    var mode: UbiquitousButton.Mode = .action(title: "Scan") {
        didSet {
            if case .scanning(let target) = mode {
                if case .scanning(let oldTarget) = oldValue {
                    if target < oldTarget - 0.25 {
                        displayedProgress = min(max(CGFloat(target), 0.02), 1.0)
                    }
                } else {
                    displayedProgress = min(max(CGFloat(target), 0.02), 1.0)
                }
            } else {
                displayedProgress = 0.0
            }
            syncScanBeamTimer()
            needsDisplay = true
        }
    }
    var theme: ModuleTheme = .checkup {
        didSet { needsDisplay = true }
    }
    var badgeText: String? = nil {
        didSet { needsDisplay = true }
    }
    var isEnabled: Bool = true {
        didSet { needsDisplay = true }
    }
    var onHoverChanged: ((Bool) -> Void)?
    var onAction: (() -> Void)?

    private var isHovered: Bool = false {
        didSet {
            if oldValue != isHovered {
                onHoverChanged?(isHovered)
                animateScale()
                needsDisplay = true
            }
        }
    }
    private var isPressed: Bool = false {
        didSet {
            if oldValue != isPressed {
                animateScale()
                needsDisplay = true
            }
        }
    }
    private var currentScale: CGFloat = 1.0
    private(set) var displayedProgress: CGFloat = 0.0
    private var isScanBeamArmed = false
    private var trackingAreaRef: NSTrackingArea?
    private var scanBeamTimer: Timer?

    private let capsuleWidth: CGFloat = 284.0
    private let capsuleHeight: CGFloat = 52.0

    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureLayer()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configureLayer()
    }

    private func configureLayer() {
        wantsLayer = true
        if let layer {
            Self.applyLayerStyle(to: layer)
        }
    }

    override func makeBackingLayer() -> CALayer {
        let layer = super.makeBackingLayer()
        Self.applyLayerStyle(to: layer)
        return layer
    }

    /// A clear layer whose soft shadow, shaped like the capsule, falls outside the view's bounds instead of being cut
    /// at them as a shadow drawn in `draw(_:)` would be.
    private static func applyLayerStyle(to layer: CALayer) {
        layer.backgroundColor = CGColor.clear
        layer.isOpaque = false
        layer.masksToBounds = false
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.42
        layer.shadowRadius = 7
        layer.shadowOffset = CGSize(width: 0, height: -4)
    }

    isolated deinit {
        scanBeamTimer?.invalidate()
    }

    func configure(from anchor: UbiquitousAnchorNSView) {
        mode = anchor.mode
        theme = anchor.theme
        badgeText = anchor.badgeText
        isEnabled = anchor.isEnabled
        onHoverChanged = anchor.onHoverChanged
        onAction = anchor.action
        needsDisplay = true
    }

    var isScanBeamRunning: Bool { isScanBeamArmed }
    var isScanBeamTicking: Bool { scanBeamTimer != nil }

    private func syncScanBeamTimer() {
        guard case .scanning(let rawTarget) = mode else {
            isScanBeamArmed = false
            stopScanBeamTimer()
            return
        }
        isScanBeamArmed = true
        if displayedProgress < min(max(CGFloat(rawTarget), 0.02), 1.0) {
            startScanBeamTimer()
        } else {
            stopScanBeamTimer()
        }
    }

    private func startScanBeamTimer() {
        guard scanBeamTimer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stepScanBeam()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        scanBeamTimer = timer
    }

    private func stopScanBeamTimer() {
        scanBeamTimer?.invalidate()
        scanBeamTimer = nil
    }

    func stepScanBeam() {
        if case .scanning(let rawTarget) = mode {
            let clampedTarget = min(max(CGFloat(rawTarget), 0.02), 1.0)
            if displayedProgress < clampedTarget {
                let diff = clampedTarget - displayedProgress
                let step = max(diff * 0.12, 0.0025)
                displayedProgress = min(clampedTarget, displayedProgress + step)
                needsDisplay = true
            }
            if displayedProgress >= clampedTarget {
                stopScanBeamTimer()
            }
        }
    }

    func pauseScanBeam() {
        isScanBeamArmed = false
        stopScanBeamTimer()
    }

    private var capsuleRect: NSRect {
        let w = min(max(bounds.width - 16, 180), capsuleWidth) * currentScale
        let h = min(max(bounds.height - 10, 44), capsuleHeight) * currentScale
        return NSRect(
            x: (bounds.width - w) * 0.5,
            y: (bounds.height - h) * 0.5,
            width: w,
            height: h
        )
    }

    /// The capsule's frame in the view.
    var capsuleBounds: NSRect { capsuleRect }

    /// The action pill's frame in the view, as `draw(_:)` lays it out.
    var actionPillBounds: NSRect {
        Self.pillRect(in: capsuleRect, title: titleAndHint.title, showsHint: titleAndHint.hint)
    }

    private var titleAndHint: (title: String, hint: Bool) {
        switch mode {
        case .action(let key, _): (key.translated, isEnabled)
        case .scanning: ("Stop".translated, false)
        case .completed(let key): (key.translated, isEnabled)
        }
    }

    private static let titleAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13.5, weight: .bold)
    ]
    private static let hintAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold)
    ]

    /// The action pill inside `rect`, sized for `title` and, when `showsHint`, the ⌘⏎ hint.
    static func pillRect(in rect: NSRect, title: String, showsHint: Bool) -> NSRect {
        let titleWidth = (title as NSString).size(withAttributes: titleAttributes).width
        let hintWidth = showsHint ? ("⌘⏎" as NSString).size(withAttributes: hintAttributes).width + 14 : 0
        let width = max(108, min(rect.width * 0.56, titleWidth + hintWidth + 32))
        let height = rect.height - 12
        return NSRect(x: rect.maxX - width - 6, y: rect.midY - height * 0.5, width: width, height: height)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    /// Whether `pt` falls on the action pill, give or take 4 points: the status readout beside it does nothing.
    private func isPointInPill(_ pt: NSPoint) -> Bool {
        actionPillBounds.insetBy(dx: -4, dy: -4).contains(pt)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview != nil ? convert(point, from: superview) : point
        return isPointInPill(local) ? self : nil
    }

    override func mouseMoved(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        isHovered = isPointInPill(local)
    }

    override func mouseEntered(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        isHovered = isPointInPill(local)
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let local = convert(event.locationInWindow, from: nil)
        if isPointInPill(local) {
            isPressed = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        let local = convert(event.locationInWindow, from: nil)
        if isEnabled && isPointInPill(local) {
            onAction?()
        }
    }

    private func animateScale() {
        currentScale = isPressed ? 0.97 : (isHovered ? 1.02 : 1.0)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }

        let rect = capsuleRect
        let radius = rect.height * 0.5
        let shellPath = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

        // 1. The frosted shell; its soft shadow is the layer's, shaped like it
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let layer {
            Self.applyLayerStyle(to: layer)
            layer.shadowPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        CATransaction.commit()
        NSColor(srgbRed: 0.05, green: 0.07, blue: 0.12, alpha: 0.86).setFill()
        shellPath.fill()

        // 2. Subtle top-glass sheen inside the frosted capsule shell
        ctx.saveGState()
        shellPath.addClip()
        if let sheen = NSGradient(
            starting: NSColor.white.withAlphaComponent(isHovered ? 0.16 : 0.10),
            ending: NSColor.white.withAlphaComponent(0.02)
        ) {
            sheen.draw(in: rect, angle: -90)
        }
        ctx.restoreGState()

        // 3. Crisp hairline rim around the capsule shell
        let borderRect = rect.insetBy(dx: 0.75, dy: 0.75)
        let borderPath = NSBezierPath(
            roundedRect: borderRect, xRadius: borderRect.height * 0.5, yRadius: borderRect.height * 0.5)
        borderPath.lineWidth = 1.2
        NSColor.white.withAlphaComponent(isHovered ? 0.34 : 0.22).setStroke()
        borderPath.stroke()

        let primaryNS = NSColor(theme.primaryAccent).usingColorSpace(.sRGB) ?? .systemBlue
        let secondaryNS = NSColor(theme.secondaryAccent).usingColorSpace(.sRGB) ?? .blue

        // 4. Perimeter progress stroke while scanning
        if case .scanning = mode {
            let clamped = min(max(displayedProgress, 0.02), 1.0)
            let perimeterPath = Self.capsulePerimeterCGPath(in: rect.insetBy(dx: 1.2, dy: 1.2))
            let totalLen = Self.approximatePerimeter(of: rect.insetBy(dx: 1.2, dy: 1.2))
            let activeLen = totalLen * clamped

            ctx.saveGState()
            ctx.addPath(perimeterPath)
            ctx.setLineWidth(2.8)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: [activeLen, totalLen])
            ctx.setShadow(offset: .zero, blur: 6, color: primaryNS.withAlphaComponent(0.85).cgColor)
            ctx.setStrokeColor(primaryNS.cgColor)
            ctx.strokePath()
            ctx.restoreGState()
        }

        // 5. Left status label + dot & Right primary action pill
        let statusText: String
        let actionTitle: String
        let showShortcutHint: Bool

        switch mode {
        case .action(let key, _):
            if let badge = badgeText, !badge.isEmpty {
                statusText = badge
            } else {
                statusText = "Ready".translated
            }
            actionTitle = key.translated
            showShortcutHint = isEnabled
        case .scanning:
            statusText = "\(Int(round(displayedProgress * 100)))%"
            actionTitle = "Stop".translated
            showShortcutHint = false
        case .completed(let key):
            statusText = "Done".translated
            actionTitle = key.translated
            showShortcutHint = isEnabled
        }

        // Status indicator dot + status text on the left
        let dotR: CGFloat = 4.0
        let dotX = rect.minX + 18.0
        let dotY = rect.midY - dotR
        let dotRect = NSRect(x: dotX, y: dotY, width: dotR * 2, height: dotR * 2)
        (isEnabled ? primaryNS : NSColor.white.withAlphaComponent(0.35)).setFill()
        NSBezierPath(ovalIn: dotRect).fill()

        let statusAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(isEnabled ? 0.90 : 0.48),
        ]
        let statusSize = (statusText as NSString).size(withAttributes: statusAttrs)
        let statusRect = NSRect(
            x: dotRect.maxX + 8,
            y: rect.midY - statusSize.height * 0.5,
            width: min(statusSize.width + 4, rect.width * 0.42),
            height: statusSize.height
        )
        (statusText as NSString).draw(in: statusRect, withAttributes: statusAttrs)

        // Right primary action pill inside the capsule
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .bold),
            .foregroundColor: NSColor.white.withAlphaComponent(isEnabled ? 1.0 : 0.48),
        ]
        let titleSize = (actionTitle as NSString).size(withAttributes: titleAttrs)
        let hintText = "⌘⏎"
        let hintAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.84),
        ]
        let hintSize = (hintText as NSString).size(withAttributes: hintAttrs)

        let pillRect = Self.pillRect(in: rect, title: actionTitle, showsHint: showShortcutHint)
        let pillH = pillRect.height
        let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillH * 0.5, yRadius: pillH * 0.5)

        ctx.saveGState()
        pillPath.addClip()
        if isEnabled {
            // White's title reads at 4.5:1 on the pill (DS12).
            if let grad = NSGradient(
                starting: Palette.legibleFill(behindWhiteText: primaryNS),
                ending: Palette.legibleFill(behindWhiteText: secondaryNS))
            {
                grad.draw(in: pillRect, angle: -18)
            }
        } else {
            NSColor.white.withAlphaComponent(0.10).setFill()
            pillPath.fill()
        }
        ctx.restoreGState()

        NSColor.white.withAlphaComponent(isEnabled ? 0.32 : 0.10).setStroke()
        pillPath.lineWidth = 1.0
        pillPath.stroke()

        if showShortcutHint {
            let contentW = titleSize.width + 8 + (hintSize.width + 8)
            let startX = pillRect.midX - contentW * 0.5
            let titleDrawRect = NSRect(
                x: startX,
                y: pillRect.midY - titleSize.height * 0.5,
                width: titleSize.width,
                height: titleSize.height
            )
            (actionTitle as NSString).draw(in: titleDrawRect, withAttributes: titleAttrs)

            let kbdW = hintSize.width + 8
            let kbdH = hintSize.height + 3
            let kbdRect = NSRect(
                x: titleDrawRect.maxX + 7,
                y: pillRect.midY - kbdH * 0.5,
                width: kbdW,
                height: kbdH
            )
            let kbdPath = NSBezierPath(roundedRect: kbdRect, xRadius: 4.5, yRadius: 4.5)
            NSColor.black.withAlphaComponent(0.22).setFill()
            kbdPath.fill()
            (hintText as NSString).draw(
                in: NSRect(
                    x: kbdRect.minX + 4,
                    y: kbdRect.midY - hintSize.height * 0.5,
                    width: hintSize.width,
                    height: hintSize.height
                ),
                withAttributes: hintAttrs
            )
        } else {
            let titleDrawRect = NSRect(
                x: pillRect.midX - titleSize.width * 0.5,
                y: pillRect.midY - titleSize.height * 0.5,
                width: titleSize.width,
                height: titleSize.height
            )
            (actionTitle as NSString).draw(in: titleDrawRect, withAttributes: titleAttrs)
        }
    }

    // MARK: Accessibility: a button named by its action, its readout as its value, pressed as a click in the pill

    override func isAccessibilityElement() -> Bool { true }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }

    override func accessibilityLabel() -> String? { titleAndHint.title }

    override func accessibilityValue() -> Any? {
        switch mode {
        case .action:
            if let badge = badgeText, !badge.isEmpty { badge } else { "Ready".translated }
        case .scanning: "\(Int(round(displayedProgress * 100)))%"
        case .completed: "Done".translated
        }
    }

    override func isAccessibilityEnabled() -> Bool { isEnabled }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onAction?()
        return true
    }

    /// Clockwise rounded-capsule path starting from top-center `(midX, maxY)`.
    private static func capsulePerimeterCGPath(in rect: NSRect) -> CGPath {
        let r = rect.height * 0.5
        let leftCenter = CGPoint(x: rect.minX + r, y: rect.midY)
        let rightCenter = CGPoint(x: rect.maxX - r, y: rect.midY)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rightCenter.x, y: rect.maxY))
        path.addArc(center: rightCenter, radius: r, startAngle: .pi * 0.5, endAngle: -.pi * 0.5, clockwise: true)
        path.addLine(to: CGPoint(x: leftCenter.x, y: rect.minY))
        path.addArc(center: leftCenter, radius: r, startAngle: -.pi * 0.5, endAngle: .pi * 0.5, clockwise: true)
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return path
    }

    private static func approximatePerimeter(of rect: NSRect) -> CGFloat {
        let r = rect.height * 0.5
        let straight = max(0, rect.width - 2 * r)
        return 2 * straight + (2 * .pi * r)
    }
}
