import Foundation

/// Plays the interface sound for an event; the use cases call it when a scan starts and ends.
public protocol SoundFeedback: Sendable {
    @MainActor func play(_ event: SoundEvent)
}
