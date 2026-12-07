import AppKit
import os

@MainActor
protocol SoundPlaying: AnyObject {
    @discardableResult
    func play(named name: String) -> Bool
}

/// Plays one of the built-in macOS alert sounds (/System/Library/Sounds).
///
/// Nothing is preloaded: the sound is loaded only when an alert fires and is
/// released as soon as playback finishes.
@MainActor
final class SoundService: NSObject, SoundPlaying, NSSoundDelegate {
    static let defaultSoundName = "Glass"
    static let systemSoundNames = [
        "Glass", "Funk", "Hero", "Ping", "Purr", "Sosumi", "Submarine",
        "Basso", "Blow", "Bottle", "Frog", "Morse", "Pop", "Tink",
    ]

    private var activeSound: NSSound?

    @discardableResult
    func play(named name: String) -> Bool {
        activeSound?.stop()
        activeSound = nil

        guard let sound = NSSound(named: NSSound.Name(name))
            ?? NSSound(named: NSSound.Name(Self.defaultSoundName))
        else {
            Log.sound.error("System sound \(name, privacy: .public) not found; using system beep")
            NSSound.beep()
            return false
        }

        sound.delegate = self
        guard sound.play() else {
            Log.sound.error("Playback of \(name, privacy: .public) failed; using system beep")
            NSSound.beep()
            return false
        }
        activeSound = sound
        return true
    }

    nonisolated func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
        Task { @MainActor in self.activeSound = nil }
    }
}
