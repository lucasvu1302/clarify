import ClarifyDomain
import Foundation
import Testing

@Suite("InterfaceLanguages")
struct InterfaceLanguagesTests {
    @Test("a bundle ships its localizations and its development language, without Base")
    func shipped() {
        #expect(InterfaceLanguages.shipped(localizations: ["vi", "Base"], development: "en") == ["en", "vi"])
        #expect(InterfaceLanguages.shipped(localizations: ["en", "vi"], development: "en") == ["en", "vi"])
        #expect(InterfaceLanguages.shipped(localizations: [], development: nil).isEmpty)
    }

    @Test("a stored preference picks the shipped language macOS would pick")
    func match() {
        let available = ["en", "vi"]
        #expect(InterfaceLanguages.match([], in: available) == nil)
        #expect(InterfaceLanguages.match(["vi"], in: available) == "vi")
        #expect(InterfaceLanguages.match(["vi-VN"], in: available) == "vi")
        #expect(InterfaceLanguages.match(["en-GB"], in: available) == "en")
        #expect(InterfaceLanguages.match(["fr", "vi"], in: available) == "vi")
    }

    @Test("each language is named in itself, starting with a capital")
    func names() {
        #expect(InterfaceLanguages.name(of: "en") == "English")
        #expect(InterfaceLanguages.name(of: "vi") == "Tiếng Việt")
        #expect(InterfaceLanguages.name(of: "fr") == "Français")
    }
}
