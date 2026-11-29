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

/// Cloud-first (Google Gemini 3.8 TTS / OpenRouter TTS) voice coach with SHA-256 disk/memory caching,
/// monotonic generation cancellation guards, automatic on-device `AVSpeechSynthesizer` fallback,
/// debounced form-error cues, crisp rep counts, and urgent-priority 3-2-1 countdowns.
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
                cancelPrewarming()
                stopSpeaking()
                updateStatus("Disabled")
            } else if oldValue.provider != configuration.provider {
                utteranceGeneration &+= 1
                activeFetchTask?.cancel()
                activeFetchTask = nil
                activeFetchPriority = .none
                cancelPrewarming()
                updateStatus(Self.idleStatusSummary(for: configuration, secretStore: secretStore))
            } else if oldValue.isEnabled != configuration.isEnabled
                        || oldValue.geminiModel != configuration.geminiModel
                        || oldValue.openRouterModel != configuration.openRouterModel
                        || oldValue.enableOnDeviceFallback != configuration.enableOnDeviceFallback {
                if activeFetchTask == nil {
                    updateStatus(Self.idleStatusSummary(for: configuration, secretStore: secretStore))
                }
            }
        }
    }

    /// Minimum global spacing (in seconds) between any two form-fault voice alerts
    /// so distinct form faults never spam back-to-back during floor exercises.
    public let globalFormFaultSpacingSeconds: TimeInterval

    /// Timeout applied to normal cloud TTS utterances before automatic on-device fallback.
    public let requestTimeoutSeconds: TimeInterval

    /// Stricter timeout applied to urgent 3-2-1 countdown cues so countdowns stay crisp.
    public let urgentTimeoutSeconds: TimeInterval

    /// Human-readable status of the latest TTS synthesis or playback event.
    public private(set) var lastPlaybackStatus: String

    /// Route taken by the most recent spoken utterance (live cloud, cached cloud, or on-device).
    public private(set) var lastPlaybackRoute: TTSPlaybackRoute?

    /// Optional callback invoked on `@MainActor` whenever `lastPlaybackStatus` updates.
    public var onPlaybackStatusChanged: (@MainActor @Sendable (String) -> Void)?

    private let geminiClient: GeminiTTSClient
    private let openRouterClient: OpenRouterTTSClient
    private let secretStore: any TTSSecretStoring
    private let cache: TTSDiskCache
    private let audioPlayer: any AudioDataPlaying
    private let fallbackSynthesizer: any AudioSpeechSynthesizing

    private var lastFaultTimestampsByID: [String: TimeInterval] = [:]
    private var lastGlobalFormFaultTimestamp: TimeInterval?
    private var lastAnnouncedCountdownSecond: Int?
    private var lastSpokenPriority: SpeechPriority = .none

    private var utteranceGeneration: UInt64 = 0
    private var prewarmGeneration: UInt64 = 0
    private var cacheGeneration: UInt64 = 0
    private var activeFetchTask: Task<Void, Never>?
    private var activeFetchPriority: SpeechPriority = .none
    private var prewarmTask: Task<Void, Never>?

    // MARK: - Initializers

    /// Production initializer using live `URLSession`, macOS Keychain secret storage,
    /// `~/Library/Caches/CaliLock/TTSCache`, `AVAudioPlayer`, and `AVSpeechSynthesizer` fallback.
    public convenience init(configuration: AudioCoachConfiguration = .default) {
        self.init(
            configuration: configuration,
            globalFormFaultSpacingSeconds: 2.5,
            httpTransport: URLSessionHTTPTransport(),
            secretStore: KeychainSecretStore(),
            cache: TTSDiskCache(),
            audioPlayer: AVAudioDataPlayer(),
            fallbackSynthesizer: SystemAVSpeechSynthesizer(),
            requestTimeoutSeconds: 4.0,
            urgentTimeoutSeconds: 1.2
        )
    }

    /// Backward-compatible on-device synthesizer initializer preserved for deterministic speech-sink tests.
    /// Uses an isolated empty `InMemorySecretStore` and in-memory cache so existing tests never touch
    /// macOS Keychain, network, or disk.
    public convenience init(
        configuration: AudioCoachConfiguration = .default,
        globalFormFaultSpacingSeconds: TimeInterval = 2.5,
        synthesizer: any AudioSpeechSynthesizing
    ) {
        self.init(
            configuration: configuration,
            globalFormFaultSpacingSeconds: globalFormFaultSpacingSeconds,
            httpTransport: URLSessionHTTPTransport(),
            secretStore: InMemorySecretStore(),
            cache: TTSDiskCache(directoryURL: nil),
            audioPlayer: NoOpAudioDataPlayer(),
            fallbackSynthesizer: synthesizer,
            requestTimeoutSeconds: 4.0,
            urgentTimeoutSeconds: 1.2
        )
    }

    /// Rich injectable initializer enabling deterministic cloud TTS, caching, timeout, and fallback testing.
    public init(
        configuration: AudioCoachConfiguration = .default,
        globalFormFaultSpacingSeconds: TimeInterval = 2.5,
        httpTransport: any HTTPTransporting,
        secretStore: any TTSSecretStoring = KeychainSecretStore(),
        cache: TTSDiskCache = TTSDiskCache(),
        audioPlayer: any AudioDataPlaying = AVAudioDataPlayer(),
        fallbackSynthesizer: any AudioSpeechSynthesizing = SystemAVSpeechSynthesizer(),
        requestTimeoutSeconds: TimeInterval = 4.0,
        urgentTimeoutSeconds: TimeInterval = 1.2
    ) {
        self.configuration = configuration
        self.globalFormFaultSpacingSeconds = max(0.0, globalFormFaultSpacingSeconds)
        self.geminiClient = GeminiTTSClient(httpTransport: httpTransport)
        self.openRouterClient = OpenRouterTTSClient(httpTransport: httpTransport)
        self.secretStore = secretStore
        self.cache = cache
        self.audioPlayer = audioPlayer
        self.fallbackSynthesizer = fallbackSynthesizer
        self.requestTimeoutSeconds = max(0.02, requestTimeoutSeconds)
        self.urgentTimeoutSeconds = max(0.02, urgentTimeoutSeconds)
        self.lastPlaybackStatus = Self.idleStatusSummary(for: configuration, secretStore: secretStore)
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
        utteranceGeneration &+= 1
        activeFetchTask?.cancel()
        activeFetchTask = nil
        activeFetchPriority = .none
        audioPlayer.stop()
        fallbackSynthesizer.stopSpeakingImmediately()
        lastSpokenPriority = .none
        lastAnnouncedCountdownSecond = nil
    }

    /// Pre-synthesizes and caches short high-frequency session cues (e.g., `"3"`, `"2"`, `"1"`, `"1"..."5"`)
    /// in the background without playing audio aloud.
    public func prewarmSessionCues(_ cues: [String]) {
        let config = configuration
        guard config.isEnabled, config.provider != .onDevice else { return }

        guard let rawKey = secretStore.apiKey(for: config.provider)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawKey.isEmpty else {
            return
        }

        var seen = Set<String>()
        var uncachedCues: [(text: String, cacheKey: String)] = []
        for rawCue in cues {
            let trimmed = rawCue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            let key = TTSDiskCache.cacheKey(for: trimmed, configuration: config)
            if cache.data(forKey: key) == nil {
                uncachedCues.append((trimmed, key))
            }
        }

        guard !uncachedCues.isEmpty else { return }

        prewarmGeneration &+= 1
        let currentPrewarmGeneration = prewarmGeneration
        let capturedCacheGeneration = cacheGeneration
        prewarmTask?.cancel()

        let geminiClient = self.geminiClient
        let openRouterClient = self.openRouterClient
        let cache = self.cache
        let timeout = self.requestTimeoutSeconds

        prewarmTask = Task { [weak self] in
            for entry in uncachedCues {
                if Task.isCancelled { break }
                if cache.data(forKey: entry.cacheKey) != nil { continue }

                do {
                    let audioData = try await Self.synthesizeCloudAudio(
                        text: entry.text,
                        config: config,
                        apiKey: rawKey,
                        timeout: timeout,
                        geminiClient: geminiClient,
                        openRouterClient: openRouterClient
                    )
                    if !audioData.isEmpty {
                        await MainActor.run { [weak self] in
                            guard let self,
                                  !Task.isCancelled,
                                  self.prewarmGeneration == currentPrewarmGeneration,
                                  self.cacheGeneration == capturedCacheGeneration else {
                                return
                            }
                            self.cache.store(audioData, forKey: entry.cacheKey)
                        }
                    }
                } catch {
                    if Task.isCancelled { break }
                    // Best-effort prewarming: skip failed cues silently without speaking.
                }
            }

            await MainActor.run { [weak self] in
                guard let self, self.prewarmGeneration == currentPrewarmGeneration else { return }
                self.prewarmTask = nil
            }
        }
    }

    /// Cancels background prewarming and removes all cached cloud audio from memory and disk.
    public func clearAudioCache() {
        cacheGeneration &+= 1
        cancelPrewarming()
        cache.clearAll()
        updateStatus("Audio cache cleared")
    }

    private func cancelPrewarming() {
        prewarmGeneration &+= 1
        prewarmTask?.cancel()
        prewarmTask = nil
    }

    /// Clears per-fault and global debounce timestamps (useful between workout sessions).
    public func resetDebounceHistory() {
        lastFaultTimestampsByID.removeAll()
        lastGlobalFormFaultTimestamp = nil
        lastAnnouncedCountdownSecond = nil
    }

    /// Awaits completion of any active in-flight cloud synthesis task.
    public func waitForPendingSynthesis() async {
        let task = activeFetchTask
        await task?.value
    }

    /// Awaits completion of any background cue prewarming task.
    public func waitForPrewarming() async {
        let task = prewarmTask
        await task?.value
    }

    // MARK: - Internal Speech Dispatch

    private var isUrgentCountdownActive: Bool {
        if activeFetchPriority == .urgentCountdown {
            return true
        }
        return lastSpokenPriority == .urgentCountdown
            && (audioPlayer.isPlaying || fallbackSynthesizer.isSpeaking)
    }

    private func speak(
        text: String,
        priority: SpeechPriority,
        interruptExisting: Bool
    ) {
        utteranceGeneration &+= 1
        let generation = utteranceGeneration

        activeFetchTask?.cancel()
        activeFetchTask = nil
        activeFetchPriority = .none

        if interruptExisting {
            audioPlayer.stop()
            fallbackSynthesizer.stopSpeakingImmediately()
        }

        let config = configuration

        switch config.provider {
        case .onDevice:
            speakOnDevice(
                text: text,
                config: config,
                priority: priority,
                route: .onDevicePrimary,
                status: "On-Device (AVSpeechSynthesizer)"
            )

        case .gemini, .openRouter:
            let cacheKey = TTSDiskCache.cacheKey(for: text, configuration: config)

            // 1. Instant 0 ms playback on cache hit.
            if let cachedData = cache.data(forKey: cacheKey) {
                do {
                    try audioPlayer.play(data: cachedData, volume: config.volume)
                    lastSpokenPriority = priority
                    lastPlaybackRoute = config.provider == .gemini ? .geminiCached : .openRouterCached
                    updateStatus("\(config.provider.displayName) (cached)")
                    return
                } catch {
                    cache.remove(forKey: cacheKey)
                    handleCloudFailure(
                        text: text,
                        config: config,
                        priority: priority,
                        reason: "cached audio playback error"
                    )
                    return
                }
            }

            // 2. Synchronous API key check avoids async hop when unconfigured.
            guard let apiKey = secretStore.apiKey(for: config.provider)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !apiKey.isEmpty else {
                handleCloudFailure(
                    text: text,
                    config: config,
                    priority: priority,
                    reason: "\(config.provider.displayName) key not set"
                )
                return
            }

            // 3. Asynchronous cloud synthesis guarded by monotonic generation counter & timeout.
            let effectiveTimeout = (priority == .urgentCountdown)
                ? min(urgentTimeoutSeconds, requestTimeoutSeconds)
                : requestTimeoutSeconds

            activeFetchPriority = priority
            updateStatus("Synthesizing via \(config.provider.displayName)…")

            let geminiClient = self.geminiClient
            let openRouterClient = self.openRouterClient
            let capturedCacheGeneration = self.cacheGeneration

            activeFetchTask = Task { @MainActor [weak self] in
                do {
                    let audioData = try await Self.synthesizeCloudAudio(
                        text: text,
                        config: config,
                        apiKey: apiKey,
                        timeout: effectiveTimeout,
                        geminiClient: geminiClient,
                        openRouterClient: openRouterClient
                    )

                    guard let self else { return }

                    // Cache valid audio only if the cache has not been cleared while this request was in flight.
                    if !audioData.isEmpty && self.cacheGeneration == capturedCacheGeneration {
                        self.cache.store(audioData, forKey: cacheKey)
                    }

                    guard !Task.isCancelled,
                          self.utteranceGeneration == generation,
                          self.configuration.isEnabled,
                          self.configuration.provider == config.provider else {
                        return
                    }

                    self.activeFetchTask = nil
                    self.activeFetchPriority = .none

                    do {
                        try self.audioPlayer.play(data: audioData, volume: self.configuration.volume)
                        self.lastSpokenPriority = priority
                        self.lastPlaybackRoute = config.provider == .gemini ? .geminiLive : .openRouterLive
                        self.updateStatus("\(config.provider.displayName) (\(Self.activeModelName(for: config)))")
                    } catch {
                        self.handleCloudFailure(
                            text: text,
                            config: self.configuration,
                            priority: priority,
                            reason: "audio playback error"
                        )
                    }
                } catch {
                    guard let self else { return }

                    let isStaleOrCancelled = Task.isCancelled
                        || error is CancellationError
                        || self.utteranceGeneration != generation
                        || !self.configuration.isEnabled
                        || self.configuration.provider != config.provider

                    if self.utteranceGeneration == generation {
                        self.activeFetchTask = nil
                        self.activeFetchPriority = .none
                    }

                    guard !isStaleOrCancelled else { return }

                    self.handleCloudFailure(
                        text: text,
                        config: self.configuration,
                        priority: priority,
                        reason: Self.conciseErrorReason(for: error)
                    )
                }
            }
        }
    }

    private func handleCloudFailure(
        text: String,
        config: AudioCoachConfiguration,
        priority: SpeechPriority,
        reason: String
    ) {
        if config.enableOnDeviceFallback {
            speakOnDevice(
                text: text,
                config: config,
                priority: priority,
                route: .onDeviceFallback,
                status: "Fallback: On-Device (\(reason))"
            )
        } else {
            lastSpokenPriority = .none
            lastPlaybackRoute = nil
            updateStatus("\(config.provider.displayName) unavailable (\(reason))")
        }
    }

    private func speakOnDevice(
        text: String,
        config: AudioCoachConfiguration,
        priority: SpeechPriority,
        route: TTSPlaybackRoute,
        status: String
    ) {
        let request = SpeechUtteranceRequest(
            text: text,
            rate: config.speechRate,
            volume: config.volume,
            voiceIdentifier: config.voiceIdentifier
        )
        lastSpokenPriority = priority
        lastPlaybackRoute = route
        updateStatus(status)
        fallbackSynthesizer.speak(request)
    }

    private func updateStatus(_ status: String) {
        lastPlaybackStatus = status
        onPlaybackStatusChanged?(status)
    }

    // MARK: - Nonisolated Network + Timeout Execution

    private nonisolated static func synthesizeCloudAudio(
        text: String,
        config: AudioCoachConfiguration,
        apiKey: String,
        timeout: TimeInterval,
        geminiClient: GeminiTTSClient,
        openRouterClient: OpenRouterTTSClient
    ) async throws -> Data {
        try await performWithTimeout(seconds: timeout) {
            switch config.provider {
            case .gemini:
                return try await geminiClient.synthesize(
                    text: text,
                    model: config.geminiModel,
                    voice: config.geminiVoice,
                    style: config.geminiStyle,
                    apiKey: apiKey,
                    timeoutInterval: timeout
                )
            case .openRouter:
                return try await openRouterClient.synthesize(
                    text: text,
                    model: config.openRouterModel,
                    voice: config.openRouterVoice,
                    speed: config.openRouterSpeed,
                    responseFormat: "mp3",
                    apiKey: apiKey,
                    timeoutInterval: timeout
                )
            case .onDevice:
                throw CloudTTSError.invalidResponsePayload("On-device provider does not synthesize via cloud.")
            }
        }
    }

    private nonisolated static func performWithTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let clampedSeconds = max(0.01, seconds)
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(clampedSeconds))
                throw CloudTTSError.timedOut(seconds: clampedSeconds)
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else {
                throw CancellationError()
            }
            return result
        }
    }

    private static func conciseErrorReason(for error: Error) -> String {
        if let cloudError = error as? CloudTTSError {
            return cloudError.conciseReason
        }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return "request timed out"
            case .notConnectedToInternet, .networkConnectionLost:
                return "offline"
            default:
                return "network error"
            }
        }
        return "synthesis error"
    }

    private static func activeModelName(for config: AudioCoachConfiguration) -> String {
        switch config.provider {
        case .gemini:
            let trimmed = config.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? TTSCatalog.defaultGeminiModel : trimmed
        case .openRouter:
            let trimmed = config.openRouterModel.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? TTSCatalog.defaultOpenRouterModel : trimmed
        case .onDevice:
            return "AVSpeechSynthesizer"
        }
    }

    private static func idleStatusSummary(
        for config: AudioCoachConfiguration,
        secretStore: any TTSSecretStoring
    ) -> String {
        guard config.isEnabled else { return "Disabled" }
        switch config.provider {
        case .onDevice:
            return "Ready · On-Device"
        case .gemini, .openRouter:
            if secretStore.hasAPIKey(for: config.provider) {
                return "Ready · \(config.provider.displayName) (\(activeModelName(for: config)))"
            }
            if config.enableOnDeviceFallback {
                return "Fallback: On-Device (\(config.provider.displayName) key not set)"
            }
            return "\(config.provider.displayName) key not set"
        }
    }
}
