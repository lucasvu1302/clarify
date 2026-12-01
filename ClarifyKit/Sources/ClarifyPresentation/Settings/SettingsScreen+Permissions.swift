import AppKit
import ClarifyDomain
import SwiftUI

extension SettingsScreen {
    // MARK: - Tab 4: Overall System Permissions & Policy Management (100% Real macOS TCC Checks)

    var permissionsTabContent: some View {
        let grantedCount = permissionMonitor.grantedCount
        let permissionCount = permissionMonitor.permissionCount
        let allGranted = grantedCount >= permissionCount
        return VStack(alignment: .leading, spacing: 10) {
            // Top Executive Summary Card
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(allGranted ? Palette.hex(0x28CD41).opacity(0.18) : Color.orange.opacity(0.18))
                        .frame(width: 42, height: 42)
                    Image(systemName: allGranted ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundColor(allGranted ? Palette.hex(0x28CD41) : Color.orange)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("System Permissions & Security Policies")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundColor(.white)

                        Text("\(grantedCount) / \(permissionCount) Granted")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(allGranted ? Palette.hex(0x28CD41) : Color.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(
                                Capsule().fill(
                                    allGranted
                                        ? Palette.hex(0x28CD41).opacity(0.16)
                                        : Color.orange.opacity(0.18)
                                )
                            )
                    }

                    Text(
                        "Live status of these permissions (it refreshes as you change them in System Settings). Verified: \(permissionMonitor.lastVerifiedString.translated)"
                    )
                    .font(.system(size: 11))
                    .foregroundColor(Color.white.opacity(0.62))
                    .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        permissionMonitor.refreshAll(silent: false)
                        policyBannerFeedback = String(
                            localized:
                                "Live check complete: \(permissionMonitor.grantedCount) of \(permissionMonitor.permissionCount) permissions granted."
                        )
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .bold))
                            Text("Re-check")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.12)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if !allGranted {
                        Button {
                            requestNextMissingPolicy()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "checkmark.shield.fill")
                                    .font(.system(size: 11, weight: .bold))
                                Text("Request Missing")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7).fill(Color(red: 0.14, green: 0.56, blue: 0.98))
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(permissionMonitor.isRequesting)
                    }
                }
            }
            .padding(11)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        allGranted ? Palette.hex(0x28CD41).opacity(0.32) : Color.orange.opacity(0.35),
                        lineWidth: 1
                    )
            )

            // The 3 Detailed Live Policy Rows (all fit in view without clipping)
            ScrollView(showsIndicators: true) {
                VStack(spacing: 6) {
                    ForEach(PolicyKind.allCases, id: \.self) { kind in
                        policyCardRow(
                            title: kind.title,
                            modulesTag: kind.modulesTag,
                            description: kind.description,
                            fallbackSymbol: kind.fallbackSymbol,
                            granted: isGranted(kind),
                            available: isAvailable(kind),
                            onAction: {
                                show(request(kind))
                            }
                        )
                    }
                }
                .padding(.vertical, 2)
            }

            if let feedback = policyBannerFeedback {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundColor(Color(red: 0.25, green: 0.68, blue: 1.0))
                    Text(feedback.translated)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.88))
                        .lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.08)))
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 12)
    }

    func policyCardRow(
        title: String,
        modulesTag: String,
        description: String,
        fallbackSymbol: String,
        granted: Bool,
        available: Bool = true,
        onAction: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 11) {
            IconTileBadge(
                symbol: fallbackSymbol,
                primary: granted ? Palette.hex(0x22C78E) : Palette.hex(0x3898FF),
                secondary: granted ? Palette.hex(0x0B7A58) : Palette.hex(0x0066CC),
                size: 30
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    // The title keeps its line; a long tag gives way and shows whole on hover
                    Text(title.translated)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .layoutPriority(1)

                    Text(modulesTag.translated)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(Color.white.opacity(0.68))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                        .lineLimit(1)
                        .help(modulesTag.translated)
                }

                // One line in the row; the whole description shows on hover
                Text(description.translated)
                    .font(.system(size: 11))
                    .foregroundColor(Color.white.opacity(0.58))
                    .lineLimit(1)
                    .help(description.translated)
            }

            Spacer(minLength: 6)

            // Live Read-Only OS Status Badge
            HStack(spacing: 5) {
                Circle()
                    .fill(available ? (granted ? Palette.hex(0x28CD41) : Color.orange) : Color.white.opacity(0.45))
                    .frame(width: 7, height: 7)
                Text(available ? (granted ? "Granted" : "Not Granted") : "Unavailable")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(
                        available ? (granted ? Palette.hex(0x28CD41) : Color.orange) : Color.white.opacity(0.6))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule().fill(
                    available
                        ? (granted ? Palette.hex(0x28CD41).opacity(0.14) : Color.orange.opacity(0.16))
                        : Color.white.opacity(0.06)
                )
            )
            .overlay(
                Capsule().strokeBorder(
                    available
                        ? (granted ? Palette.hex(0x28CD41).opacity(0.35) : Color.orange.opacity(0.40))
                        : Color.white.opacity(0.18),
                    lineWidth: 1
                )
            )

            // Real OS Grant / Open System Settings Button
            Button {
                onAction()
            } label: {
                Text(granted ? "Settings..." : "Grant")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(granted ? Color.white.opacity(0.85) : .white)
                    .frame(width: 72, height: 25)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(granted ? Color.white.opacity(0.10) : Color(red: 0.14, green: 0.56, blue: 0.98))
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(permissionMonitor.isRequesting)
            // A permission this build cannot use has no button
            .opacity(available ? 1 : 0)
            .accessibilityHidden(!available)
            .allowsHitTesting(available)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.white.opacity(0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
        )
    }

    /// The first permission, in the tab's order, that is not granted and that this build can use.
    var nextMissingPolicy: PolicyKind? {
        PolicyKind.allCases.first { isAvailable($0) && !isGranted($0) }
    }

    /// Whether this build and its user can use `kind`: every permission but a Background Helper the probe calls not
    /// found.
    func isAvailable(_ kind: PolicyKind) -> Bool {
        kind != .backgroundHelper || permissionMonitor.backgroundHelperApplies
    }

    /// Asks for the first permission, in the tab's order, that is not granted.
    func requestNextMissingPolicy() {
        if let kind = nextMissingPolicy {
            show(request(kind))
        }
    }

    /// Shows the line a request returned; a request that did nothing returns none, and the line shown stays.
    private func show(_ feedback: String?) {
        if let feedback {
            policyBannerFeedback = feedback
        }
    }

    /// Whether `kind` is granted, as the monitor last checked.
    func isGranted(_ kind: PolicyKind) -> Bool {
        switch kind {
        case .fullDiskAccess: return permissionMonitor.fullDiskAccessGranted
        case .automation: return permissionMonitor.automationGranted
        case .appManagement: return permissionMonitor.appManagementGranted
        case .backgroundHelper: return permissionMonitor.backgroundHelperGranted
        }
    }

    /// Asks for `kind`: a macOS prompt or System Settings. Returns the line the tab shows, nil when the request did
    /// nothing because another prompt runs.
    func request(_ kind: PolicyKind) -> String? {
        switch kind {
        case .fullDiskAccess: return permissionMonitor.requestFullDiskAccess()
        case .automation: return permissionMonitor.requestAutomation()
        case .appManagement: return permissionMonitor.requestAppManagement()
        case .backgroundHelper: return permissionMonitor.requestBackgroundHelper()
        }
    }

    /// The four permissions Clarify uses, which the Permissions tab lists in its order, with what each row shows
    /// (ADR-CLARIFY-2026-11-30-001).
    enum PolicyKind: CaseIterable {
        case fullDiskAccess
        case automation
        case appManagement
        case backgroundHelper

        /// The row's title.
        var title: String {
            switch self {
            case .fullDiskAccess:
                return "1. Full Disk Access"
            case .automation:
                return "2. Automation & System Events"
            case .appManagement:
                return "3. App Management"
            case .backgroundHelper:
                return "4. Background Helper"
            }
        }

        /// The modules that need the permission, in the tag beside the title.
        var modulesTag: String {
            switch self {
            case .fullDiskAccess:
                return "Junk Sweep • Security • Upkeep • Apps • File Review • Storage Map"
            case .automation:
                return "Upkeep • Checkup"
            case .appManagement:
                return "Apps (Uninstaller)"
            case .backgroundHelper:
                return "Junk Sweep • Checkup • Upkeep • Apps"
            }
        }

        /// What the permission lets Clarify do.
        var description: String {
            switch self {
            case .fullDiskAccess:
                return
                    "Lets Clarify read what macOS protects: other apps' containers, Safari's history, Mail's database and the Trash."
            case .automation:
                return "Lets Clarify ask System Events for your login items, which Upkeep lists."
            case .appManagement:
                return "Lets the Uninstaller move the apps you remove to the Trash."
            case .backgroundHelper:
                return
                    "Runs as root, so that without asking for a password Clarify moves root-owned apps, their files, startup items and plug-ins to the Trash, clears the symbol cache, turns third-party system background services on or off, and runs maintenance tasks. Turn it off in System Settings › General › Login Items & Extensions."
            }
        }

        /// The symbol the row draws for its permission.
        var fallbackSymbol: String {
            switch self {
            case .fullDiskAccess:
                return "externaldrive.badge.checkmark"
            case .automation:
                return "gearshape.2.fill"
            case .appManagement:
                return "square.stack.3d.up.badge.a.fill"
            case .backgroundHelper:
                return "bolt.shield.fill"
            }
        }
    }
}
