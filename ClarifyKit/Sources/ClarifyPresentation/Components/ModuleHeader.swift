import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Clarify Module Top Header Bar

public struct ModuleHeader: View {
    public let title: String
    public let subtitle: String
    public var backTitle: String?
    public var onBack: (() -> Void)?
    public var trailingContent: AnyView?

    public init(
        title: String,
        subtitle: String,
        backTitle: String? = nil,
        onBack: (() -> Void)? = nil,
        trailingContent: AnyView? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.backTitle = backTitle
        self.onBack = onBack
        self.trailingContent = trailingContent
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 16) {
            if let onBack = onBack {
                Button(action: onBack) {
                    HStack(spacing: 6) {
                        ZStack {
                            Circle()
                                .fill(Palette.white12)
                                .frame(width: 32, height: 32)
                            Circle()
                                .strokeBorder(Palette.white20, lineWidth: 1)
                                .frame(width: 32, height: 32)
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                        }
                        if let backTitle = backTitle {
                            Text(backTitle.translated)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(Palette.white75)
                        }
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(title.translated)
                    .font(.system(size: 32, weight: .light))
                    .foregroundColor(Palette.white92Header)
                    .tracking(-0.3)

                Text(subtitle.translated)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundColor(Palette.white72)
                    .lineLimit(2)
            }

            Spacer()

            if let trailing = trailingContent {
                trailing
            }
        }
        .padding(.horizontal, 36)
        .padding(.top, 26)
    }
}
