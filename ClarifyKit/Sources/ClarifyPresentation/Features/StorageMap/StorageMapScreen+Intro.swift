import AppKit
import ClarifyDomain
import SwiftUI

extension StorageMapScreen {
    // MARK: - Stage 1: Intro Screen

    var resolvedTargetURL: URL {
        customFolderURL ?? URL(fileURLWithPath: "/")
    }

    var resolvedTargetDisplayName: String {
        if let custom = customFolderURL {
            return custom.lastPathComponent.isEmpty ? custom.path : custom.lastPathComponent
        }
        return startupDiskName
    }

    /// The startup disk's own name once a scan has read it with its capacity; until then "Startup Disk", never a name
    /// made up for it. The intro reads nothing as it appears, as no screen starts work when the shell mounts it.
    var startupDiskName: String {
        volumeMetrics?.volumeName ?? String(localized: "Startup Disk")
    }

    var introContent: some View {
        StandardIntroView(
            theme: theme,
            title: "Storage Map",
            subtitle: "See which folders take the most space, drawn as bubbles, and move what you pick to the Trash.",
            categories: [
                IntroCategoryItem(
                    fallbackSymbol: "internaldrive.fill",
                    title: "Visual Storage Map"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "doc.text.magnifyingglass",
                    title: "Includes Hidden Files"
                ),
                IntroCategoryItem(
                    fallbackSymbol: "folder.fill",
                    title: "Large Folders Overview"
                ),
            ],
            fallbackHeroSymbol: IconCatalog.sectionSymbol(.storageMap),
            buttonTitle: "Scan",
            onScan: startScan
        ) {
            storageMapTargetDropdownButton
                .padding(.top, 10)
        }
    }

    var storageMapTargetDropdownButton: some View {
        Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                isTargetDropdownOpen.toggle()
            }
            SoundPlayer.play(.toggle)
        } label: {
            HStack(spacing: 10) {
                Image(nsImage: StorageMapNativeFolderIcon.cachedIcon(forPath: resolvedTargetURL.path))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 20, height: 20)

                Text(resolvedTargetDisplayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                Spacer()

                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.85))
            }
            .padding(.horizontal, 12)
            .frame(width: 214, height: 38)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.20))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.9)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topLeading) {
            if isTargetDropdownOpen {
                VStack(alignment: .leading, spacing: 2) {
                    // Option 1: Macintosh HD
                    Button {
                        customFolderURL = nil
                        withAnimation(.easeOut(duration: 0.16)) {
                            isTargetDropdownOpen = false
                        }
                        SoundPlayer.play(.toggle)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundColor(customFolderURL == nil ? .white : .clear)
                                .frame(width: 12)

                            Image(nsImage: StorageMapNativeFolderIcon.cachedIcon(forPath: "/"))
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 16, height: 16)

                            Text(verbatim: startupDiskName)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.white)
                                .lineLimit(1)

                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(hoveredDropdownRow == "hd" ? Color.white.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { h in
                        hoveredDropdownRow = h ? "hd" : (hoveredDropdownRow == "hd" ? nil : hoveredDropdownRow)
                    }

                    if let custom = customFolderURL {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isTargetDropdownOpen = false
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 12)

                                Image(nsImage: StorageMapNativeFolderIcon.cachedIcon(forPath: custom.path))
                                    .resizable()
                                    .interpolation(.high)
                                    .scaledToFit()
                                    .frame(width: 16, height: 16)

                                Text(custom.lastPathComponent)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.white)
                                    .lineLimit(1)

                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(hoveredDropdownRow == "custom" ? Color.white.opacity(0.14) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { h in
                            hoveredDropdownRow =
                                h ? "custom" : (hoveredDropdownRow == "custom" ? nil : hoveredDropdownRow)
                        }
                    }

                    // Option 2: Choose folder...
                    Button {
                        isTargetDropdownOpen = false
                        chooseCustomStorageMapFolder()
                    } label: {
                        HStack(spacing: 7) {
                            Color.clear
                                .frame(width: 12, height: 12)

                            Image(nsImage: StorageMapNativeFolderIcon.cachedIcon(forPath: "/Users"))
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .frame(width: 16, height: 16)

                            Text("Choose folder...")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(.white)
                                .lineLimit(1)

                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(hoveredDropdownRow == "choose" ? Color.white.opacity(0.14) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { h in
                        hoveredDropdownRow = h ? "choose" : (hoveredDropdownRow == "choose" ? nil : hoveredDropdownRow)
                    }
                }
                .padding(6)
                .frame(width: 150)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color(red: 0.25, green: 0.16, blue: 0.42).opacity(0.96))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.9)
                )
                .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 6)
                .offset(y: 44)
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)))
                .zIndex(50)
            }
        }
    }

    func chooseCustomStorageMapFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = String(localized: "Select")
        if panel.runModal() == .OK, let url = panel.url {
            customFolderURL = url
        }
    }
}
