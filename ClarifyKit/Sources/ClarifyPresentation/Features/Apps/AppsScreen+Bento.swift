import AppKit
import ClarifyDomain
import SwiftUI

extension AppsScreen {
    // MARK: - Stage 3: Apps 4-Card Bento Summary

    var bentoSummaryDashboard: some View {
        ZStack {
            // Deep Clarify Royal-Navy atmospheric wash (#12267A -> #0B1752)
            LinearGradient(
                colors: [
                    Color(red: 0.08, green: 0.16, blue: 0.50).opacity(0.72),
                    Color(red: 0.04, green: 0.09, blue: 0.34).opacity(0.64),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Header: "↺ Start Over" on left, "Apps" centered (inline with traffic lights at y=10pt)
                StartOverHeader(title: "Apps") {
                    guard !isRemoving else { return }
                    withAnimation(.easeInOut(duration: 0.22)) {
                        stage = .intro
                    }
                }

                Spacer(minLength: 36)

                // Center Headline + "Manage Apps" Button
                VStack(spacing: 14) {
                    Text(verbatim: String(localized: "\(apps.count) apps on this Mac"))
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(.white)

                    Button {
                        activeTab = .uninstaller
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            stage = .fullManager(.uninstaller)
                        }
                    } label: {
                        Text("Manage Apps")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 32)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.white.opacity(0.14))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: 28)

                // 4-Card Bento Grid
                HStack(spacing: 12) {
                    // Card 1 (Left Tall Card): "5 Application Updates Available"
                    bentoUpdatesCard
                        .frame(width: 316, height: 364)

                    // Right Column (Top Wide Card + Bottom 2 Half Cards)
                    VStack(spacing: 12) {
                        // Card 2 (Top Wide): "Uninstall apps you no longer need"
                        bentoUninstallerCard
                            .frame(maxWidth: .infinity)
                            .frame(height: 176)

                        // Bottom Row: Card 3 ("App Leftovers") + Card 4 ("1.1 GB of Installation Files Found")
                        HStack(spacing: 12) {
                            bentoLeftoversCard
                                .frame(maxWidth: .infinity)
                                .frame(height: 176)

                            bentoInstallersCard
                                .frame(maxWidth: .infinity)
                                .frame(height: 176)
                        }
                    }
                }
                .frame(maxWidth: 960)
                .padding(.horizontal, 42)
                .padding(.bottom, 42)
            }
        }
    }

    // Card 1: "8 Application Updates Available"
    var bentoUpdatesCard: some View {
        let updatable = AppsListing.updatable(
            apps, skippedVersions: skippedVersionsSnapshot, includeSkipped: false)
        let updateCount = updatable.count
        let previewApps = AppsListing.showcase(updatable)

        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: String(localized: "\(updateCount) Application Updates Available"))
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .lineSpacing(2)

            Text("Update them in the App Store or from each app.")
                .font(.system(size: 12.5, weight: .regular))
                .foregroundColor(Color.white.opacity(0.76))
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)

            Spacer()

            // Center 3 App Icons (App Cleaner 46pt + Ice 76pt + Tunnelblick 46pt)
            HStack(alignment: .center, spacing: 24) {
                Spacer(minLength: 0)

                appShowcaseIcon(at: 0, in: previewApps, size: 46)
                appShowcaseIcon(at: 1, in: previewApps, size: 76)
                appShowcaseIcon(at: 2, in: previewApps, size: 46)

                Spacer(minLength: 0)
            }

            Spacer()

            // Review lists the updates; Clarify installs none, so there is no Update (ADR-CLARIFY-2026-10-29-004).
            HStack(spacing: 8) {
                Spacer()
                BentoReviewButton {
                    selectedUpdaterAppID = updatable.first?.id
                    openFocusedReview(tab: .updater)
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    /// The icon of the `index`th app with an update, or nothing when fewer have one: the card shows no other app's.
    func appShowcaseIcon(at index: Int, in previewApps: [InstalledAppInfo], size: CGFloat) -> some View {
        Group {
            if index < previewApps.count {
                Image(nsImage: icons.icon(forFile: previewApps[index].bundleURL.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size, height: size)
                    .shadow(color: Color.black.opacity(0.32), radius: 8, x: 0, y: 4)
            }
        }
    }

    // Card 2: "Uninstall apps you no longer need"
    var bentoUninstallerCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Uninstall apps you no longer need")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)

                    Text(
                        "Remove apps together with the support files they keep."
                    )
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.76))
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 10)

                AppsUninstallerIconView(size: 52)
            }

            Spacer()

            HStack {
                Spacer()
                BentoReviewButton {
                    openFocusedReview(tab: .uninstaller)
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    /// A small card's title, always whole, with its description under it only when all of the description fits in the
    /// card; otherwise the title alone. The text takes the card's width left of its icon, which keeps the icon at the
    /// card's right edge.
    func smallCardText(_ title: String, description: String) -> some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 6) {
                smallCardTitle(title)

                Text(verbatim: description)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.76))
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            smallCardTitle(title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A small card's title, on as many lines as it takes.
    func smallCardTitle(_ title: String) -> some View {
        Text(verbatim: title)
            .font(.system(size: 17, weight: .bold))
            .foregroundColor(.white)
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    // Card 3: "App Leftovers"
    var bentoLeftoversCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                smallCardText(
                    AppsListing.leftoversTitle(leftovers, checked: leftoversChecked),
                    description: AppsListing.leftoversDescription(checked: leftoversChecked))

                AppsLeftoversIconView(size: 46)
            }

            Spacer()

            HStack(spacing: 8) {
                Spacer()
                BentoReviewButton {
                    openFocusedReview(tab: .leftovers)
                }
                Button {
                    activeTab = .leftovers
                    performAction()
                } label: {
                    Text("Remove")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Color(red: 0.06, green: 0.12, blue: 0.38))
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.white)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasTickedLeftovers)
                .opacity(hasTickedLeftovers ? 1 : 0.5)
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    /// Whether a leftover removal would take anything: off, and dimmed, when no group has a ticked file.
    var hasTickedLeftovers: Bool {
        !AppsListing.tickedLeftoverGroups(
            leftovers, selectedLeftoverIDs: selectedLeftoverIDs, deselectedSubcategoryIDs: deselectedSubcategoryIDs
        ).isEmpty
    }

    // Card 4: Installation Files Found
    var bentoInstallersCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                smallCardText(
                    String(localized: "\(ThemeStyle.formatBytes(installersTotalBytes)) of Installation Files Found"),
                    description: String(
                        localized: "Disk images and installer packages left on this Mac."))

                AppsInstallersIconView(size: 46)
            }

            Spacer()

            HStack {
                Spacer()
                BentoReviewButton {
                    openFocusedReview(tab: .installers)
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    func openFocusedReview(tab: SubModuleTab) {
        activeTab = tab
        sortOrder = tab == .uninstaller ? .name : .size
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            stage = .focusedReview(tab)
        }
    }
}
