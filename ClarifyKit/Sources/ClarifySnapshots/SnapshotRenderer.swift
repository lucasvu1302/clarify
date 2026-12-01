import AppKit
import SwiftUI

/// Hosts a view or finds a window, lets it settle, and saves what it draws as a PNG file.
enum SnapshotRenderer {
    static var outputFolder = URL(fileURLWithPath: NSTemporaryDirectory())
    /// The scenes whose window did not show, in order.
    private(set) static var failures: [String] = []

    /// Time for SwiftUI to lay out, run `onAppear` and start its animations before the picture is taken.
    static let settleSeconds: TimeInterval = 1.2

    static func settle(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    /// Draws `content` at `size` in a borderless window placed off screen, then saves it as `name`.png.
    static func render<Content: View>(_ name: String, size: NSSize, _ content: Content) {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(srgbRed: 0.04, green: 0.01, blue: 0.16, alpha: 1.0)
        let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderFrontRegardless()
        settle(settleSeconds)
        save(host, as: name)
        window.orderOut(nil)
        window.contentView = nil
        settle(0.2)
    }

    /// Saves the content of the newest visible window that `matches`, after an action opened it.
    static func renderWindow(_ name: String, matching matches: (NSWindow) -> Bool) {
        settle(settleSeconds)
        guard let window = NSApp.windows.last(where: { $0.isVisible && matches($0) }), let view = window.contentView
        else {
            print("snapshot \(name): no matching window")
            failures.append(name)
            return
        }
        save(view, as: name)
        window.orderOut(nil)
        settle(0.2)
    }

    static func captureBitmap(of view: NSView) -> NSBitmapImageRep? {
        view.layoutSubtreeIfNeeded()
        guard let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else {
            return nil
        }
        view.cacheDisplay(in: view.bounds, to: picture)
        return picture
    }

    /// Writes the picture, or records `name` in `failures` when there is nothing to draw, the PNG cannot be encoded
    /// or the file cannot be written, so a missing picture fails the run as docs/architecture.md says.
    private static func save(_ view: NSView, as name: String) {
        guard let picture = captureBitmap(of: view) else {
            print("snapshot \(name): nothing to draw")
            failures.append(name)
            return
        }
        guard let data = picture.representation(using: .png, properties: [:]) else {
            print("snapshot \(name): PNG encoding failed")
            failures.append(name)
            return
        }
        do {
            try data.write(to: outputFolder.appendingPathComponent(name + ".png"))
            print("snapshot \(name)")
        } catch {
            print("snapshot \(name): \(error.localizedDescription)")
            failures.append(name)
        }
    }
}
