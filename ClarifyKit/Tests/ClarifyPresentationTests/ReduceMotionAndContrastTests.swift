import AppKit
import ClarifyDomain
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// With Reduce motion on, the live background, the aurora behind the action capsule and the hero run no repeating
    /// animation; and white text on every action fill reads at 4.5:1 (DS4, DS12, UF11, DS13).
    @Suite("Reduce motion and contrast")
    @MainActor
    struct ReduceMotionAndContrastTests {
        private static func repeatingAnimations(in layer: CALayer?) -> [String] {
            guard let layer else { return [] }
            let own = (layer.animationKeys() ?? []).filter { key in
                (layer.animation(forKey: key)?.repeatCount ?? 0) == .infinity
            }
            return own + (layer.sublayers ?? []).flatMap { repeatingAnimations(in: $0) }
        }

        private static func repeatingAnimations(in view: NSView) -> [String] {
            repeatingAnimations(in: view.layer) + view.subviews.flatMap { repeatingAnimations(in: $0) }
        }

        @Test func reduceMotionStopsEveryRepeatingAnimation() async throws {
            LayerMotion.reduceMotionOverride = true
            defer { LayerMotion.reduceMotionOverride = nil }
            let background = HostedView(LiveBackgroundView(theme: .junkSweep), size: NSSize(width: 400, height: 300))
            let capsule = HostedView(
                UbiquitousButton(mode: .action(title: "Scan"), theme: .junkSweep) {},
                size: NSSize(width: 420, height: 300))
            let hero = HostedView(
                HeroArtworkView(
                    symbol: "bolt.fill", primaryColor: ModuleTheme.upkeep.primaryAccent,
                    secondaryColor: ModuleTheme.upkeep.secondaryAccent),
                size: NSSize(width: 400, height: 400))
            defer {
                background.close()
                capsule.close()
                hero.close()
                UbiquitousWindowCoordinator.shared.setActiveTheme(.checkup, isHidden: false)
            }
            await background.settle()
            await capsule.settle()
            await hero.settle()

            #expect(Self.repeatingAnimations(in: background.host).isEmpty)
            #expect(Self.repeatingAnimations(in: capsule.host).isEmpty)
            #expect(Self.repeatingAnimations(in: hero.host).isEmpty)
        }

        @Test func whiteTextOnEveryActionFillReadsAtFourAndAHalfToOne() {
            for theme in ModuleTheme.allCases {
                for accent in [theme.primaryAccent, theme.secondaryAccent] {
                    #expect(
                        Palette.contrastWithWhite(Palette.legibleFill(behindWhiteText: accent)) >= 4.5,
                        "\(theme.rawValue)")
                }
            }
        }

        @Test func colorsThatDifferOnlyInOpacityBakeApart() {
            let accent = ModuleTheme.junkSweep.primaryAccent
            #expect(
                HeroArtworkView.cacheKey(symbol: "bolt.fill", primaryColor: accent, secondaryColor: accent)
                    != HeroArtworkView.cacheKey(
                        symbol: "bolt.fill", primaryColor: accent.opacity(0.4), secondaryColor: accent))
        }
    }
}
