import ClarifyDomain
import SwiftUI

extension LiveMonitorScreen {
    // MARK: - 2. Bottom-Left Section: "9 Recommendations" + "View All" / "Hide All"

    var recommendationsSection: some View {
        let activeRec = recommendations[currentRecIndex % recommendations.count]

        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(recommendations.count) Recommendations")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.68))

                Spacer()

                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                        isExpandedRecommendations.toggle()
                    }
                } label: {
                    Text(isExpandedRecommendations ? "Hide All" : "View All")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 2)

            if isExpandedRecommendations {
                // Expanded In-Place Scrollable Recommendations List
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 12) {
                        ForEach(recommendations) { item in
                            expandedRecommendationCard(for: item)
                        }
                    }
                    .padding(.bottom, 24)
                }
                .frame(width: 304)
                .frame(maxHeight: 315)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                // 3-Layer Stacked Card Deck
                ZStack(alignment: .top) {
                    // Bottom deck layer 2
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(red: 0.24, green: 0.21, blue: 0.34).opacity(0.48))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
                        )
                        .frame(width: 248, height: 108)
                        .offset(y: 16)

                    // Middle deck layer 1
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(red: 0.25, green: 0.22, blue: 0.35).opacity(0.72))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
                        )
                        .frame(width: 276, height: 108)
                        .offset(y: 8)

                    // Front active recommendation card
                    Button {
                        open(activeRec)
                    } label: {
                        HStack(spacing: 14) {
                            recommendationIcon(for: activeRec)

                            VStack(alignment: .leading, spacing: 5) {
                                Text(activeRec.title.translated)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)

                                Text(activeRec.subtitle.translated)
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundColor(Color.white.opacity(0.68))
                                    .lineSpacing(1.5)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }

                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 18)
                        .frame(width: 304, height: 108)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.25, green: 0.22, blue: 0.35).opacity(0.96),
                                            Color(red: 0.29, green: 0.26, blue: 0.39).opacity(0.96),
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: 126, alignment: .top)
                .transition(.opacity)
            }
        }
    }

    func expandedRecommendationCard(for item: RecommendationItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                recommendationIcon(for: item)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title.translated)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)

                    Text(item.subtitle.translated)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(Color.white.opacity(0.68))
                        .lineSpacing(1.5)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }

            HStack {
                Spacer()

                Button {
                    open(item)
                } label: {
                    Text(item.actionTitle.translated)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Color.black.opacity(0.86))
                        .padding(.horizontal, 13)
                        .frame(height: 24)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.94))
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .frame(width: 304)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.24, green: 0.21, blue: 0.34).opacity(0.96),
                            Color(red: 0.22, green: 0.19, blue: 0.31).opacity(0.96),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.11), lineWidth: 1)
        )
    }

    /// Opens what `item` recommends: its screen, or Screen Cleaning Mode's window, after which the deck moves on to the
    /// next recommendation, as the sheet that window replaces did.
    func open(_ item: RecommendationItem) {
        if let target = item.targetSection {
            onSelectSection?(target)
        } else {
            openScreenCleaning()
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                currentRecIndex = (currentRecIndex + 1) % recommendations.count
            }
        }
    }

    func recommendationIcon(for item: RecommendationItem) -> some View {
        let recTheme = (item.targetSection ?? .checkup).theme
        return IconTileBadge(
            symbol: item.fallbackSymbol,
            primary: recTheme.primaryAccent,
            secondary: recTheme.secondaryAccent,
            size: 36
        )
    }
}
