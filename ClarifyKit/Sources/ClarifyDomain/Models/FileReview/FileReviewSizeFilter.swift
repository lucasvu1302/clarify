import Foundation

public enum FileReviewSizeFilter: String, Sendable, CaseIterable, Identifiable {
    case huge = "Huge"
    case average = "Average"
    case small = "Small"

    public var id: String { rawValue }
}
