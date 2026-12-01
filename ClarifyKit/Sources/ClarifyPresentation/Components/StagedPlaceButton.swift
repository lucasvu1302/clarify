import AppKit
import SwiftUI

/// The Show in Finder of an item a removal left in a staging folder, on its row or on a completion: the item could not
/// go to the Trash, and the user moves it there in Finder (ADR-CLARIFY-2026-11-30-001).
struct StagedPlaceButton: View {
    let place: URL
    let accent: Color

    var body: some View {
        Button {
            NSWorkspace.shared.activateFileViewerSelecting([place])
        } label: {
            Text("Show in Finder")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(accent)
        }
        .buttonStyle(.plain)
    }
}
