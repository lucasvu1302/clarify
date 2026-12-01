import SwiftUI

extension View {
    /// Gives one of the shell's screens explicit alignment guides where SwiftUI puts them anyway: its center, its top
    /// and its trailing edge, the guides the shell's stacks align by. Without them, each stack searched the screen's
    /// whole view tree for an explicit guide every time the shell laid out again, and with all ten screens mounted that
    /// search was 77% of the time of a stuttering scroll in Quick Tools on 2026-10-26. No screen sets these guides
    /// itself, so nothing moves.
    func screenAlignmentGuides() -> some View {
        self
            .alignmentGuide(HorizontalAlignment.center) { dimensions in dimensions.width / 2 }
            .alignmentGuide(VerticalAlignment.center) { dimensions in dimensions.height / 2 }
            .alignmentGuide(VerticalAlignment.top) { _ in 0 }
            .alignmentGuide(HorizontalAlignment.trailing) { dimensions in dimensions.width }
    }
}
