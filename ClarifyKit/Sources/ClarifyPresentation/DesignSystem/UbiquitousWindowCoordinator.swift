import AppKit
import ClarifyDomain
import QuartzCore
import SwiftUI

// MARK: - In-Window ActionCapsuleBar Visibility & Scan-Beam Coordinator (Zero Child NSWindows)

@MainActor
final class UbiquitousWindowCoordinator {
    static let shared = UbiquitousWindowCoordinator()

    private var activeAnchors: [WeakAnchorRef] = []
    private var activeTheme: ModuleTheme = .checkup
    private var hiddenThemes: Set<ModuleTheme> = []

    private struct WeakAnchorRef {
        weak var anchor: UbiquitousAnchorNSView?
    }

    private init() {}

    /// Whether the active visible capsule bar's scan perimeter beam is running.
    var isScanBeamRunning: Bool {
        guard !hiddenThemes.contains(activeTheme),
            let top = activeAnchors.last(where: { $0.anchor?.theme == activeTheme })?.anchor
        else {
            return false
        }
        return top.inlineCapsuleView?.isScanBeamRunning ?? false
    }

    func isHidden(theme: ModuleTheme) -> Bool {
        hiddenThemes.contains(theme)
    }

    func acceptsShortcut(for anchor: UbiquitousAnchorNSView) -> Bool {
        pruneDeallocatedAnchors()
        guard anchor.isScreenActive, !hiddenThemes.contains(anchor.theme) else { return false }
        if let topActive = activeAnchors.last(where: {
            $0.anchor?.theme == activeTheme && ($0.anchor?.isScreenActive ?? false)
        })?.anchor {
            return topActive === anchor
        }
        return activeAnchors.last(where: { $0.anchor?.isScreenActive ?? false })?.anchor === anchor
    }

    func setActiveTheme(_ theme: ModuleTheme, isHidden: Bool) {
        activeTheme = theme
        if isHidden {
            hiddenThemes.insert(theme)
        } else {
            hiddenThemes.remove(theme)
        }
        syncAnchors()
    }

    func registerAndSync(_ anchor: UbiquitousAnchorNSView) {
        pruneDeallocatedAnchors()
        activeAnchors.removeAll { $0.anchor === anchor }
        activeAnchors.append(WeakAnchorRef(anchor: anchor))
        syncAnchors()
    }

    /// Forgets `anchor`. A theme hidden for its results stops being hidden once its last capsule has left, so a
    /// window or test that shows that theme's capsule later never finds it hidden.
    func unregister(_ anchor: UbiquitousAnchorNSView) {
        pruneDeallocatedAnchors()
        anchor.inlineCapsuleView?.pauseScanBeam()
        activeAnchors.removeAll { $0.anchor === anchor }
        hiddenThemes = hiddenThemes.filter { theme in activeAnchors.contains { $0.anchor?.theme == theme } }
        syncAnchors()
    }

    func hide(for theme: ModuleTheme? = nil) {
        let targetTheme = theme ?? activeTheme
        hiddenThemes.insert(targetTheme)
        syncAnchors()
    }

    func repositionIfActive(_ anchor: UbiquitousAnchorNSView) {
        pruneDeallocatedAnchors()
    }

    private func pruneDeallocatedAnchors() {
        activeAnchors.removeAll { $0.anchor == nil || $0.anchor?.window == nil }
    }

    private func syncAnchors() {
        pruneDeallocatedAnchors()
        let topActive = activeAnchors.last(where: {
            $0.anchor?.theme == activeTheme && ($0.anchor?.isScreenActive ?? false)
        })?.anchor
        for entry in activeAnchors {
            guard let anchor = entry.anchor, let capsule = anchor.inlineCapsuleView else { continue }
            let isInTitledWindow = anchor.window?.styleMask.contains(.titled) ?? false
            let shouldPauseBeam: Bool
            if isInTitledWindow {
                shouldPauseBeam =
                    !anchor.isScreenActive || hiddenThemes.contains(anchor.theme)
                    || (topActive != nil && anchor !== topActive)
            } else {
                shouldPauseBeam = !anchor.isScreenActive || hiddenThemes.contains(anchor.theme)
            }

            anchor.isHidden = !anchor.isScreenActive || hiddenThemes.contains(anchor.theme)
            if shouldPauseBeam {
                capsule.pauseScanBeam()
            } else {
                capsule.configure(from: anchor)
            }
        }
    }
}
