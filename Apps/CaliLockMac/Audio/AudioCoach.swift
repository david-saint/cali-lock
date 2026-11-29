import CaliLockCore
import Foundation

/// Scaffold stub for Wave 2 `sensors` worker.
/// On-device `AVSpeechSynthesizer` voice coach announcing rep counts,
/// debounced form-error corrections, and 3-2-1 station transitions.
@MainActor
public final class AudioCoach: AudioCoaching {
    public var configuration: AudioCoachConfiguration

    public init(configuration: AudioCoachConfiguration = .default) {
        self.configuration = configuration
    }

    public func announceRepCount(_ count: Int) {
        _ = count
    }

    public func announceFormFault(_ fault: FormFault, at timestamp: TimeInterval) {
        _ = (fault, timestamp)
    }

    public func announceCountdown(secondsRemaining: Int) {
        _ = secondsRemaining
    }

    public func announceTransition(_ message: String) {
        _ = message
    }

    public func speakImmediate(_ utterance: String) {
        _ = utterance
    }

    public func stopSpeaking() {}
}
