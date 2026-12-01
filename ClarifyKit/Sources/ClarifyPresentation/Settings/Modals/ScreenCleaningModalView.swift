import AppKit
import ClarifyDomain
import SwiftUI

struct ScreenCleaningModalView: View {
    let onClose: () -> Void
    @State private var isCompleted: Bool = false

    var body: some View {
        VStack(spacing: 18) {
            IconTileBadge(
                symbol: "sparkles",
                primary: Palette.hex(0x3898FF),
                secondary: Palette.hex(0x0066CC),
                size: 68
            )

            Text(isCompleted ? "Screen Wiped" : "Screen Cleaning Mode")
                .font(.system(size: 21, weight: .bold))
                .foregroundColor(.white)

            Text(
                isCompleted
                    ? "Open Screen Cleaning Mode again from the menu bar or Live Monitor."
                    : "Wipe the screen with a soft, lint-free cloth, then click Finish."
            )
            .font(.system(size: 13))
            .foregroundColor(Color.white.opacity(0.78))
            .multilineTextAlignment(.center)
            .frame(maxWidth: 420)

            Text("Keys and clicks still work while this window is open.")
                .font(.system(size: 11.5))
                .foregroundColor(Color.white.opacity(0.58))
                .multilineTextAlignment(.center)

            HStack(spacing: 12) {
                if !isCompleted {
                    Button {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.82)) {
                            isCompleted = true
                        }
                        SoundPlayer.play(.cleanCompleted)
                    } label: {
                        Text("Finish")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Color(white: 0.12))
                            .padding(.horizontal, 20)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        onClose()
                    } label: {
                        Text("Done")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(Color(white: 0.12))
                            .padding(.horizontal, 24)
                            .padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 6)
        }
        .padding(32)
        .frame(width: 520, height: 360)
        .background(Color(red: 0.06, green: 0.10, blue: 0.18))
    }
}
