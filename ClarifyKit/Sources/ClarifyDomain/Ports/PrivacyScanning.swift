import Foundation

/// Lists browser and system traces for the Privacy screen, which clears none of them.
public protocol PrivacyScanning: Sendable {
    func scanPrivacyTraces() async -> PrivacyScanResult
}
