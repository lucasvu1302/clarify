import AppKit
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

/// The hosted-view tests share AppKit singletons and the `UserDefaults` keys below, so they run one at a time.
/// The suites extend this one from their own files, `ScreenBodyTests.swift` and `WindowBodyTests.swift` among them.
/// `ScanButtonOrbTests.swift` hosts the Scan button in a titled window, so the shared `UbiquitousWindowCoordinator`
/// orders its orb window in, off screen: that suite must stay in this one. Every test in it sees Reduce Motion off
/// unless it turns it on, whatever the Mac's own setting, and the tests that read it belong here.
@Suite("Hosted views", .serialized, .reduceMotion(false))
@MainActor
struct HostedViewTests {
    @Test func clearedDefaultsCoverWhatTheViewsWriteAndNothingOfClarifyData() {
        let keys = Set(PresentationDefaults.keys)
        #expect(
            keys.isSuperset(of: [
                "clarify.settings.enableMenu", "clarify.onboarding.introVideoSeen.v2",
                "clarify.onboarding.fdaConfirmed.v2", "NSStatusItem Preferred Position Item-0",
                "NSStatusItem Visible Item-0",
            ]))
        #expect(!keys.contains("clarify.settings.checkupPillars"))
        #expect(!keys.contains("clarify.settings.ignoredPathsJSON"))
    }

    /// A hosted view draws at 2 pixels a point on any Mac, so the pixel tests read the same columns on a runner's 1x
    /// display as on a Retina one.
    @Test func hostedViewsDrawAtTwoPixelsAPoint() throws {
        let view = HostedView(Color.white, size: NSSize(width: 947, height: 60))
        defer { view.close() }
        let picture = try #require(view.host.bitmapImageRepForCachingDisplay(in: view.host.bounds))

        #expect(picture.pixelsWide == 1_894)
        #expect(picture.pixelsHigh == 120)
    }
}

/// Pins Reduce Motion for the suite or test it marks, then puts back the value it found. GitHub's macOS runners turn
/// Reduce motion on (`com.apple.universalaccess reduceMotion`) where the owner's Mac leaves it off, and a test that left
/// it to the Mac found the hero, the Scan glow, the gauge and the live background standing still on CI.
nonisolated struct ReduceMotionTrait: SuiteTrait, TestTrait, TestScoping {
    let isOn: Bool

    @concurrent func provideScope(
        for test: Test, testCase: Test.Case?, performing function: @concurrent @Sendable () async throws -> Void
    ) async throws {
        let found = await MainActor.run { LayerMotion.reduceMotionOverride }
        await MainActor.run { LayerMotion.reduceMotionOverride = isOn }
        do {
            try await function()
        } catch {
            await MainActor.run { LayerMotion.reduceMotionOverride = found }
            throw error
        }
        await MainActor.run { LayerMotion.reduceMotionOverride = found }
    }
}

nonisolated extension Trait where Self == ReduceMotionTrait {
    /// Reduce Motion on or off, as `isOn` says, whatever the Mac's own setting.
    static func reduceMotion(_ isOn: Bool) -> Self {
        ReduceMotionTrait(isOn: isOn)
    }
}

/// A view hosted as the app hosts its screens, in an `NSHostingView` inside a window, so SwiftUI evaluates `body`,
/// lays the view out and runs `onAppear`. The window is borderless, so the Scan button draws its orb inline and
/// never opens its floating child window, and it is never put on screen.
@MainActor
final class HostedView {
    /// A view that draws nothing has one color; every screen and window here draws far more than this.
    static let minimumColors = 50

    let host: NSView
    private let window: NSWindow

    /// Hosts `content` at `size`, or at the size the view asks for when `size` is nil.
    init<Content: View>(_ content: Content, size: NSSize? = nil) {
        _ = NSApplication.shared
        let host: NSView =
            if let size {
                NSHostingView(rootView: content.frame(width: size.width, height: size.height))
            } else {
                NSHostingView(rootView: content)
            }
        let frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
        host.frame = frame
        window = RetinaWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        self.host = host
    }

    /// The Scan buttons on screen, as the AppKit views that draw them.
    var scanButtons: [UbiquitousAnchorNSView] {
        descendants(of: host).compactMap { $0 as? UbiquitousAnchorNSView }
    }

    /// How many different colors the view draws, sampled on a grid. A view that draws nothing has one.
    func drawnColorCount() -> Int {
        host.layoutSubtreeIfNeeded()
        guard let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return 0 }
        host.cacheDisplay(in: host.bounds, to: picture)
        var colors = Set<[Int]>()
        var pixel = [Int](repeating: 0, count: picture.samplesPerPixel)
        for y in stride(from: 0, to: picture.pixelsHigh, by: 6) {
            for x in stride(from: 0, to: picture.pixelsWide, by: 6) {
                picture.getPixel(&pixel, atX: x, y: y)
                colors.insert(pixel)
            }
        }
        return colors.count
    }

    /// Lets the work the view queued on the main actor while appearing, such as a `Task` started in `onAppear`,
    /// run before the test looks at what the view asked for. Work delayed by a timer or a sleep runs later; a
    /// screen that started its scan flow would show its scanning stage at once instead of the Scan button, which
    /// the screen tests check.
    func settle() async {
        for _ in 0..<10 {
            await Task.yield()
        }
        host.layoutSubtreeIfNeeded()
    }

    /// Lets queued main-actor work run until `condition` holds, for about two seconds at most.
    func wait(until condition: () -> Bool) async throws {
        var attempts = 0
        while !condition() && attempts < 100 {
            attempts += 1
            try await Task.sleep(for: .milliseconds(20))
        }
        host.layoutSubtreeIfNeeded()
    }

    /// The window's pixels as they are drawn now.
    func pixels() throws -> Data {
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return Data(bytes: try #require(rep.bitmapData), count: rep.bytesPerRow * rep.pixelsHigh)
    }

    /// The window's pixels once two drawings in a row agree, so a transition has ended.
    func settledPixels() async throws -> Data {
        var last = try pixels()
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(50))
            let now = try pixels()
            if now == last { return now }
            last = now
        }
        return last
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    /// Clicks the window at `point`, in its points from the bottom left. SwiftUI handles clicks only in a window that
    /// was ordered in, so the window is ordered in first, off screen.
    func click(at point: NSPoint) {
        if !window.isVisible {
            window.setFrameOrigin(NSPoint(x: -3_000, y: -3_000))
            window.orderFront(nil)
        }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            {
                window.sendEvent(event)
            }
        }
    }

    /// Whether the window shows a sheet.
    var showsSheet: Bool {
        window.attachedSheet != nil
    }

    /// Clicks `point`, from the bottom left, in the sheet the window shows; fails the test when it shows none.
    func clickSheet(at point: NSPoint) throws {
        let sheet = try #require(window.attachedSheet, "the window shows no sheet")
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: sheet.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            {
                sheet.sendEvent(event)
            }
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}

/// A window that draws at 2 pixels a point, as a Retina display does, whatever display the Mac has. GitHub's macOS
/// runners have a 1x display, where the letters of a word draw apart and the pixel tests read other columns.
private final class RetinaWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

/// The `UserDefaults` keys Presentation names, read from its sources: the `clarify.…` settings and onboarding keys
/// and the status item's `NSStatusItem …` keys.
enum PresentationDefaults {
    static let keys: [String] = {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ClarifyPresentation")
        var found = Set<String>()
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        while let url = files?.nextObject() as? URL {
            guard url.pathExtension == "swift", let text = try? String(contentsOf: url, encoding: .utf8) else {
                continue
            }
            for match in text.matches(of: /"((?:clarify\.|NSStatusItem )[^"\\]+)"/) {
                found.insert(String(match.1))
            }
        }
        return found.sorted()
    }()
}

/// Runs `body` with every key in `PresentationDefaults` cleared, then puts back what it found. In tests
/// `UserDefaults.standard` is the test runner's own domain, never Clarify's, as in SettingsStoreTests.
@MainActor
func preservingDefaults(_ body: () async throws -> Void) async throws {
    try #require(Bundle.main.bundleIdentifier != "com.lucasvu-labs.clarify", "the tests must not run inside Clarify")
    let defaults = UserDefaults.standard
    let keys = PresentationDefaults.keys
    let saved = keys.map { defaults.object(forKey: $0) }
    defer {
        for (key, value) in zip(keys, saved) {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }
    for key in keys { defaults.removeObject(forKey: key) }
    try await body()
}
