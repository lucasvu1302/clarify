import AppKit
import ClarifyDomain
import SwiftUI

extension SecurityScreen {
    /// The note on the safe card: what Protection checks (spec 30-005, R1).
    static let safeCardNote = "Security checks launch items, app signatures and scripts."

    /// The Chrome card's title, for the privacy items its Remove takes: those ticked (spec 30-015, R3).
    static func chromeCardTitle(count: Int) -> String {
        String(localized: "\(count) Google Chrome\nPrivacy Items Found")
    }

    /// How many of Chrome's privacy items the card counts: those of the traces its Remove takes (spec 30-015, R3.f).
    static func chromeCardCount(_ traces: [PrivacyTraceItem]) -> Int {
        removableTicked(traces, source: .chrome).reduce(0) { $0 + $1.itemCount }
    }

    /// The headline above the cards: the scan running, the threats found, none found once it ended, or, after Stop with
    /// no threat, that it stopped, with no result (spec 30-011, R1).
    static func headline(isRunning: Bool, isStopped: Bool, threatCount: Int) -> String {
        if isRunning { return String(localized: "Looking for threats...") }
        if threatCount == 0 {
            return isStopped ? String(localized: "Scan stopped.") : String(localized: "No threats found.")
        }
        return threatCount == 1
            ? String(localized: "1 threat found!") : String(localized: "\(threatCount) threats found!")
    }

    // MARK: - Stage 3: Security 4-Card Bento Summary

    var bentoSummaryDashboard: some View {
        ZStack {
            // Deep Clarify Magenta-Plum atmospheric wash (#520028 -> #7B054E)
            LinearGradient(
                colors: [
                    Color(red: 0.30, green: 0.01, blue: 0.16).opacity(0.70),
                    Color(red: 0.48, green: 0.03, blue: 0.31).opacity(0.62),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                // Top Header: "↺ Start Over" on left, "Security" centered (inline with traffic lights at y=10pt)
                StartOverHeader(title: "Security") {
                    guard !isRemoving else { return }
                    stopScan()
                    withAnimation(.easeInOut(duration: 0.22)) {
                        stage = .intro
                    }
                }

                Spacer(minLength: 28)

                // Center Headline + "Manage Privacy Items" Button
                VStack(spacing: 5) {
                    Text(
                        verbatim: Self.headline(
                            isRunning: isBackgroundMalwareScanRunning, isStopped: isDeepScanStopped,
                            threatCount: detectedThreats.count)
                    )
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(.white)

                    Text(
                        isBackgroundMalwareScanRunning
                            ? "You can review privacy items while the scan runs."
                            : (detectedThreats.isEmpty
                                ? "Review the privacy items Clarify found."
                                : "Review each threat before you move it to the Trash.")
                    )
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(Color.white.opacity(0.94))

                    Button {
                        if !detectedThreats.isEmpty {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                stage = .focusedThreatCheck
                            }
                        } else {
                            activeTopCategory = .privacy
                            activePrivacySource = countedSources.first ?? .chrome
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                stage = .fullManager(.privacy)
                            }
                        }
                    } label: {
                        Text(detectedThreats.isEmpty ? "Manage Privacy Items" : "Review Detected Threats")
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
                    .padding(.top, 12)
                }

                Spacer(minLength: 24)

                // 4-Card Bento Grid
                HStack(spacing: 12) {
                    // Card 1 (Left Tall Card): "Looking for Threats..." -> "No Threats Found"
                    bentoMalwareCard
                        .frame(width: 316, height: 364)

                    // Right Column (Top Wide Card + Bottom 2 Half Cards)
                    VStack(spacing: 12) {
                        let hasBottomRow = countedSources.contains(.chrome) || countedSources.contains(.recentItems)

                        // Card 2 (Top Wide): the apps macOS allows to use the camera or the microphone, or those that
                        // can ask, the whole column when no card below has a count to show
                        bentoCameraMicCard
                            .frame(maxWidth: .infinity)
                            .frame(height: hasBottomRow ? 176 : 364)

                        // Bottom Row: Chrome's traces and Recent Items, each card only for a count Clarify read
                        if hasBottomRow {
                            HStack(spacing: 12) {
                                if countedSources.contains(.chrome) {
                                    bentoChromeCard
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 176)
                                }

                                if countedSources.contains(.recentItems) {
                                    bentoRecentItemsCard
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 176)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: 960)
                .padding(.horizontal, 42)
                .padding(.bottom, 42)
            }
        }
    }

    // Card 1: "Looking for Threats..." (Phase A) -> the threats found, "Scan Stopped" or "No Threats Found" (Phase B)
    var bentoMalwareCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isBackgroundMalwareScanRunning {
                Text("Looking for Threats...")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)

                Text("Checking launch items, app signatures\nand scripts.")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.78))
                    .lineSpacing(1.5)

                Spacer()

                VStack(spacing: 10) {
                    SecurityCardArtwork(
                        symbol: "shield.lefthalf.filled", size: 84,
                        style: .hero, glow: Color.pink.opacity(0.45))

                    Text(verbatim: readout.inspected)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Color.white.opacity(0.85))
                        .lineLimit(1)

                    if let filesLine = readout.filesScannedLine(running: true) {
                        Text(verbatim: filesLine)
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(Color.white.opacity(0.92))
                    }
                }
                .frame(maxWidth: .infinity)

                Spacer()

                HStack {
                    Spacer()
                    bentoReviewButton(title: "Stop") {
                        stopScan()
                        withAnimation(.easeInOut(duration: 0.25)) {
                            isBackgroundMalwareScanRunning = false
                            isDeepScanStopped = true
                        }
                    }
                }
            } else if !detectedThreats.isEmpty {
                Text(
                    verbatim: detectedThreats.count == 1
                        ? String(localized: "1 Threat Found")
                        : String(localized: "\(detectedThreats.count) Threats Found")
                )
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)

                Text(
                    verbatim:
                        "\(detectedThreats.map(\.name).joined(separator: ", "))\n\(detectedThreats.first?.executablePath ?? "")"
                )
                .font(.system(size: 12, weight: .regular))
                .foregroundColor(Color.white.opacity(0.86))
                .lineLimit(2)
                .lineSpacing(1.5)

                Spacer()

                VStack(spacing: 12) {
                    SecurityCardArtwork(
                        symbol: "exclamationmark.shield.fill", size: 90,
                        style: .hero, glow: Color.red.opacity(0.55))

                    if let filesLine = readout.filesScannedLine(running: false) {
                        Text(verbatim: filesLine)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                .frame(maxWidth: .infinity)

                Spacer()

                HStack(spacing: 8) {
                    Spacer()
                    bentoReviewButton {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            stage = .focusedThreatCheck
                        }
                    }

                    // Removes the ticked threats only, and is off while none is ticked.
                    let anyTicked = detectedThreats.contains { selectedThreatIDs.contains($0.id) }
                    bentoRemoveButton(isEnabled: anyTicked) {
                        removeSelectedThreats()
                    }
                }
            } else if isDeepScanStopped {
                // Stopped before its end with no threat found: the scan cannot say the Mac is safe
                // (ADR-CLARIFY-2026-10-29-004).
                Text("Scan Stopped")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)

                Text("The malware scan was stopped\nbefore it finished.")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.80))
                    .lineSpacing(1.5)

                Spacer()

                VStack(spacing: 12) {
                    SecurityCardArtwork(
                        symbol: "shield.lefthalf.filled", size: 84,
                        style: .hero)

                    if let filesLine = readout.filesScannedLine(running: false) {
                        Text(verbatim: filesLine)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                .frame(maxWidth: .infinity)

                Spacer()
            } else {
                // Phase B: "No Threats Found"
                Text("No Threats Found")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(.white)

                Text("The malware scan found no threats\nin the places it checked.")
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.80))
                    .lineSpacing(1.5)

                Spacer()

                VStack(spacing: 12) {
                    SecurityCardArtwork(
                        symbol: "checkmark.shield.fill", size: 92, style: .hero,
                        glow: Color.pink.opacity(0.45))

                    if let filesLine = readout.filesScannedLine(running: false) {
                        Text(verbatim: filesLine)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                    }
                }
                .frame(maxWidth: .infinity)

                Spacer()

                // What Protection checks, in a pill banner at the bottom
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.94, green: 0.22, blue: 0.72),
                                        Color(red: 0.58, green: 0.12, blue: 0.86),
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 22, height: 22)

                        if let lionImg = AssetLoader.lucasLionBadgeImage {
                            Image(nsImage: lionImg)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 15, height: 15)
                        } else {
                            Image(systemName: "shield.lefthalf.filled")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.white)
                        }
                    }

                    Text(Self.safeCardNote.translated)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.92))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(Color.white.opacity(0.88))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.20), lineWidth: 0.5)
                )
            }
        }
        .padding(22)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.72, green: 0.34, blue: 0.64).opacity(0.62),
                            Color(red: 0.56, green: 0.18, blue: 0.48).opacity(0.58),
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                )
        )
    }

    // Card 2: "N Apps Access Your Mic and Camera", or "N Apps Can Ask for Your Mic and Camera" without macOS's answer
    var bentoCameraMicCard: some View {
        let totalUnique = Set(
            permissionEntries
                .filter { $0.kind == .camera || $0.kind == .microphone }
                .map(\.appPath)
        ).count

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: Self.cameraMicTitle(count: totalUnique, allowed: permissionsAreAllowed))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)

                    Text(
                        "See the whole list, and change it in Privacy & Security."
                    )
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundColor(Color.white.opacity(0.76))
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 10)

                SecurityCardArtwork(symbol: "video.fill", size: 46)
            }

            Spacer()

            HStack {
                Spacer()
                bentoReviewButton {
                    activePermissionKind = .camera
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        stage = .focusedCameraMic
                    }
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    // Card 3: Chrome's removable privacy items, its cookies and its downloads history (spec 30-015, R3)
    var bentoChromeCard: some View {
        let count = Self.chromeCardCount(privacyTraces)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Text(
                    verbatim: removedChromeCard && count == 0
                        ? String(localized: "Google Chrome\nPrivacy Items Cleaned") : Self.chromeCardTitle(count: count)
                )
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .lineSpacing(2)
                // In the smallest window a count of 1,000 or more needs a fifth line, which the card has no
                // room for: the title shrinks rather than losing its end (spec 30-015, R3.i).
                .minimumScaleFactor(0.8)

                Spacer()

                Image(nsImage: icons.icon(forFile: "/Applications/Google Chrome.app"))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 44, height: 44)
                    .shadow(color: Color.black.opacity(0.28), radius: 5, x: 0, y: 3)
            }

            Spacer()

            HStack(spacing: 8) {
                Spacer()
                bentoReviewButton {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        stage = .focusedChromePrivacy
                    }
                }
                // Takes the ticked traces only, and is off while none is ticked.
                if !removedChromeCard {
                    bentoRemoveButton(isEnabled: count > 0) {
                        removeSelectedPrivacyTraces(for: .chrome)
                    }
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    // Card 4: "21 Recent Items Found"
    var bentoRecentItemsCard: some View {
        let count = totalItems(for: .recentItems)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Text(
                    verbatim: removedRecentItemsCard && count == 0
                        ? String(localized: "Recent Items Cleaned") : String(localized: "\(count) Recent Items Found")
                )
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .lineSpacing(2)

                Spacer()

                SecurityCardArtwork(symbol: "list.bullet.rectangle.portrait.fill", size: 44)
            }

            Spacer()

            HStack(spacing: 8) {
                Spacer()
                // Review only opens the lists: their ticks stay as the scan set them or the user left them (UF9).
                bentoReviewButton {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        stage = .focusedRecentItems
                    }
                }
                // Takes the ticked lists only, and is off while none is ticked.
                let anyRecentTicked = privacyTraces.contains {
                    $0.source == .recentItems && $0.isSelected && $0.itemCount > 0
                }
                if !removedRecentItemsCard {
                    bentoRemoveButton(isEnabled: anyRecentTicked) {
                        removeSelectedPrivacyTraces(for: .recentItems)
                    }
                }
            }
        }
        .padding(22)
        .background(BentoCardBackground())
    }

    func bentoReviewButton(title: String = "Review", action: @escaping () -> Void) -> some View {
        BentoReviewButton(title: Text(title.translated), action: action)
    }

    /// A card's Remove, white beside its Review, and dimmed and off while nothing is ticked.
    func bentoRemoveButton(isEnabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Remove")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(Color(red: 0.32, green: 0.02, blue: 0.20))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
    }
}

extension SecurityScreen {
    /// What the malware card and the Threat Check manager show while no threat is listed: the scan still looking,
    /// the scan stopped before its end, or the Mac safe, which only a finished scan may say (ADR-CLARIFY-2026-10-29-004,
    /// UF2).
    enum MalwareEmptyState: Equatable {
        case looking
        case stopped
        case safe
    }

    static func malwareEmptyState(running: Bool, stopped: Bool) -> MalwareEmptyState {
        if running { return .looking }
        return stopped ? .stopped : .safe
    }
}
