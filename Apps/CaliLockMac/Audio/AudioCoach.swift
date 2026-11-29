import AVFoundation
import CaliLockCore
import Foundation

// MARK: - Speech Synthesis Abstraction

/// Immutable speech utterance request passed to an `AudioSpeechSynthesizing` sink.
public struct SpeechUtteranceRequest: Sendable, Equatable {
    public let text: String
    public let rate: Float
    public let volume: Float
    public let voiceIdentifier: String?

    public init(
        text: String,
        rate: Float,
        volume: Float,
        voiceIdentifier: String? = nil
    ) {
        self.text = text
        self.rate = rate
        self.volume = volume
        self.voiceIdentifier = voiceIdentifier
    }
}

/// Injectable on-device speech synthesis interface allowing deterministic testing
/// without touching macOS audio hardware.
@MainActor
public protocol AudioSpeechSynthesizing: AnyObject {
    var isSpeaking: Bool { get }
    func speak(_ request: SpeechUtteranceRequest)
    func stopSpeakingImmediately()
}

/// Production `AudioSpeechSynthesizing` backed by on-device `AVSpeechSynthesizer` (zero network).
@MainActor
public final class SystemAVSpeechSynthesizer: AudioSpeechSynthesizing {
    private var synthesizer: AVSpeechSynthesizer?

    public init() {}

    public var isSpeaking: Bool {
        synthesizer?.isSpeaking ?? false
    }

    public func speak(_ request: SpeechUtteranceRequest) {
        let activeSynthesizer: AVSpeechSynthesizer
        if let existing = synthesizer {
            activeSynthesizer = existing
        } else {
            let fresh = AVSpeechSynthesizer()
            synthesizer = fresh
            activeSynthesizer = fresh
        }

        let utterance = AVSpeechUtterance(string: request.text)
        utterance.rate = min(
            max(request.rate, AVSpeechUtteranceMinimumSpeechRate),
            AVSpeechUtteranceMaximumSpeechRate
        )
        utterance.volume = min(max(request.volume, 0.0), 1.0)
        utterance.preUtteranceDelay = 0.0
        utterance.postUtteranceDelay = 0.05

        if let voiceIdentifier = request.voiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: voiceIdentifier) {
            utterance.voice = voice
        }

        activeSynthesizer.speak(utterance)
    }

    public func stopSpeakingImmediately() {
        guard let synthesizer, synthesizer.isSpeaking else { return }
        synthesizer.stopSpeaking(at: .immediate)
    }
}

// MARK: - AudioCoach

/// On-device `AVSpeechSynthesizer` voice coach delivering debounced form-error corrections,
/// crisp rep counts, and immediate-priority 3-2-1 station transition countdowns.
@MainActor
public final class AudioCoach: AudioCoaching {
    private enum SpeechPriority {
        case none
        case normal
        case urgentCountdown
    }

    private static let debounceEpsilon: TimeInterval = 1e-9

    public var configuration: AudioCoachConfiguration {
        didSet {
            if oldValue.isEnabled && !configuration.isEnabled {
                stopSpeaking()
            }
        }
    }

    /// Minimum global spacing (in seconds) between any two form-fault voice alerts
    /// so distinct form faults never spam back-to-back during floor exercises.
    public let globalFormFaultSpacingSeconds: TimeInterval

    private let synthesizer: any AudioSpeechSynthesizing
    private var lastFaultTimestampsByID: [String: TimeInterval] = [:]
    private var lastGlobalFormFaultTimestamp: TimeInterval?
    private var lastAnnouncedCountdownSecond: Int?
    private var lastSpokenPriority: SpeechPriority = .none

    public init(configuration: AudioCoachConfiguration = .default) {
        self.configuration = configuration
        self.globalFormFaultSpacingSeconds = 2.5
        self.synthesizer = SystemAVSpeechSynthesizer()
    }

    public init(
        configuration: AudioCoachConfiguration = .default,
        globalFormFaultSpacingSeconds: TimeInterval = 2.5,
        synthesizer: any AudioSpeechSynthesizing
    ) {
        self.configuration = configuration
        self.globalFormFaultSpacingSeconds = max(0.0, globalFormFaultSpacingSeconds)
        self.synthesizer = synthesizer
    }

    // MARK: - AudioCoaching

    public func announceRepCount(_ count: Int) {
        guard configuration.isEnabled,
              configuration.announceRepCounts,
              count > 0 else {
            return
        }

        // Never interrupt an active urgent 3-2-1 countdown.
        if isUrgentCountdownActive {
            return
        }

        speak(text: "\(count)", priority: .normal, interruptExisting: false)
    }

    public func announceFormFault(_ fault: FormFault, at timestamp: TimeInterval) {
        guard configuration.isEnabled, timestamp.isFinite else { return }

        let cue = fault.faultCue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cue.isEmpty else { return }

        // Never interrupt an active urgent 3-2-1 countdown.
        if isUrgentCountdownActive {
            return
        }

        // Reset fault history automatically if a new session starts with an earlier clock base.
        if let lastGlobal = lastGlobalFormFaultTimestamp, timestamp < lastGlobal {
            lastFaultTimestampsByID.removeAll()
            lastGlobalFormFaultTimestamp = nil
        }

        let perFaultDebounce = configuration.formFaultDebounceSeconds
        if let lastForID = lastFaultTimestampsByID[fault.id],
           (timestamp - lastForID) + Self.debounceEpsilon < perFaultDebounce {
            return
        }

        let effectiveGlobalSpacing = min(globalFormFaultSpacingSeconds, perFaultDebounce)
        if let lastGlobal = lastGlobalFormFaultTimestamp,
           (timestamp - lastGlobal) + Self.debounceEpsilon < effectiveGlobalSpacing {
            return
        }

        lastFaultTimestampsByID[fault.id] = timestamp
        lastGlobalFormFaultTimestamp = timestamp

        speak(text: cue, priority: .normal, interruptExisting: false)
    }

    public func announceCountdown(secondsRemaining: Int) {
        guard configuration.isEnabled,
              configuration.announceCountdownTransitions else {
            return
        }

        guard (1...3).contains(secondsRemaining) else {
            lastAnnouncedCountdownSecond = nil
            return
        }

        guard lastAnnouncedCountdownSecond != secondsRemaining else {
            return
        }

        lastAnnouncedCountdownSecond = secondsRemaining
        speak(text: "\(secondsRemaining)", priority: .urgentCountdown, interruptExisting: true)
    }

    public func announceTransition(_ message: String) {
        guard configuration.isEnabled else { return }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        stopSpeaking()
        speak(text: trimmed, priority: .normal, interruptExisting: false)
    }

    public func speakImmediate(_ utterance: String) {
        guard configuration.isEnabled else { return }
        let trimmed = utterance.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        stopSpeaking()
        speak(text: trimmed, priority: .normal, interruptExisting: false)
    }

    public func stopSpeaking() {
        synthesizer.stopSpeakingImmediately()
        lastSpokenPriority = .none
        lastAnnouncedCountdownSecond = nil
    }

    /// Clears per-fault and global debounce timestamps (useful between workout sessions).
    public func resetDebounceHistory() {
        lastFaultTimestampsByID.removeAll()
        lastGlobalFormFaultTimestamp = nil
        lastAnnouncedCountdownSecond = nil
    }

    // MARK: - Internal Speech Dispatch

    private var isUrgentCountdownActive: Bool {
        lastSpokenPriority == .urgentCountdown && synthesizer.isSpeaking
    }

    private func speak(
        text: String,
        priority: SpeechPriority,
        interruptExisting: Bool
    ) {
        if interruptExisting {
            synthesizer.stopSpeakingImmediately()
        }

        let request = SpeechUtteranceRequest(
            text: text,
            rate: configuration.speechRate,
            volume: configuration.volume,
            voiceIdentifier: configuration.voiceIdentifier
        )
        lastSpokenPriority = priority
        synthesizer.speak(request)
    }
}
