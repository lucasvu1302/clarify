import ClarifyDomain

/// `SoundPlayer` behind the Domain port, so the Checkup use case can play its scan sounds.
public struct SoundPlayerFeedback: SoundFeedback {
    public init() {}

    public func play(_ event: SoundEvent) {
        SoundPlayer.play(event)
    }
}
