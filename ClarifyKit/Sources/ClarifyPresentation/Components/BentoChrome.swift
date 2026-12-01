import SwiftUI

/// The top line of a module's results bento: Start Over on the left and the module's name in the middle.
struct StartOverHeader: View {
    let title: LocalizedStringKey
    let onStartOver: () -> Void

    var body: some View {
        ZStack {
            HStack {
                Button(action: onStartOver) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Start Over")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundColor(Color.white.opacity(0.88))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()
            }

            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.92))
        }
        .padding(.horizontal, 22)
        .padding(.top, 10)
    }
}

/// A bento card's Review button: white text, "Review" unless the card gives its own, on a translucent white rounded
/// rectangle.
struct BentoReviewButton: View {
    var title = Text("Review")
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            title
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A bento card's rounded background: dark and lightly outlined, unless a module gives its own fill and outline.
struct BentoCardBackground: View {
    var fill = Color.black.opacity(0.22)
    var stroke = Color.white.opacity(0.11)

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(fill)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(stroke, lineWidth: 1)
            )
    }
}

extension View {
    /// One of a module's results stages: as it appears, it hides the scan orb for `theme`, runs `prepare`, then tells
    /// the shell that the module shows its results.
    func resultsStageAppear(
        theme: ModuleTheme, onResultsStateChanged: ((Bool) -> Void)?, prepare: @escaping () -> Void = {}
    ) -> some View {
        onAppear {
            UbiquitousWindowCoordinator.shared.hide(for: theme)
            prepare()
            onResultsStateChanged?(true)
        }
    }
}
