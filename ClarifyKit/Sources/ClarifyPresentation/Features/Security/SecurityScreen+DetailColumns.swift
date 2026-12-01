import AppKit
import ClarifyDomain
import SwiftUI

extension SecurityScreen {
    /// What the Select menu of `source` says of its traces Clarify can remove, the ones its All and None tick and
    /// untick.
    static func traceSelectionSummary(_ traces: [PrivacyTraceItem], source: PrivacySource) -> SelectionSummary {
        let rows = traces.filter { $0.source == source && $0.canRemove && $0.itemCount > 0 }
        return SelectionSummary(selected: rows.filter { $0.isSelected }.count, of: rows.count)
    }

    // MARK: - Right Detail Column 1: Privacy Source Detail Column

    func privacySourceDetailColumn(for source: PrivacySource) -> some View {
        let selCount = shownSelectedItemsCount(for: source)
        // Only Recent Items and Chrome's cookies and downloads history can be removed: another source's list has
        // nothing to tick or remove (spec 021, R5; spec 30-015, R3).
        let removable = privacyTraces.contains { $0.source == source && $0.canRemove }

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(source.rawValue.translated)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)

                Text(privacySourceDescription(for: source).translated)
                    .font(.system(size: 12.5))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)

                if removable {
                    HStack(spacing: 4) {
                        Text("Select:".translated)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(ManagerSurface.primaryText)

                        Menu {
                            Button("All") {
                                selectAllTraces(for: source, selected: true)
                            }
                            Button("None") {
                                selectAllTraces(for: source, selected: false)
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Self.traceSelectionSummary(privacyTraces, source: source).text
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

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(
                        Self.visiblePrivacyTraces(
                            privacyTraces, source: source, searchText: searchText, sortOrder: sortOrder)
                    ) {
                        visible in
                        privacyTraceRow(trace: $privacyTraces.element(visible.element, at: visible.index))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 18)
            }

            // Bottom Footer Bar, for the list Clarify can remove from
            if removable {
                ManagerFooter {
                    Text(selCount == 0 ? "No Privacy Items Selected" : "\(selCount) Privacy Items Selected")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)
                } action: {
                    ManagerActionButton(
                        title: "Remove", isEnabled: selCount > 0, accent: clarifyMagenta,
                        disabledFill: clarifyDisabledPink
                    ) {
                        removeSelectedPrivacyTraces(for: source, searchText: searchText)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func privacyTraceRow(trace: Binding<PrivacyTraceItem>) -> some View {
        let hasItems = trace.wrappedValue.itemCount > 0
        // Only a row Clarify can remove has a checkbox (spec 021, R5).
        let canTick = hasItems && trace.wrappedValue.canRemove
        let isSelected = trace.wrappedValue.isSelected && canTick

        return HStack(spacing: 14) {
            if canTick {
                SquareCheckbox(isChecked: trace.isSelected, accent: clarifyMagenta)
            } else {
                // The "[i]" badge stands in for the checkbox of a row that cannot be ticked
                Button {
                    infoPopoverTraceID = (infoPopoverTraceID == trace.wrappedValue.id) ? nil : trace.wrappedValue.id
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
                        get: { infoPopoverTraceID == trace.wrappedValue.id },
                        set: { if !$0 { infoPopoverTraceID = nil } }
                    ),
                    arrowEdge: .trailing
                ) {
                    Text(trace.wrappedValue.infoDescription.translated)
                        .font(.system(size: 12))
                        .padding(10)
                        .frame(width: 220)
                }
            }

            IconTileBadge(
                symbol: "doc.text.fill",
                primary: ModuleTheme.security.primaryAccent,
                secondary: ModuleTheme.security.secondaryAccent,
                size: 36
            )

            // The trace's name, with why the last Remove left it, or where to clear it when Clarify cannot
            VStack(alignment: .leading, spacing: 2) {
                Text(trace.wrappedValue.title.translated)
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)
                if let note = privacyNotes[trace.wrappedValue.id] ?? Self.rowNote(for: trace.wrappedValue) {
                    Text(verbatim: note)
                        .font(.system(size: 11))
                        .foregroundColor(ManagerSurface.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer()

            Text(verbatim: ThemeStyle.itemCount(trace.wrappedValue.itemCount))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(ManagerSurface.secondaryText)

            if hasItems {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(clarifyMagenta)
                    .padding(.leading, 10)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? clarifySelectedRowTint : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture {
            if canTick {
                trace.wrappedValue.isSelected.toggle()
            }
        }
    }

    // MARK: - Right Detail Column 2: Application Permissions Detail Column

    func permissionDetailColumn(for kind: PermissionKind) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(kind.rawValue.translated)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)

                Text(kind.description(allowed: permissionsAreAllowed).translated)
                    .font(.system(size: 12.5))
                    .foregroundColor(ManagerSurface.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 14)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(
                        Self.visiblePermissionEntries(
                            permissionEntries, kind: kind, searchText: searchText, sortOrder: sortOrder)
                    ) {
                        visible in
                        permissionEntryRow(entry: visible.element)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 18)
            }

            // Bottom Footer Bar: allowing or refusing a permission is macOS's, in Privacy & Security
            ManagerFooter {
                EmptyView()
            } action: {
                ManagerActionButton(
                    title: "Open Privacy & Security", isEnabled: true, accent: clarifyMagenta,
                    disabledFill: clarifyDisabledPink
                ) {
                    openPrivacySettings(for: kind)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// An app that can ask for a permission: nothing to tick, as Clarify changes no permission.
    func permissionEntryRow(entry: AppPermissionEntry) -> some View {
        HStack(spacing: 14) {
            Image(nsImage: icons.icon(forFile: entry.appPath))
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)

            Text(entry.appName)
                .font(.system(size: 13.5, weight: .bold))
                .foregroundColor(ManagerSurface.primaryText)
                .lineLimit(1)

            Spacer()

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.appPath)])
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(clarifyMagenta)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(clarifyMagenta.opacity(0.16))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
    }
}
