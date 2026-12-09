import AVFoundation
import CaliLockCore
import Foundation

/// Resolves bundled CALI mascot video clips (`.mov`) and the victory sound (`cali_bleeps.m4a`)
/// from the iOS app bundle (checking nested and flattened resource paths).
public enum IOSMascotAssets {
    private static let demoSubdirectories: [String?] = [
        "Mascot/Demos",
        "Resources/Mascot/Demos",
        "Demos",
        nil
    ]
    private static let soundSubdirectories: [String?] = [
        "Mascot/Sounds",
        "Resources/Mascot/Sounds",
        "Sounds",
        nil
    ]

    public static func demoVideoURL(for exerciseId: String, in bundle: Bundle = .main) -> URL? {
        let name = exerciseId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return locate(name: name, ext: "mov", subdirectories: demoSubdirectories, in: bundle)
    }

    public static func victorySoundURL(in bundle: Bundle = .main) -> URL? {
        locate(name: "cali_bleeps", ext: "m4a", subdirectories: soundSubdirectories, in: bundle)
    }

    private static func locate(
        name: String,
        ext: String,
        subdirectories: [String?],
        in bundle: Bundle
    ) -> URL? {
        for sub in subdirectories {
            if let url = bundle.url(forResource: name, withExtension: ext, subdirectory: sub) {
                return url
            }
        }
        if let root = bundle.resourceURL {
            for sub in subdirectories {
                let dir = sub.map { root.appendingPathComponent($0, isDirectory: true) } ?? root
                let candidate = dir.appendingPathComponent("\(name).\(ext)")
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }
}

/// On-device iOS voice coach and victory chime player.
/// Ducks background music/podcasts gently instead of stopping them.
@MainActor
public final class IOSAudioCoach {
    public var preferences: IOSUserPreferences
    public var isMutedForSession = false

    private var synthesizer: AVSpeechSynthesizer?
    private var soundPlayer: AVAudioPlayer?
    private var lastFaultSpokenAt: Date = .distantPast
    private var lastCountdownSpoken: Int?

    public init(preferences: IOSUserPreferences = .default) {
        self.preferences = preferences
    }

    private var canSpeak: Bool {
        preferences.voiceCoachingEnabled && !isMutedForSession
    }

    public func resetSession() {
        lastFaultSpokenAt = .distantPast
        lastCountdownSpoken = nil
    }

    public func stop() {
        synthesizer?.stopSpeaking(at: .immediate)
        soundPlayer?.stop()
        deactivateSessionIfPossible()
    }

    public func announceWorkStart(exerciseName: String, seconds: Int, cue: String?) {
        lastCountdownSpoken = nil
        guard canSpeak else { return }
        if let cue, !cue.isEmpty {
            speak("\(exerciseName). \(seconds) seconds. \(cue)", interrupt: true)
        } else {
            speak("\(exerciseName). \(seconds) seconds.", interrupt: true)
        }
    }

    public func announceRestStart(seconds: Int, nextExerciseName: String?) {
        lastCountdownSpoken = nil
        guard canSpeak else { return }
        if let nextExerciseName {
            speak("Rest \(seconds) seconds. Next up, \(nextExerciseName).", interrupt: true)
        } else {
            speak("Rest \(seconds) seconds.", interrupt: true)
        }
    }

    public func announceRep(_ count: Int) {
        guard canSpeak, preferences.announceRepCounts, count > 0 else { return }
        // Don't interrupt an urgent 3-2-1 countdown.
        if lastCountdownSpoken != nil { return }
        speak("\(count)", interrupt: false)
    }

    public func announceCountdown(remainingSeconds: Int) {
        guard (1...3).contains(remainingSeconds) else {
            if remainingSeconds > 3 { lastCountdownSpoken = nil }
            return
        }
        guard lastCountdownSpoken != remainingSeconds else { return }
        lastCountdownSpoken = remainingSeconds
        guard canSpeak, preferences.announceCountdowns else { return }
        speak("\(remainingSeconds)", interrupt: true)
    }

    public func announceFormFault(_ cue: String, now: Date) {
        guard canSpeak, !cue.isEmpty else { return }
        guard now.timeIntervalSince(lastFaultSpokenAt) >= 5.0 else { return }
        lastFaultSpokenAt = now
        speak(cue, interrupt: false)
    }

    public func announcePaused() {
        guard canSpeak else { return }
        speak("Paused.", interrupt: true)
    }

    public func announceResumed() {
        guard canSpeak else { return }
        speak("Back in.", interrupt: true)
    }

    public func playVictory() {
        guard canSpeak else { return }
        synthesizer?.stopSpeaking(at: .immediate)
        if let url = IOSMascotAssets.victorySoundURL() {
            configureAudioSession()
            do {
                let player = try AVAudioPlayer(contentsOf: url)
                player.volume = 0.85
                player.prepareToPlay()
                player.play()
                soundPlayer = player
                return
            } catch {
                // Fall back to voice line below.
            }
        }
        speak("Session complete. Nice work.", interrupt: true)
    }

    public func testCue() {
        speak("CaliLock coach ready. Sit back, chest proud.", interrupt: true)
    }

    private func speak(_ text: String, interrupt: Bool) {
        #if os(iOS)
        configureAudioSession()
        let synth = synthesizer ?? {
            let s = AVSpeechSynthesizer()
            synthesizer = s
            return s
        }()
        if interrupt, synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.03
        utterance.volume = 0.92
        utterance.preUtteranceDelay = 0
        utterance.postUtteranceDelay = 0.04
        if let voice = AVSpeechSynthesisVoice(language: "en-US") {
            utterance.voice = voice
        }
        synth.speak(utterance)
        #endif
    }

    private func configureAudioSession() {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers, .duckOthers])
        try? session.setActive(true)
        #endif
    }

    private func deactivateSessionIfPossible() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
