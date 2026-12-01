import AppKit
import ClarifyDomain
import QuartzCore
import SwiftUI

/// Clarify In-Window `ActionCapsuleBar` (`UbiquitousButton`)
/// Renders a subtle module-tinted Core Animation ambient glow behind a sleek in-window frosted-glass capsule pill
/// (showing status/selected-size summary, perimeter progress stroke while scanning, and `⌘⏎` keyboard shortcut).
/// Never attaches a protruding borderless child `NSWindow` outside the main window.
public struct UbiquitousButton: View {
    public enum Mode: Equatable {
        case action(title: String, subtitleBadge: String? = nil)
        case scanning(progress: Double)
        case completed(title: String = "Done")

        public static func progress(fraction: Double) -> Mode {
            .scanning(progress: fraction)
        }
    }

    public let mode: Mode
    public let theme: ModuleTheme
    public var badgeText: String?
    public var isEnabled: Bool
    public let action: () -> Void

    @State private var isHovered: Bool = false
    @Environment(\.isScreenActive) private var isScreenActive

    public init(
        mode: Mode,
        theme: ModuleTheme = .checkup,
        badgeText: String? = nil,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.mode = mode
        self.theme = theme
        self.badgeText = badgeText
        self.isEnabled = isEnabled
        self.action = action
    }

    private var isScanning: Bool {
        if case .scanning = mode { return true }
        return false
    }

    private var resolvedBadge: String? {
        if let b = badgeText, !b.isEmpty { return b }
        if case .action(_, let sub?) = mode, !sub.isEmpty { return sub }
        return nil
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            // 1. In-window ambient Core Animation glow (`AuroraGlowLayerView`), baked once per look.
            AuroraGlowLayerView(
                look: "\(theme.rawValue)-\(isHovered)",
                lobe1: AuroraLobe(
                    shape: Ellipse()
                        .fill(
                            RadialGradient(
                                colors: [
                                    theme.auroraGlowAccent.opacity(isHovered ? 0.68 : 0.52),
                                    theme.primaryAccent.opacity(0.28),
                                    Color.clear,
                                ],
                                center: .center,
                                startRadius: 4,
                                endRadius: 86
                            )
                        ),
                    size: CGSize(width: 184, height: 152),
                    offset: CGSize(width: -10, height: 18),
                    blur: 16
                ),
                lobe2: AuroraLobe(
                    shape: Ellipse()
                        .fill(
                            RadialGradient(
                                colors: [
                                    theme.primaryAccent.opacity(isHovered ? 0.72 : 0.56),
                                    theme.secondaryAccent.opacity(0.32),
                                    Color.clear,
                                ],
                                center: .center,
                                startRadius: 6,
                                endRadius: 90
                            )
                        ),
                    size: CGSize(width: 192, height: 156),
                    offset: CGSize(width: 8, height: 22),
                    blur: 18
                ),
                spinSpeed: isScanning ? 2.6 : (isHovered ? 1.3 : 0.65),
                lobe2SpeedRatio: 0.78,
                lobe2Phase: 1.4,
                breatheSpeed: isScanning ? 3.8 : 1.8,
                breatheAmplitude: isHovered ? 0.05 : 0.025,
                isActive: isScreenActive
            )
            .frame(width: 192, height: 156)
            .allowsHitTesting(false)

            // 2. In-window AppKit `ActionCapsuleBar` host (`UbiquitousAnchorNSView`)
            ActionCapsuleHost(
                mode: mode,
                theme: theme,
                badgeText: resolvedBadge,
                isEnabled: isEnabled,
                isScreenActive: isScreenActive,
                onHoverChanged: { hovering in
                    isHovered = hovering
                },
                action: action
            )
            .frame(width: 304, height: 64)
            .padding(.bottom, 12)
        }
        .frame(height: 110)
    }
}

private struct ActionCapsuleHost: NSViewRepresentable {
    let mode: UbiquitousButton.Mode
    let theme: ModuleTheme
    let badgeText: String?
    let isEnabled: Bool
    let isScreenActive: Bool
    let onHoverChanged: (Bool) -> Void
    let action: () -> Void

    func makeNSView(context: Context) -> UbiquitousAnchorNSView {
        let view = UbiquitousAnchorNSView()
        view.updateContent(
            mode: mode,
            theme: theme,
            badgeText: badgeText,
            isEnabled: isEnabled,
            isScreenActive: isScreenActive,
            onHoverChanged: onHoverChanged,
            action: action
        )
        return view
    }

    func updateNSView(_ nsView: UbiquitousAnchorNSView, context: Context) {
        nsView.updateContent(
            mode: mode,
            theme: theme,
            badgeText: badgeText,
            isEnabled: isEnabled,
            isScreenActive: isScreenActive,
            onHoverChanged: onHoverChanged,
            action: action
        )
    }

    static func dismantleNSView(_ nsView: UbiquitousAnchorNSView, coordinator: ()) {
        UbiquitousWindowCoordinator.shared.unregister(nsView)
    }
}

@MainActor
final class UbiquitousAnchorNSView: NSView {
    var mode: UbiquitousButton.Mode = .action(title: "Scan")
    var theme: ModuleTheme = .checkup
    var badgeText: String?
    var isEnabled: Bool = true
    var isScreenActive: Bool = true
    var onHoverChanged: ((Bool) -> Void)?
    var action: (() -> Void)?

    private(set) var inlineCapsuleView: NativeOrbNSView?

    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    func updateContent(
        mode: UbiquitousButton.Mode,
        theme: ModuleTheme,
        badgeText: String?,
        isEnabled: Bool,
        isScreenActive: Bool,
        onHoverChanged: @escaping (Bool) -> Void,
        action: @escaping () -> Void
    ) {
        self.mode = mode
        self.theme = theme
        self.badgeText = badgeText
        self.isEnabled = isEnabled
        self.isScreenActive = isScreenActive
        self.onHoverChanged = onHoverChanged
        self.action = action
        syncHostMode()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncHostMode()
    }

    private func syncHostMode() {
        guard window != nil else {
            UbiquitousWindowCoordinator.shared.unregister(self)
            inlineCapsuleView?.pauseScanBeam()
            inlineCapsuleView?.removeFromSuperview()
            inlineCapsuleView = nil
            return
        }

        if inlineCapsuleView == nil {
            let capsule = NativeOrbNSView(frame: bounds)
            capsule.autoresizingMask = [.width, .height]
            addSubview(capsule)
            inlineCapsuleView = capsule
        }
        if let capsule = inlineCapsuleView {
            capsule.frame = bounds
            capsule.configure(from: self)
        }
        UbiquitousWindowCoordinator.shared.registerAndSync(self)
    }

    override func layout() {
        super.layout()
        inlineCapsuleView?.frame = bounds
        UbiquitousWindowCoordinator.shared.repositionIfActive(self)
    }

    /// Only the capsule's action pill takes clicks; anywhere else in the anchor the click goes to what lies below, so a
    /// press beside the capsule never acts. The capsule acts on a press and release inside the pill.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let capsule = inlineCapsuleView else { return nil }
        return capsule.hitTest(convert(point, from: superview))
    }

    /// ⌘⏎ (Return or the keypad's Enter) acts once per press: its key repeats are swallowed and do nothing, so a held
    /// shortcut never confirms the next stage, and it does nothing while a scan runs, as the hidden hint says.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            .subtracting([.capsLock, .numericPad, .function])
        let isReturn = event.keyCode == 36 || event.keyCode == 76 || event.charactersIgnoringModifiers == "\r"
        guard flags == .command, isReturn, isEnabled, !UbiquitousWindowCoordinator.shared.isHidden(theme: theme),
            UbiquitousWindowCoordinator.shared.acceptsShortcut(for: self)
        else {
            return false
        }
        if event.isARepeat {
            return true
        }
        if case .scanning = mode {
            return false
        }
        action?()
        return true
    }
}
