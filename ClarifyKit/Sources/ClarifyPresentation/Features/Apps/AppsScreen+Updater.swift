import AppKit
import ClarifyDomain
import SwiftUI

extension AppsScreen {
    // MARK: - 2-Column Dedicated Updater Master-Detail UI

    /// The apps with an update and the one picked's details. Clarify installs no update, so the list has no ticks and no
    /// Update: each app's details say where to update it (ADR-CLARIFY-2026-10-29-004).
    var updaterMasterDetailBody: some View {
        let updatable = updatableApps
        let currentDetailApp =
            updatable.first(where: { $0.id == (selectedUpdaterAppID ?? updatable.first?.id) })
            ?? updatable.first

        return HStack(spacing: 0) {
            // Left Column: Master List of Updatable Apps
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Updater".translated)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(ManagerSurface.primaryText)
                        Spacer()
                        if AppsListing.hidesSkippedUpdates(apps, skippedVersions: skippedVersionsSnapshot) {
                            Button {
                                showingSkippedUpdates.toggle()
                            } label: {
                                Text((showingSkippedUpdates ? "Hide Skipped" : "Show Skipped").translated)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundColor(clarifyMagenta)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("See which of your apps have an update.".translated)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(ManagerSurface.secondaryText)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)

                    // Apps whose server did not answer are not known to be up to date (ADR-CLARIFY-2026-10-29-004).
                    if let note = AppsListing.uncheckedNote(apps) {
                        Label(note, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(Palette.hex(0xFBBF24))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 12)

                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(updatable) { app in
                            let isCurrentDetail = currentDetailApp?.id == app.id

                            HStack(spacing: 12) {
                                Image(nsImage: icons.icon(forFile: app.bundleURL.path))
                                    .resizable()
                                    .interpolation(.high)
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 32, height: 32)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: app.displayName)
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundColor(ManagerSurface.primaryText)
                                        .lineLimit(1)

                                    Text(verbatim: app.version)
                                        .font(.system(size: 11.5, weight: .regular))
                                        .foregroundColor(ManagerSurface.secondaryText)
                                }

                                Spacer()

                                Image(systemName: "sparkle")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(clarifyMagenta)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 48)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isCurrentDetail ? ManagerSurface.selectedRow : Color.clear)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                selectedUpdaterAppID = app.id
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.bottom, 16)
            }
            .frame(width: 320)

            Divider().background(ManagerSurface.divider)

            // Right Column: Detail Pane for Selected App
            Group {
                if let app = currentDetailApp {
                    updaterDetailPane(for: app)
                } else {
                    VStack {
                        Spacer()
                        Text("No application selected".translated)
                            .font(.system(size: 14))
                            .foregroundColor(ManagerSurface.mutedText)
                        Spacer()
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Reads the skips again after a change, and turns Show Skipped off once no skip hides an update.
    func reloadSkippedVersions() {
        skippedVersionsSnapshot = settings?.loadSkippedAppUpdates() ?? [:]
        showingSkippedUpdates = AppsListing.keepsShowingSkipped(
            showingSkippedUpdates, apps: apps, skippedVersions: skippedVersionsSnapshot)
    }

    func updaterDetailPane(for app: InstalledAppInfo) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(app.displayName)
                    .font(.system(size: 26, weight: .bold))
                    .foregroundColor(ManagerSurface.primaryText)

                // Metadata Info Row
                HStack(spacing: 28) {
                    ForEach(AppsListing.updateDetails(of: app), id: \.label) { detail in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(detail.label.translated)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(ManagerSurface.primaryText)
                            Text(verbatim: detail.value)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(ManagerSurface.secondaryText)
                        }
                    }
                }
                .padding(.vertical, 4)

                Text(verbatim: AppsListing.updateNote(for: app))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(ManagerSurface.secondaryText)

                if let newVersion = app.updateNewVersion, settings != nil {
                    let isSkipped = AppsListing.isUpdateSkipped(app, skippedVersions: skippedVersionsSnapshot)
                    HStack(spacing: 12) {
                        Button {
                            if isSkipped {
                                settings?.unskipAppUpdate(bundleID: app.bundleIdentifier)
                            } else {
                                settings?.skipAppUpdate(bundleID: app.bundleIdentifier, version: newVersion)
                            }
                            reloadSkippedVersions()
                        } label: {
                            Text((isSkipped ? "Restore Skipped Update" : "Skip This Version").translated)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(clarifyMagenta)
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(clarifyMagenta.opacity(0.18))
                                )
                        }
                        .buttonStyle(.plain)

                        if isSkipped {
                            Text("Skipped".translated)
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundColor(ManagerSurface.secondaryText)
                        }
                    }
                }

                // The update's own notes, when its source gave any.
                if let notes = app.updateReleaseNotes?.trimmingCharacters(in: .whitespacesAndNewlines), !notes.isEmpty {
                    Divider().background(ManagerSurface.divider)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("What's New".translated)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(ManagerSurface.primaryText)

                        Text(verbatim: notes)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundColor(ManagerSurface.secondaryText)
                            .lineSpacing(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                Spacer()
            }
            .padding(32)
        }
    }
}
