import SwiftUI

/// One of Junk Sweep's four small bento cards: what it found and its icon, then Review, and Clean when the card has it.
struct JunkSweepCompactBentoCard<Icon: View>: View {
    /// The found line, already localized with its size.
    let title: String
    /// Whether Clean has anything ticked to clean.
    var canClean = true
    /// The action button's words: Clean, or Open Trash on the Trash's card, which Clarify never cleans.
    var cleanTitle: LocalizedStringKey = "Clean"
    var onClean: (() -> Void)?
    let onReview: () -> Void
    @ViewBuilder let icon: () -> Icon

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Text(verbatim: title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)
                    .lineSpacing(2)

                Spacer()

                icon()
            }

            Spacer()

            if let onClean {
                HStack(spacing: 8) {
                    Spacer()
                    BentoReviewButton(action: onReview)
                    JunkSweepBentoCleanButton(title: cleanTitle, isEnabled: canClean, action: onClean)
                }
            } else {
                HStack {
                    Spacer()
                    BentoReviewButton(action: onReview)
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground.cleanup)
    }
}

/// A Cleanup bento card's Clean button: dark green text on white.
struct JunkSweepBentoCleanButton: View {
    var title: LocalizedStringKey = "Clean"
    /// Off, and dimmed, when nothing in the card's scope is ticked.
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(Color(red: 0.04, green: 0.22, blue: 0.04))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
    }
}

extension BentoCardBackground {
    /// Junk Sweep's lighter card background, over its green wash.
    static let cleanup = BentoCardBackground(fill: Color.white.opacity(0.10), stroke: Color.white.opacity(0.16))
}

/// A Cleanup bento card's icon: a white SF Symbol, or text such as the terminal's `>_`, on a tile drawn in code, as
/// Clarify ships no artwork (ADR-CLARIFY-2026-10-24-002). The tile is Junk Sweep's green while its card has not been
/// reviewed, and frosted glass once its Review has opened: a 14% white over the card, its symbol a dimmed white and
/// its shadow lighter (spec 30-012, R2).
struct JunkSweepBentoIcon: View {
    private let symbol: String?
    private let text: String?
    private let size: CGFloat
    private let reviewed: Bool

    init(systemName: String, size: CGFloat = 44, reviewed: Bool) {
        symbol = systemName
        text = nil
        self.size = size
        self.reviewed = reviewed
    }

    init(text: String, size: CGFloat = 44, reviewed: Bool) {
        symbol = nil
        self.text = text
        self.size = size
        self.reviewed = reviewed
    }

    var body: some View {
        let radius = size * 0.24
        let tile = RoundedRectangle(cornerRadius: radius, style: .continuous)
        ZStack {
            if reviewed {
                tile.fill(Color.white.opacity(0.14))
            } else {
                tile.fill(
                    LinearGradient(
                        colors: [ModuleTheme.junkSweep.primaryAccent, ModuleTheme.junkSweep.secondaryAccent],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            tile.strokeBorder(Color.white.opacity(reviewed ? 0.22 : 0.35), lineWidth: 0.8)
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundColor(Color.white.opacity(reviewed ? 0.75 : 1))
            } else if let text {
                Text(verbatim: text)
                    .font(.system(size: size * 0.34, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.white.opacity(reviewed ? 0.75 : 1))
                    .offset(x: -size * 0.12, y: -size * 0.12)
            }
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(reviewed ? 0.18 : 0.35), radius: 5, x: 0, y: 3)
    }
}
