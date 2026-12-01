import ClarifyDomain
import Foundation
import Observation

/// The Language setting of Settings › General. The choice is saved at once and takes effect when Clarify opens
/// again, which it offers to do right away (ADR-CLARIFY-2026-10-26-004). The composition root makes one at launch,
/// so it knows the language Clarify started in.
@Observable
public final class LanguageCoordinator {
    /// The languages Clarify ships, as codes.
    public let available: [String]
    /// The language picked, or `nil` to follow macOS.
    public private(set) var chosen: String?
    /// Why Clarify could not open itself again.
    public private(set) var restartError: String?
    /// The choice Clarify started with, and the language macOS picks without one.
    private let chosenAtLaunch: String?
    private let systemLanguage: String?
    private let store: any InterfaceLanguageStoring
    private let relauncher: any AppRelaunching

    public init(store: any InterfaceLanguageStoring, relauncher: any AppRelaunching) {
        self.store = store
        self.relauncher = relauncher
        available = store.available
        systemLanguage = store.systemLanguage
        let stored = store.chosen()
        chosen = stored
        chosenAtLaunch = stored
    }

    /// The saved choice changes the language Clarify runs in, which happens at the next start. Picking the language
    /// macOS already gives Clarify changes nothing.
    public var waitsForRestart: Bool { (chosen ?? systemLanguage) != (chosenAtLaunch ?? systemLanguage) }

    public func choose(_ language: String?) {
        guard language != chosen else { return }
        store.choose(language)
        chosen = store.chosen()
        restartError = nil
    }

    /// Quits and opens Clarify again in the chosen language.
    public func restart() {
        do {
            try relauncher.relaunch()
        } catch {
            restartError = error.localizedDescription
        }
    }

    /// A language's name in that language, as the picker shows it.
    public func name(of language: String) -> String {
        InterfaceLanguages.name(of: language)
    }
}
