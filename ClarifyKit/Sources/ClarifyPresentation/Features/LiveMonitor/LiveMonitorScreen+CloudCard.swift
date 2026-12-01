import ClarifyDomain
import SwiftUI

extension LiveMonitorScreen {
    // MARK: - Right Area: Cloud Files Card

    var cloudFilesCTACard: some View {
        ZStack(alignment: .topTrailing) {
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 18)

                HStack(spacing: 14) {
                    IconTileBadge(
                        symbol: "icloud.and.arrow.down.fill",
                        primary: ModuleTheme.cloudFiles.primaryAccent,
                        secondary: ModuleTheme.cloudFiles.secondaryAccent,
                        size: 42
                    )

                    Text("See the largest files your cloud folders keep on this Mac.")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundColor(Color.white.opacity(0.70))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer()

                Button {
                    onSelectSection?(.cloudFiles)
                } label: {
                    Text("Open Cloud Files")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(ActivityCardBackground())
    }
}
