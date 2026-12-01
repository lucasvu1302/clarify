import AppKit
import ClarifyDomain
import SwiftUI

extension SecurityScreen {
    // MARK: - Stage 5: the completion of a removal (Image 1 Parity)

    /// The completion card's words: its title, its count, what was done, the line for what stayed, and its badge.
    typealias CompletionDetails = (
        title: String,
        countTitle: String,
        actionSubtitle: String,
        notRemoved: String?,
        fallbackSymbol: String,
        heroSymbol: String
    )

    /// A completion's title for a removal that removed `done` items and left `failed`: everything, part of it, or
    /// nothing, which never gets a success title (spec 021, R7).
    static func completionTitle(done: Int, failed: Int) -> String {
        if done == 0 { return "Nothing Was Removed" }
        return failed == 0 ? "Removal Complete!" : "Removal Partly Done"
    }

    /// The completion hero's shield for a removal that removed `done` items and left `failed`: the check only when it
    /// removed everything, half a shield when it left some, and the warning when it removed nothing (UF4).
    static func completionHeroSymbol(done: Int, failed: Int) -> String {
        if done == 0 { return "exclamationmark.shield.fill" }
        return failed == 0 ? "checkmark.shield.fill" : "shield.lefthalf.filled"
    }

    /// The line under a completion's count of `removed` items: a success only when there is one (spec 021, R7).
    static func removedLine(_ removed: Int) -> String {
        removed == 0 ? "removed" : "successfully removed"
    }

    /// The completion card's words for `kind`.
    static func completionCardDetails(for kind: CompletedKind) -> CompletionDetails {
        switch kind {
        case .threatCheck(let count, let items):
            let left = items.filter { $0.note != nil }.count
            return (
                title: completionTitle(done: count, failed: left),
                countTitle: count == 1
                    ? String(localized: "One malware item")
                    : String(localized: "\(count) malware items"),
                actionSubtitle: removedLine(count),
                notRemoved: Self.notRemovedLine(count: left),
                fallbackSymbol: "exclamationmark.shield.fill",
                heroSymbol: completionHeroSymbol(done: count, failed: left)
            )
        case .privacy(let count, _, let notRemoved):
            return (
                title: completionTitle(done: count, failed: notRemoved),
                countTitle: count == 1
                    ? String(localized: "One privacy item")
                    : String(localized: "\(count) privacy items"),
                actionSubtitle: removedLine(count),
                notRemoved: Self.notRemovedLine(count: notRemoved),
                fallbackSymbol: "eye.slash.circle.fill",
                heroSymbol: completionHeroSymbol(done: count, failed: notRemoved)
            )
        }
    }

    func protectionCompletionCard(_ details: CompletionDetails) -> some View {
        ZStack(alignment: .leading) {
            // Main Floating Glassmorphic Card (Exact 744x456 floating card matching Image 1)
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.24),
                            Color.white.opacity(0.11),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.40),
                                    Color.white.opacity(0.12),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1
                        )
                )
                .overlay(alignment: .bottom) {
                    // Bottom Bar inside the Card: View Log (left) and Done (right)
                    HStack {
                        Button {
                            showingLogSheet = true
                        } label: {
                            Text("View Log".translated)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Color.white.opacity(0.86))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                stage = .bentoSummary
                            }
                        } label: {
                            Text("Done".translated)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(Color(red: 0.12, green: 0.12, blue: 0.16))
                                .padding(.horizontal, 22)
                                .frame(height: 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(Color.white)
                                )
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 24)
                }
                .overlay {
                    // Right Content Column (Title, Badges)
                    HStack(spacing: 0) {
                        Spacer().frame(width: 250)

                        VStack(alignment: .leading, spacing: 20) {
                            Text(details.title.translated)
                                .font(.system(size: 32, weight: .regular))
                                .foregroundColor(.white)

                            HStack(spacing: 14) {
                                IconTileBadge(
                                    symbol: details.fallbackSymbol,
                                    primary: ModuleTheme.security.primaryAccent,
                                    secondary: ModuleTheme.security.secondaryAccent,
                                    size: 40
                                )

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: details.countTitle)
                                        .font(.system(size: 16.5, weight: .bold))
                                        .foregroundColor(.white)

                                    Text(details.actionSubtitle.translated)
                                        .font(.system(size: 13, weight: .regular))
                                        .foregroundColor(Color.white.opacity(0.72))

                                    if let notRemoved = details.notRemoved {
                                        Text(verbatim: notRemoved)
                                            .font(.system(size: 13, weight: .regular))
                                            .foregroundColor(Color.white.opacity(0.72))
                                    }
                                }
                            }
                        }
                        .padding(.top, -10)

                        Spacer()
                    }
                }
                .frame(width: 744, height: 456)
                .padding(.leading, 42)

            // Overlapping Optical Aperture Hero Artwork (protrudes 42pt to the left of the card)
            AnimatedHEIFView(
                theme: theme,
                isScanning: false,
                size: 285,
                fallbackSymbol: details.heroSymbol
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .sheet(isPresented: $showingLogSheet) {
            logSummarySheet
        }
    }

    var logSummarySheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Security Activity Log".translated)
                    .font(.system(size: 16, weight: .bold))
                Spacer()
                Button("Done") {
                    showingLogSheet = false
                }
                .buttonStyle(.borderedProminent)
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch completedKind {
                    case .threatCheck(let count, let items):
                        Text("Threat Check Summary".translated)
                            .font(.system(size: 13, weight: .bold))
                        Text(verbatim: String(localized: "\(count) threat(s) moved to the Trash."))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)

                        ForEach(items) { item in
                            HStack(spacing: 8) {
                                Image(
                                    systemName: item.note == nil
                                        ? "checkmark.circle.fill" : "exclamationmark.circle.fill"
                                )
                                .foregroundColor(item.note == nil ? .green : .orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.system(size: 12, weight: .medium))
                                    if !item.path.isEmpty {
                                        Text(item.path)
                                            .font(.system(size: 10.5))
                                            .foregroundColor(.secondary)
                                    }
                                    if let note = item.note {
                                        Text(verbatim: note)
                                            .font(.system(size: 10.5))
                                            .foregroundColor(.orange)
                                    }
                                }
                            }
                        }
                    case .privacy(let count, let source, _):
                        Text("Privacy Cleanup Summary".translated)
                            .font(.system(size: 13, weight: .bold))
                        Text(verbatim: String(localized: "\(count) item(s) cleared from \(source.translated)."))
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    case nil:
                        EmptyView()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(20)
        .frame(width: 440, height: 280)
    }
}
