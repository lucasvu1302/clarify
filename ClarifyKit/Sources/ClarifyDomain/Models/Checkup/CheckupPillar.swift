import Foundation

/// The five parts of a Checkup scan, each by the id Settings › Scanning turns it on with.
public enum CheckupPillar: String, CaseIterable, Sendable {
    case junkSweep, security, upkeep, apps, fileReview
}
