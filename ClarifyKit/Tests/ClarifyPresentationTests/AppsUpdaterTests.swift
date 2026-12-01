import ClarifyDomain
import Foundation
import Testing

@testable import ClarifyPresentation

/// The Updater's Show Skipped: it has an effect only while a skip hides an update, and it turns itself off once none
/// does, so the next Skip This Version hides its app (lane B, UR20).
@Suite("Applications updater skips")
@MainActor
struct AppsUpdaterTests {
    private static let ice = AppsFixtures.apps[0]
    private static let keka = AppsFixtures.apps[4]

    @Test func restoringTheLastSkipTurnsShowSkippedOff() {
        let apps = [Self.ice, Self.keka]
        let showing = AppsListing.keepsShowingSkipped(true, apps: apps, skippedVersions: [:])
        #expect(!showing)

        let kekaSkipped = [Self.keka.bundleIdentifier.lowercased(): "2.0"]
        let listed = AppsListing.updatable(apps, skippedVersions: kekaSkipped, includeSkipped: showing)
        #expect(listed.map(\.displayName) == ["Ice"])
    }

    @Test func showSkippedStaysOnWhileASkipStillHidesAnUpdate() {
        let apps = [Self.ice, Self.keka]
        let skipped = [Self.ice.bundleIdentifier.lowercased(): "2.0"]
        #expect(AppsListing.keepsShowingSkipped(true, apps: apps, skippedVersions: skipped))
        #expect(!AppsListing.keepsShowingSkipped(false, apps: apps, skippedVersions: skipped))
    }

    /// Settings saves the Updater's Ignore List under the key the update check reads (lane B, UL8); this pins the
    /// Settings side, and `ApplicationsServiceTests.anAppOnTheUpdatersIgnoreListIsNotChecked` the other.
    @Test func settingsSavesTheUpdatersIgnoreListUnderTheKeyTheCheckReads() {
        #expect(SettingsScreen.IgnoreListCategory.updater.rawValue == IgnoreList.updaterCategory)
    }

    /// A skip of a version older than the one offered hides nothing, so the toggle does not show for it.
    @Test func theToggleShowsOnlyWhileASkipHidesAnUpdate() {
        let apps = [Self.ice, Self.keka]
        #expect(!AppsListing.hidesSkippedUpdates(apps, skippedVersions: [:]))
        #expect(
            !AppsListing.hidesSkippedUpdates(
                apps, skippedVersions: [Self.ice.bundleIdentifier.lowercased(): "1.5"]))
        #expect(
            AppsListing.hidesSkippedUpdates(
                apps, skippedVersions: [Self.ice.bundleIdentifier.lowercased(): "2.0"]))
    }
}
