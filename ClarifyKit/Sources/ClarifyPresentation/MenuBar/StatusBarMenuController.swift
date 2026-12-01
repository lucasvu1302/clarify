import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Live macOS Status Bar Menu Item & Dual-Panel Floating Window

private final class KeyableMenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class StatusBarMenuController: NSObject {
    public static let shared = StatusBarMenuController()

    private var statusItem: NSStatusItem?
    private var menuPanel: KeyableMenuPanel?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var isDetailExpanded: Bool = false
    private var settings: (any SettingsRepository)?
    private var telemetry: (any TelemetrySampling)?

    /// Called once by the composition root, before the status item appears.
    public func configure(settings: any SettingsRepository, telemetry: (any TelemetrySampling)? = nil) {
        self.settings = settings
        self.telemetry = telemetry
    }

    private var configuredSettings: any SettingsRepository {
        guard let settings else {
            preconditionFailure("StatusBarMenuController.configure(settings:) was not called")
        }
        return settings
    }

    public func syncStatusBarItem(enabled: Bool) {
        if enabled {
            guard statusItem == nil else { return }
            Self.keepStatusItemVisible(in: .standard)

            let item = NSStatusBar.system.statusItem(withLength: 28)
            item.isVisible = true
            if let btn = item.button {
                btn.image = Self.makeMenuBarTemplateIcon()
                btn.imagePosition = .imageOnly
                btn.target = self
                btn.action = #selector(togglePopover(_:))
                btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
                btn.toolTip = String(localized: "Clarify — Mac status in the menu bar")
            }
            self.statusItem = item
        } else {
            hideMenuPanel()
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
        }
    }

    /// Asks for the status item's place in the always-visible right part of the menu bar, below 357 so Ice does not
    /// push it off screen, and for it to show.
    static func keepStatusItemVisible(in defaults: UserDefaults) {
        defaults.set(Double(225), forKey: "NSStatusItem Preferred Position Item-0")
        defaults.set(true, forKey: "NSStatusItem Visible Item-0")
    }

    public func showPopoverFromSettingsOrStatusItem() {
        if statusItem == nil {
            syncStatusBarItem(enabled: true)
            UserDefaults.standard.set(true, forKey: InterfacePreferenceKey.enableMenu)
        }
        showMenuPanel()
    }

    @objc func togglePopover(_ sender: AnyObject?) {
        if let panel = menuPanel, panel.isVisible {
            hideMenuPanel()
        } else {
            showMenuPanel()
        }
    }

    public func showMenuPanel() {
        isDetailExpanded = false
        let panelWidth = MenuBarPanelMetrics.collapsedWidth
        let panelHeight = MenuBarPanelMetrics.height

        let panel: KeyableMenuPanel
        if let existing = menuPanel {
            panel = existing
        } else {
            let p = KeyableMenuPanel(
                contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: panelHeight),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            p.isFloatingPanel = true
            p.level = .statusBar
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.isReleasedWhenClosed = false
            self.menuPanel = p
            panel = p
        }

        panel.contentView = NSHostingView(
            rootView: MenuBarPanelView(
                onClose: { [weak self] in
                    self?.hideMenuPanel()
                },
                onDetailSelectionChanged: { [weak self] hasDetail in
                    self?.updatePanelWidth(expanded: hasDetail)
                },
                settings: configuredSettings,
                telemetrySampler: telemetry,
                actions: .live
            )
        )

        positionPanel(panel, width: panelWidth, height: panelHeight)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installOutsideClickMonitors()
    }

    private func updatePanelWidth(expanded: Bool) {
        guard let panel = menuPanel, isDetailExpanded != expanded else { return }
        isDetailExpanded = expanded
        let newWidth = expanded ? MenuBarPanelMetrics.expandedWidth : MenuBarPanelMetrics.collapsedWidth
        let currentFrame = panel.frame
        // Keep maxX fixed so the Right Main Panel stays anchored in the exact same spot!
        let newOriginX = max(12, currentFrame.maxX - newWidth)
        let newFrame = NSRect(x: newOriginX, y: currentFrame.minY, width: newWidth, height: currentFrame.height)
        panel.setFrame(newFrame, display: true, animate: false)
    }

    private func positionPanel(_ panel: NSPanel, width: CGFloat, height: CGFloat) {
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1512, height: 949)
        if let btn = statusItem?.button, let btnWin = btn.window {
            let btnScreenRect = btnWin.convertToScreen(btn.convert(btn.bounds, to: nil))
            // If button is on-screen (not hidden at X < 0 by Ice), center under button; otherwise anchor at top-right of screen
            if btnScreenRect.midX >= 80 && btnScreenRect.midX <= screenFrame.maxX {
                var originX = btnScreenRect.midX + MenuBarPanelMetrics.anchorOffset - width
                let maxRight = screenFrame.maxX - 10
                if originX + width > maxRight {
                    originX = maxRight - width
                }
                originX = max(12, originX)
                let originY = btnScreenRect.minY - height - 4
                panel.setFrame(NSRect(x: originX, y: originY, width: width, height: height), display: true)
                return
            }
        }
        panel.setFrame(
            NSRect(x: screenFrame.maxX - width - 16, y: screenFrame.maxY - height - 4, width: width, height: height),
            display: true
        )
    }

    public func hideMenuPanel() {
        removeOutsideClickMonitors()
        guard let panel = menuPanel else { return }
        panel.orderOut(nil)
        Self.releaseContentWhenHidden(panel)
    }

    /// A hidden panel keeps its window for the next opening, which builds a new view; the old view would go on
    /// refreshing its telemetry every 2 seconds for no one. It is released on the next turn of the main actor, after
    /// the click that closed the panel, which may come from inside it, is handled, and only if the panel is still
    /// hidden then.
    static func releaseContentWhenHidden(_ panel: NSPanel) {
        Task { @MainActor in
            guard !panel.isVisible else { return }
            panel.contentView = nil
        }
    }

    private func installOutsideClickMonitors() {
        removeOutsideClickMonitors()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] _ in
            Task { @MainActor in
                self?.hideMenuPanel()
            }
        }
        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
            [weak self] event in
            guard let self = self, let panel = self.menuPanel, panel.isVisible else { return event }
            if event.window != panel && event.window != self.statusItem?.button?.window {
                self.hideMenuPanel()
            }
            return event
        }
    }

    private func removeOutsideClickMonitors() {
        if let gm = globalClickMonitor {
            NSEvent.removeMonitor(gm)
            globalClickMonitor = nil
        }
        if let lm = localClickMonitor {
            NSEvent.removeMonitor(lm)
            localClickMonitor = nil
        }
    }

    // Crisp 18x18 macOS Menu Bar Template Icon drawing Clarify's optical aperture ring & 4-point star
    static func makeMenuBarTemplateIcon() -> NSImage {
        IconCatalog.menuGlyphImage(size: 18)
    }
}
