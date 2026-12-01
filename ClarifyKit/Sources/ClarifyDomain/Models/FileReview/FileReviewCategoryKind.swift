import Foundation

public enum FileReviewCategoryKind: String, Sendable, CaseIterable, Identifiable {
    case largeUnopened = "Large Unopened Files"
    case duplicates = "Duplicates"
    case lookalikePhotos = "Look-alike Photos"
    case downloads = "Downloads"

    public var id: String { rawValue }
}
