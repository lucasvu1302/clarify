import SwiftUI

/// The Language row of Settings › General, drawn like the tab's links: Same as macOS or a language Clarify ships, each
/// named in itself. A new choice asks right away whether to restart; after Later, the row says when the language
/// changes and keeps a Restart Now link (ADR-CLARIFY-2026-10-26-004).
public struct LanguageSettingView: View {
    private let coordinator: LanguageCoordinator
    @State private var confirmingRestart = false

    public init(coordinator: LanguageCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("", selection: choice) {
                Text("Same as macOS").tag(String?.none)
                ForEach(coordinator.available, id: \.self) { code in
                    Text(verbatim: coordinator.name(of: code)).tag(String?.some(code))
                }
            }
            .labelsHidden()
            .frame(width: 160, alignment: .leading)

            if coordinator.waitsForRestart {
                Text("Clarify changes its language the next time it opens.")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    coordinator.restart()
                } label: {
                    Text("Restart Now")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Color(red: 0.18, green: 0.62, blue: 1.0))
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if let error = coordinator.restartError {
                Text("Clarify couldn't open itself again: \(error)")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(red: 1.0, green: 0.27, blue: 0.23))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .alert("Restart Clarify in the new language?", isPresented: $confirmingRestart) {
            Button("Restart Now") {
                coordinator.restart()
            }
            Button("Later", role: .cancel) {}
        } message: {
            Text("Menus, notifications and permission prompts change language when Clarify opens again.")
        }
    }

    /// Saving a new choice asks right away whether to restart.
    private var choice: Binding<String?> {
        Binding {
            coordinator.chosen
        } set: { code in
            coordinator.choose(code)
            confirmingRestart = coordinator.waitsForRestart
        }
    }
}
