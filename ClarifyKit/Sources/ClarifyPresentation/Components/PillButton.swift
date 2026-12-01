import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Clarify Translucent Pill Button

public struct PillButton: View {
    public let title: String
    public var icon: String?
    public var isPrimary: Bool
    public var tint: Color
    public let action: () -> Void

    @State private var isHovered = false

    public init(
        title: String,
        icon: String? = nil,
        isPrimary: Bool = false,
        tint: Color = Palette.pink1,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.isPrimary = isPrimary
        self.tint = tint
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(title.translated)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(
                        isPrimary
                            ? LinearGradient(
                                colors: [tint, tint.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing)
                            : LinearGradient(
                                colors: [
                                    isHovered ? Palette.white25 : Palette.white15,
                                    isHovered ? Palette.white18 : Palette.white10,
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                    )
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        LinearGradient(
                            colors: [Palette.white40, Palette.white10],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
            .scaleEffect(isHovered ? 1.03 : 1.0)
            .animation(.easeOut(duration: 0.15), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}
