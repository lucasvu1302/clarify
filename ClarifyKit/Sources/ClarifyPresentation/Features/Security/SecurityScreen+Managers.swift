import AppKit
import ClarifyDomain
import SwiftUI

extension SecurityScreen {
    /// What the Select menu of the threats found says of them, the ones its All and None tick and untick.
    static func threatSelectionSummary(_ threats: [PersistenceItem], selected: Set<UUID>) -> SelectionSummary {
        SelectionSummary(selected: threats.filter { selected.contains($0.id) }.count, of: threats.count)
    }

    // MARK: - Stage 4A: 2-Column Focused "Privacy" Protection Manager

    func focusedPrivacyManagerSheet(lockedSource: PrivacySource) -> some View {
        let selCount = selectedItemsCount(for: lockedSource)
        let totCount = totalItems(for: lockedSource)

        return VStack(spacing: 0) {
            protectionManagerTopBar

            Divider().background(ManagerSurface.divider)

            HStack(spacing: 0) {
                // Left Column (265pt): "Privacy" + Description + Single Locked Source Pill with Accent Count Badge
                VStack(alignment: .leading, spacing: 10) {
                    Text("Privacy")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)

                    Text(
                        "What your browsers and macOS remember: history, cookies, recent items and Wi-Fi networks."
                    )
                    .font(.system(size: 12.5))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 6)

                    HStack(spacing: 12) {
                        privacySourceIcon(lockedSource, size: 32)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(lockedSource.rawValue.translated)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)
                            Text(verbatim: ThemeStyle.itemCount(totCount))
                                .font(.system(size: 11.5))
                                .foregroundColor(ManagerSurface.secondaryText)
                        }

                        Spacer()

                        if selCount > 0 {
                            Text(verbatim: "\(selCount)")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(clarifyMagenta)
                                )
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(clarifySelectedPill)
                    )

                    Spacer()
                }
                .padding(20)
                .frame(width: 270)

                Divider().background(ManagerSurface.divider)

                // Right Column: Source Details + Trace Rows + Bottom Bar
                privacySourceDetailColumn(for: lockedSource)
            }
        }
        .darkFrostedManagerSheet(cornerRadius: 12)
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    // MARK: - Stage 4B: 2-Column Focused "Camera & Microphone" Protection Manager

    var focusedCameraMicManagerSheet: some View {
        VStack(spacing: 0) {
            protectionManagerTopBar

            Divider().background(ManagerSurface.divider)

            HStack(spacing: 0) {
                // Left Column (270pt): "Camera & Microphone" + Description + Camera & Microphone
                VStack(alignment: .leading, spacing: 10) {
                    Text("Camera & Microphone")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)

                    Text(
                        "The apps that can use your camera and microphone, or ask to. Clarify only reads this list; you change it in Privacy & Security."
                    )
                    .font(.system(size: 12.5))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 6)

                    ForEach([PermissionKind.camera, .microphone]) { kind in
                        let isSelected = activePermissionKind == kind
                        let count = permissionEntries.filter { $0.kind == kind }.count

                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                activePermissionKind = kind
                            }
                        } label: {
                            HStack(spacing: 12) {
                                IconTileBadge(
                                    symbol: kind == .camera ? "video.fill" : "mic.fill",
                                    primary: ModuleTheme.security.primaryAccent,
                                    secondary: ModuleTheme.security.secondaryAccent,
                                    size: 32
                                )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(kind.rawValue.translated)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(ManagerSurface.primaryText)
                                    Text(verbatim: ThemeStyle.itemCount(count))
                                        .font(.system(size: 11.5))
                                        .foregroundColor(ManagerSurface.secondaryText)
                                }

                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(isSelected ? clarifySelectedPill : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()
                }
                .padding(20)
                .frame(width: 275)

                Divider().background(ManagerSurface.divider)

                // Right Column: the apps that can ask for the permission, and Open Privacy & Security
                permissionDetailColumn(for: activePermissionKind)
            }
        }
        .darkFrostedManagerSheet(cornerRadius: 12)
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    // MARK: - Stage 4C: 3-Column Full "Security Manager" on "Manage Privacy Items"

    @ViewBuilder
    var fullProtectionManagerSheet: some View {
        if activeTopCategory == .threatCheck {
            focusedThreatCheckManagerSheet
        } else {
            VStack(spacing: 0) {
                protectionManagerTopBar

                Divider().background(ManagerSurface.divider)

                HStack(spacing: 0) {
                    // Column 1 (215pt): Threat Check / Privacy / Application Permissions
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(TopCategory.allCases) { cat in
                            let isSelected = activeTopCategory == cat
                            Button {
                                withAnimation(.easeOut(duration: 0.15)) {
                                    activeTopCategory = cat
                                }
                            } label: {
                                HStack {
                                    Text(cat.rawValue.translated)
                                        .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                                        .foregroundColor(ManagerSurface.primaryText)
                                    Spacer()
                                }
                                .padding(.horizontal, 12)
                                .frame(height: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isSelected ? clarifySelectedPill : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        Spacer()
                    }
                    .padding(14)
                    .frame(width: 215)
                    .background(ManagerSurface.sidebarFill)

                    Divider().background(ManagerSurface.divider)

                    if activeTopCategory == .privacy {
                        // Column 2 (250pt): Privacy Sources (Google Chrome, Recent Items Lists, Safari, Wi-Fi Networks)
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Privacy")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)

                            Text(
                                "What your browsers and macOS remember: history, cookies, recent items and Wi-Fi networks."
                            )
                            .font(.system(size: 12.5))
                            .foregroundColor(ManagerSurface.secondaryText)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 6)

                            ForEach(countedSources) { src in
                                let isSelected = activePrivacySource == src
                                let totCount = totalItems(for: src)
                                let selCount = selectedItemsCount(for: src)

                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        activePrivacySource = src
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        privacySourceIcon(src, size: 32)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(src.rawValue.translated)
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundColor(ManagerSurface.primaryText)
                                            Text(verbatim: ThemeStyle.itemCount(totCount))
                                                .font(.system(size: 11.5))
                                                .foregroundColor(ManagerSurface.secondaryText)
                                        }

                                        Spacer()

                                        if selCount > 0 {
                                            Text(verbatim: "\(selCount)")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 2.5)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                        .fill(clarifyMagenta)
                                                )
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(isSelected ? clarifySelectedPill : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }

                            Spacer()
                        }
                        .padding(18)
                        .frame(width: 250)

                        Divider().background(ManagerSurface.divider)

                        // Column 3: Privacy Source Detail Column
                        privacySourceDetailColumn(for: activePrivacySource)
                    } else {
                        // Column 2 (250pt): Permission Categories
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Application Permissions")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)

                            Text(
                                "Apps that can ask for your camera or microphone. You choose which ones may use them in Privacy & Security."
                            )
                            .font(.system(size: 12.5))
                            .foregroundColor(ManagerSurface.secondaryText)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 6)

                            ForEach(PermissionKind.allCases) { kind in
                                let isSelected = activePermissionKind == kind
                                let count = permissionEntries.filter { $0.kind == kind }.count

                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        activePermissionKind = kind
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        IconTileBadge(
                                            symbol: kind == .camera ? "video.fill" : "mic.fill",
                                            primary: ModuleTheme.security.primaryAccent,
                                            secondary: ModuleTheme.security.secondaryAccent,
                                            size: 32
                                        )

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(kind.rawValue.translated)
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundColor(ManagerSurface.primaryText)
                                            Text(verbatim: ThemeStyle.itemCount(count))
                                                .font(.system(size: 11.5))
                                                .foregroundColor(ManagerSurface.secondaryText)
                                        }

                                        Spacer()
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 9)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(isSelected ? clarifySelectedPill : Color.clear)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }

                            Spacer()
                        }
                        .padding(18)
                        .frame(width: 250)

                        Divider().background(ManagerSurface.divider)

                        permissionDetailColumn(for: activePermissionKind)
                    }
                }
            }
            .darkFrostedManagerSheet(cornerRadius: 12)
            .padding(.leading, 2)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
        }
    }

    // MARK: - Stage 4D: Focused "Threat Check" Manager

    var focusedThreatCheckManagerSheet: some View {
        let shownTicked = Self.shownTickedThreats(detectedThreats, selected: selectedThreatIDs, searchText: searchText)
        let selCount = shownTicked.count

        return VStack(spacing: 0) {
            protectionManagerTopBar

            Divider().background(ManagerSurface.divider)

            VStack(alignment: .leading, spacing: 0) {
                // Header: Title + Description + Select: All ⌄
                VStack(alignment: .leading, spacing: 8) {
                    Text("Threat Check")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)

                    Text(
                        "Security looks for malware in launch items, app signatures and scripts. Each threat you remove goes to the Trash."
                    )
                    .font(.system(size: 12.5))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)

                    if !detectedThreats.isEmpty {
                        HStack(spacing: 4) {
                            Text("Select:".translated)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)

                            Menu {
                                Button("All") {
                                    // All ticks the threats the search shows; a threat it hides keeps its tick.
                                    selectedThreatIDs.formUnion(
                                        Self.visibleThreats(
                                            detectedThreats, searchText: searchText, sortOrder: sortOrder
                                        )
                                        .map(\.id))
                                    userChangedThreatTicks = true
                                }
                                Button("None") {
                                    selectedThreatIDs.removeAll()
                                    userChangedThreatTicks = true
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Self.threatSelectionSummary(detectedThreats, selected: selectedThreatIDs).text
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(clarifyMagenta)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundColor(clarifyMagenta)
                                }
                                .contentShape(Rectangle())
                            }
                            .plainMenuStyle()
                        }
                        .padding(.top, 8)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 14)

                if detectedThreats.isEmpty {
                    let emptyState = Self.malwareEmptyState(
                        running: isBackgroundMalwareScanRunning, stopped: isDeepScanStopped)
                    VStack(spacing: 16) {
                        Spacer()
                        // Only a finished scan says the Mac is safe (ADR-CLARIFY-2026-10-29-004).
                        IconTileBadge(
                            symbol: emptyState == .safe ? "checkmark.shield.fill" : "shield.lefthalf.filled",
                            primary: emptyState == .safe ? Palette.hex(0x22C78E) : Palette.hex(0x64748B),
                            secondary: emptyState == .safe ? Palette.hex(0x0B7A58) : Palette.hex(0x334155),
                            size: 88
                        )
                        switch emptyState {
                        case .looking:
                            Text("Looking for Threats...")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)
                        case .stopped:
                            Text("Scan Stopped")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)
                            Text("The malware scan was stopped\nbefore it finished.")
                                .font(.system(size: 13.5))
                                .foregroundColor(ManagerSurface.secondaryText)
                                .multilineTextAlignment(.center)
                        case .safe:
                            Text("No Threats Found")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)
                        }
                        if let filesLine = readout.filesScannedLine(running: isBackgroundMalwareScanRunning) {
                            Text(verbatim: filesLine)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(ManagerSurface.secondaryText)
                        }
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(Self.visibleThreats(detectedThreats, searchText: searchText, sortOrder: sortOrder))
                            {
                                threat in
                                let isChecked = selectedThreatIDs.contains(threat.id)

                                HStack(spacing: 14) {
                                    SquareCheckbox(
                                        isChecked: Binding(
                                            get: { selectedThreatIDs.contains(threat.id) },
                                            set: { checked in
                                                if checked {
                                                    selectedThreatIDs.insert(threat.id)
                                                    userChangedThreatTicks = true
                                                } else {
                                                    selectedThreatIDs.remove(threat.id)
                                                    userChangedThreatTicks = true
                                                }
                                            }
                                        ),
                                        accent: clarifyMagenta)

                                    // One symbol for every threat, as Clarify tells no kind of malware.
                                    Image(systemName: "exclamationmark.shield.fill")
                                        .font(.system(size: 20))
                                        .foregroundColor(clarifyMagenta)
                                        .frame(width: 36, height: 36)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(threat.name)
                                            .font(.system(size: 13.5, weight: .bold))
                                            .foregroundColor(ManagerSurface.primaryText)
                                        Text(Self.threatDetail(threat, note: threatRemovalNotes[threat.id]))
                                            .font(.system(size: 11.5))
                                            .foregroundColor(ManagerSurface.secondaryText)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }

                                    Spacer()

                                    Button {
                                        infoPopoverThreatID = (infoPopoverThreatID == threat.id) ? nil : threat.id
                                    } label: {
                                        Text("i")
                                            .font(.system(size: 11.5, weight: .bold, design: .serif))
                                            .foregroundColor(ManagerSurface.primaryText)
                                            .frame(width: 19, height: 19)
                                            .background(
                                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                                    .fill(Color.white.opacity(0.12))
                                            )
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .popover(
                                        isPresented: Binding(
                                            get: { infoPopoverThreatID == threat.id },
                                            set: { if !$0 { infoPopoverThreatID = nil } }
                                        ),
                                        arrowEdge: .trailing
                                    ) {
                                        Text(threat.executablePath ?? threat.reason)
                                            .font(.system(size: 12))
                                            .padding(10)
                                            .frame(width: 260)
                                    }

                                    Text(verbatim: String(localized: "1 threat"))
                                        .font(.system(size: 12.5))
                                        .foregroundColor(ManagerSurface.secondaryText)

                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(clarifyMagenta)
                                        .padding(.leading, 6)
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 52)
                                .background(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(isChecked ? clarifySelectedRowTint : Color.clear)
                                )
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    userChangedThreatTicks = true
                                    if selectedThreatIDs.contains(threat.id) {
                                        selectedThreatIDs.remove(threat.id)
                                    } else {
                                        selectedThreatIDs.insert(threat.id)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 18)
                    }

                    Spacer()

                    // Dark-frosted bottom footer bar
                    ManagerFooter {
                        Text(
                            verbatim: selCount == 1
                                ? String(localized: "1 Malware Item Selected")
                                : (selCount == 0
                                    ? String(localized: "No Malware Items Selected")
                                    : String(localized: "\(selCount) Malware Items Selected"))
                        )
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)
                    } action: {
                        ManagerActionButton(
                            title: "Remove", isEnabled: selCount > 0, accent: clarifyMagenta,
                            disabledFill: clarifyDisabledPink
                        ) {
                            removeThreats(shownTicked)
                        }
                    }
                }
            }
        }
        .darkFrostedManagerSheet(cornerRadius: 12)
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    // MARK: - Shared Protection Manager Top Bar

    var protectionManagerTopBar: some View {
        ManagerTopBar(
            title: "Security Manager", accent: clarifyMagenta, sortTitle: .beforeMenu(valueSpacing: 4),
            showingSearch: $showingSearch, searchText: $searchText, sortOrder: sortOrder,
            onBack: {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    stage = .bentoSummary
                }
            },
            sortItems: {
                Button("Items Count") { sortOrder = "Items Count" }
                Button("Name") { sortOrder = "Name" }
            }
        )
    }
}
