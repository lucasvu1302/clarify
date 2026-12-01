import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Clarify Standard Scanning Screen Layout (with 3D ScanProgress.heif)

public struct StandardScanningView: View {
    public let theme: ModuleTheme
    public let title: String
    public let subtitle: String
    public let progress: Double
    public var fallbackSymbol: String
    public let onStop: () -> Void

    public init(
        theme: ModuleTheme,
        title: String,
        subtitle: String,
        progress: Double,
        fallbackSymbol: String = "sparkles",
        onStop: @escaping () -> Void
    ) {
        self.theme = theme
        self.title = title
        self.subtitle = subtitle
        self.progress = progress
        self.fallbackSymbol = fallbackSymbol
        self.onStop = onStop
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 18) {
                Spacer()

                AnimatedHEIFView(
                    theme: theme,
                    isScanning: true,
                    size: 320,
                    fallbackSymbol: fallbackSymbol
                )

                Text(title.translated)
                    .font(.system(size: 28, weight: .light))
                    .foregroundColor(.white)

                Text(subtitle.translated)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundColor(Palette.white72)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 60)

                Spacer(minLength: 110)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            UbiquitousButton(
                mode: .scanning(progress: progress),
                theme: theme,
                action: onStop
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
