import AppKit
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// The showcase's pose notifications change Quick Tools only while ClarifySnapshots renders: in the app they do
    /// nothing (review F7, SN13).
    @Suite("Showcase hooks")
    @MainActor
    struct ShowcaseInertTests {
        @Test func aPoseChangesQuickToolsOnlyWhileTheShowcaseRuns() async throws {
            try await preservingDefaults {
                let saved = ShowcaseLaunchMode.isActive
                defer { ShowcaseLaunchMode.isActive = saved }
                let window = HostedView(QuickToolsScreen { _ in }, size: NSSize(width: 947, height: 720))
                defer { window.close() }
                let pose = ShowcaseViewPose.QuickToolsState(favorites: [], searchText: "zzzz")

                ShowcaseLaunchMode.isActive = false
                let before = try await window.settledPixels()
                NotificationCenter.default.post(name: ShowcaseViewPose.quickToolsShowcaseNotification, object: pose)
                let inert = try await window.settledPixels()
                ShowcaseLaunchMode.isActive = true
                NotificationCenter.default.post(name: ShowcaseViewPose.quickToolsShowcaseNotification, object: pose)
                let posed = try await window.settledPixels()

                #expect(inert == before)
                #expect(posed != before)
            }
        }
    }
}
