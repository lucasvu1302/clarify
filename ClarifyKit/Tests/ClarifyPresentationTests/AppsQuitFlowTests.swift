import AppKit
import ClarifyDomain
import ClarifyTestSupport
import Foundation
import SwiftUI
import Testing

@testable import ClarifyPresentation

extension HostedViewTests {
    /// The quit prompt Applications shows before Uninstall while a ticked app is open: Cancel runs nothing and keeps
    /// the ticks, Continue leaves the still-open app and its files where they are, and the list behind the prompt does
    /// not change while it shows (lane B, UA2, UA3, UA20; SPEC-CLARIFY-2026-11-30-004 R2).
    @Suite("Applications quit flows")
    @MainActor
    struct AppsQuitFlows {
        private static let size = NSSize(width: 947, height: 720)
        private static let notion = AppsFixtures.apps[9]
        private static let raycast = AppsFixtures.apps[10]
        /// The Uninstaller's footer button and the first row's checkbox, from the window's bottom left.
        private static let uninstall = NSPoint(x: 872, y: 720 - 684)
        private static let firstCheckbox = NSPoint(x: 259.5, y: 720 - 125)

        private static func blankIcons() -> FileIconCache {
            FileIconCache(fetch: { _ in NSImage(size: NSSize(width: 16, height: 16)) })
        }

        private static func running(_ app: InstalledAppInfo) -> RunningApp {
            RunningApp(bundleID: app.bundleIdentifier, name: app.displayName, path: app.bundleURL.path)
        }

        /// The prompt's Continue and Cancel in the window: the prompt sits in the middle of the screen.
        private static func promptButtons(apps: Int) -> (continue: NSPoint, cancel: NSPoint) {
            let prompt = NSHostingView(
                rootView: QuitAppsPrompt(
                    apps: (0..<apps).map { RunningApp(bundleID: "id\($0)", name: "App", path: nil) },
                    message: Text(verbatim: "Quit open applications first so their files are not in use."),
                    ignoreTitle: Text(verbatim: "Continue"), icon: { _ in NSImage() }, accent: .pink,
                    isQuitting: false, onQuit: { _ in }, onQuitAll: {}, onIgnore: {}, onCancel: {}))
            let height = prompt.fittingSize.height
            let left = (size.width - QuitAppsPrompt.width) / 2
            let bottom = (size.height - height) / 2
            return (
                NSPoint(x: left + 42, y: bottom + 31),
                NSPoint(x: left + QuitAppsPrompt.width - QuitAppsPromptFlows.cancelInset, y: bottom + 31)
            )
        }

        private static func screen(_ engine: RecordingApplicationsManager, quitter: FakeAppQuitter) -> HostedView {
            HostedView(
                AppsScreen(
                    engine: engine, initialStage: .focusedReview(.uninstaller), apps: AppsFixtures.apps,
                    selectedAppIDs: [notion.id, raycast.id], icons: blankIcons(), appQuitter: quitter),
                size: size)
        }

        /// Cancel drops the Uninstall: nothing is removed, and once the app has quit, Uninstall takes the same ticks.
        @Test func cancelRunsNothingAndKeepsTheTicks() async throws {
            try await preservingDefaults {
                let engine = RecordingApplicationsManager()
                let quitter = FakeAppQuitter(running: [Self.running(Self.notion)])
                let window = Self.screen(engine, quitter: quitter)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.uninstall)
                await window.settle()
                window.click(at: Self.promptButtons(apps: 1).cancel)
                await window.settle()
                // The prompt is gone: where Continue was, a click runs nothing either.
                window.click(at: Self.promptButtons(apps: 1).continue)
                await window.settle()
                #expect(engine.removals.isEmpty)

                quitter.close(Self.notion.bundleIdentifier)
                window.click(at: Self.uninstall)
                try await window.wait { !engine.removals.isEmpty }
                #expect(engine.removals.map { $0.apps.map(\.id) } == [[Self.notion.id, Self.raycast.id]])
            }
        }

        /// Continue removes the apps that quit and leaves the one still open, whose bundle and files stay where they are.
        @Test func continueLeavesTheStillOpenAppInPlace() async throws {
            try await preservingDefaults {
                let engine = RecordingApplicationsManager()
                let quitter = FakeAppQuitter(running: [Self.running(Self.notion)])
                let window = Self.screen(engine, quitter: quitter)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.uninstall)
                await window.settle()
                window.click(at: Self.promptButtons(apps: 1).continue)
                try await window.wait { !engine.removals.isEmpty }

                #expect(engine.removals.map { $0.apps.map(\.id) } == [[Self.raycast.id]])
            }
        }

        /// While the prompt shows, a click on the list behind it changes no tick.
        @Test func theListBehindThePromptDoesNotChange() async throws {
            try await preservingDefaults {
                let engine = RecordingApplicationsManager()
                let quitter = FakeAppQuitter(running: [Self.running(Self.notion)])
                let window = Self.screen(engine, quitter: quitter)
                defer { window.close() }
                await window.settle()

                window.click(at: Self.uninstall)
                await window.settle()
                window.click(at: Self.firstCheckbox)
                await window.settle()
                window.click(at: Self.promptButtons(apps: 1).cancel)
                await window.settle()
                quitter.close(Self.notion.bundleIdentifier)
                window.click(at: Self.uninstall)
                try await window.wait { !engine.removals.isEmpty }

                #expect(engine.removals.map { $0.apps.map(\.id) } == [[Self.notion.id, Self.raycast.id]])
            }
        }
    }
}

/// Which ticked apps a quit prompt still finds open when the user goes on (lane B, UA3).
@Suite("Applications still-open apps")
@MainActor
struct AppsStillOpenTests {
    /// An app still open after Continue stays where it is, and its row says it is open (R5.c; T11 review,
    /// tests-inv4#4): the removal's outcomes give it the app-running refusal, which RemovalResult turns into its note.
    @Test func anAppStillOpenAfterContinueSaysItIsOpen() throws {
        let apps = AppsFixtures.apps
        let notion = try #require(apps.first { $0.displayName == "Notion" })
        let raycast = try #require(apps.first { $0.displayName == "Raycast" })

        let outcomes = AppsListing.outcomesKeepingOpenApps(
            [RemovalOutcome(url: raycast.bundleURL, status: .moved(bytes: 1))], stillOpen: [notion])
        let result = RemovalResult(
            entries: [notion, raycast].map { ($0.id, $0.bundleURL, $0.totalSizeBytes) }, outcomes: outcomes)

        #expect(result.movedIDs == [raycast.id])
        #expect(result.notes[notion.id] == RemovalNotes.note(for: .refused(.appRunning)))
        #expect(result.notes[notion.id] == "This app is open. Quit it, then clean it again.")
    }

    @Test func anAppIsStillOpenByItsBundleIDOrItsPath() {
        let apps = AppsFixtures.apps
        let open = [
            RunningApp(bundleID: apps[9].bundleIdentifier.uppercased(), name: "Notion", path: nil),
            RunningApp(bundleID: "/elsewhere", name: "Raycast", path: apps[10].bundleURL.path),
        ]
        let still = AppsListing.stillOpenApps([apps[4], apps[9], apps[10]], open: open)
        #expect(still.map(\.id) == [apps[9].id, apps[10].id])
    }

    /// Of two ticked copies under one bundle id, only the copy the prompt found open is still open (lane B, review F1).
    @Test func onlyTheOpenCopyOfTwoIsStillOpen() {
        func copy(_ name: String) -> InstalledAppInfo {
            InstalledAppInfo(
                bundleURL: URL(fileURLWithPath: "/Applications/\(name).app"), bundleIdentifier: "com.apple.dt.Xcode",
                displayName: name, version: "1.0", vendor: "Apple", totalSizeBytes: 1, serviceFiles: [])
        }
        let beta = copy("Xcode-beta")
        let xcode = copy("Xcode")
        let open = [RunningApp(bundleID: "com.apple.dt.Xcode", name: "Xcode", path: xcode.bundleURL.path)]

        #expect(AppsListing.stillOpenApps([beta, xcode], open: open).map(\.id) == [xcode.id])
    }
}
