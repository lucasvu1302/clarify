import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Glassmorphic Card & Surface Modifiers

public struct GlassCardModifier: ViewModifier {
    public var cornerRadius: CGFloat
    public var padding: CGFloat
    public var isHovered: Bool
    public var isSelected: Bool
    public var tintColor: Color?

    public init(
        cornerRadius: CGFloat = 16,
        padding: CGFloat = 18,
        isHovered: Bool = false,
        isSelected: Bool = false,
        tintColor: Color? = nil
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.isHovered = isHovered
        self.isSelected = isSelected
        self.tintColor = tintColor
    }

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(isSelected ? Palette.white16 : (isHovered ? Palette.white12 : Palette.white07))

                    if let tint = tintColor {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [tint.opacity(isHovered ? 0.22 : 0.12), Color.clear],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                isSelected ? Palette.white40 : (isHovered ? Palette.white30 : Palette.white18),
                                Palette.white06,
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: isSelected ? 1.5 : 1.0
                    )
            )
            .shadow(
                color: Color.black.opacity(isHovered ? 0.28 : 0.16), radius: isHovered ? 18 : 10, x: 0,
                y: isHovered ? 8 : 4)
    }
}

public extension View {
    func clarifyCardStyle(
        cornerRadius: CGFloat = 16,
        padding: CGFloat = 18,
        isHovered: Bool = false,
        isSelected: Bool = false,
        tint: Color? = nil
    ) -> some View {
        self.modifier(
            GlassCardModifier(
                cornerRadius: cornerRadius,
                padding: padding,
                isHovered: isHovered,
                isSelected: isSelected,
                tintColor: tint
            )
        )
    }
}
