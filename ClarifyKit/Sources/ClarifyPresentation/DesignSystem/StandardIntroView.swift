import AppKit
import ClarifyDomain
import ImageIO
import SwiftUI

// MARK: - Clarify Standard Intro Screen Layout (1:1 Match with Screenshots 1 & 3)

public struct IntroCategoryItem: Identifiable {
    public let id = UUID()
    public let fallbackSymbol: String
    public let title: String

    public init(fallbackSymbol: String, title: String) {
        self.fallbackSymbol = fallbackSymbol
        self.title = title
    }
}

public struct StandardIntroView<AccessoryContent: View>: View {
    public let theme: ModuleTheme
    public let title: String
    public let subtitle: String
    public let categories: [IntroCategoryItem]
    public var fallbackHeroSymbol: String
    public var showAuthorBadge: Bool
    public var buttonTitle: String
    public let onScan: () -> Void
    public let accessoryContent: AccessoryContent

    public init(
        theme: ModuleTheme,
        title: String,
        subtitle: String,
        categories: [IntroCategoryItem],
        fallbackHeroSymbol: String = "sparkles",
        showAuthorBadge: Bool = false,
        buttonTitle: String = "Scan",
        onScan: @escaping () -> Void,
        @ViewBuilder accessoryContent: () -> AccessoryContent
    ) {
        self.theme = theme
        self.title = title
        self.subtitle = subtitle
        self.categories = categories
        self.fallbackHeroSymbol = fallbackHeroSymbol
        self.showAuthorBadge = showAuthorBadge
        self.buttonTitle = buttonTitle
        self.onScan = onScan
        self.accessoryContent = accessoryContent()
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                Spacer(minLength: 40)

                // Main Center Row: Left 3D HEIF Artwork + Right Title, Subtitle & Category Icons
                HStack(alignment: .center, spacing: 26) {
                    AnimatedHEIFView(
                        theme: theme,
                        isScanning: false,
                        size: 356,
                        fallbackSymbol: fallbackHeroSymbol
                    )

                    VStack(alignment: .leading, spacing: 0) {
                        Text(title.translated)
                            .font(.system(size: 40, weight: .light))
                            .foregroundColor(.white)
                            .tracking(-0.3)
                            .padding(.bottom, 10)

                        Text(subtitle.translated)
                            .font(.system(size: 14.5, weight: .regular))
                            .foregroundColor(Color.white.opacity(0.76))
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: 330, alignment: .leading)
                            .padding(.bottom, 26)

                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(categories) { item in
                                HStack(spacing: 14) {
                                    IconTileBadge(
                                        symbol: item.fallbackSymbol,
                                        primary: theme.primaryAccent,
                                        secondary: theme.secondaryAccent,
                                        size: 28
                                    )

                                    Text(item.title.translated)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundColor(.white)
                                }
                            }
                        }

                        accessoryContent
                            .padding(.top, 18)
                    }
                    .frame(maxWidth: 350, alignment: .leading)
                }
                .padding(.horizontal, 28)
                .offset(y: -14)

                Spacer(minLength: 90)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Bottom Action Bar: Centered Ubiquitous Scan Button + Bottom-Right "by Lucas"
            ZStack(alignment: .bottom) {
                HStack {
                    Spacer()
                    UbiquitousButton(
                        mode: .action(title: buttonTitle),
                        theme: theme,
                        action: onScan
                    )
                    Spacer()
                }

                if showAuthorBadge {
                    HStack {
                        Spacer()
                        HStack(spacing: 6) {
                            Text("by")
                                .font(.system(size: 11.5, weight: .regular))
                                .foregroundColor(Color.white.opacity(0.65))
                            if let lionImg = AssetLoader.lucasLionBadgeImage {
                                Image(nsImage: lionImg)
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFit()
                                    .frame(width: 16, height: 16)
                                    .opacity(0.92)
                            }
                            Text("Lucas")
                                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                .foregroundColor(Color.white.opacity(0.88))
                        }
                    }
                    .padding(.trailing, 24)
                    .padding(.bottom, 16)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

public extension StandardIntroView where AccessoryContent == EmptyView {
    init(
        theme: ModuleTheme,
        title: String,
        subtitle: String,
        categories: [IntroCategoryItem],
        fallbackHeroSymbol: String = "sparkles",
        showAuthorBadge: Bool = false,
        buttonTitle: String = "Scan",
        onScan: @escaping () -> Void
    ) {
        self.init(
            theme: theme,
            title: title,
            subtitle: subtitle,
            categories: categories,
            fallbackHeroSymbol: fallbackHeroSymbol,
            showAuthorBadge: showAuthorBadge,
            buttonTitle: buttonTitle,
            onScan: onScan,
            accessoryContent: { EmptyView() }
        )
    }
}
