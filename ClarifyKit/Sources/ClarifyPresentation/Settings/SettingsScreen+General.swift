import AppKit
import ClarifyDomain
import SwiftUI

extension SettingsScreen {
    // MARK: - Tab 1: General

    var generalTabContent: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                // Section 1: General
                settingsFormRow(label: "General") {
                    VStack(alignment: .leading, spacing: 13) {
                        settingsToggle("Play sounds for main Clarify actions", isOn: $playSounds)
                            .onChange(of: playSounds) { _, newValue in
                                if newValue {
                                    SoundPlayer.play(.scanCompleted)
                                    showGeneralStatus("Sound effects enabled for scans and cleanups")
                                } else {
                                    showGeneralStatus("Sound effects muted")
                                }
                            }

                        settingsToggle("Show suggestions", isOn: $showSuggestions)
                            .onChange(of: showSuggestions) { _, newValue in
                                SoundPlayer.play(.toggle)
                                showGeneralStatus(
                                    newValue
                                        ? "Suggestions visible in Live Monitor"
                                        : "Suggestions hidden")
                            }

                        settingsToggle("Keep icon in Dock when Clarify is not open", isOn: $keepInDock)
                            .onChange(of: keepInDock) { _, newValue in
                                SoundPlayer.play(.toggle)
                                showGeneralStatus(
                                    newValue
                                        ? "Clarify will stay in the Dock when its main window is closed"
                                        : "Clarify will quit when its main window is closed")
                            }

                        settingsToggle(
                            "Prompt to clean app leftovers when apps move to the Trash while Clarify is open",
                            isOn: $watchTrash
                        )
                        .onChange(of: watchTrash) { _, newValue in
                            SoundPlayer.play(.toggle)
                            TrashWatchController.shared.syncEnabled(newValue)
                            showGeneralStatus(
                                newValue
                                    ? "Trash leftover prompt enabled"
                                    : "Trash leftover prompt paused")
                        }

                        silencedTrashPromptRows
                    }
                }

                // Language, applied when Clarify opens again (ADR-CLARIFY-2026-10-26-004)
                if let language {
                    settingsFormRow(label: "Language") {
                        LanguageSettingView(coordinator: language)
                    }
                }

                // Section 2: the app's version, as its bundle states it (ADR-CLARIFY-2026-10-30-001)
                if let version = AppVersion.version(in: Bundle.main.infoDictionary) {
                    settingsFormRow(label: "Version") {
                        Text(verbatim: version)
                            .font(.system(size: 13))
                            .foregroundColor(Color.white.opacity(0.90))
                    }
                }

                // Section 3: Privacy
                settingsFormRow(label: "Privacy") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Clarify collects no analytics.")
                            .font(.system(size: 11.5))
                            .foregroundColor(Color.white.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)

                        Button {
                            SettingsWindowController.shared.showPrivacyPolicyWindow()
                        } label: {
                            Text("Read Privacy Policy")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(Color(red: 0.18, green: 0.62, blue: 1.0))
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Section 4: Full Disk Access
                settingsFormRow(label: "Full Disk Access") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(permissionMonitor.fullDiskAccessGranted ? Palette.hex(0x28CD41) : Color.orange)
                                .frame(width: 8, height: 8)
                            Text(
                                permissionMonitor.fullDiskAccessGranted
                                    ? "Full Disk Access enabled for Clarify" : "Full Disk Access Not Granted"
                            )
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                        }

                        HStack(spacing: 14) {
                            Button {
                                activeTab = .permissions
                                SoundPlayer.play(.toggle)
                            } label: {
                                Text(
                                    "Manage All Policies (\(permissionMonitor.grantedCount)/\(permissionMonitor.permissionCount))..."
                                )
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(Color(red: 0.18, green: 0.62, blue: 1.0))
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                _ = permissionMonitor.requestFullDiskAccess()
                            } label: {
                                Text(
                                    permissionMonitor.fullDiskAccessGranted
                                        ? "System Settings..." : "Grant Full Disk Access..."
                                )
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(Color(red: 0.18, green: 0.62, blue: 1.0))
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(permissionMonitor.isRequesting)
                        }
                    }
                }

                if let feedback = generalStatusFeedback {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(Palette.hex(0x28CD41))
                        Text(feedback.translated)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color.white.opacity(0.85))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.08)))
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 22)
        }
    }

    /// The apps Don't Ask Again silenced in the Trash prompt, each with Ask Again, or a line saying there is none.
    var silencedTrashPromptRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            if silencedTrashPromptIDs.isEmpty {
                Text("No apps are silenced in the Trash prompt.")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color.white.opacity(0.55))
            } else {
                Text("Silenced in the Trash prompt")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(Color.white.opacity(0.72))
                ForEach(silencedTrashPromptIDs, id: \.self) { bundleID in
                    HStack(spacing: 8) {
                        Text(verbatim: bundleID)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(Color.white.opacity(0.88))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Button("Ask Again") {
                            settings.askAgainInTrashPrompt(bundleID: bundleID)
                            silencedTrashPromptIDs = settings.loadIgnoredTrashPromptBundleIDs().sorted()
                            showGeneralStatus("The Trash prompt will ask about this app again")
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(ModuleTheme.apps.primaryAccent)
                    }
                }
            }
        }
        .padding(.leading, 22)
        .onAppear {
            silencedTrashPromptIDs = settings.loadIgnoredTrashPromptBundleIDs().sorted()
        }
    }

    func showGeneralStatus(_ message: String) {
        generalStatusFeedback = message
    }
}
