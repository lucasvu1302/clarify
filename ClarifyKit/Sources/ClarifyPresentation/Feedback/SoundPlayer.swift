import AppKit
import ClarifyDomain
import SwiftUI

public enum SoundPlayer {
    @MainActor
    public static func play(_ event: SoundEvent) {
        let enabled = InterfacePreferenceKey.isOn(InterfacePreferenceKey.playSounds)
        guard enabled else { return }
        let soundName: String
        switch event {
        case .toggle: soundName = "Tink"
        case .scanStarted: soundName = "Pop"
        case .scanCompleted: soundName = "Glass"
        case .cleanCompleted: soundName = "Hero"
        }
        // NSSound(named:) hands out one shared sound per name, and its play() does nothing while that sound still
        // plays, so a sound asked for again starts over instead of being dropped.
        guard let sound = NSSound(named: NSSound.Name(soundName)) else { return }
        if sound.isPlaying { sound.stop() }
        sound.play()
    }
}
