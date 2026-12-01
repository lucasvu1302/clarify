import ClarifyDomain
import SwiftUI

/// A Live Monitor card's background: a dark violet gradient with a faint outline.
struct ActivityCardBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.21, green: 0.19, blue: 0.30).opacity(0.92),
                        Color(red: 0.19, green: 0.17, blue: 0.27).opacity(0.92),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
            )
    }
}
