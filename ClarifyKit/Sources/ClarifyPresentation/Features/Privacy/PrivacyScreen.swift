import ClarifyDomain
import SwiftUI

/// Privacy's screen: the browser and system traces Clarify counted, each source with where to clear it. Clarify
/// clears none of them here, so the screen has nothing to tick and no Remove (ADR-CLARIFY-2026-10-29-004).
public struct PrivacyScreen: View {
    public enum Stage: Equatable {
        case intro
        case scanning
        case results
    }

    @State private var stage: Stage = .intro
    @State private var scanProgress: Double = 0.0
    @State private var items: [PrivacyItem] = []
    @State private var activeSource: PrivacyItem.Source = .safari

    private let engine: any PrivacyScanning
    private let theme: ModuleTheme = .privacy

    public init(engine: any PrivacyScanning) {
        self.engine = engine
    }

    public var body: some View {
        VStack(spacing: 0) {
            switch stage {
            case .intro:
                introContent
            case .scanning:
                scanningContent
            case .results:
                resultsSplitContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Where to clear a source's traces, as Clarify clears none of them here.
    static func clearNote(for source: PrivacyItem.Source) -> String {
        switch source {
        case .safari: String(localized: "Clear it in Safari › History › Clear History.")
        case .chrome: String(localized: "Clear it in Chrome’s settings.")
        case .recentItems: String(localized: "Clear it in the Apple menu › Recent Items › Clear Menu.")
        case .wifiNetworks: String(localized: "Forget networks in System Settings › Wi-Fi.")
        }
    }

    // MARK: - Stage 1: Intro Screen

    private var introContent: some View {
        VStack(spacing: 0) {
            ModuleHeader(
                title: "Privacy",
                subtitle:
                    "Stay in control of your browsing history, cookies, recent items, and Wi-Fi networks."
            )

            Spacer()

            HStack(alignment: .center, spacing: 48) {
                VStack(alignment: .leading, spacing: 14) {
                    IntroFeatureRow(
                        icon: "safari.fill",
                        title: "Browsing & Search History",
                        accentColor: theme.primaryAccent
                    )
                    IntroFeatureRow(
                        icon: "hand.raised.square.fill",
                        title: "Application Permissions",
                        accentColor: Palette.hex(0x00E5FF)
                    )
                    IntroFeatureRow(
                        icon: "wifi.circle.fill",
                        title: "Wi-Fi & Recent Items Lists",
                        accentColor: Palette.yellow1
                    )
                }
                .frame(maxWidth: 440)

                HeroArtworkView(
                    symbol: "eye.slash.circle.fill",
                    primaryColor: theme.primaryAccent,
                    secondaryColor: theme.secondaryAccent,
                    isAnimating: false
                )
            }
            .padding(.horizontal, 44)

            Spacer()

            UbiquitousButton(
                mode: .action(title: "Scan"),
                theme: theme,
                action: startScan
            )
            .padding(.bottom, 18)
        }
    }

    // MARK: - Stage 2: Scanning Screen

    private var scanningContent: some View {
        VStack(spacing: 0) {
            ModuleHeader(
                title: "Looking for privacy traces...",
                subtitle: "Checking Safari, Chrome, Recent Items and Wi-Fi networks..."
            )

            Spacer()

            HeroArtworkView(
                symbol: "eye.slash.circle.fill",
                primaryColor: theme.primaryAccent,
                secondaryColor: theme.secondaryAccent,
                isAnimating: true
            )

            Spacer()

            UbiquitousButton(
                mode: .progress(fraction: scanProgress),
                theme: theme
            ) {
                withAnimation { stage = .intro }
            }
            .padding(.bottom, 18)
        }
    }

    // MARK: - Stage 3: Split Inspector Results

    private var resultsSplitContent: some View {
        let sourceItems = items.filter { $0.source == activeSource }

        return VStack(spacing: 0) {
            ModuleHeader(
                title: "Privacy",
                subtitle: String(localized: "\(items.reduce(0) { $0 + $1.itemCount }) privacy traces found."),
                backTitle: "Start Over",
                onBack: {
                    withAnimation { stage = .intro }
                }
            )

            HStack(spacing: 16) {
                // Left Pane: Privacy Sources
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(PrivacyItem.Source.allCases) { source in
                        let sItems = items.filter { $0.source == source }
                        if !sItems.isEmpty {
                            let isSelected = activeSource == source
                            let totalCount = sItems.reduce(0) { $0 + $1.itemCount }

                            HStack(spacing: 10) {
                                Image(systemName: source.icon)
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(isSelected ? .white : theme.primaryAccent)
                                    .frame(width: 22)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(source.rawValue.translated)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Text(verbatim: ThemeStyle.itemCount(totalCount))
                                        .font(.system(size: 11))
                                        .foregroundColor(Palette.white72)
                                }
                                Spacer()
                            }
                            .padding(11)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(isSelected ? theme.primaryAccent.opacity(0.28) : Palette.white05)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(isSelected ? Palette.white40 : Palette.white10, lineWidth: 1)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .onTapGesture {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    activeSource = source
                                }
                            }
                        }
                    }
                    Spacer()
                }
                .frame(width: 265)
                .clarifyCardStyle(cornerRadius: 16, padding: 12)

                // Right Pane: the source's traces, and where to clear them
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(activeSource.rawValue.translated)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.white)
                        Text(verbatim: Self.clearNote(for: activeSource))
                            .font(.system(size: 11.5))
                            .foregroundColor(Palette.white72)
                    }
                    .padding(.horizontal, 4)

                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(sourceItems) { item in
                                HStack(spacing: 14) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(theme.primaryAccent.opacity(0.22))
                                            .frame(width: 36, height: 36)
                                        Image(systemName: item.source.icon)
                                            .font(.system(size: 16, weight: .semibold))
                                            .foregroundColor(.white)
                                    }

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name.translated)
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundColor(.white)
                                        Text(item.subtitle)
                                            .font(.system(size: 11.5))
                                            .foregroundColor(Palette.white60)
                                            .lineLimit(1)
                                    }

                                    Spacer()

                                    Text(verbatim: ThemeStyle.itemCount(item.itemCount))
                                        .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                        .foregroundColor(theme.primaryAccent)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(Palette.white08))
                                }
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.white06))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.white10, lineWidth: 1))
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .clarifyCardStyle(cornerRadius: 16, padding: 14)
            }
            .padding(.horizontal, 36)
            .padding(.top, 14)
            .padding(.bottom, 18)
        }
    }

    private func startScan() {
        withAnimation {
            stage = .scanning
            scanProgress = 0.35
        }
        Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            let res = await engine.scanPrivacyTraces()
            await MainActor.run {
                self.items = res.items
                self.activeSource =
                    PrivacyItem.Source.allCases.first { source in
                        res.items.contains { $0.source == source }
                    } ?? .safari
                self.scanProgress = 1.0
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    self.stage = .results
                }
            }
        }
    }
}
