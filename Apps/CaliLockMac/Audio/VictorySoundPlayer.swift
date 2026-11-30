import AVFoundation
import Foundation

// MARK: - Victory Sound (CALI Bleeps)

/// Plays the short victory sound when the celebration begins. Kept separate from `AudioCoach`
/// (speech) so the coach pipeline is untouched; the coordinator owns when to prepare, play and stop.
@MainActor
public protocol VictorySoundPlaying: AnyObject {
    /// Loads and buffers the sound ahead of time. Returns `false` when the asset is missing or unreadable.
    @discardableResult func prepare() -> Bool
    /// Restarts the sound from 0 and plays it once. Returns `false` (silent) if `volume <= 0` or the asset is missing.
    @discardableResult func play(volume: Float) -> Bool
    /// Stops playback and rewinds to the start.
    func stop()
}

/// `AVAudioPlayer`-backed player for the bundled CALI Bleeps sound (`Resources/Mascot/Sounds/cali_bleeps.m4a`,
/// 3.84 s). Lazy: no file or audio hardware is touched until `prepare()` or `play(volume:)`.
@MainActor
public final class VictorySoundPlayer: VictorySoundPlaying {
    private let url: URL?
    private var player: AVAudioPlayer?

    public init(url: URL? = CaliMascotAssetLocator.victorySoundURL()) {
        self.url = url
    }

    /// Length of the loaded sound in seconds, or `nil` until it has been prepared successfully.
    public var duration: TimeInterval? {
        player?.duration
    }

    public var isPlaying: Bool {
        player?.isPlaying ?? false
    }

    @discardableResult
    public func prepare() -> Bool {
        if let player {
            player.prepareToPlay()
            return true
        }
        guard let url else { return false }
        guard let loaded = try? AVAudioPlayer(contentsOf: url) else { return false }
        loaded.numberOfLoops = 0
        // Best effort: buffering can be refused without an output device; `play()` reports the real outcome.
        loaded.prepareToPlay()
        player = loaded
        return true
    }

    @discardableResult
    public func play(volume: Float) -> Bool {
        guard volume > 0, prepare(), let player else { return false }
        player.volume = min(max(volume, 0), 1)
        player.currentTime = 0
        return player.play()
    }

    public func stop() {
        guard let player else { return }
        player.stop()
        player.currentTime = 0
    }
}

// MARK: - Volume Policy

/// Maps the coach audio settings to the sound's playback volume. The only audio setting is
/// "Enable voice coaching" plus its volume, so a muted coach also mutes the sound.
public enum VictorySoundPolicy {
    /// The sound sits at half the coach volume: modest next to speech.
    public static let relativeGain: Float = 0.5

    /// `nil` (stay silent) when coaching audio is disabled or its volume is not positive;
    /// otherwise the coach volume clamped to `0...1` times `relativeGain` (0.45 at the default 0.9).
    public static func playbackVolume(for configuration: AudioCoachConfiguration) -> Float? {
        guard configuration.isEnabled, configuration.volume > 0 else { return nil }
        return min(max(configuration.volume, 0), 1) * relativeGain
    }
}
