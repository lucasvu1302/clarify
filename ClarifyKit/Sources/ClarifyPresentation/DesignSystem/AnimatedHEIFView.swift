import ClarifyDomain
import SwiftUI

// MARK: - Module Hero Artwork

/// The module's hero artwork. It was ported to play the module's 60-frame HEIF sequence, but Clarify ships none, so it
/// always draws the artwork in code, animated while the module scans.
public struct AnimatedHEIFView: View {
    public let theme: ModuleTheme
    public var isScanning: Bool
    public var size: CGFloat
    public var fallbackSymbol: String

    public init(
        theme: ModuleTheme,
        isScanning: Bool = false,
        size: CGFloat = 340,
        fallbackSymbol: String = "sparkles"
    ) {
        self.theme = theme
        self.isScanning = isScanning
        self.size = size
        self.fallbackSymbol = fallbackSymbol
    }

    public var body: some View {
        ZStack {
            HeroArtworkView(
                symbol: fallbackSymbol,
                primaryColor: theme.primaryAccent,
                secondaryColor: theme.secondaryAccent,
                isAnimating: isScanning,
                size: min(size, 280)
            )
            .frame(width: size, height: size)
        }
        .frame(width: size, height: size)
    }
}
