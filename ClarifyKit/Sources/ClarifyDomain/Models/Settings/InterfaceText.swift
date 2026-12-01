import Foundation

extension String {
    /// This interface text in the language Clarify runs in, from the app's String Catalog, or the text itself when the
    /// catalog has none. It is for text the prototype keeps in a `String`, such as a raw value or a title it passes
    /// along, which `Text` draws verbatim: the English stays the prototype's text, with no Markdown and no format
    /// arguments (ADR-CLARIFY-2026-10-26-004). Names of files, folders, apps and volumes never go through it.
    public var translated: String {
        Bundle.main.localizedString(forKey: self, value: nil, table: nil)
    }
}
