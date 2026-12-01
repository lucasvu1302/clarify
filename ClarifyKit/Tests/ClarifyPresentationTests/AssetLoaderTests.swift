import AppKit
import Foundation
import Testing

@testable import ClarifyPresentation

@Suite("Asset loader")
struct AssetLoaderTests {
    /// The footer's lion badge decodes from the drawing the app carries, so About never shows an empty badge.
    @Test func theLionBadgeDecodesFromItsDrawing() throws {
        let badge = try #require(AssetLoader.lucasLionBadgeImage)
        #expect(badge.size.width > 0 && badge.size.height > 0)
    }
}
