import SwiftUI

extension View {
    /// One of the shell's mounted screens: seen, hit-tested and marked active only while `section` is the selected one,
    /// and answering the shell's alignment guides at its root.
    func shellScreen(_ section: NavigationSection, selected: NavigationSection) -> some View {
        opacity(selected == section ? 1 : 0)
            .allowsHitTesting(selected == section)
            .environment(\.isScreenActive, selected == section)
            .screenAlignmentGuides()
    }
}
