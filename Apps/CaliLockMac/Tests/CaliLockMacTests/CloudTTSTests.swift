import CaliLockCore
import CaliLockMacKit
import Foundation
import Testing

// MARK: - Deterministic Cloud TTS Test Doubles

private final class MockHTTPTransport: HTTPTransporting, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let lock = NSLock()
    private var _requests: [URLRequest] = []
    private var handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    var requests: [URLRequest] {
        lock.withLock { _requests }
    }

    var requestCount: Int {
        lock.withLock { _requests.count }
    }

    func setHandler(_ newHandler: @escaping Handler) {
        lock.withLock { handler = newHandler }
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let currentHandler = lock.withLock { () -> Handler in
            _requests.append(request)
            return handler
        }
        return try await currentHandler(request)
    }
}

@MainActor
private final class MockAudioDataPlayer: AudioDataPlaying {
    struct PlayCall: Equatable {
        let data: Data
        let volume: Float
    }

    var isPlaying: Bool = false
    var errorToThrow: Error?
    private(set) var playCalls: [PlayCall] = []
    private(set) var stopCount: Int = 0

    func play(data: Data, volume: Float) throws {
        if let errorToThrow {
            throw errorToThrow
        }
        isPlaying = true
        playCalls.append(PlayCall(data: data, volume: volume))
    }

    func stop() {
        isPlaying = false
        stopCount += 1
    }
}

@MainActor
private final class MockFallbackSynthesizer: AudioSpeechSynthesizing {
    var isSpeaking: Bool = false
    private(set) var spokenRequests: [SpeechUtteranceRequest] = []
    private(set) var stopCount: Int = 0

    var spokenTexts: [String] {
        spokenRequests.map(\.text)
    }

    func speak(_ request: SpeechUtteranceRequest) {
        isSpeaking = true
        spokenRequests.append(request)
    }

    func stopSpeakingImmediately() {
        isSpeaking = false
        stopCount += 1
    }
}

@MainActor
private final class RecordingAudioCoach: AudioCoaching {
    var configuration: AudioCoachConfiguration = .default
    var lastPlaybackStatus: String = "Ready"
    var onPlaybackStatusChanged: (@MainActor @Sendable (String) -> Void)?

    private(set) var prewarmedCueBatches: [[String]] = []
    private(set) var clearCacheCallCount: Int = 0
    private(set) var transitions: [String] = []
    private(set) var immediateUtterances: [String] = []

    func announceRepCount(_ count: Int) { _ = count }
    func announceFormFault(_ fault: FormFault, at timestamp: TimeInterval) { _ = (fault, timestamp) }
    func announceCountdown(secondsRemaining: Int) { _ = secondsRemaining }
    func announceTransition(_ message: String) { transitions.append(message) }
    func speakImmediate(_ utterance: String) { immediateUtterances.append(utterance) }
    func stopSpeaking() {}
    func prewarmSessionCues(_ cues: [String]) { prewarmedCueBatches.append(cues) }
    func clearAudioCache() { clearCacheCallCount += 1 }
}

// MARK: - Synthetic Audio Fixtures

private enum TestAudioFixtures {
    /// Minimal valid 44-byte RIFF/WAVE PCM header + 4 bytes of silence.
    static func makeSampleWAV(tag: UInt8 = 0x11) -> Data {
        var data = Data()
        data.append(contentsOf: Array("RIFF".utf8))
        var chunkSize = UInt32(36 + 4).littleEndian
        withUnsafeBytes(of: &chunkSize) { data.append(contentsOf: $0) }
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        var subchunk1Size = UInt32(16).littleEndian
        withUnsafeBytes(of: &subchunk1Size) { data.append(contentsOf: $0) }
        var audioFormat = UInt16(1).littleEndian
        withUnsafeBytes(of: &audioFormat) { data.append(contentsOf: $0) }
        var numChannels = UInt16(1).littleEndian
        withUnsafeBytes(of: &numChannels) { data.append(contentsOf: $0) }
        var sampleRate = UInt32(24_000).littleEndian
        withUnsafeBytes(of: &sampleRate) { data.append(contentsOf: $0) }
        var byteRate = UInt32(48_000).littleEndian
        withUnsafeBytes(of: &byteRate) { data.append(contentsOf: $0) }
        var blockAlign = UInt16(2).littleEndian
        withUnsafeBytes(of: &blockAlign) { data.append(contentsOf: $0) }
        var bitsPerSample = UInt16(16).littleEndian
        withUnsafeBytes(of: &bitsPerSample) { data.append(contentsOf: $0) }
        data.append(contentsOf: Array("data".utf8))
        var subchunk2Size = UInt32(4).littleEndian
        withUnsafeBytes(of: &subchunk2Size) { data.append(contentsOf: $0) }
        data.append(contentsOf: [tag, 0x00, tag, 0x00])
        return data
    }

    static func makeGeminiResponseJSON(
        audioPayloads: [Data],
        includeLeadingUserStep: Bool = true
    ) throws -> Data {
        var steps: [[String: Any]] = []
        if includeLeadingUserStep {
            steps.append([
                "type": "user_input",
                "content": [["type": "text", "text": "ignored"]]
            ])
        }

        var content: [[String: Any]] = [
            ["type": "text", "text": "spoken transcript"]
        ]
        for payload in audioPayloads {
            content.append([
                "type": "audio",
                "mime_type": "audio/wav",
                "data": payload.base64EncodedString()
            ])
        }
        steps.append([
            "type": "model_output",
            "content": content
        ])

        return try JSONSerialization.data(withJSONObject: ["steps": steps])
    }

    static func httpResponse(
        url: URL,
        statusCode: Int = 200,
        headers: [String: String] = [:]
    ) -> HTTPURLResponse {
        HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
    }

    static func sampleMP3Bytes(tag: UInt8 = 0x22) -> Data {
        Data([0x49, 0x44, 0x33, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFB, tag, 0x00])
    }
}

// MARK: - Cloud TTS Deterministic Unit Tests

@Suite("Cloud TTS (Gemini 3.8 + OpenRouter + Fallback) Unit Tests")
struct CloudTTSTests {

    // MARK: - 1. Gemini 3.8 Interactions Contract

    @Test("GeminiTTSClient builds exact v1beta/interactions request and decodes last model_output WAV audio")
    func geminiRequestContractAndWAVDecoding() async throws {
        let earlierWAV = TestAudioFixtures.makeSampleWAV(tag: 0x01)
        let finalWAV = TestAudioFixtures.makeSampleWAV(tag: 0x7A)
        let responseBody = try TestAudioFixtures.makeGeminiResponseJSON(audioPayloads: [earlierWAV, finalWAV])

        let transport = MockHTTPTransport { request in
            (
                responseBody,
                TestAudioFixtures.httpResponse(
                    url: request.url!,
                    statusCode: 200,
                    headers: ["Content-Type": "application/json"]
                )
            )
        }

        let client = GeminiTTSClient(httpTransport: transport)
        let decodedAudio = try await client.synthesize(
            text: "Keep your ribs stacked over your hips.",
            model: "gemini-3.8-flash-tts",
            voice: "Sulafat",
            style: "warm, calm, encouraging calisthenics coach",
            apiKey: "test-gemini-key-123"
        )

        // Verify exact WAV output from LAST audio item in steps[].content[].
        #expect(decodedAudio == finalWAV)
        #expect(String(data: decodedAudio.prefix(4), encoding: .ascii) == "RIFF")

        // Verify exact endpoint, method, headers, and JSON wire schema.
        #expect(transport.requestCount == 1)
        let sentRequest = try #require(transport.requests.first)
        #expect(sentRequest.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/interactions")
        #expect(sentRequest.httpMethod == "POST")
        #expect(sentRequest.value(forHTTPHeaderField: "x-goog-api-key") == "test-gemini-key-123")
        #expect(sentRequest.value(forHTTPHeaderField: "Content-Type") == "application/json")

        let bodyData = try #require(sentRequest.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        #expect(json["model"] as? String == "gemini-3.8-flash-tts")
        #expect(json["store"] as? Bool == false)

        let responseFormat = try #require(json["response_format"] as? [String: Any])
        #expect(responseFormat["type"] as? String == "audio")

        let generationConfig = try #require(json["generation_config"] as? [String: Any])
        let speechConfig = try #require(generationConfig["speech_config"] as? [[String: Any]])
        #expect(speechConfig.count == 1)
        #expect(speechConfig[0]["voice"] as? String == "Sulafat")

        let inputTurns = try #require(json["input"] as? [[String: Any]])
        #expect(inputTurns.count == 1)
        #expect(inputTurns[0]["type"] as? String == "user_input")

        let contentItems = try #require(inputTurns[0]["content"] as? [[String: Any]])
        #expect(contentItems.count == 1)
        #expect(contentItems[0]["type"] as? String == "text")
        #expect(contentItems[0]["text"] as? String == "Keep your ribs stacked over your hips.")

        let annotations = try #require(contentItems[0]["annotations"] as? [[String: Any]])
        #expect(annotations.count == 1)
        #expect(annotations[0]["type"] as? String == "speech_metadata")
        #expect(annotations[0]["style"] as? String == "warm, calm, encouraging calisthenics coach")
    }

    @Test("GeminiTTSClient omits annotations when coaching style is empty and accepts custom voice_ IDs")
    func geminiOmitsAnnotationsWhenStyleEmptyAndSupportsCustomVoiceDesignID() throws {
        let client = GeminiTTSClient()
        let request = try client.makeRequest(
            text: "Three",
            model: "gemini-3.8-flash-lite-tts",
            voice: "voice_custom_calilock_coach_99",
            style: "   \n  ",
            apiKey: "gm-secret"
        )

        let bodyData = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        let inputTurns = try #require(json["input"] as? [[String: Any]])
        let contentItems = try #require(inputTurns[0]["content"] as? [[String: Any]])
        #expect(contentItems[0]["annotations"] == nil)

        let generationConfig = try #require(json["generation_config"] as? [String: Any])
        let speechConfig = try #require(generationConfig["speech_config"] as? [[String: Any]])
        #expect(speechConfig[0]["voice"] as? String == "voice_custom_calilock_coach_99")
    }

    // MARK: - 2. OpenRouter Audio Speech Contract

    @Test("OpenRouterTTSClient builds exact /api/v1/audio/speech request and returns raw MP3 bytes")
    func openRouterRequestContractAndRawMP3Bytes() async throws {
        let expectedMP3 = TestAudioFixtures.sampleMP3Bytes(tag: 0x5C)
        let transport = MockHTTPTransport { request in
            (
                expectedMP3,
                TestAudioFixtures.httpResponse(
                    url: request.url!,
                    statusCode: 200,
                    headers: ["Content-Type": "audio/mpeg"]
                )
            )
        }

        let client = OpenRouterTTSClient(httpTransport: transport)
        let audioData = try await client.synthesize(
            text: "Drop a little lower on the next squat.",
            model: "elevenlabs/eleven-v4-turbo",
            voice: "coral",
            speed: 1.15,
            apiKey: "or-live-key-456"
        )

        #expect(audioData == expectedMP3)
        #expect(transport.requestCount == 1)

        let sentRequest = try #require(transport.requests.first)
        #expect(sentRequest.url?.absoluteString == "https://openrouter.ai/api/v1/audio/speech")
        #expect(sentRequest.httpMethod == "POST")
        #expect(sentRequest.value(forHTTPHeaderField: "Authorization") == "Bearer or-live-key-456")
        #expect(sentRequest.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(sentRequest.value(forHTTPHeaderField: "HTTP-Referer") == "https://calilock.local")
        #expect(sentRequest.value(forHTTPHeaderField: "X-Title") == "CaliLock")

        let bodyData = try #require(sentRequest.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: bodyData) as? [String: Any])
        #expect(json["model"] as? String == "elevenlabs/eleven-v4-turbo")
        #expect(json["input"] as? String == "Drop a little lower on the next squat.")
        #expect(json["voice"] as? String == "coral")
        #expect(json["response_format"] as? String == "mp3")
        #expect(abs((json["speed"] as? Double ?? 0) - 1.15) < 1e-6)
    }

    // MARK: - 3. Cache Hit Avoids Duplicate HTTP Calls & Disk Persistence

    @Test("AudioCoach caches cloud audio in memory + disk and serves repeat cues with zero HTTP calls")
    @MainActor
    func audioCoachCacheHitAvoidsDuplicateHTTP() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calilock-tts-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let wavBytes = TestAudioFixtures.makeSampleWAV(tag: 0x33)
        let responseBody = try TestAudioFixtures.makeGeminiResponseJSON(audioPayloads: [wavBytes])
        let transport = MockHTTPTransport { request in
            (responseBody, TestAudioFixtures.httpResponse(url: request.url!, statusCode: 200))
        }
        let secretStore = InMemorySecretStore(initialKeys: [.gemini: "gm-key"])
        let cache = TTSDiskCache(directoryURL: tempDir, maxMemoryEntries: 8, maxDiskEntries: 16)
        let player = MockAudioDataPlayer()
        let fallback = MockFallbackSynthesizer()

        var config = AudioCoachConfiguration.default
        config.provider = .gemini
        config.volume = 0.8

        let coach = AudioCoach(
            configuration: config,
            httpTransport: transport,
            secretStore: secretStore,
            cache: cache,
            audioPlayer: player,
            fallbackSynthesizer: fallback
        )

        // First call: cache miss -> 1 HTTP call -> plays live WAV.
        coach.speakImmediate("Nice steady pace")
        await coach.waitForPendingSynthesis()

        #expect(transport.requestCount == 1)
        #expect(player.playCalls.count == 1)
        #expect(player.playCalls[0].data == wavBytes)
        #expect(player.playCalls[0].volume == 0.8)
        #expect(coach.lastPlaybackRoute == .geminiLive)
        #expect(fallback.spokenTexts.isEmpty)
        #expect(cache.diskEntryCount() == 1)

        // Second identical call: synchronous 0 ms memory cache hit -> STILL 1 HTTP call total!
        coach.speakImmediate("Nice steady pace")
        #expect(transport.requestCount == 1)
        #expect(player.playCalls.count == 2)
        #expect(coach.lastPlaybackRoute == .geminiCached)

        // Fresh AudioCoach sharing the same disk directory reads from disk with 0 HTTP calls!
        let coldDiskCache = TTSDiskCache(directoryURL: tempDir)
        let secondTransport = MockHTTPTransport { _ in
            throw CloudTTSError.httpError(statusCode: 500, message: "Should never be hit on disk cache hit")
        }
        let secondPlayer = MockAudioDataPlayer()
        let secondCoach = AudioCoach(
            configuration: config,
            httpTransport: secondTransport,
            secretStore: secretStore,
            cache: coldDiskCache,
            audioPlayer: secondPlayer,
            fallbackSynthesizer: fallback
        )

        secondCoach.speakImmediate("Nice steady pace")
        #expect(secondTransport.requestCount == 0)
        #expect(secondPlayer.playCalls.count == 1)
        #expect(secondPlayer.playCalls[0].data == wavBytes)
        #expect(secondCoach.lastPlaybackRoute == .geminiCached)

        // Clear cache empties both memory and disk.
        secondCoach.clearAudioCache()
        #expect(coldDiskCache.memoryEntryCount == 0)
        #expect(coldDiskCache.diskEntryCount() == 0)
    }

    // MARK: - 4. Automatic On-Device Fallback (Missing Key, HTTP 429/500, Invalid JSON, Timeout)

    @Test("AudioCoach falls back cleanly to on-device AVSpeechSynthesizer on missing key, HTTP 429/500, invalid JSON, and timeout")
    @MainActor
    func audioCoachSeamlessOnDeviceFallbackScenarios() async {
        // 4a. Missing key -> synchronous immediate fallback with zero HTTP requests.
        do {
            let transport = MockHTTPTransport { _ in
                Issue.record("HTTP transport must not be called when API key is missing")
                throw CloudTTSError.missingAPIKey(.gemini)
            }
            let player = MockAudioDataPlayer()
            let fallback = MockFallbackSynthesizer()
            let coach = AudioCoach(
                configuration: AudioCoachConfiguration(provider: .gemini, enableOnDeviceFallback: true),
                httpTransport: transport,
                secretStore: InMemorySecretStore(),
                cache: TTSDiskCache(directoryURL: nil),
                audioPlayer: player,
                fallbackSynthesizer: fallback
            )

            coach.speakImmediate("Lift your chest")
            #expect(transport.requestCount == 0)
            #expect(player.playCalls.isEmpty)
            #expect(fallback.spokenTexts == ["Lift your chest"])
            #expect(coach.lastPlaybackRoute == .onDeviceFallback)
            #expect(coach.lastPlaybackStatus.contains("Fallback: On-Device"))
            #expect(coach.lastPlaybackStatus.contains("Gemini key not set"))
        }

        // 4b. HTTP 429 rate limit -> automatic fallback.
        do {
            let transport = MockHTTPTransport { request in
                let errJSON = Data(#"{"error":{"message":"Quota exceeded"}}"#.utf8)
                return (errJSON, TestAudioFixtures.httpResponse(url: request.url!, statusCode: 429))
            }
            let player = MockAudioDataPlayer()
            let fallback = MockFallbackSynthesizer()
            let coach = AudioCoach(
                configuration: AudioCoachConfiguration(provider: .gemini, enableOnDeviceFallback: true),
                httpTransport: transport,
                secretStore: InMemorySecretStore(initialKeys: [.gemini: "gm-key"]),
                cache: TTSDiskCache(directoryURL: nil),
                audioPlayer: player,
                fallbackSynthesizer: fallback
            )

            coach.speakImmediate("Keep heels grounded")
            await coach.waitForPendingSynthesis()

            #expect(transport.requestCount == 1)
            #expect(player.playCalls.isEmpty)
            #expect(fallback.spokenTexts == ["Keep heels grounded"])
            #expect(coach.lastPlaybackRoute == .onDeviceFallback)
            #expect(coach.lastPlaybackStatus.contains("HTTP 429"))
        }

        // 4c. HTTP 500 on OpenRouter -> automatic fallback.
        do {
            let transport = MockHTTPTransport { request in
                (Data("server error".utf8), TestAudioFixtures.httpResponse(url: request.url!, statusCode: 500))
            }
            let player = MockAudioDataPlayer()
            let fallback = MockFallbackSynthesizer()
            let coach = AudioCoach(
                configuration: AudioCoachConfiguration(provider: .openRouter, enableOnDeviceFallback: true),
                httpTransport: transport,
                secretStore: InMemorySecretStore(initialKeys: [.openRouter: "or-key"]),
                cache: TTSDiskCache(directoryURL: nil),
                audioPlayer: player,
                fallbackSynthesizer: fallback
            )

            coach.speakImmediate("Brace your core")
            await coach.waitForPendingSynthesis()

            #expect(transport.requestCount == 1)
            #expect(fallback.spokenTexts == ["Brace your core"])
            #expect(coach.lastPlaybackRoute == .onDeviceFallback)
            #expect(coach.lastPlaybackStatus.contains("HTTP 500"))
        }

        // 4d. Invalid JSON payload from Gemini -> automatic fallback.
        do {
            let transport = MockHTTPTransport { request in
                (Data("{not valid json".utf8), TestAudioFixtures.httpResponse(url: request.url!, statusCode: 200))
            }
            let fallback = MockFallbackSynthesizer()
            let coach = AudioCoach(
                configuration: AudioCoachConfiguration(provider: .gemini, enableOnDeviceFallback: true),
                httpTransport: transport,
                secretStore: InMemorySecretStore(initialKeys: [.gemini: "gm-key"]),
                cache: TTSDiskCache(directoryURL: nil),
                audioPlayer: MockAudioDataPlayer(),
                fallbackSynthesizer: fallback
            )

            coach.speakImmediate("Breathe out on effort")
            await coach.waitForPendingSynthesis()

            #expect(fallback.spokenTexts == ["Breathe out on effort"])
            #expect(coach.lastPlaybackRoute == .onDeviceFallback)
            #expect(coach.lastPlaybackStatus.contains("invalid audio payload"))
        }

        // 4e. Cloud timeout -> automatic fallback within configured deadline.
        do {
            let transport = MockHTTPTransport { request in
                try await Task.sleep(for: .seconds(5))
                return (Data(), TestAudioFixtures.httpResponse(url: request.url!, statusCode: 200))
            }
            let fallback = MockFallbackSynthesizer()
            let coach = AudioCoach(
                configuration: AudioCoachConfiguration(provider: .gemini, enableOnDeviceFallback: true),
                httpTransport: transport,
                secretStore: InMemorySecretStore(initialKeys: [.gemini: "gm-key"]),
                cache: TTSDiskCache(directoryURL: nil),
                audioPlayer: MockAudioDataPlayer(),
                fallbackSynthesizer: fallback,
                requestTimeoutSeconds: 0.08,
                urgentTimeoutSeconds: 0.05
            )

            coach.announceCountdown(secondsRemaining: 3)
            await coach.waitForPendingSynthesis()

            #expect(fallback.spokenTexts == ["3"])
            #expect(coach.lastPlaybackRoute == .onDeviceFallback)
            #expect(coach.lastPlaybackStatus.contains("timed out"))
        }

        // 4f. Fallback explicitly disabled -> stays silent on cloud failure.
        do {
            let transport = MockHTTPTransport { request in
                (Data(), TestAudioFixtures.httpResponse(url: request.url!, statusCode: 500))
            }
            let fallback = MockFallbackSynthesizer()
            let coach = AudioCoach(
                configuration: AudioCoachConfiguration(provider: .gemini, enableOnDeviceFallback: false),
                httpTransport: transport,
                secretStore: InMemorySecretStore(initialKeys: [.gemini: "gm-key"]),
                cache: TTSDiskCache(directoryURL: nil),
                audioPlayer: MockAudioDataPlayer(),
                fallbackSynthesizer: fallback
            )

            coach.speakImmediate("Silent when fallback disabled")
            await coach.waitForPendingSynthesis()

            #expect(fallback.spokenTexts.isEmpty)
            #expect(coach.lastPlaybackRoute == nil)
        }
    }

    // MARK: - 5. Stale-Response Cancellation Guard

    @Test("Slow cloud response after stopSpeaking() or newer speakImmediate() never plays out of order")
    @MainActor
    func staleCloudResponseCancellationGuard() async throws {
        let slowWAV = TestAudioFixtures.makeSampleWAV(tag: 0xAA)
        let fastWAV = TestAudioFixtures.makeSampleWAV(tag: 0xBB)
        let slowResponse = try TestAudioFixtures.makeGeminiResponseJSON(audioPayloads: [slowWAV])
        let fastResponse = try TestAudioFixtures.makeGeminiResponseJSON(audioPayloads: [fastWAV])

        // 5a. stopSpeaking() suppresses a late-arriving response even if transport ignores Task cancellation.
        do {
            let slowCompleted = AsyncGate()
            let transport = MockHTTPTransport { request in
                // Deliberately ignore Task cancellation using an unstructured wait to prove
                // the utteranceGeneration guard prevents stale playback even without transport cancellation.
                try? await Task.sleep(for: .milliseconds(90))
                await slowCompleted.open()
                return (slowResponse, TestAudioFixtures.httpResponse(url: request.url!, statusCode: 200))
            }
            let player = MockAudioDataPlayer()
            let fallback = MockFallbackSynthesizer()
            let coach = AudioCoach(
                configuration: AudioCoachConfiguration(provider: .gemini, enableOnDeviceFallback: true),
                httpTransport: transport,
                secretStore: InMemorySecretStore(initialKeys: [.gemini: "gm-key"]),
                cache: TTSDiskCache(directoryURL: nil),
                audioPlayer: player,
                fallbackSynthesizer: fallback
            )

            coach.speakImmediate("Stale utterance")
            try await Task.sleep(for: .milliseconds(15))
            coach.stopSpeaking()

            await slowCompleted.wait()
            try await Task.sleep(for: .milliseconds(30))

            #expect(player.playCalls.isEmpty)
            #expect(fallback.spokenTexts.isEmpty)
        }

        // 5b. Newer speakImmediate() supersedes slow first cue; only the newer cue plays.
        do {
            let transport = MockHTTPTransport { request in
                let bodyString = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
                if bodyString.contains("First slow cue") {
                    try await Task.sleep(for: .milliseconds(150))
                    return (slowResponse, TestAudioFixtures.httpResponse(url: request.url!, statusCode: 200))
                } else {
                    return (fastResponse, TestAudioFixtures.httpResponse(url: request.url!, statusCode: 200))
                }
            }
            let player = MockAudioDataPlayer()
            let fallback = MockFallbackSynthesizer()
            let coach = AudioCoach(
                configuration: AudioCoachConfiguration(provider: .gemini, enableOnDeviceFallback: true),
                httpTransport: transport,
                secretStore: InMemorySecretStore(initialKeys: [.gemini: "gm-key"]),
                cache: TTSDiskCache(directoryURL: nil),
                audioPlayer: player,
                fallbackSynthesizer: fallback
            )

            coach.speakImmediate("First slow cue")
            try await Task.sleep(for: .milliseconds(15))
            coach.speakImmediate("Second urgent cue")
            await coach.waitForPendingSynthesis()
            try await Task.sleep(for: .milliseconds(180))

            #expect(player.playCalls.count == 1)
            #expect(player.playCalls[0].data == fastWAV)
            #expect(fallback.spokenTexts.isEmpty)
        }
    }

    // MARK: - 6. Backward-Compatible Decoding & Secret Storage Hygiene

    @Test("Legacy AudioCoachConfiguration JSON decodes with Gemini 3.8 defaults and API keys never enter state.json")
    @MainActor
    func legacyConfigurationDecodingAndSecretHygiene() throws {
        let legacyJSON = """
        {
          "isEnabled": true,
          "speechRate": 0.49,
          "volume": 0.75,
          "voiceIdentifier": "com.apple.voice.compact.en-US.Samantha",
          "formFaultDebounceSeconds": 5.5,
          "announceRepCounts": false,
          "announceCountdownTransitions": true
        }
        """

        let decoded = try JSONDecoder().decode(AudioCoachConfiguration.self, from: Data(legacyJSON.utf8))
        #expect(decoded.isEnabled == true)
        #expect(decoded.speechRate == 0.49)
        #expect(decoded.volume == 0.75)
        #expect(decoded.voiceIdentifier == "com.apple.voice.compact.en-US.Samantha")
        #expect(decoded.formFaultDebounceSeconds == 5.5)
        #expect(decoded.announceRepCounts == false)
        #expect(decoded.announceCountdownTransitions == true)

        // All new cloud TTS fields receive exact verified defaults.
        #expect(decoded.provider == .gemini)
        #expect(decoded.geminiModel == "gemini-3.8-flash-lite-tts")
        #expect(decoded.geminiVoice == "Kore")
        #expect(decoded.geminiStyle == "warm, calm, encouraging calisthenics coach")
        #expect(decoded.openRouterModel == "openai/gpt-4o-mini-tts")
        #expect(decoded.openRouterVoice == "coral")
        #expect(decoded.openRouterSpeed == 1.0)
        #expect(decoded.enableOnDeviceFallback == true)

        // Verify KeychainSecretStore environment fallback (without writing to macOS Keychain).
        let uniqueService = "com.saint.calilock.tts.unit-test-absent.\(UUID().uuidString)"
        let envStore = KeychainSecretStore(
            service: uniqueService,
            environmentProvider: {
                [
                    "GOOGLE_API_KEY": "env-google-key-777",
                    "OPENROUTER_API_KEY": "env-openrouter-key-888"
                ]
            }
        )
        #expect(envStore.apiKey(for: .gemini) == "env-google-key-777")
        #expect(envStore.apiKeySourceDescription(for: .gemini) == "Environment (GOOGLE_API_KEY)")
        #expect(envStore.apiKey(for: .openRouter) == "env-openrouter-key-888")
        #expect(envStore.apiKeySourceDescription(for: .openRouter) == "Environment (OPENROUTER_API_KEY)")
        #expect(envStore.apiKey(for: .onDevice) == nil)

        // Verify saving secrets through AppSessionCoordinator NEVER writes API keys into state.json.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calilock-secret-hygiene-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let stateURL = tempDir.appendingPathComponent("state.json")
        let store = CaliLockSettingsStore(fileURL: stateURL)
        let secretStore = InMemorySecretStore()
        let coach = RecordingAudioCoach()

        let coordinator = AppSessionCoordinator(
            catalog: try CalisthenicsCatalog.loadBundled(),
            settingsStore: store,
            kioskController: MockKioskLockController(),
            activeCallDetector: MockActiveCallDetector(),
            launchAgentInstaller: MockLaunchAgentInstaller(directory: tempDir),
            visionPipeline: MockVisionPosePipeline(),
            watchReceiver: MockWatchTelemetryReceiver(),
            audioCoach: coach,
            ttsSecretStore: secretStore,
            watchPairingStore: InMemoryWatchPairingStore(),
            autoStartScheduler: false
        )
        defer { coordinator.shutdownForTermination() }

        let geminiSecret = "AIzaSySUPER_SECRET_GEMINI_KEY_DO_NOT_PERSIST"
        let openRouterSecret = "sk-or-v1-SUPER_SECRET_OPENROUTER_KEY_DO_NOT_PERSIST"

        #expect(coordinator.saveAPIKey(geminiSecret, for: .gemini) == true)
        #expect(coordinator.saveAPIKey(openRouterSecret, for: .openRouter) == true)
        #expect(coordinator.hasAPIKey(for: .gemini) == true)
        #expect(coordinator.hasAPIKey(for: .openRouter) == true)
        #expect(coordinator.apiKeySourceDescription(for: .gemini) == "Stored in Keychain")

        coordinator.updateAudioCoachConfiguration { config in
            config.provider = .gemini
            config.geminiVoice = "Puck"
        }

        let persistedText = try String(contentsOf: stateURL, encoding: .utf8)
        #expect(!persistedText.contains(geminiSecret))
        #expect(!persistedText.contains(openRouterSecret))
        #expect(persistedText.contains("Puck"))

        // Clear cache & clear keys cleanly.
        coordinator.clearTTSCache()
        #expect(coach.clearCacheCallCount == 1)

        #expect(coordinator.clearAPIKey(for: .gemini) == true)
        #expect(coordinator.hasAPIKey(for: .gemini) == false)
        #expect(coordinator.apiKeySourceDescription(for: .gemini) == "Not set")
    }

    // MARK: - 7. Prewarm Session Cues (Silent Cache Population + Coordinator Trigger)

    @Test("prewarmSessionCues populates cache silently without playing aloud and makes subsequent countdowns instant cache hits")
    @MainActor
    func prewarmSessionCuesPopulatesCacheSilently() async throws {
        let wavBytes = TestAudioFixtures.makeSampleWAV(tag: 0x44)
        let responseBody = try TestAudioFixtures.makeGeminiResponseJSON(audioPayloads: [wavBytes])
        let transport = MockHTTPTransport { request in
            (responseBody, TestAudioFixtures.httpResponse(url: request.url!, statusCode: 200))
        }
        let secretStore = InMemorySecretStore(initialKeys: [.gemini: "gm-key"])
        let cache = TTSDiskCache(directoryURL: nil)
        let player = MockAudioDataPlayer()
        let fallback = MockFallbackSynthesizer()

        let coach = AudioCoach(
            configuration: AudioCoachConfiguration(provider: .gemini),
            httpTransport: transport,
            secretStore: secretStore,
            cache: cache,
            audioPlayer: player,
            fallbackSynthesizer: fallback
        )

        // Duplicates ("3","2","1","1","2","3") must deduplicate to 3 network calls and 0 audio plays.
        coach.prewarmSessionCues(["3", "2", "1", "1", "2", "3", "  "])
        await coach.waitForPrewarming()

        #expect(transport.requestCount == 3)
        #expect(player.playCalls.isEmpty)
        #expect(fallback.spokenTexts.isEmpty)
        #expect(cache.memoryEntryCount == 3)

        // Now countdown "3" plays synchronously from cache with zero new HTTP requests.
        coach.announceCountdown(secondsRemaining: 3)
        #expect(transport.requestCount == 3)
        #expect(player.playCalls.count == 1)
        #expect(player.playCalls[0].data == wavBytes)
        #expect(coach.lastPlaybackRoute == .geminiCached)
    }

    @Test("AppSessionCoordinator prewarms countdown and opening rep cues when a session starts with cloud TTS configured")
    @MainActor
    func coordinatorPrewarmsSessionCuesOnWorkoutStart() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calilock-prewarm-coord-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = CaliLockSettingsStore(fileURL: tempDir.appendingPathComponent("state.json"))
        let secretStore = InMemorySecretStore(initialKeys: [.gemini: "gm-key"])
        let coach = RecordingAudioCoach()

        let coordinator = AppSessionCoordinator(
            catalog: try CalisthenicsCatalog.loadBundled(),
            settingsStore: store,
            kioskController: MockKioskLockController(),
            activeCallDetector: MockActiveCallDetector(),
            launchAgentInstaller: MockLaunchAgentInstaller(directory: tempDir),
            visionPipeline: MockVisionPosePipeline(),
            watchReceiver: MockWatchTelemetryReceiver(),
            audioCoach: coach,
            ttsSecretStore: secretStore,
            watchPairingStore: InMemoryWatchPairingStore(),
            autoStartScheduler: false
        )
        defer { coordinator.shutdownForTermination() }

        coordinator.startSession(kind: .exerciseSnack)
        #expect(coach.prewarmedCueBatches == [["3", "2", "1", "1", "2", "3", "4", "5"]])
    }

    // MARK: - 8. OpenRouter Live + Cached Route, Validation & On-Device Primary + Bounded Cache Eviction

    @Test("OpenRouter live & cached playback, JSON-as-200 rejection, On-Device primary, and bounded cache eviction")
    @MainActor
    func openRouterLifecycleOnDevicePrimaryAndBoundedCache() async throws {
        // 8a. OpenRouter live + cached round-trip through AudioCoach.
        let mp3Bytes = TestAudioFixtures.sampleMP3Bytes(tag: 0x9E)
        let transport = MockHTTPTransport { request in
            (
                mp3Bytes,
                TestAudioFixtures.httpResponse(
                    url: request.url!,
                    statusCode: 200,
                    headers: ["Content-Type": "audio/mpeg"]
                )
            )
        }
        let player = MockAudioDataPlayer()
        let fallback = MockFallbackSynthesizer()
        let coach = AudioCoach(
            configuration: AudioCoachConfiguration(
                provider: .openRouter,
                openRouterModel: "qwen/qwen3-tts-1.7b",
                openRouterVoice: "coral",
                openRouterSpeed: 1.05
            ),
            httpTransport: transport,
            secretStore: InMemorySecretStore(initialKeys: [.openRouter: "or-test-key"]),
            cache: TTSDiskCache(directoryURL: nil),
            audioPlayer: player,
            fallbackSynthesizer: fallback
        )

        coach.speakImmediate("Hold strong")
        await coach.waitForPendingSynthesis()
        #expect(transport.requestCount == 1)
        #expect(player.playCalls.count == 1)
        #expect(player.playCalls[0].data == mp3Bytes)
        #expect(coach.lastPlaybackRoute == .openRouterLive)

        coach.speakImmediate("Hold strong")
        #expect(transport.requestCount == 1)
        #expect(player.playCalls.count == 2)
        #expect(coach.lastPlaybackRoute == .openRouterCached)

        // 8b. OpenRouter rejecting JSON error envelope returned with HTTP 200.
        let badJSONTransport = MockHTTPTransport { request in
            (
                Data(#"{"error":{"message":"unexpected json"}}"#.utf8),
                TestAudioFixtures.httpResponse(
                    url: request.url!,
                    statusCode: 200,
                    headers: ["Content-Type": "application/json"]
                )
            )
        }
        let badORClient = OpenRouterTTSClient(httpTransport: badJSONTransport)
        await #expect(throws: CloudTTSError.self) {
            _ = try await badORClient.synthesize(text: "Hello", apiKey: "or-key")
        }

        // 8c. On-Device primary provider speaks directly with zero HTTP calls.
        let zeroHTTP = MockHTTPTransport { _ in
            Issue.record("On-device primary must not hit HTTP transport")
            throw CloudTTSError.emptyAudioData
        }
        let onDeviceSynth = MockFallbackSynthesizer()
        let onDeviceCoach = AudioCoach(
            configuration: AudioCoachConfiguration(provider: .onDevice),
            httpTransport: zeroHTTP,
            secretStore: InMemorySecretStore(initialKeys: [.gemini: "unused"]),
            cache: TTSDiskCache(directoryURL: nil),
            audioPlayer: MockAudioDataPlayer(),
            fallbackSynthesizer: onDeviceSynth
        )
        onDeviceCoach.speakImmediate("Local speech works offline")
        #expect(zeroHTTP.requestCount == 0)
        #expect(onDeviceSynth.spokenTexts == ["Local speech works offline"])
        #expect(onDeviceCoach.lastPlaybackRoute == .onDevicePrimary)

        // 8d. Bounded TTSDiskCache evicts oldest memory and disk entries cleanly.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calilock-tts-evict-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let boundedCache = TTSDiskCache(directoryURL: tempDir, maxMemoryEntries: 2, maxDiskEntries: 3)
        for index in 1...5 {
            boundedCache.store(Data([UInt8(index), 0xAA, 0xBB]), forKey: TTSDiskCache.sha256Hex("cue-\(index)"))
        }
        #expect(boundedCache.memoryEntryCount <= 2)
        #expect(boundedCache.diskEntryCount() <= 3)
    }

    // MARK: - 9. Concurrency Races: Provider Switch, clearAudioCache(), & Overlapping Prewarm

    @Test("Switching provider or calling clearAudioCache() during in-flight cloud fetches prevents stale playback, wrong-provider errors, and cache writeback")
    @MainActor
    func providerSwitchAndClearCacheDuringInFlightRequests() async throws {
        let wavBytes = TestAudioFixtures.makeSampleWAV(tag: 0x61)
        let successJSON = try TestAudioFixtures.makeGeminiResponseJSON(audioPayloads: [wavBytes])

        // 9a. Provider switch to .onDevice while a Gemini HTTP 500 request is in flight must NEVER
        // trigger fallback speech or emit "On-Device unavailable (HTTP 500)".
        do {
            let fetchCompleted = AsyncGate()
            let transport = MockHTTPTransport { request in
                try? await Task.sleep(for: .milliseconds(70))
                await fetchCompleted.open()
                return (Data("boom".utf8), TestAudioFixtures.httpResponse(url: request.url!, statusCode: 500))
            }
            let player = MockAudioDataPlayer()
            let fallback = MockFallbackSynthesizer()
            let coach = AudioCoach(
                configuration: AudioCoachConfiguration(provider: .gemini, enableOnDeviceFallback: false),
                httpTransport: transport,
                secretStore: InMemorySecretStore(initialKeys: [.gemini: "gm-key"]),
                cache: TTSDiskCache(directoryURL: nil),
                audioPlayer: player,
                fallbackSynthesizer: fallback
            )

            coach.speakImmediate("Stale failing Gemini request")
            try await Task.sleep(for: .milliseconds(15))
            coach.configuration.provider = .onDevice

            await fetchCompleted.wait()
            try await Task.sleep(for: .milliseconds(30))

            #expect(player.playCalls.isEmpty)
            #expect(fallback.spokenTexts.isEmpty)
            #expect(coach.lastPlaybackStatus == "Ready · On-Device")
        }

        // 9b. clearAudioCache() while a cloud fetch is in flight prevents stale audio writeback into cache.
        do {
            let fetchCompleted = AsyncGate()
            let transport = MockHTTPTransport { request in
                try? await Task.sleep(for: .milliseconds(70))
                await fetchCompleted.open()
                return (successJSON, TestAudioFixtures.httpResponse(url: request.url!, statusCode: 200))
            }
            let cache = TTSDiskCache(directoryURL: nil)
            let player = MockAudioDataPlayer()
            let coach = AudioCoach(
                configuration: AudioCoachConfiguration(provider: .gemini),
                httpTransport: transport,
                secretStore: InMemorySecretStore(initialKeys: [.gemini: "gm-key"]),
                cache: cache,
                audioPlayer: player,
                fallbackSynthesizer: MockFallbackSynthesizer()
            )

            coach.speakImmediate("Uncached during clear")
            try await Task.sleep(for: .milliseconds(15))
            coach.clearAudioCache()

            await fetchCompleted.wait()
            try await Task.sleep(for: .milliseconds(30))

            #expect(cache.memoryEntryCount == 0)
        }

        // 9c. Overlapping prewarmSessionCues calls: cancelled taskA exiting must NOT clear taskB.
        do {
            let taskARelease = AsyncGate()
            let taskBStarted = AsyncGate()
            let taskBRelease = AsyncGate()
            let transport = MockHTTPTransport { request in
                let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
                if body.contains("slow-A") {
                    await taskARelease.wait()
                    return (successJSON, TestAudioFixtures.httpResponse(url: request.url!, statusCode: 200))
                } else {
                    await taskBStarted.open()
                    await taskBRelease.wait()
                    return (successJSON, TestAudioFixtures.httpResponse(url: request.url!, statusCode: 200))
                }
            }
            let cache = TTSDiskCache(directoryURL: nil)
            let config = AudioCoachConfiguration(provider: .gemini)
            let coach = AudioCoach(
                configuration: config,
                httpTransport: transport,
                secretStore: InMemorySecretStore(initialKeys: [.gemini: "gm-key"]),
                cache: cache,
                audioPlayer: MockAudioDataPlayer(),
                fallbackSynthesizer: MockFallbackSynthesizer()
            )

            // Start taskA, then supersede with taskB while taskA is still blocked.
            coach.prewarmSessionCues(["slow-A"])
            try await Task.sleep(for: .milliseconds(15))
            coach.prewarmSessionCues(["target-B"])
            await taskBStarted.wait()

            // Let cancelled taskA finish and run its cleanup block while taskB is STILL in flight.
            await taskARelease.open()
            try await Task.sleep(for: .milliseconds(25))

            // Release taskB slightly later so waitForPrewarming() must actually await taskB (proving taskA did not nil it).
            Task {
                try? await Task.sleep(for: .milliseconds(30))
                await taskBRelease.open()
            }

            await coach.waitForPrewarming()

            let keyA = TTSDiskCache.cacheKey(for: "slow-A", configuration: config)
            let keyB = TTSDiskCache.cacheKey(for: "target-B", configuration: config)
            #expect(cache.data(forKey: keyA) == nil)
            #expect(cache.data(forKey: keyB) == wavBytes)
        }
    }

    // MARK: - 10. GEMINI_API_KEY Precedence & Zero Per-Render Keychain IPC

    @Test("GEMINI_API_KEY takes precedence over GOOGLE_API_KEY and coordinator caches credential status across UI renders")
    @MainActor
    func geminiEnvPrecedenceAndCachedCredentialStatus() throws {
        // 10a. GEMINI_API_KEY takes precedence over GOOGLE_API_KEY in both KeychainSecretStore and InMemorySecretStore.
        let uniqueService = "com.saint.calilock.tts.unit-test-precedence.\(UUID().uuidString)"
        let keychainEnvStore = KeychainSecretStore(
            service: uniqueService,
            environmentProvider: {
                [
                    "GEMINI_API_KEY": "primary-gemini-env-key",
                    "GOOGLE_API_KEY": "secondary-google-env-key"
                ]
            }
        )
        #expect(keychainEnvStore.apiKey(for: .gemini) == "primary-gemini-env-key")
        #expect(keychainEnvStore.apiKeySourceDescription(for: .gemini) == "Environment (GEMINI_API_KEY)")
        #expect(keychainEnvStore.hasStoredKey(for: .gemini) == false)

        let inMemoryEnvStore = InMemorySecretStore(
            environment: [
                "GEMINI_API_KEY": "primary-mem-key",
                "GOOGLE_API_KEY": "secondary-mem-key"
            ]
        )
        #expect(inMemoryEnvStore.apiKey(for: .gemini) == "primary-mem-key")
        #expect(inMemoryEnvStore.apiKeySourceDescription(for: .gemini) == "Environment (GEMINI_API_KEY)")

        // 10b. AppSessionCoordinator caches credential metadata so repeated UI reads and config edits trigger zero store reads.
        let countingStore = CountingSecretStore(wrapped: InMemorySecretStore())
        let fixture = try CoordinatorFixture.make(ttsSecretStore: countingStore)
        defer { fixture.cleanup() }

        let readsAfterInit = countingStore.readCount
        #expect(readsAfterInit > 0)

        // Simulate repeated SwiftUI body re-evaluations and keystrokes in Coaching Style.
        for index in 0..<10 {
            _ = fixture.coordinator.hasAPIKey(for: .gemini)
            _ = fixture.coordinator.hasStoredKeychainKey(for: .gemini)
            _ = fixture.coordinator.apiKeySourceDescription(for: .gemini)
            fixture.coordinator.updateAudioCoachConfiguration { config in
                config.geminiStyle = "calm coach style \(index)"
            }
        }
        #expect(countingStore.readCount == readsAfterInit)

        // Saving a key updates cached metadata cleanly.
        #expect(fixture.coordinator.saveAPIKey("saved-key-999", for: .gemini) == true)
        #expect(fixture.coordinator.hasAPIKey(for: .gemini) == true)
        #expect(fixture.coordinator.hasStoredKeychainKey(for: .gemini) == true)
        #expect(fixture.coordinator.apiKeySourceDescription(for: .gemini) == "Stored in Keychain")

        let readsAfterSave = countingStore.readCount
        _ = fixture.coordinator.hasAPIKey(for: .gemini)
        _ = fixture.coordinator.hasStoredKeychainKey(for: .gemini)
        _ = fixture.coordinator.apiKeySourceDescription(for: .gemini)
        #expect(countingStore.readCount == readsAfterSave)

        // Explicit refresh (called on Preferences .onAppear) picks up external store changes.
        try countingStore.wrapped.clearAPIKey(for: .gemini)
        fixture.coordinator.refreshTTSCredentialStatus()
        #expect(fixture.coordinator.hasAPIKey(for: .gemini) == false)
        #expect(fixture.coordinator.hasStoredKeychainKey(for: .gemini) == false)
        #expect(fixture.coordinator.apiKeySourceDescription(for: .gemini) == "Not set")
    }
}

private final class CountingSecretStore: TTSSecretStoring, @unchecked Sendable {
    let wrapped: InMemorySecretStore
    private let lock = NSLock()
    private var _readCount = 0

    init(wrapped: InMemorySecretStore) {
        self.wrapped = wrapped
    }

    var readCount: Int {
        lock.withLock { _readCount }
    }

    func apiKey(for provider: TTSProvider) -> String? {
        lock.withLock { _readCount += 1 }
        return wrapped.apiKey(for: provider)
    }

    func saveAPIKey(_ apiKey: String, for provider: TTSProvider) throws {
        try wrapped.saveAPIKey(apiKey, for: provider)
    }

    func clearAPIKey(for provider: TTSProvider) throws {
        try wrapped.clearAPIKey(for: provider)
    }

    func apiKeySourceDescription(for provider: TTSProvider) -> String {
        lock.withLock { _readCount += 1 }
        return wrapped.apiKeySourceDescription(for: provider)
    }

    func hasStoredKey(for provider: TTSProvider) -> Bool {
        lock.withLock { _readCount += 1 }
        return wrapped.hasStoredKey(for: provider)
    }

    func credentialSnapshot(for provider: TTSProvider) -> TTSCredentialSnapshot {
        lock.withLock { _readCount += 1 }
        return wrapped.credentialSnapshot(for: provider)
    }
}

// MARK: - Small Async Synchronization Gate

private actor AsyncGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func open() {
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}
