import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Checkup 3-State Bento Pillar Card (Waiting / Actively Scanning / Completed)

struct CheckupPillarCard: View {
    let pillar: CheckupScreen.PillarKind
    let width: CGFloat
    let height: CGFloat
    let stage: CheckupScreen.Stage
    let isScanning: Bool
    let isActivelyScanning: Bool
    let isDoneScanning: Bool
    @Binding var isEnabled: Bool
    /// Whether the card has a checkbox: only for what Run acts on.
    let canBeTicked: Bool
    /// Whether the card has a Review: not for a pillar the scan skipped.
    let canReview: Bool
    let liveSubtitle: String
    let metricValue: String
    let metricSubtitle: String
    let onReview: () -> Void

    @State private var isHovered = false

    var body: some View {
        ZStack {
            cardBackground

            if isActivelyScanning {
                activeScanningContent
            } else if isDoneScanning {
                completedCardContent
            } else {
                waitingCardContent
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isActivelyScanning
                        ? Color.white.opacity(0.28)
                        : (isHovered ? Color.white.opacity(0.24) : Color.white.opacity(0.14)),
                    lineWidth: 1.0
                )
        )
        .shadow(
            color: isActivelyScanning
                ? pillar.theme.primaryAccent.opacity(0.26)
                : Color.black.opacity(0.18),
            radius: isActivelyScanning ? 16 : 8,
            x: 0,
            y: 5
        )
        .onHover { hovering in
            isHovered = hovering
        }
    }

    // MARK: - Background

    @ViewBuilder
    private var cardBackground: some View {
        if isActivelyScanning {
            ZStack {
                pillar.activeScanGradient

                RadialGradient(
                    colors: [
                        Color.white.opacity(0.22),
                        Color.clear,
                    ],
                    center: .center,
                    startRadius: 10,
                    endRadius: 170
                )
            }
        } else {
            ZStack {
                Palette.hex(0x280A5C, alpha: 0.46)

                LinearGradient(
                    colors: [
                        Color.white.opacity(isHovered ? 0.14 : 0.10),
                        Color.white.opacity(isHovered ? 0.06 : 0.03),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
    }

    // MARK: - State 1: Waiting Card (Dark Purple Glass + Dimmed 3D Icon Clipped at Bottom)

    private var waitingCardContent: some View {
        ZStack(alignment: .topLeading) {
            // Large Translucent 3D Module Icon at Bottom-Center (lights up when scanned)
            VStack {
                Spacer(minLength: 0)
                HStack {
                    Spacer(minLength: 0)
                    active3DModuleArtwork(size: pillar.isTopRow ? 210 : 195)
                        .saturation(0.45)
                        .opacity(0.48)
                        .offset(y: pillar.isTopRow ? 34 : 58)
                    Spacer(minLength: 0)
                }
            }

            // Bottom subtle dark purple vignette over the bottom of the waiting card
            VStack {
                Spacer()
                LinearGradient(
                    colors: [
                        Color.clear,
                        Palette.hex(0x1B0342, alpha: 0.55),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 64)
            }

            // Top-Left Module Title
            Text(pillar.rawValue.translated)
                .font(.system(size: 15.5, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.92))
                .padding(.top, 18)
                .padding(.leading, 18)
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    // MARK: - State 2: Actively Scanning Card (Bright Gradient + Centered 3D Animated Artwork)

    private var activeScanningContent: some View {
        let iconSize: CGFloat = min(pillar.isTopRow ? 182 : 148, max(110, height - 115))

        return VStack(spacing: 0) {
            Text(
                (stage == .cleaning ? CheckupScreen.cleaningTitle : pillar.scanningTitle).translated
            )
            .font(.system(size: 24, weight: .bold))
            .foregroundColor(.white)
            .tracking(-0.3)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.top, pillar.isTopRow ? 24 : 16)
            .padding(.horizontal, 16)

            Spacer(minLength: 0)

            // Center 3D Animated Artwork
            AnimatedHEIFView(
                theme: pillar.theme,
                isScanning: true,
                size: iconSize,
                fallbackSymbol: pillar.icon
            )

            Spacer(minLength: 0)

            Text(liveSubtitle.translated)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(Color.black.opacity(0.65))
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 22)
                .padding(.bottom, pillar.isTopRow ? 18 : 14)
        }
        .frame(width: width, height: height)
    }

    // MARK: - State 3: Completed Card (Top-Right Lit-Up 3D Icon + Bottom-Left Metric)

    private var completedCardContent: some View {
        ZStack(alignment: .topLeading) {
            // Top-Right Corner Full-Color Lit-Up 3D Module Icon
            HStack {
                Spacer(minLength: 0)
                VStack {
                    active3DModuleArtwork(size: 136)
                        .offset(x: 28, y: -22)
                    Spacer(minLength: 0)
                }
            }

            // Foreground Header & Bottom Metric
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    if !isScanning && canBeTicked {
                        Checkbox(isChecked: $isEnabled, accentColor: pillar.theme.primaryAccent, size: 18)
                    }
                    Text(pillar.rawValue.translated)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.90))
                        .lineLimit(1)
                }
                .padding(.top, 18)
                .padding(.leading, 18)
                .padding(.trailing, 72)

                Spacer(minLength: 4)

                VStack(alignment: .leading, spacing: 4) {
                    Text(metricValue)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(isEnabled ? .white : Palette.white40)
                        .lineSpacing(1)
                        .lineLimit(2)
                        .minimumScaleFactor(0.78)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(alignment: .center, spacing: 8) {
                        Text(metricSubtitle.translated)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundColor(Color.white.opacity(0.70))
                            .lineLimit(1)

                        Spacer(minLength: 4)

                        if !isScanning && canReview {
                            Button(action: onReview) {
                                Text("Review")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 4)
                                    .background(
                                        Capsule()
                                            .fill(Color.white.opacity(isHovered ? 0.22 : 0.13))
                                            .overlay(
                                                Capsule()
                                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 18)
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    // MARK: - 3D Module Artwork Helper

    private func active3DModuleArtwork(size: CGFloat) -> some View {
        HeroArtworkView.staticArtwork(
            symbol: pillar.icon,
            primaryColor: pillar.theme.primaryAccent,
            secondaryColor: pillar.theme.secondaryAccent,
            size: size
        )
        .allowsHitTesting(false)
    }
}
