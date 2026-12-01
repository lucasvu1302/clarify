import Foundation

/// The interface language picked in Settings, kept where macOS reads it when Clarify starts
/// (ADR-CLARIFY-2026-10-26-004).
public protocol InterfaceLanguageStoring: Sendable {
    /// The languages Clarify ships, as codes such as "en" and "vi".
    var available: [String] { get }
    /// The shipped language macOS gives Clarify when none is picked, from the languages of the whole Mac.
    var systemLanguage: String? { get }
    /// The language picked in Settings, or `nil` when Clarify follows macOS.
    func chosen() -> String?
    /// Saves the choice for the next start; `nil` follows macOS again.
    func choose(_ language: String?)
}
