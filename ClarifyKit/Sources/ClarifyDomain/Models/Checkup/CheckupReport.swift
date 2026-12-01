import Foundation

/// What a Checkup scan found. A number is nil for a pillar turned off in Settings, whose step looked at nothing.
public struct CheckupReport: Sendable {
    public let junkBytesReclaimable: Int64?
    public let fileReviewBytesFound: Int64?
    public let threatsDetectedCount: Int?
    public let optimizationTasksCount: Int?
    /// The apps with an update, one per bundle id; nil when no update check ran.
    public let appUpdatesCount: Int?
    public let junkItems: [CheckupReviewItem]
    public let protectionItems: [CheckupReviewItem]
    public let performanceItems: [CheckupReviewItem]
    public let applicationItems: [CheckupReviewItem]
    public let fileReviewItems: [CheckupReviewItem]
    public let timestamp: Date
}
