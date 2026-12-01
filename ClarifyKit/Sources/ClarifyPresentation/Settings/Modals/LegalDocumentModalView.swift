import AppKit
import ClarifyDomain
import SwiftUI

// MARK: - Legal Documents Modal (Terms of Service & Privacy Policy)

struct LegalDocumentModalView: View {
    enum Kind {
        case terms
        case privacy
    }

    let kind: Kind
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(kind == .terms ? "Clarify Terms of Service" : "Clarify Privacy & Data Protection Policy")
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
                .padding(.top, 24)

            ScrollView {
                Text((kind == .terms ? Self.termsText : Self.privacyText).translated)
                    .font(.system(size: 12))
                    .foregroundColor(Color.white.opacity(0.78))
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.black.opacity(0.25)))

            HStack {
                Spacer()
                Button("Close", action: onClose)
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.hex(0x7B42F6))
            }
            .padding(.bottom, 18)
        }
        .padding(.horizontal, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.13, green: 0.11, blue: 0.20))
        .preferredColorScheme(.dark)
    }

    static let termsText =
        """
        1. Use
        Clarify runs on your Mac, with no account to sign in to and nothing to activate.

        2. What Clarify changes
        Clarify's scans run on your Mac. Files you remove with Clarify go to the Trash, which Clarify never empties. Maintenance tasks run only when you start them in Upkeep. The Ignore List keeps the items in it out of Checkup's results.
        """

    static let privacyText =
        """
        1. Your files stay on your Mac
        Clarify scans your disk, caches, duplicates and Storage Map folders on this Mac. No file names, documents, photos or folder trees leave it.

        2. No analytics
        Clarify has no account and collects no analytics.

        3. Update checks
        To show which apps have an update, Apps asks the App Store about the apps installed from it, sending each app's bundle identifier to Apple, and downloads the update feed each other app names.

        4. Full Disk Access
        Full Disk Access lets Clarify read what macOS protects: other apps' containers, Safari's history, Mail's database and the Trash. What it reads stays on this Mac.
        """
}
