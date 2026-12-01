import Foundation

public enum FileReviewKindFilter: String, Sendable, CaseIterable, Identifiable {
    case archives = "Archives"
    case documents = "Documents"
    case other = "Other"

    public var id: String { rawValue }
}
