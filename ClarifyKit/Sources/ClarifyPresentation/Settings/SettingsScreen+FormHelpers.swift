import AppKit
import ClarifyDomain
import SwiftUI

extension SettingsScreen {
    // MARK: - Shared Form Helpers

    func settingsFormRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: 20) {
            Text(label.translated)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 132, alignment: .leading)

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func settingsToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title.translated)
                .font(.system(size: 13, weight: .regular))
                .foregroundColor(Color.white.opacity(0.92))
                .padding(.leading, 4)
        }
        .toggleStyle(.checkbox)
    }

    func settingsInfoBadge(_ helpText: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.white.opacity(0.18))
                .frame(width: 15, height: 15)
            Text("i")
                .font(.system(size: 10, weight: .bold, design: .serif))
                .foregroundColor(.white)
        }
        .help(helpText.translated)
    }
}
