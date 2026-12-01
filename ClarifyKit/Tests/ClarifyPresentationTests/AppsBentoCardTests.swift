import AppKit
import ClarifyDomain
import ClarifyTestSupport
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// How the bento's two small cards draw their text, read from the window's pixels: a title is pure white, and a
    /// description, at 76% white, never is (spec 2026-10-30-013, R7).
    @Suite("Applications bento cards")
    @MainActor
    struct AppsBentoCards {
        /// What a card's text column draws: how many lines of title, and whether text follows the title's last line.
        struct Drawn: Equatable {
            let titleLines: Int
            let drawsBelowTitle: Bool
        }

        /// A card's text column, in points from the top left, left of its icon and above its buttons.
        typealias Column = (x: Range<Int>, y: Range<Int>)

        /// The bento `width` points wide and 720 high, with 10.4 MB of leftovers and 1.1 GB of installers.
        static func bento(width: CGFloat) async throws -> HostedView {
            let window = HostedView(
                AppsScreen(
                    engine: RecordingApplicationsManager(), initialStage: .bentoSummary,
                    apps: AppsFixtures.apps,
                    leftovers: [
                        AppsFixtures.group("org.x.y", bytes: 10_400_000, files: ["Library/Caches/org.x.y"])
                    ],
                    installers: [
                        AppsFixtures.group(
                            "a.dmg", name: "a.dmg", bytes: 1_100_000_000, files: ["Downloads/a.dmg"])
                    ],
                    icons: FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })),
                size: NSSize(width: width, height: 720))
            await window.settle()
            _ = try await window.settledPixels()
            return window
        }

        /// What `window` draws in `column`: rows holding a pure white pixel make the title's lines, a gap of three
        /// rows or more starting a new one, and any light pixel more than four rows under the title's last line is
        /// text drawn below it.
        static func drawn(in window: HostedView, column: Column) throws -> Drawn {
            let host = window.host
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let scale = Double(rep.pixelsWide) / Double(host.bounds.width)
            var pixel = [Int](repeating: 0, count: rep.samplesPerPixel)
            func rowHolds(_ y: Int, _ test: ([Int]) -> Bool) -> Bool {
                column.x.contains { x in
                    rep.getPixel(&pixel, atX: Int(Double(x) * scale), y: Int(Double(y) * scale))
                    return test(Array(pixel.prefix(3)))
                }
            }
            let whiteRows = column.y.filter { rowHolds($0) { $0.allSatisfy { $0 >= 245 } } }
            let breaks = zip(whiteRows, whiteRows.dropFirst()).filter { $1 - $0 >= 3 }.count
            let below = (whiteRows.last ?? column.y.lowerBound) + 5
            let drawsBelow = (below..<column.y.upperBound).contains { y in rowHolds(y) { $0.contains { $0 >= 150 } } }
            return Drawn(titleLines: whiteRows.isEmpty ? 0 : breaks + 1, drawsBelowTitle: drawsBelow)
        }

        /// The share of the points in `box` that are blue, as the cards' icons are: blue well above red.
        static func blueShare(in window: HostedView, box: Column) throws -> Double {
            let host = window.host
            let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let scale = Double(rep.pixelsWide) / Double(host.bounds.width)
            var pixel = [Int](repeating: 0, count: rep.samplesPerPixel)
            var blue = 0
            for y in box.y {
                for x in box.x {
                    rep.getPixel(&pixel, atX: Int(Double(x) * scale), y: Int(Double(y) * scale))
                    if pixel[2] >= 150 && pixel[2] - pixel[0] >= 60 { blue += 1 }
                }
            }
            return Double(blue) / Double(box.x.count * box.y.count)
        }

        /// Whatever their text, both cards keep their icons at their top right, where the icons are drawn mostly blue
        /// (spec 2026-10-30-013, U5).
        @Test(arguments: [
            (947.0, [(x: 575..<605, y: 530..<565), (x: 848..<876, y: 530..<565)]),
            (1_100.0, [(x: 650..<680, y: 530..<565), (x: 972..<1_000, y: 530..<565)]),
        ])
        func eachCardKeepsItsIconAtItsTopRight(_ width: Double, _ icons: [Column]) async throws {
            try await preservingDefaults {
                let window = try await Self.bento(width: width)
                defer { window.close() }
                let shares = try icons.map { try Self.blueShare(in: window, box: $0) }

                #expect(shares.allSatisfy { $0 > 0.5 }, "\(shares)")
            }
        }

        /// At 947 points the installers card, whose title takes three lines, has no room for its description and shows
        /// its title whole; the leftovers card shows its title whole on two lines with its short description under it
        /// (R7.a; SPEC-CLARIFY-2026-12-01-002 shortened that description).
        @Test func aCardTooSmallForItsDescriptionShowsItsTitleWhole() async throws {
            try await preservingDefaults {
                let window = try await Self.bento(width: 947)
                defer { window.close() }
                let leftovers = try Self.drawn(in: window, column: (x: 390..<560, y: 520..<625))
                let installers = try Self.drawn(in: window, column: (x: 665..<830, y: 520..<625))

                #expect(leftovers == Drawn(titleLines: 2, drawsBelowTitle: true))
                #expect(installers == Drawn(titleLines: 3, drawsBelowTitle: false))
            }
        }

        /// At 1,100 points, where the bento is as wide as it gets, both cards show their titles on two lines and their
        /// descriptions under them (R7.b).
        @Test func aCardWithRoomShowsItsTitleAndItsDescription() async throws {
            try await preservingDefaults {
                let window = try await Self.bento(width: 1_100)
                defer { window.close() }
                let leftovers = try Self.drawn(in: window, column: (x: 418..<635, y: 520..<625))
                let installers = try Self.drawn(in: window, column: (x: 740..<955, y: 520..<625))

                #expect(leftovers == Drawn(titleLines: 2, drawsBelowTitle: true))
                #expect(installers == Drawn(titleLines: 2, drawsBelowTitle: true))
            }
        }
    }
}
