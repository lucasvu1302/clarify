import SwiftUI

/// A white SF Symbol on a rounded tile in Upkeep's orange, as Junk Sweep's cards draw theirs. Clarify ships none of
/// the prototype's artwork (ADR-CLARIFY-2026-10-24-002), so Upkeep's bento draws these (spec 30-014, R4).
struct UpkeepBentoIcon: View {
    let systemName: String
    var size: CGFloat = 44

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        ZStack {
            tile.fill(
                LinearGradient(
                    colors: [ModuleTheme.upkeep.primaryAccent, ModuleTheme.upkeep.secondaryAccent],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            tile.strokeBorder(Color.white.opacity(0.35), lineWidth: 0.8)
            Image(systemName: systemName)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundColor(.white)
        }
        .frame(width: size, height: size)
        .shadow(color: Color.black.opacity(0.28), radius: 5, x: 0, y: 3)
    }
}
