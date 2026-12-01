import AppKit
import ClarifyDomain
import SwiftUI

extension SettingsScreen {
    var scanningTabContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose the modules Checkup scans:")
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)

            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(ScanningModuleItem.allCases) { item in
                            scanningModuleRow(item)
                        }
                    }
                    .padding(18)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                // Bottom Action Bar for the modules
                HStack(spacing: 12) {
                    Text(
                        "\(Self.enabledModuleCount(enabledScanningNodes)) of \(ScanningModuleItem.allCases.count) modules on"
                    )
                    .font(.system(size: 11.5))
                    .foregroundColor(Color.white.opacity(0.58))

                    Spacer()

                    Button {
                        enabledScanningNodes = Self.resettingModules(
                            enabledScanningNodes, defaults: settings.defaultScanningNodes)
                        settings.saveEnabledScanningNodes(enabledScanningNodes)
                        SoundPlayer.play(.toggle)
                    } label: {
                        Text("Reset Defaults")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Color(red: 0.18, green: 0.62, blue: 1.0))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.08)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(Color(red: 0.15, green: 0.14, blue: 0.17))
            }
            .background(Color(red: 0.10, green: 0.10, blue: 0.11))
            .overlay(Rectangle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 20)
    }

    /// A module's switch, its artwork and its name.
    func scanningModuleRow(_ item: ScanningModuleItem) -> some View {
        HStack(spacing: 10) {
            Toggle(
                "",
                isOn: Binding(
                    get: { enabledScanningNodes.contains(item.nodeKey) },
                    set: { on in
                        enabledScanningNodes = Self.togglingModule(item.nodeKey, on: on, in: enabledScanningNodes)
                        settings.saveEnabledScanningNodes(enabledScanningNodes)
                        SoundPlayer.play(.toggle)
                    }
                )
            )
            .labelsHidden()
            .toggleStyle(.checkbox)

            IconTileBadge(
                symbol: IconCatalog.scanningModuleSymbol(item),
                primary: item.theme.primaryAccent,
                secondary: item.theme.secondaryAccent,
                size: 26
            )

            Text(item.rawValue.translated)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.white)
        }
    }

    /// The scanning set once module `key`'s switch turns `on`: only the module's own key changes. A key an earlier
    /// version saved for a sub-item stays as it was saved, unread (ADR-CLARIFY-2026-10-30-002).
    static func togglingModule(_ key: String, on: Bool, in nodes: Set<String>) -> Set<String> {
        var nodes = nodes
        if on {
            nodes.insert(key)
        } else {
            nodes.remove(key)
        }
        return nodes
    }

    /// The scanning set Reset Defaults leaves: the modules of `defaults`, and every other key `nodes` holds, as an
    /// earlier version saved it.
    static func resettingModules(_ nodes: Set<String>, defaults: Set<String>) -> Set<String> {
        let modules = Set(ScanningModuleItem.allCases.map(\.nodeKey))
        return defaults.union(nodes.subtracting(modules))
    }

    /// How many of the modules Checkup scans are on in `nodes`.
    static func enabledModuleCount(_ nodes: Set<String>) -> Int {
        ScanningModuleItem.allCases.filter { nodes.contains($0.nodeKey) }.count
    }
}
