import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - About Modal

struct AboutModalView: View {
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 10)

            Image(nsImage: IconCatalog.appBrandImage(size: 156))
                .resizable()
                .interpolation(.high)
                .frame(width: 78, height: 78)
                .shadow(color: Palette.hex(0x0071E3).opacity(0.42), radius: 14, x: 0, y: 6)

            VStack(spacing: 4) {
                Text("Clarify")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(.white)
                // The version and build the bundle states (ADR-CLARIFY-2026-10-30-001)
                if let line = AppVersion.aboutLine(in: Bundle.main.infoDictionary) {
                    Text(verbatim: line)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(Color.white.opacity(0.72))
                }
            }

            Text(
                "Junk Sweep, on-demand threat and privacy checks, Storage Map and maintenance tasks."
            )
            .font(.system(size: 12))
            .foregroundColor(Color.white.opacity(0.62))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28)

            Spacer()

            Button("Close", action: onClose)
                .buttonStyle(.borderedProminent)
                .tint(Palette.hex(0x0071E3))
                .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.08, green: 0.11, blue: 0.18))
        .preferredColorScheme(.dark)
    }
}
