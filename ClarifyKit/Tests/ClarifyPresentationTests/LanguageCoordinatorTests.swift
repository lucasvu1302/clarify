import AppKit
import ClarifyTestSupport
import SwiftUI
import Testing

@testable import ClarifyPresentation

@Suite("LanguageCoordinator")
@MainActor
struct LanguageCoordinatorTests {
    @Test("a new choice is saved at once and waits for a restart; going back to the first one does not")
    func choose() {
        let store = FakeInterfaceLanguages(chosen: nil)
        let language = LanguageCoordinator(store: store, relauncher: FakeRelauncher())
        #expect(language.available == ["en", "vi"])
        #expect(language.chosen == nil)
        #expect(!language.waitsForRestart)

        language.choose("vi")
        #expect(store.chosen() == "vi")
        #expect(language.chosen == "vi")
        #expect(language.waitsForRestart)

        language.choose(nil)
        #expect(store.chosen() == nil)
        #expect(!language.waitsForRestart)
    }

    @Test("picking the language macOS already gives Clarify needs no restart")
    func systemLanguage() {
        let language = LanguageCoordinator(
            store: FakeInterfaceLanguages(chosen: nil, systemLanguage: "vi"), relauncher: FakeRelauncher())
        language.choose("vi")
        #expect(!language.waitsForRestart)
        language.choose("en")
        #expect(language.waitsForRestart)

        let pinned = LanguageCoordinator(
            store: FakeInterfaceLanguages(chosen: "vi", systemLanguage: "vi"), relauncher: FakeRelauncher())
        pinned.choose(nil)
        #expect(!pinned.waitsForRestart)
    }

    @Test("restarting relaunches Clarify, and a relaunch that cannot start is shown")
    func restart() {
        let relauncher = FakeRelauncher()
        let language = LanguageCoordinator(store: FakeInterfaceLanguages(chosen: "en"), relauncher: relauncher)
        language.choose("vi")

        language.restart()
        #expect(relauncher.relaunches == 1)
        #expect(language.restartError == nil)

        relauncher.fail()
        language.restart()
        #expect(relauncher.relaunches == 1)
        #expect(language.restartError != nil)

        language.choose("en")
        #expect(language.restartError == nil)
    }
}

extension HostedViewTests {
    @Suite("Language row")
    @MainActor
    struct LanguageRow {
        @Test("the row draws its picker, and the note and Restart Now link only while a restart is due")
        func row() {
            let settled = LanguageCoordinator(store: FakeInterfaceLanguages(), relauncher: FakeRelauncher())
            let waiting = LanguageCoordinator(store: FakeInterfaceLanguages(), relauncher: FakeRelauncher())
            waiting.choose("vi")

            let plain = HostedView(LanguageSettingView(coordinator: settled))
            let withNote = HostedView(LanguageSettingView(coordinator: waiting))
            defer {
                plain.close()
                withNote.close()
            }
            #expect(plain.drawnColorCount() > 1)
            #expect(withNote.host.fittingSize.height > plain.host.fittingSize.height + 20)
        }

        /// Settings › General shows the Language picker when the composition root hands it a coordinator, and no
        /// picker without one (SwiftUI on macOS 27 draws Picker directly rather than through an NSPopUpButton subview).
        @Test func generalTabShowsTheLanguageRow() async throws {
            try await preservingDefaults {
                let settings = FakeSettings(enabledNodes: [])
                let monitor = PermissionMonitor(settings: settings, probe: FakePermissionProbe())
                let language = LanguageCoordinator(store: FakeInterfaceLanguages(), relauncher: FakeRelauncher())
                let withRow = HostedView(
                    SettingsScreen(
                        initialTab: .general, settings: settings, permissionMonitor: monitor, language: language))
                let without = HostedView(
                    SettingsScreen(initialTab: .general, settings: settings, permissionMonitor: monitor))
                defer {
                    withRow.close()
                    without.close()
                }
                await withRow.settle()
                await without.settle()

                let withoutHeight = try #require(scrollDocumentHeight(in: without.host))
                let settledHeight = try #require(scrollDocumentHeight(in: withRow.host))
                #expect(settledHeight > withoutHeight + 30)
                #expect(try withRow.pixels() != without.pixels())

                language.choose("vi")
                await withRow.settle()
                let waitingHeight = try #require(scrollDocumentHeight(in: withRow.host))
                #expect(waitingHeight > settledHeight + 20)
            }
        }

        private func scrollDocumentHeight(in view: NSView) -> CGFloat? {
            if let height = (view as? NSScrollView)?.documentView?.frame.height {
                return height
            }
            for subview in view.subviews {
                if let height = scrollDocumentHeight(in: subview) {
                    return height
                }
            }
            return nil
        }
    }
}
