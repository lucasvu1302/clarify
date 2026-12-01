import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Clarify Custom Circular Checkbox (CheckmarkChecked / CheckmarkUnchecked)

public struct Checkbox: View {
    @Binding public var isChecked: Bool
    public var accentColor: Color
    public var size: CGFloat

    public init(isChecked: Binding<Bool>, accentColor: Color = Palette.hex(0x28CD41), size: CGFloat = 20) {
        self._isChecked = isChecked
        self.accentColor = accentColor
        self.size = size
    }

    public var body: some View {
        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.72)) {
                isChecked.toggle()
            }
        } label: {
            ZStack {
                Circle()
                    .fill(
                        isChecked
                            ? LinearGradient(
                                colors: [accentColor, accentColor.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                            : LinearGradient(
                                colors: [Palette.white10, Palette.white05], startPoint: .top, endPoint: .bottom)
                    )
                    .frame(width: size, height: size)

                Circle()
                    .strokeBorder(
                        isChecked ? Palette.white40 : Palette.white25,
                        lineWidth: 1.2
                    )
                    .frame(width: size, height: size)

                if isChecked {
                    Image(systemName: "checkmark")
                        .font(.system(size: size * 0.54, weight: .bold))
                        .foregroundColor(.white)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}
