import AppKit
import ClarifyDomain
import SwiftUI

extension SettingsScreen {
    /// What the tab says above its lists: Checkup leaves out an item in any category, and the categories only group
    /// the list (ADR-CLARIFY-2026-10-30-002).
    static let ignoreListIntro =
        "Checkup leaves these items out of its scan results, whatever their category. The categories only group the list."

    var ignoreListTabContent: some View {
        let currentPaths = ignoredPathsByCategory[selectedIgnoreCategory.rawValue] ?? []

        return VStack(alignment: .leading, spacing: 14) {
            Text(Self.ignoreListIntro.translated)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.white)

            HStack(spacing: 12) {
                // Left Category Column
                VStack(spacing: 0) {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 2) {
                            ForEach(IgnoreListCategory.allCases) { cat in
                                let isSelected = selectedIgnoreCategory == cat
                                let count = (ignoredPathsByCategory[cat.rawValue] ?? []).count
                                Button {
                                    selectedIgnoreCategory = cat
                                    selectedIgnoredPath = nil
                                    SoundPlayer.play(.toggle)
                                } label: {
                                    HStack(spacing: 10) {
                                        IconTileBadge(
                                            symbol: IconCatalog.ignoreCategorySymbol(cat),
                                            primary: cat.theme.primaryAccent,
                                            secondary: cat.theme.secondaryAccent,
                                            size: 24
                                        )

                                        Text(cat.rawValue.translated)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundColor(.white)

                                        Spacer()

                                        if count > 0 {
                                            Text("\(count)")
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundColor(.white.opacity(0.85))
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 1.5)
                                                .background(Capsule().fill(Color.white.opacity(0.18)))
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
                                    .background(
                                        isSelected
                                            ? Color(red: 0.11, green: 0.40, blue: 0.76) : Color.white.opacity(0.001)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }

                    // Bottom Bar of Left Pane
                    HStack {
                        Spacer()
                        Menu {
                            Button("Clear \(selectedIgnoreCategory.rawValue.translated) Ignore List") {
                                Self.clearIgnoreList(
                                    selectedIgnoreCategory.rawValue, in: &ignoredPathsByCategory, icons: ignoreListIcons
                                )
                                settings.saveIgnoredPaths(ignoredPathsByCategory)
                                selectedIgnoredPath = nil
                            }
                            Divider()
                            Button("Clear All Ignore Lists") {
                                Self.clearAllIgnoreLists(&ignoredPathsByCategory, icons: ignoreListIcons)
                                settings.saveIgnoredPaths(ignoredPathsByCategory)
                                selectedIgnoredPath = nil
                            }
                        } label: {
                            Image(systemName: "chevron.down.square.fill")
                                .font(.system(size: 14))
                                .foregroundColor(Color.white.opacity(0.55))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .padding(.trailing, 8)
                    }
                    .frame(height: 30)
                    .background(Color(red: 0.17, green: 0.16, blue: 0.18))
                }
                .frame(width: 196)
                .background(Color(red: 0.10, green: 0.10, blue: 0.11))
                .overlay(Rectangle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))

                // Right Excluded Items Pane
                VStack(spacing: 0) {
                    if currentPaths.isEmpty {
                        VStack(spacing: 10) {
                            Spacer()
                            Text("Add a file or folder, and Checkup\nleaves it out of its scan results.")
                                .font(.system(size: 13))
                                .foregroundColor(Color.white.opacity(0.52))
                                .multilineTextAlignment(.center)
                                .lineSpacing(2)

                            Button {
                                addPathViaOpenPanel()
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "plus.circle.fill")
                                    Text("Choose File or Folder...")
                                }
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Color(red: 0.25, green: 0.68, blue: 1.0))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.07)))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Spacer()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            VStack(spacing: 2) {
                                ForEach(currentPaths, id: \.self) { path in
                                    let isSel = selectedIgnoredPath == path
                                    HStack(spacing: 10) {
                                        Image(nsImage: ignoreListIcons.icon(forFile: path))
                                            .resizable()
                                            .frame(width: 22, height: 22)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(URL(fileURLWithPath: path).lastPathComponent)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundColor(.white)
                                            Text(path)
                                                .font(.system(size: 11))
                                                .foregroundColor(Color.white.opacity(0.55))
                                                .lineLimit(1)
                                        }
                                        Spacer()

                                        Button {
                                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                        } label: {
                                            Image(systemName: "magnifyingglass.circle.fill")
                                                .font(.system(size: 14))
                                                .foregroundColor(Color.white.opacity(0.65))
                                        }
                                        .buttonStyle(.plain)
                                        .help("Reveal in Finder")
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(height: 40)
                                    .background(
                                        isSel ? Color(red: 0.11, green: 0.40, blue: 0.76) : Color.white.opacity(0.001)
                                    )
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        selectedIgnoredPath = path
                                    }
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }

                    // Bottom Bar of Right Pane with [ + | - ] Buttons
                    HStack(spacing: 0) {
                        Spacer()

                        HStack(spacing: 0) {
                            Button {
                                addPathViaOpenPanel()
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 26, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help("Add File or Folder to Ignore List")

                            Rectangle()
                                .fill(Color.black.opacity(0.35))
                                .frame(width: 1, height: 14)

                            Button {
                                if let sel = selectedIgnoredPath {
                                    Self.removeIgnoredPath(
                                        sel, from: selectedIgnoreCategory.rawValue, in: &ignoredPathsByCategory,
                                        icons: ignoreListIcons)
                                    settings.saveIgnoredPaths(ignoredPathsByCategory)
                                    selectedIgnoredPath = nil
                                    SoundPlayer.play(.toggle)
                                }
                            } label: {
                                Image(systemName: "minus")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(selectedIgnoredPath != nil ? .white : Color.white.opacity(0.35))
                                    .frame(width: 26, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(selectedIgnoredPath == nil)
                            .help("Remove Selected Item from Ignore List")
                        }
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.18)))
                        .padding(.trailing, 8)
                    }
                    .frame(height: 30)
                    .background(Color(red: 0.17, green: 0.16, blue: 0.18))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.10, green: 0.10, blue: 0.11))
                .overlay(Rectangle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            }

            // Bottom Warning Line
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundColor(.yellow)
                Text("All changes take effect after a new scan")
                    .font(.system(size: 12.5))
                    .foregroundColor(Color.white.opacity(0.88))
            }
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 20)
    }

    /// Takes `path` out of `category`'s ignore list and lets go of its icon.
    static func removeIgnoredPath(
        _ path: String, from category: String, in lists: inout [String: [String]], icons: FileIconCache
    ) {
        icons.removeIcon(forFile: path)
        lists[category]?.removeAll { $0 == path }
    }

    /// Empties `category`'s ignore list and lets go of the icons of the paths it held.
    static func clearIgnoreList(_ category: String, in lists: inout [String: [String]], icons: FileIconCache) {
        for path in lists[category] ?? [] {
            icons.removeIcon(forFile: path)
        }
        lists[category] = []
    }

    /// Empties every ignore list and lets go of every icon.
    static func clearAllIgnoreLists(_ lists: inout [String: [String]], icons: FileIconCache) {
        icons.removeAll()
        lists = [:]
    }

    func addPathViaOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = String(localized: "Add to Ignore List")
        panel.level = .modalPanel
        if panel.runModal() == .OK {
            var arr = ignoredPathsByCategory[selectedIgnoreCategory.rawValue] ?? []
            for url in panel.urls where !arr.contains(url.path) {
                arr.append(url.path)
            }
            ignoredPathsByCategory[selectedIgnoreCategory.rawValue] = arr
            settings.saveIgnoredPaths(ignoredPathsByCategory)
            selectedIgnoredPath = panel.urls.last?.path
            SoundPlayer.play(.toggle)
        }
    }
}
