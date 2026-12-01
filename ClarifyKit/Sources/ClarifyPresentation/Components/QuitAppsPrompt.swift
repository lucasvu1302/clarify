import AppKit
import ClarifyDomain
import SwiftUI

/// What a step shows while apps whose files it cleans are open: each app with its icon, its name and Quit, then Ignore,
/// Cancel for a step that offers it, and Quit All (ADR-CLARIFY-2026-11-30-003). The prompt asks no app anything itself:
/// its buttons call the step's actions, which go through `AppQuitting`, and its buttons are off while a request to quit
/// runs.
struct QuitAppsPrompt: View {
    let apps: [RunningApp]
    /// Why the step asks, under the title: each step says what it cleans, and nil shows no line.
    var message: Text? = Text("Please quit the following applications to clean all of their related items:")
    /// What Ignore says, so it names what the step does while an app stays open, as Upkeep's Skip
    /// (ADR-CLARIFY-2026-10-29-004).
    var ignoreTitle = Text("Ignore")
    /// Each app's icon, from the step's icon cache.
    let icon: (RunningApp) -> NSImage
    /// The step's color, which fills Quit All.
    let accent: Color
    let isQuitting: Bool
    let onQuit: (RunningApp) -> Void
    let onQuitAll: () -> Void
    let onIgnore: () -> Void
    /// What Cancel does, for a step that offers it: drop the step and keep everything as it was.
    var onCancel: (() -> Void)? = nil

    static let width: CGFloat = 520

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Some applications should be quit.")
                    .font(.system(size: 15, weight: .semibold))
                if let message {
                    message
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(Color.white.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 16)

            separator

            ForEach(apps, id: \.promptRowID) { app in
                HStack(spacing: 12) {
                    Image(nsImage: icon(app))
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 32, height: 32)
                    Text(verbatim: app.name)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    button(Text("Quit"), prominent: false) { onQuit(app) }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 10)

                separator
            }

            HStack(spacing: 10) {
                button(ignoreTitle, prominent: false, action: onIgnore)
                Spacer()
                if let onCancel {
                    button(Text("Cancel"), prominent: false, action: onCancel)
                }
                button(Text("Quit All"), prominent: true, action: onQuitAll)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
        }
        .foregroundColor(.white)
        .frame(width: Self.width)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.16, green: 0.10, blue: 0.16).opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.35), radius: 24, x: 0, y: 10)
        .disabled(isQuitting)
        .opacity(isQuitting ? 0.85 : 1)
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(height: 1)
    }

    private func button(_ title: Text, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(prominent ? accent : Color.white.opacity(0.14))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension RunningApp {
    /// One row for each copy: two copies of an app share a bundle id, never a path.
    fileprivate var promptRowID: String { bundleID + "\n" + (path ?? "") }
}

/// What a step shows behind its quit prompt: a dark scrim that takes every click, so the list, its ticks and its
/// buttons stay as they are while the prompt waits (ADR-CLARIFY-2026-11-30-003).
struct QuitAppsPromptScrim: View {
    var body: some View {
        Color.black.opacity(0.45)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {}
    }
}
