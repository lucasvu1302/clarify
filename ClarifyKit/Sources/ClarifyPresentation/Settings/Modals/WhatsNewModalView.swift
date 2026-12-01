import AppKit
import ClarifyDomain
import SwiftUI

struct WhatsNewModalView: View {
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What's New in Clarify")
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(.white)
                .padding(.top, 22)

            VStack(alignment: .leading, spacing: 12) {
                whatsNewRow(
                    icon: IconCatalog.sectionSymbol(.storageMap), color: ModuleTheme.storageMap.primaryAccent,
                    title: "Enhanced Storage Map",
                    desc:
                        "Full Macintosh HD indexing with interactive non-overlapping bubble map and hover speech-bubble cards."
                )
                whatsNewRow(
                    icon: IconCatalog.sectionSymbol(.fileReview), color: ModuleTheme.fileReview.primaryAccent,
                    title: "File Review Manager",
                    desc:
                        "Bento summary dashboard and dedicated dark-frosted managers for Duplicates, Look-alike Photos, Large Files, and Downloads."
                )
                whatsNewRow(
                    icon: IconCatalog.sectionSymbol(.liveMonitor), color: ModuleTheme.liveMonitor.primaryAccent,
                    title: "Interactive Live Monitor",
                    desc: "In-place View All recommendations and Mac Status telemetry.")
                whatsNewRow(
                    icon: IconCatalog.settingsTabSymbol(.general), color: ModuleTheme.checkup.primaryAccent,
                    title: "Settings & Menu Bar",
                    desc:
                        "Choose the modules Checkup scans, keep items out of its results with the Ignore List, and watch storage, memory, battery, CPU and network from the menu bar."
                )
            }

            Spacer()

            HStack {
                Spacer()
                Button("Continue", action: onClose)
                    .buttonStyle(.borderedProminent)
                    .tint(ModuleTheme.checkup.primaryAccent)
            }
            .padding(.bottom, 18)
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.13, green: 0.11, blue: 0.20))
        .preferredColorScheme(.dark)
    }

    private func whatsNewRow(icon: String, color: Color, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundColor(color)
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(title.translated)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                Text(desc.translated)
                    .font(.system(size: 11.5))
                    .foregroundColor(Color.white.opacity(0.68))
            }
        }
    }
}
