import Foundation

/// A kind of Google Chrome's privacy items that Protection removes, both ticked to start with: its cookies, and its
/// downloads history.
public enum ChromeTrace: String, Sendable, CaseIterable, Hashable {
    case cookies
    case downloadsHistory
}
