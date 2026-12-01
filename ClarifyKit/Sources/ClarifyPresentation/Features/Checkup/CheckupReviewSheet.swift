import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Checkup Deep Review Modal Sheet

struct CheckupReviewSheet: View {
    /// Where the user acts on a pillar's rows, for a pillar Run does not act on: Run cleans junk alone. None over no
    /// row, as there is nothing to act on.
    static func reviewNote(for pillar: CheckupScreen.PillarKind, rowCount: Int) -> String? {
        guard rowCount > 0 else { return nil }
        return switch pillar {
        case .junkSweep: nil
        case .security: String(localized: "Run cleans junk only. Remove these threats in Security.")
        case .upkeep: String(localized: "Run cleans junk only. Run these tasks in Upkeep.")
        case .apps:
            String(localized: "Run cleans junk only. Update these apps in the App Store or from the apps themselves.")
        case .fileReview: String(localized: "Run cleans junk only. Review these files in File Review.")
        }
    }

    /// What a row shows at its end: its size when it has one, and nothing otherwise.
    static func sizeText(for item: CheckupReviewItem) -> String? {
        item.sizeBytes > 0 ? ThemeStyle.formatBytes(item.sizeBytes) : nil
    }

    let pillar: CheckupScreen.PillarKind
    /// The rows the screen keeps for this pillar, so a tick stays when the sheet closes.
    @Binding var items: [CheckupReviewItem]
    let onClose: () -> Void

    var body: some View {
        ZStack {
            LiveBackgroundView(theme: pillar.theme, isPaused: true)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(pillar.theme.primaryAccent.opacity(0.35))
                                .frame(width: 36, height: 36)
                            Image(systemName: pillar.icon)
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.white)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(pillar.rawValue.translated) — Detailed Review")
                                .font(.system(size: 18, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                            Text("\(items.count) items found by Checkup")
                                .font(.system(size: 12))
                                .foregroundColor(Palette.white72)
                            if let note = Self.reviewNote(for: pillar, rowCount: items.count) {
                                Text(verbatim: note)
                                    .font(.system(size: 12))
                                    .foregroundColor(Palette.white72)
                            }
                        }
                    }
                    Spacer()
                    PillButton(title: "Done", isPrimary: true, tint: pillar.theme.primaryAccent, action: onClose)
                }
                .padding(22)
                .background(Palette.black30)

                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach($items) { $item in
                            HStack(spacing: 14) {
                                // Only Junk Sweep's rows have a checkbox: Run cleans the junk ticked, and acts on no
                                // other row. A Trash row is reported and never ticked, so it keeps the checkbox's
                                // place empty (ADR-CLARIFY-2026-10-29-004).
                                if pillar == .junkSweep {
                                    if item.isTickable {
                                        Checkbox(isChecked: $item.isSelected, accentColor: pillar.theme.primaryAccent)
                                    } else {
                                        Color.clear.frame(width: 20, height: 20)
                                    }
                                }

                                Image(systemName: item.icon)
                                    .font(.system(size: 16))
                                    .foregroundColor(pillar.theme.primaryAccent)
                                    .frame(width: 24)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundColor(.white)
                                    Text(item.subtitle)
                                        .font(.system(size: 11))
                                        .foregroundColor(Palette.white60)
                                        .lineLimit(1)
                                }

                                Spacer()

                                if let size = Self.sizeText(for: item) {
                                    Text(verbatim: size)
                                        .font(.system(size: 13, weight: .bold, design: .rounded))
                                        .foregroundColor(Palette.white90)
                                }
                            }
                            .clarifyCardStyle(cornerRadius: 12, padding: 12)
                        }
                    }
                    .padding(20)
                }
            }
        }
        .frame(width: 680, height: 480)
    }
}
