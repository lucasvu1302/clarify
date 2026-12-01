import AppKit
import SwiftUI

/// A Protection card's artwork: draws a crisp SF Symbol hero or frosted glass squircle badge
/// (ADR-CLARIFY-2026-11-30-003, ADR-CLARIFY-2026-11-26-002).
struct SecurityCardArtwork: View {
    enum Style {
        /// The malware card's large picture, alone in the middle of the card.
        case hero
        /// A card's icon at its top right, on a glass tile.
        case tile
    }

    let symbol: String
    let size: CGFloat
    var style: Style = .tile
    /// The glow under the picture, if any.
    var glow: Color? = nil

    var body: some View {
        switch style {
        case .hero:
            Image(systemName: symbol)
                .font(.system(size: size * 0.72, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .shadow(color: glow ?? .clear, radius: 18, x: 0, y: 6)
        case .tile:
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: size, height: size)
                .background(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                )
        }
    }
}
