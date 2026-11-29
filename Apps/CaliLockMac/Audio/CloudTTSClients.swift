import AVFoundation
import CryptoKit
import Foundation

// MARK: - HTTP Transport Abstraction

/// Injectable async HTTP transport allowing deterministic unit testing of cloud TTS clients.
public protocol HTTPTransporting: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

/// Production `HTTPTransporting` backed by `URLSession`.
public struct URLSessionHTTPTransport: HTTPTransporting, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }
}

// MARK: - Cloud TTS Errors

/// Typed errors surfaced by cloud TTS clients and playback pipelines.
/// Error descriptions never include API keys or secret material.
public enum CloudTTSError: Error, Sendable, Equatable, LocalizedError {
    case missingAPIKey(TTSProvider)
    case emptyInput
    case nonHTTPResponse
    case httpError(statusCode: Int, message: String?)
    case invalidResponsePayload(String)
    case emptyAudioData
    case timedOut(seconds: TimeInterval)
    case playbackFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "\(provider.displayName) API key is not configured."
        case .emptyInput:
            return "Speech utterance text cannot be empty."
        case .nonHTTPResponse:
            return "Received a non-HTTP response from TTS endpoint."
        case .httpError(let statusCode, let message):
            if let message, !message.isEmpty {
                return "HTTP \(statusCode): \(message)"
            }
            return "HTTP \(statusCode)"
        case .invalidResponsePayload(let detail):
            return "Invalid TTS response payload: \(detail)"
        case .emptyAudioData:
            return "TTS endpoint returned empty audio data."
        case .timedOut(let seconds):
            return String(format: "TTS request timed out after %.1fs.", seconds)
        case .playbackFailed(let detail):
            return "Audio playback failed: \(detail)"
        }
    }

    /// Short status reason safe to surface in `AudioCoach.lastPlaybackStatus`.
    public var conciseReason: String {
        switch self {
        case .missingAPIKey(let provider):
            return "\(provider.displayName) key not set"
        case .emptyInput:
            return "empty utterance"
        case .nonHTTPResponse:
            return "invalid HTTP response"
        case .httpError(let statusCode, _):
            return "HTTP \(statusCode)"
        case .invalidResponsePayload:
            return "invalid audio payload"
        case .emptyAudioData:
            return "empty audio response"
        case .timedOut:
            return "request timed out"
        case .playbackFailed:
            return "audio decode error"
        }
    }
}

// MARK: - Google Gemini 3.8 TTS Client (Interactions API)

/// Client for Google Gemini 3.8 TTS via the `v1beta/interactions` REST API.
public struct GeminiTTSClient: Sendable {
    public static let endpointURL = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!

    private let httpTransport: any HTTPTransporting

    public init(httpTransport: any HTTPTransporting = URLSessionHTTPTransport()) {
        self.httpTransport = httpTransport
    }

    // MARK: Request / Response Wire Models

    private struct InteractionsRequest: Encodable {
        struct InputTurn: Encodable {
            let type: String
            let content: [InputContent]
        }

        struct InputContent: Encodable {
            let type: String
            let text: String
            let annotations: [SpeechMetadataAnnotation]?
        }

        struct SpeechMetadataAnnotation: Encodable {
            let type: String
            let style: String
        }

        struct ResponseFormat: Encodable {
            let type: String
        }

        struct GenerationConfig: Encodable {
            struct SpeechConfig: Encodable {
                let voice: String
            }

            let speechConfig: [SpeechConfig]

            private enum CodingKeys: String, CodingKey {
                case speechConfig = "speech_config"
            }
        }

        let model: String
        let input: [InputTurn]
        let responseFormat: ResponseFormat
        let generationConfig: GenerationConfig
        let store: Bool

        private enum CodingKeys: String, CodingKey {
            case model
            case input
            case responseFormat = "response_format"
            case generationConfig = "generation_config"
            case store
        }
    }

    private struct InteractionsResponse: Decodable {
        struct Step: Decodable {
            struct ContentItem: Decodable {
                let type: String?
                let data: String?
                let mimeType: String?

                private enum CodingKeys: String, CodingKey {
                    case type
                    case data
                    case mimeType = "mime_type"
                }
            }

            let type: String?
            let content: [ContentItem]?
        }

        let steps: [Step]?
    }

    /// Constructs the exact Gemini 3.8 Interactions REST `URLRequest`.
    public func makeRequest(
        text: String,
        model: String = TTSCatalog.defaultGeminiModel,
        voice: String = TTSCatalog.defaultGeminiVoice,
        style: String = TTSCatalog.defaultGeminiStyle,
        apiKey: String,
        timeoutInterval: TimeInterval = 4.0
    ) throws -> URLRequest {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            throw CloudTTSError.emptyInput
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw CloudTTSError.missingAPIKey(.gemini)
        }

        let resolvedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModel = resolvedModel.isEmpty ? TTSCatalog.defaultGeminiModel : resolvedModel

        let resolvedVoice = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveVoice = resolvedVoice.isEmpty ? TTSCatalog.defaultGeminiVoice : resolvedVoice

        let trimmedStyle = style.trimmingCharacters(in: .whitespacesAndNewlines)
        let annotations: [InteractionsRequest.SpeechMetadataAnnotation]? = trimmedStyle.isEmpty
            ? nil
            : [InteractionsRequest.SpeechMetadataAnnotation(type: "speech_metadata", style: trimmedStyle)]

        let payload = InteractionsRequest(
            model: effectiveModel,
            input: [
                InteractionsRequest.InputTurn(
                    type: "user_input",
                    content: [
                        InteractionsRequest.InputContent(
                            type: "text",
                            text: trimmedText,
                            annotations: annotations
                        )
                    ]
                )
            ],
            responseFormat: InteractionsRequest.ResponseFormat(type: "audio"),
            generationConfig: InteractionsRequest.GenerationConfig(
                speechConfig: [
                    InteractionsRequest.GenerationConfig.SpeechConfig(voice: effectiveVoice)
                ]
            ),
            store: false
        )

        var request = URLRequest(url: Self.endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = max(0.5, timeoutInterval)
        request.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        return request
    }

    /// Decodes WAV audio `Data` from a Gemini Interactions JSON payload.
    /// Iterates `steps` (`type == "model_output"`) -> `content` (`type == "audio"`) and decodes the last audio item's base64 `.data`.
    public static func decodeAudioData(from responseData: Data) throws -> Data {
        let parsed: InteractionsResponse
        do {
            parsed = try JSONDecoder().decode(InteractionsResponse.self, from: responseData)
        } catch {
            throw CloudTTSError.invalidResponsePayload("Failed to decode Gemini Interactions JSON.")
        }

        var lastAudioBase64: String?
        for step in parsed.steps ?? [] where step.type == "model_output" {
            for item in step.content ?? [] where item.type == "audio" {
                if let candidate = item.data?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !candidate.isEmpty {
                    lastAudioBase64 = candidate
                }
            }
        }

        guard let base64Audio = lastAudioBase64 else {
            throw CloudTTSError.invalidResponsePayload("No model_output audio content found in steps.")
        }

        let compactBase64 = base64Audio.replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
        guard let decoded = Data(base64Encoded: compactBase64) else {
            throw CloudTTSError.invalidResponsePayload("Audio content data is not valid base64.")
        }
        guard !decoded.isEmpty else {
            throw CloudTTSError.emptyAudioData
        }
        return decoded
    }

    /// Synthesizes `text` using Gemini 3.8 TTS and returns decoded WAV audio bytes.
    public func synthesize(
        text: String,
        model: String = TTSCatalog.defaultGeminiModel,
        voice: String = TTSCatalog.defaultGeminiVoice,
        style: String = TTSCatalog.defaultGeminiStyle,
        apiKey: String,
        timeoutInterval: TimeInterval = 4.0
    ) async throws -> Data {
        let request = try makeRequest(
            text: text,
            model: model,
            voice: voice,
            style: style,
            apiKey: apiKey,
            timeoutInterval: timeoutInterval
        )
        let (data, response) = try await httpTransport.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw CloudTTSError.nonHTTPResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            let errorMessage = Self.extractErrorMessage(from: data)
            throw CloudTTSError.httpError(statusCode: httpResponse.statusCode, message: errorMessage)
        }
        return try Self.decodeAudioData(from: data)
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let errorObj = json["error"] as? [String: Any],
           let message = errorObj["message"] as? String {
            return String(message.prefix(160))
        }
        if let message = json["message"] as? String {
            return String(message.prefix(160))
        }
        return nil
    }
}

// MARK: - OpenRouter TTS Client (OpenAI-Compatible Audio Speech API)

/// Client for OpenRouter's OpenAI-compatible `/api/v1/audio/speech` endpoint.
public struct OpenRouterTTSClient: Sendable {
    public static let endpointURL = URL(string: "https://openrouter.ai/api/v1/audio/speech")!

    private let httpTransport: any HTTPTransporting

    public init(httpTransport: any HTTPTransporting = URLSessionHTTPTransport()) {
        self.httpTransport = httpTransport
    }

    private struct SpeechRequest: Encodable {
        let model: String
        let input: String
        let voice: String
        let responseFormat: String
        let speed: Double

        private enum CodingKeys: String, CodingKey {
            case model
            case input
            case voice
            case responseFormat = "response_format"
            case speed
        }
    }

    /// Constructs the exact OpenRouter Audio Speech `URLRequest`.
    public func makeRequest(
        text: String,
        model: String = TTSCatalog.defaultOpenRouterModel,
        voice: String = TTSCatalog.defaultOpenRouterVoice,
        speed: Double = TTSCatalog.defaultOpenRouterSpeed,
        responseFormat: String = "mp3",
        apiKey: String,
        timeoutInterval: TimeInterval = 4.0
    ) throws -> URLRequest {
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            throw CloudTTSError.emptyInput
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            throw CloudTTSError.missingAPIKey(.openRouter)
        }

        let resolvedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModel = resolvedModel.isEmpty ? TTSCatalog.defaultOpenRouterModel : resolvedModel

        let resolvedVoice = voice.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveVoice = resolvedVoice.isEmpty ? TTSCatalog.defaultOpenRouterVoice : resolvedVoice

        let clampedSpeed = min(max(speed, 0.25), 4.0)

        let payload = SpeechRequest(
            model: effectiveModel,
            input: trimmedText,
            voice: effectiveVoice,
            responseFormat: responseFormat,
            speed: clampedSpeed
        )

        var request = URLRequest(url: Self.endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = max(0.5, timeoutInterval)
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://calilock.local", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("CaliLock", forHTTPHeaderField: "X-Title")
        request.httpBody = try JSONEncoder().encode(payload)
        return request
    }

    /// Synthesizes `text` using OpenRouter TTS and returns raw audio bytes (MP3/WAV).
    public func synthesize(
        text: String,
        model: String = TTSCatalog.defaultOpenRouterModel,
        voice: String = TTSCatalog.defaultOpenRouterVoice,
        speed: Double = TTSCatalog.defaultOpenRouterSpeed,
        responseFormat: String = "mp3",
        apiKey: String,
        timeoutInterval: TimeInterval = 4.0
    ) async throws -> Data {
        let request = try makeRequest(
            text: text,
            model: model,
            voice: voice,
            speed: speed,
            responseFormat: responseFormat,
            apiKey: apiKey,
            timeoutInterval: timeoutInterval
        )
        let (data, response) = try await httpTransport.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw CloudTTSError.nonHTTPResponse
        }
        guard httpResponse.statusCode == 200 else {
            let errorMessage = Self.extractErrorMessage(from: data)
            throw CloudTTSError.httpError(statusCode: httpResponse.statusCode, message: errorMessage)
        }
        if let contentType = httpResponse.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
           contentType.contains("application/json") || contentType.contains("text/html") {
            throw CloudTTSError.invalidResponsePayload("Received \(contentType) instead of audio bytes.")
        }
        guard !data.isEmpty else {
            throw CloudTTSError.emptyAudioData
        }
        return data
    }

    private static func extractErrorMessage(from data: Data) -> String? {
        guard !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let errorObj = json["error"] as? [String: Any],
           let message = errorObj["message"] as? String {
            return String(message.prefix(160))
        }
        if let message = json["message"] as? String {
            return String(message.prefix(160))
        }
        return nil
    }
}

// MARK: - SHA-256 Content-Addressed TTS Disk + Memory Cache

/// Thread-safe, bounded SHA-256 content-addressed audio cache backed by memory + disk
/// (`~/Library/Caches/CaliLock/TTSCache` by default, injectable for tests).
public final class TTSDiskCache: @unchecked Sendable {
    private static let cacheFileExtension = "audio"

    public let directoryURL: URL?
    public let maxMemoryEntries: Int
    public let maxDiskEntries: Int

    private let lock = NSLock()
    private var memoryEntries: [String: Data] = [:]
    private var memoryAccessTicks: [String: UInt64] = [:]
    private var accessCounter: UInt64 = 0

    /// Default cache folder: `~/Library/Caches/CaliLock/TTSCache`.
    public static func defaultCacheDirectoryURL() -> URL {
        let caches = FileManager.default.urls(
            for: .cachesDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return caches
            .appendingPathComponent("CaliLock", isDirectory: true)
            .appendingPathComponent("TTSCache", isDirectory: true)
    }

    /// Creates a cache backed by both in-memory LRU and optional on-disk files.
    /// Pass `directoryURL: nil` for a pure in-memory ephemeral cache.
    public init(
        directoryURL: URL? = TTSDiskCache.defaultCacheDirectoryURL(),
        maxMemoryEntries: Int = 64,
        maxDiskEntries: Int = 256
    ) {
        self.directoryURL = directoryURL
        self.maxMemoryEntries = max(1, maxMemoryEntries)
        self.maxDiskEntries = max(1, maxDiskEntries)
    }

    /// Deterministic SHA-256 hex key uniquely identifying provider, synthesis parameters, and utterance text.
    public static func cacheKey(
        for text: String,
        configuration: AudioCoachConfiguration
    ) -> String {
        let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch configuration.provider {
        case .gemini:
            let model = configuration.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let voice = configuration.geminiVoice.trimmingCharacters(in: .whitespacesAndNewlines)
            let style = configuration.geminiStyle.trimmingCharacters(in: .whitespacesAndNewlines)
            return sha256Hex("v1|gemini|\(model)|\(voice)|\(style)|\(normalizedText)")
        case .openRouter:
            let model = configuration.openRouterModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let voice = configuration.openRouterVoice.trimmingCharacters(in: .whitespacesAndNewlines)
            let speed = String(format: "%.3f", configuration.openRouterSpeed)
            return sha256Hex("v1|openRouter|\(model)|\(voice)|mp3|\(speed)|\(normalizedText)")
        case .onDevice:
            let voice = configuration.voiceIdentifier ?? ""
            let rate = String(format: "%.3f", configuration.speechRate)
            return sha256Hex("v1|onDevice|\(voice)|\(rate)|\(normalizedText)")
        }
    }

    /// Computes lowercase SHA-256 hex digest of an arbitrary UTF-8 string.
    public static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Returns cached audio bytes from memory or disk (promoting disk hits into memory).
    public func data(forKey key: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }

        if let hit = memoryEntries[key] {
            touchLocked(key: key)
            return hit
        }

        guard let fileURL = fileURL(forKey: key),
              let diskData = try? Data(contentsOf: fileURL),
              !diskData.isEmpty else {
            return nil
        }

        storeInMemoryLocked(diskData, forKey: key)
        // Best-effort touch so disk LRU pruning retains recently used entries.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: fileURL.path)
        return diskData
    }

    /// Stores non-empty audio bytes in memory and on disk, enforcing bounded entry limits.
    public func store(_ data: Data, forKey key: String) {
        guard !data.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }

        storeInMemoryLocked(data, forKey: key)

        guard let directoryURL, let fileURL = fileURL(forKey: key) else { return }
        do {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: [.atomic])
            pruneDiskEntriesLocked(in: directoryURL)
        } catch {
            // Disk cache is best-effort; in-memory entry still serves the session.
        }
    }

    /// Removes a single entry from memory and disk.
    public func remove(forKey key: String) {
        lock.lock()
        defer { lock.unlock() }

        memoryEntries.removeValue(forKey: key)
        memoryAccessTicks.removeValue(forKey: key)
        if let fileURL = fileURL(forKey: key),
           FileManager.default.fileExists(atPath: fileURL.path) {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    /// Clears all in-memory and on-disk cached audio entries.
    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }

        memoryEntries.removeAll()
        memoryAccessTicks.removeAll()
        accessCounter = 0

        guard let directoryURL else { return }
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }
        for item in contents where item.pathExtension == Self.cacheFileExtension {
            try? fm.removeItem(at: item)
        }
    }

    /// Current number of cached entries resident in memory.
    public var memoryEntryCount: Int {
        lock.withLock { memoryEntries.count }
    }

    /// Current number of cached `.audio` files stored on disk.
    public func diskEntryCount() -> Int {
        lock.lock()
        defer { lock.unlock() }

        guard let directoryURL,
              let contents = try? FileManager.default.contentsOfDirectory(
                  at: directoryURL,
                  includingPropertiesForKeys: nil,
                  options: [.skipsHiddenFiles]
              ) else {
            return 0
        }
        return contents.filter { $0.pathExtension == Self.cacheFileExtension }.count
    }

    // MARK: Private Locked Helpers

    private func fileURL(forKey key: String) -> URL? {
        guard let directoryURL else { return nil }
        let safeKey = key.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
        let resolvedName = safeKey.isEmpty ? Self.sha256Hex(key) : safeKey
        return directoryURL
            .appendingPathComponent(resolvedName, isDirectory: false)
            .appendingPathExtension(Self.cacheFileExtension)
    }

    private func touchLocked(key: String) {
        accessCounter &+= 1
        memoryAccessTicks[key] = accessCounter
    }

    private func storeInMemoryLocked(_ data: Data, forKey key: String) {
        memoryEntries[key] = data
        touchLocked(key: key)

        while memoryEntries.count > maxMemoryEntries {
            guard let oldestKey = memoryAccessTicks.min(by: { $0.value < $1.value })?.key else {
                break
            }
            memoryEntries.removeValue(forKey: oldestKey)
            memoryAccessTicks.removeValue(forKey: oldestKey)
        }
    }

    private func pruneDiskEntriesLocked(in directoryURL: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let audioFiles = files.filter { $0.pathExtension == Self.cacheFileExtension }
        guard audioFiles.count > maxDiskEntries else { return }

        let sortedOldestFirst = audioFiles.sorted { lhs, rhs in
            let lhsDate = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rhsDate = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return lhsDate < rhsDate
        }

        let overflow = sortedOldestFirst.count - maxDiskEntries
        for file in sortedOldestFirst.prefix(overflow) {
            try? fm.removeItem(at: file)
        }
    }
}

// MARK: - Encoded Audio Data Playback Abstraction

/// Injectable `@MainActor` player for encoded WAV / MP3 audio buffers returned by cloud TTS providers.
@MainActor
public protocol AudioDataPlaying: AnyObject {
    var isPlaying: Bool { get }
    func play(data: Data, volume: Float) throws
    func stop()
}

/// Production `AudioDataPlaying` backed by `AVAudioPlayer(data:)` with volume control and immediate stop.
@MainActor
public final class AVAudioDataPlayer: AudioDataPlaying {
    private var player: AVAudioPlayer?

    public init() {}

    public var isPlaying: Bool {
        player?.isPlaying ?? false
    }

    public func play(data: Data, volume: Float) throws {
        stop()
        let audioPlayer: AVAudioPlayer
        do {
            audioPlayer = try AVAudioPlayer(data: data)
        } catch {
            throw CloudTTSError.playbackFailed(error.localizedDescription)
        }
        audioPlayer.volume = min(max(volume, 0.0), 1.0)
        audioPlayer.prepareToPlay()
        guard audioPlayer.play() else {
            throw CloudTTSError.playbackFailed("AVAudioPlayer refused to start playback.")
        }
        self.player = audioPlayer
    }

    public func stop() {
        player?.stop()
        player = nil
    }
}

/// Silent no-op `AudioDataPlaying` used by legacy synthesizer-only unit-test initializers.
@MainActor
internal final class NoOpAudioDataPlayer: AudioDataPlaying {
    var isPlaying: Bool { false }
    func play(data: Data, volume: Float) throws {
        _ = data
        _ = volume
    }
    func stop() {}
}
