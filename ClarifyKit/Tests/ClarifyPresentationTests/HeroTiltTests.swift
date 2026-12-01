import AppKit
import QuartzCore
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// The hero tilts toward the pointer over the content beside the sidebar, easing 60 times a second. The timer runs
    /// only while the window can be seen, and sleeps once the tilt has reached the pointer.
    @Suite("Hero tilt")
    @MainActor
    struct HeroTilt {
        /// The hero of a screen, hosted as the window hosts its screens, with the pointer and the window's visibility
        /// in the test's hands; both are put back when `body` returns.
        private func withHero(
            seen: @escaping () -> Bool = { false },
            _ body: (HostedView, Hero3DTurntableNSView) throws -> Void
        ) throws {
            let savedPointer = Hero3DTurntableNSView.pointerLocation
            let savedSeen = Hero3DTurntableNSView.windowCanBeSeen
            defer {
                Hero3DTurntableNSView.pointerLocation = savedPointer
                Hero3DTurntableNSView.windowCanBeSeen = savedSeen
            }
            Hero3DTurntableNSView.windowCanBeSeen = { _ in seen() }
            let view = HostedView(
                HeroArtworkView(
                    symbol: "bolt.fill", primaryColor: ModuleTheme.upkeep.primaryAccent,
                    secondaryColor: ModuleTheme.upkeep.secondaryAccent),
                size: NSSize(width: 900, height: 600))
            defer { view.close() }
            let hero = try #require(Self.hero(in: view.host))
            let window = try #require(hero.window)
            // The pointer in the window's content, in screen points.
            Hero3DTurntableNSView.pointerLocation = { window.convertPoint(toScreen: pointerBox.point) }
            pointerBox.point = NSPoint(x: 100, y: 300)
            try body(view, hero)
        }

        /// Where the tests put the pointer, in the window's coordinates.
        private final class PointerBox {
            var point = NSPoint.zero
        }
        private let pointerBox = PointerBox()

        private static func hero(in view: NSView) -> Hero3DTurntableNSView? {
            if let hero = view as? Hero3DTurntableNSView { return hero }
            for subview in view.subviews {
                if let hero = hero(in: subview) { return hero }
            }
            return nil
        }

        private static func close(_ a: CGFloat, _ b: CGFloat) -> Bool {
            abs(a - b) < 1e-9
        }

        /// The content's top-right corner: the tilt's target is 1 on both axes.
        private static let topRight = NSPoint(x: 899, y: 599)
        /// Over the sidebar, where the tilt goes back to rest.
        private static let overSidebar = NSPoint(x: 100, y: 300)

        /// With the sidebar collapsed to 85 points for results, a pointer at x 150 is over the content, so the hero
        /// tilts toward it instead of resting (DS11).
        @Test func theTiltFollowsTheSidebarAsWideAsItIs() throws {
            let savedPointer = Hero3DTurntableNSView.pointerLocation
            let savedSeen = Hero3DTurntableNSView.windowCanBeSeen
            defer {
                Hero3DTurntableNSView.pointerLocation = savedPointer
                Hero3DTurntableNSView.windowCanBeSeen = savedSeen
            }
            Hero3DTurntableNSView.windowCanBeSeen = { _ in false }
            let view = HostedView(
                HeroArtworkView(
                    symbol: "bolt.fill", primaryColor: ModuleTheme.upkeep.primaryAccent,
                    secondaryColor: ModuleTheme.upkeep.secondaryAccent
                )
                .environment(\.shellSidebarWidth, 85),
                size: NSSize(width: 900, height: 600))
            defer { view.close() }
            let hero = try #require(Self.hero(in: view.host))
            let window = try #require(hero.window)
            Hero3DTurntableNSView.pointerLocation = { window.convertPoint(toScreen: NSPoint(x: 150, y: 300)) }

            hero.tick()

            #expect(hero.currentX != 0)
        }

        @Test func theTiltEasesTowardThePointerByItsOldSteps() throws {
            try withHero { _, hero in
                pointerBox.point = Self.topRight
                hero.tick()
                #expect(hero.currentX == 0.075 && hero.currentY == 0.075)
                var expected = CATransform3DIdentity
                expected = CATransform3DTranslate(expected, 0.075 * 4.5, 0.075 * 3.0, 0)
                expected = CATransform3DScale(expected, 1.0 - 0.075 * 0.045, 1.0 - 0.075 * 0.045, 1.0)
                expected = CATransform3DRotate(expected, -0.075 * 0.085, 0, 0, 1)
                #expect(CATransform3DEqualToTransform(hero.tiltContainerLayer.transform, expected))

                hero.tick()
                #expect(Self.close(hero.currentX, 0.150) && Self.close(hero.currentY, 0.150))
                hero.tick()
                #expect(Self.close(hero.currentX, 0.225) && Self.close(hero.currentY, 0.225))

                // Over the sidebar it eases back to rest: 22% of the way, at most 0.075 a step.
                pointerBox.point = Self.overSidebar
                hero.tick()
                #expect(Self.close(hero.currentX, 0.1755) && Self.close(hero.currentY, 0.1755))
            }
        }

        @Test func theTimerRunsOnlyWhileTheWindowCanBeSeen() throws {
            var seen = false
            try withHero(seen: { seen }) { _, hero in
                let window = try #require(hero.window)
                let content = try #require(window.contentView)
                let trackingAreas = { content.trackingAreas.filter { $0.owner === hero }.count }
                #expect(!hero.isFollowingPointer)
                #expect(!hero.isWatchingPointer && trackingAreas() == 0)
                let bob = try #require(Self.animation("bob", in: hero))
                let beginTime = bob.beginTime

                seen = true
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
                #expect(hero.isFollowingPointer)
                #expect(hero.isWatchingPointer && trackingAreas() == 1)
                // The bob and the pulse ran all along: they are not started again.
                #expect(Self.animation("bob", in: hero)?.beginTime == beginTime)

                seen = false
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
                #expect(!hero.isFollowingPointer)
                // Nothing wakes Clarify for this hero while no one can see it.
                #expect(!hero.isWatchingPointer && trackingAreas() == 0)
                #expect(Self.animation("bob", in: hero)?.beginTime == beginTime)
            }
        }

        @Test func theTimerSleepsOnceTheTiltReachesThePointerAndWakesWhenTheWindowMoves() throws {
            try withHero(seen: { true }) { _, hero in
                let window = try #require(hero.window)
                pointerBox.point = Self.overSidebar
                #expect(hero.isFollowingPointer)
                hero.tick()
                #expect(hero.currentX == 0 && hero.currentY == 0)
                #expect(!hero.isFollowingPointer && hero.isSettled)

                // The window moves under a still pointer, which now sits in the content's top-right corner.
                pointerBox.point = Self.topRight
                NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: window)
                #expect(hero.isFollowingPointer && !hero.isSettled)
                hero.tick()
                #expect(hero.currentX == 0.075 && hero.currentY == 0.075)
                #expect(hero.isFollowingPointer)
            }
        }

        /// The pointer moving over the content, or leaving it for Settings or another app, wakes the settled timer
        /// through a tracking area on the window's content, active even while Clarify is not.
        @Test func thePointerLeavingTheContentWakesTheSettledTimer() throws {
            try withHero(seen: { true }) { _, hero in
                let window = try #require(hero.window)
                let content = try #require(window.contentView)
                pointerBox.point = Self.topRight
                hero.tick()
                hero.tick()
                hero.tick()
                #expect(hero.isFollowingPointer)

                let tracking = content.trackingAreas.filter { $0.owner === hero }
                #expect(tracking.count == 1)
                let options = try #require(tracking.first).options
                #expect(options.isSuperset(of: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect]))

                // The pointer goes over the sidebar and the tilt comes to rest there.
                pointerBox.point = Self.overSidebar
                for _ in 0..<60 where !hero.isSettled { hero.tick() }
                #expect(hero.currentX == 0 && hero.isSettled)

                // It leaves the content, which is where the tracking area sends the event.
                let exit = try #require(
                    NSEvent.enterExitEvent(
                        with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0,
                        userData: nil))
                hero.mouseExited(with: exit)
                #expect(hero.isFollowingPointer && !hero.isSettled)
            }
        }

        @Test func aWindowSeenAgainShowsTheTiltWhereThePointerIs() throws {
            var seen = true
            try withHero(seen: { seen }) { _, hero in
                let window = try #require(hero.window)
                pointerBox.point = Self.overSidebar
                hero.tick()
                #expect(hero.isSettled)

                seen = false
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
                pointerBox.point = Self.topRight
                seen = true
                NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
                // Where the timer, which used to run unseen, would have brought it.
                #expect(hero.currentX == 1 && hero.currentY == 1)
            }
        }

        @Test func aScreenShownAgainEasesFromWhereItsTiltStopped() throws {
            try withHero(seen: { true }) { _, hero in
                let assets = HeroBakedLayerSet(halo: nil, rimBevel: nil, trayDish: nil, centerpiece: nil)
                pointerBox.point = Self.overSidebar
                hero.tick()
                hero.configure(symbol: "bolt.fill", assets: assets, isAnimating: false, isScreenActive: false)
                #expect(!hero.isFollowingPointer && !hero.isWatchingPointer)

                pointerBox.point = Self.topRight
                hero.configure(symbol: "bolt.fill", assets: assets, isAnimating: false, isScreenActive: true)
                #expect(hero.isFollowingPointer)
                #expect(hero.currentX == 0 && hero.currentY == 0)
                hero.tick()
                #expect(hero.currentX == 0.075 && hero.currentY == 0.075)
            }
        }

        private static func animation(_ key: String, in view: NSView) -> CAAnimation? {
            func walk(_ layer: CALayer?) -> CAAnimation? {
                guard let layer else { return nil }
                if let found = layer.animation(forKey: key) { return found }
                for sublayer in layer.sublayers ?? [] {
                    if let found = walk(sublayer) { return found }
                }
                return nil
            }
            return walk(view.layer)
        }
    }
}
