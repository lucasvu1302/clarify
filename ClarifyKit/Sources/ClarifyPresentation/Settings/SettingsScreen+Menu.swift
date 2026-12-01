import AppKit
import ClarifyDomain
import SwiftUI

extension SettingsScreen {
    // MARK: - Tab 3: Menu

    var menuTabContent: some View {
        HStack(spacing: 0) {
            VStack(spacing: 18) {
                IconTileBadge(
                    symbol: "menubar.rectangle",
                    primary: Palette.hex(0x3898FF),
                    secondary: Palette.hex(0x0066CC),
                    size: 96
                )

                HStack(spacing: 10) {
                    Text("Enable Menu")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)

                    Toggle("", isOn: $enableMenu)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .onChange(of: enableMenu) { _, val in
                            StatusBarMenuController.shared.syncStatusBarItem(enabled: val)
                            SoundPlayer.play(.toggle)
                        }
                }

                Button {
                    StatusBarMenuController.shared.showPopoverFromSettingsOrStatusItem()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "menubar.dock.rectangle")
                            .font(.system(size: 11))
                        Text("Open Menu Popover")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundColor(Color(red: 0.25, green: 0.68, blue: 1.0))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.08)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer()
            }
            .padding(.top, 52)
            .frame(width: 176)
            .background(Color(red: 0.10, green: 0.10, blue: 0.11))

            Divider().background(Color.white.opacity(0.10))

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Menu Bar")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(Color.white.opacity(enableMenu ? 0.92 : 0.45))

                    Text(
                        "Gives a quick look at this Mac's storage, memory, battery, CPU and network, with the processes using the most memory and CPU, and opens Clarify's screens."
                    )
                    .font(.system(size: 12))
                    .foregroundColor(Color.white.opacity(enableMenu ? 0.60 : 0.35))
                    .lineSpacing(1.5)
                }
                .padding(28)
            }
        }
    }
}
