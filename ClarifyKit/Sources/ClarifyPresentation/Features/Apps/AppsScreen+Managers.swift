import AppKit
import ClarifyDomain
import SwiftUI

extension AppsScreen {
    // MARK: - Stage 4A: 2-Column Focused "Apps Manager" on Card Review

    func focusedApplicationsManagerSheet(tab: SubModuleTab) -> some View {
        VStack(spacing: 0) {
            // Top Bar: "< Back" pill on left, "Apps Manager" centered, "🔍 Sort by: Size/Name ⌄" on right
            applicationsManagerTopBar(spacing: 14)

            Divider().background(ManagerSurface.divider)

            if tab == .updater {
                updaterMasterDetailBody
            } else if tab == .defaultApps {
                defaultAppsMasterDetailBody
            } else {
                HStack(spacing: 0) {
                    if tab == .uninstaller {
                        uninstallerFiltersColumn
                            .frame(width: 225)
                        Divider().background(ManagerSurface.divider)
                    } else if tab == .leftovers || tab == .installers {
                        leftoversFocusedLeftColumn(tab: tab)
                            .frame(width: 270)
                        Divider().background(ManagerSurface.divider)
                    }

                    applicationsDetailPane(for: tab, horizontalPadding: 24)
                }
            }
        }
        .darkFrostedManagerSheet(cornerRadius: 12)
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    var uninstallerFiltersColumn: some View {
        let counts = AppsListing.vendorCounts(apps, selectedCount: selectedAppIDs.count)
        return VStack(alignment: .leading, spacing: 3) {
            Text("Uninstaller".translated)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(ManagerSurface.primaryText)
                .padding(.horizontal, 10)
                .padding(.top, 8)

            Text(activeTabDescription(for: .uninstaller).translated)
                .font(.system(size: 12, weight: .regular))
                .foregroundColor(ManagerSurface.secondaryText)
                .lineSpacing(2)
                .padding(.horizontal, 10)
                .padding(.bottom, 10)

            ForEach([VendorFilter.all, .unused, .selected]) { filter in
                vendorFilterRow(filter, count: counts[filter] ?? 0)
            }

            Text("Stores")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(ManagerSurface.secondaryText)
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 2)

            ForEach([VendorFilter.appStore, .otherStore]) { filter in
                vendorFilterRow(filter, count: counts[filter] ?? 0)
            }

            Text("By Vendor")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(ManagerSurface.secondaryText)
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 2)

            ForEach([VendorFilter.apple, .google]) { filter in
                vendorFilterRow(filter, count: counts[filter] ?? 0)
            }

            Spacer()
        }
        .padding(14)
    }

    func leftoversFocusedLeftColumn(tab: SubModuleTab) -> some View {
        let selectedBytes = selectedTotalBytes
        return VStack(alignment: .leading, spacing: 12) {
            Text("Leftovers".translated)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(ManagerSurface.primaryText)
                .padding(.top, 8)

            Text(activeTabDescription(for: .leftovers).translated)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundColor(ManagerSurface.secondaryText)
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 12) {
                if tab == .installers {
                    AppsInstallersIconView(size: 32)
                } else {
                    AppsLeftoversIconView(size: 32)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text((tab == .installers ? "Installation Files" : "Leftovers").translated)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(ManagerSurface.primaryText)
                    Text(
                        verbatim: AppsListing.columnTotal(
                            tab: tab, leftovers: leftovers, installers: installers, leftoversChecked: leftoversChecked)
                    )
                    .font(.system(size: 11.5))
                    .foregroundColor(ManagerSurface.secondaryText)
                }

                Spacer()

                if tab == .leftovers && selectedBytes > 0 {
                    Text(ThemeStyle.formatBytes(selectedBytes))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(clarifyMagenta))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(ManagerSurface.selectedRow)
            )

            Spacer()
        }
        .padding(18)
    }

    // MARK: - Stage 4B: 3-Column Full "Apps Manager" on "Manage Apps"

    func fullApplicationsManagerSheet(tab: SubModuleTab) -> some View {
        VStack(spacing: 0) {
            applicationsManagerTopBar(spacing: 18)

            Divider().background(ManagerSurface.divider)

            HStack(spacing: 0) {
                // Column 1: Sub-Modules (Uninstaller, Updater, Leftovers, Installation Files)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(SubModuleTab.allCases) { item in
                        let isSelected = activeTab == item
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                activeTab = item
                                sortOrder = item == .uninstaller ? .name : .size
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Text(item.rawValue.translated)
                                    .font(.system(size: 13.5, weight: isSelected ? .bold : .medium))
                                    .foregroundColor(ManagerSurface.primaryText)
                                    .lineLimit(1)

                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isSelected ? ManagerSurface.selectedRow : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    Spacer()
                }
                .padding(12)
                .frame(width: 205)
                .background(ManagerSurface.sidebarFill)

                Divider().background(ManagerSurface.divider)

                if activeTab == .updater {
                    updaterMasterDetailBody
                } else if activeTab == .defaultApps {
                    defaultAppsMasterDetailBody
                } else if activeTab == .uninstaller {
                    uninstallerFiltersColumn
                        .frame(width: 215)

                    Divider().background(ManagerSurface.divider)
                    applicationsDetailPane(for: activeTab, horizontalPadding: 22)
                } else if activeTab == .leftovers || activeTab == .installers {
                    leftoversFocusedLeftColumn(tab: activeTab)
                        .frame(width: 250)

                    Divider().background(ManagerSurface.divider)
                    applicationsDetailPane(for: activeTab, horizontalPadding: 22)
                }
            }
        }
        .darkFrostedManagerSheet(cornerRadius: 12)
        .padding(.leading, 2)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
    }

    /// The manager's top bar, with the search field while the search button has it shown; the full manager's has more
    /// room between its controls.
    func applicationsManagerTopBar(spacing: CGFloat) -> some View {
        ManagerTopBar(
            title: "Apps Manager", accent: clarifyMagenta, spacing: spacing,
            sortTitle: .beforeMenu(valueSpacing: 3), showingSearch: $showingSearch, searchText: $searchText,
            sortOrder: sortOrder.rawValue,
            onBack: {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    stage = .bentoSummary
                }
            },
            sortItems: {
                Button("Size") { sortOrder = .size }
                Button("Name") { sortOrder = .name }
            }
        )
    }
}
