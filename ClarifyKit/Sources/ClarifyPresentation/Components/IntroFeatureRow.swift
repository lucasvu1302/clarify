import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Clarify Intro Feature Category Pill Card (Legacy Helper)

public struct IntroFeatureRow: View {
    public let icon: String
    public let title: String
    public let accentColor: Color
    public var badgeText: String?

    public init(
        icon: String,
        title: String,
        accentColor: Color,
        badgeText: String? = nil
    ) {
        self.icon = icon
        self.title = title
        self.accentColor = accentColor
        self.badgeText = badgeText
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentColor, accentColor.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 28, height: 28)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                    )

                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.white)
            }

            Text(title.translated)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.white)

            if let badge = badgeText {
                Text(badge.translated)
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Palette.pink1))
            }
        }
    }
}
