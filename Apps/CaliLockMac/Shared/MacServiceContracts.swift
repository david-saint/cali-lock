import AppKit
import AVFoundation
import CaliLockCore
import Foundation
import Security
import SwiftUI

// MARK: - Shared macOS Value Types

/// Progress snapshot for the deliberate 15-second `Ctrl+Opt+Cmd+Esc` emergency escape hold.
public struct EmergencyEscapeProgress: Codable, Sendable, Equatable {
    public let isHolding: Bool
    public let elapsedSeconds: TimeInterval
    public let requiredSeconds: TimeInterval
    public let triggered: Bool

    public static let idle = EmergencyEscapeProgress(
        isHolding: false,
        elapsedSeconds: 0,
        requiredSeconds: 15.0,
        triggered: false
    )

    public init(
        isHolding: Bool,
        elapsedSeconds: TimeInterval,
        requiredSeconds: TimeInterval = 15.0,
        triggered: Bool = false
    ) {
        self.isHolding = isHolding
        self.elapsedSeconds = max(0, elapsedSeconds)
        self.requiredSeconds = max(0.1, requiredSeconds)
        self.triggered = triggered
    }

    /// Clamped hold completion progress in `0...1`.
    public var fractionComplete: Double {
        min(max(elapsedSeconds / requiredSeconds, 0), 1)
    }
}

/// Snapshot of active microphone/camera calls and EventKit calendar busy blocks on macOS.
public struct ActiveCallStatus: Codable, Sendable, Equatable {
    public let isMicrophoneActive: Bool
    public let isCameraInUseByOtherApp: Bool
    public let isInCalendarMeeting: Bool
    public let activeMeetingTitle: String?
    public let activeMeetingEndDate: Date?
    public let lastCallEndedAt: Date?
    public let postCallCooldownSeconds: TimeInterval

    public static let clear = ActiveCallStatus()

    public init(
        isMicrophoneActive: Bool = false,
        isCameraInUseByOtherApp: Bool = false,
        isInCalendarMeeting: Bool = false,
        activeMeetingTitle: String? = nil,
        activeMeetingEndDate: Date? = nil,
        lastCallEndedAt: Date? = nil,
        postCallCooldownSeconds: TimeInterval = LockPolicyEngine.postCallDeferralSeconds
    ) {
        self.isMicrophoneActive = isMicrophoneActive
        self.isCameraInUseByOtherApp = isCameraInUseByOtherApp
        self.isInCalendarMeeting = isInCalendarMeeting
        self.activeMeetingTitle = activeMeetingTitle
        self.activeMeetingEndDate = activeMeetingEndDate
        self.lastCallEndedAt = lastCallEndedAt
        self.postCallCooldownSeconds = max(0, postCallCooldownSeconds)
    }

    /// Returns `true` when any audio/video call or busy calendar event is currently active.
    public var isBusyNow: Bool {
        isMicrophoneActive || isCameraInUseByOtherApp || isInCalendarMeeting
    }

    /// Returns `true` when a lock should defer at `now`, including the 2-minute post-call cooldown.
    public func shouldDeferLock(at now: Date) -> Bool {
        if isBusyNow {
            return true
        }
        if let lastCallEndedAt {
            return now.timeIntervalSince(lastCallEndedAt) < postCallCooldownSeconds
        }
        return false
    }

    /// Estimated earliest timestamp at which deferred locks may resume.
    public func deferralEndDate(from now: Date) -> Date? {
        if isInCalendarMeeting {
            let base = activeMeetingEndDate ?? now
            return max(base, now).addingTimeInterval(postCallCooldownSeconds)
        }
        if isMicrophoneActive || isCameraInUseByOtherApp {
            return now.addingTimeInterval(postCallCooldownSeconds)
        }
        if let lastCallEndedAt {
            let cooldownEnd = lastCallEndedAt.addingTimeInterval(postCallCooldownSeconds)
            return cooldownEnd > now ? cooldownEnd : nil
        }
        return nil
    }
}

/// Thermal governor FPS mode for the Vision pose pipeline.
public enum CameraThermalMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case nominal12FPS
    case throttled8FPS

    /// Target inference frames per second (`12` nominal, `8` under thermal throttling).
    public var targetFPS: Double {
        switch self {
        case .nominal12FPS: 12.0
        case .throttled8FPS: 8.0
        }
    }

    /// Minimum interval between processed Vision frames in seconds.
    public var minFrameIntervalSeconds: TimeInterval {
        1.0 / targetFPS
    }
}

/// Real-time frame output published by `VisionPosePipeline` to drive both
/// `HybridFusionEngine` and the live skeletal angle-arc overlay in `LockOverlayView`.
public struct VisionOverlayFrame: Codable, Sendable, Equatable {
    public let poseFrame: PoseFrame
    public let poseResult: PoseFrameResult
    public let primaryTripletPoints: [JointPoint]
    public let primaryAngleDeg: Double?
    public let activeFaults: [FormFault]
    public let currentFPS: Double
    public let thermalMode: CameraThermalMode
    public let activeCameraName: String?

    public init(
        poseFrame: PoseFrame,
        poseResult: PoseFrameResult,
        primaryTripletPoints: [JointPoint] = [],
        primaryAngleDeg: Double? = nil,
        activeFaults: [FormFault] = [],
        currentFPS: Double = 12.0,
        thermalMode: CameraThermalMode = .nominal12FPS,
        activeCameraName: String? = nil
    ) {
        self.poseFrame = poseFrame
        self.poseResult = poseResult
        self.primaryTripletPoints = primaryTripletPoints
        self.primaryAngleDeg = primaryAngleDeg
        self.activeFaults = activeFaults
        self.currentFPS = currentFPS
        self.thermalMode = thermalMode
        self.activeCameraName = activeCameraName
    }
}

/// Live connection status of the Bonjour `_calilock._tcp` Apple Watch LAN receiver.
public enum WatchConnectionState: Codable, Sendable, Equatable, Hashable {
    case disconnected
    case searching
    case connected(peerName: String)
    case failed(String)

    public var isConnected: Bool {
        if case .connected = self {
            return true
        }
        return false
    }

    /// The Watch status tooltip (popover and Preferences).
    public var statusLabel: String {
        switch self {
        case .disconnected:
            "No Apple Watch connected."
        case .searching:
            "Looking for your Apple Watch on the local network."
        case .connected(let peerName):
            peerName
        case .failed(let message):
            message
        }
    }
}

/// Current installation state of `~/Library/LaunchAgents/com.saint.calilock.plist`.
public struct LaunchAgentStatus: Codable, Sendable, Equatable {
    public let label: String
    public let plistPath: String
    public let isInstalled: Bool
    public let isLoaded: Bool
    public let executablePath: String?
    public let lastError: String?

    public init(
        label: String = "com.saint.calilock",
        plistPath: String,
        isInstalled: Bool,
        isLoaded: Bool,
        executablePath: String? = nil,
        lastError: String? = nil
    ) {
        self.label = label
        self.plistPath = plistPath
        self.isInstalled = isInstalled
        self.isLoaded = isLoaded
        self.executablePath = executablePath
        self.lastError = lastError
    }
}

/// Selectable text-to-speech provider for `AudioCoach`.
public enum TTSProvider: String, Codable, Sendable, CaseIterable, Equatable, Hashable {
    case gemini
    case openRouter
    case onDevice

    public var displayName: String {
        switch self {
        case .gemini: "Gemini"
        case .openRouter: "OpenRouter"
        case .onDevice: "On-Device"
        }
    }

    public var requiresAPIKey: Bool {
        switch self {
        case .gemini, .openRouter: true
        case .onDevice: false
        }
    }
}

/// Route taken to synthesize or play an audio coaching utterance.
public enum TTSPlaybackRoute: String, Codable, Sendable, Equatable {
    case geminiLive
    case geminiCached
    case openRouterLive
    case openRouterCached
    case onDevicePrimary
    case onDeviceFallback
}

/// Selectable cloud TTS model or studio voice preset.
public struct TTSPresetOption: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let label: String
    public let detail: String

    public init(id: String, label: String, detail: String = "") {
        self.id = id
        self.label = label
        self.detail = detail
    }

    public var displayTitle: String {
        detail.isEmpty ? label : "\(label) (\(detail))"
    }
}

/// Verified upstream defaults and curated model/voice catalogs for cloud TTS providers.
public enum TTSCatalog {
    public static let defaultGeminiModel = "gemini-3.8-flash-lite-tts"
    public static let defaultGeminiVoice = "Kore"
    public static let defaultGeminiStyle = "warm, calm, encouraging calisthenics coach"

    public static let defaultOpenRouterModel = "openai/gpt-4o-mini-tts"
    public static let defaultOpenRouterVoice = "coral"
    public static let defaultOpenRouterSpeed: Double = 1.0

    public static let geminiModels: [TTSPresetOption] = [
        TTSPresetOption(
            id: "gemini-3.8-flash-lite-tts",
            label: "gemini-3.8-flash-lite-tts",
            detail: "Fast"
        ),
        TTSPresetOption(
            id: "gemini-3.8-flash-tts",
            label: "gemini-3.8-flash-tts",
            detail: "Expressive"
        )
    ]

    public static let geminiVoices: [TTSPresetOption] = [
        TTSPresetOption(id: "Kore", label: "Kore", detail: "Firm"),
        TTSPresetOption(id: "Sulafat", label: "Sulafat", detail: "Warm"),
        TTSPresetOption(id: "Puck", label: "Puck", detail: "Upbeat"),
        TTSPresetOption(id: "Zephyr", label: "Zephyr", detail: "Bright"),
        TTSPresetOption(id: "Achird", label: "Achird", detail: "Friendly"),
        TTSPresetOption(id: "Orus", label: "Orus", detail: "Firm"),
        TTSPresetOption(id: "Aoede", label: "Aoede", detail: "Breezy"),
        TTSPresetOption(id: "Charon", label: "Charon", detail: "Informative"),
        TTSPresetOption(id: "Gacrux", label: "Gacrux", detail: "Mature"),
        TTSPresetOption(id: "Vindemiatrix", label: "Vindemiatrix", detail: "Gentle")
    ]

    public static let openRouterModels: [TTSPresetOption] = [
        TTSPresetOption(
            id: "openai/gpt-4o-mini-tts",
            label: "openai/gpt-4o-mini-tts",
            detail: "Default"
        ),
        TTSPresetOption(
            id: "elevenlabs/eleven-v4-turbo",
            label: "elevenlabs/eleven-v4-turbo",
            detail: "Turbo"
        ),
        TTSPresetOption(
            id: "elevenlabs/eleven-v4",
            label: "elevenlabs/eleven-v4",
            detail: "Studio"
        ),
        TTSPresetOption(
            id: "qwen/qwen3-tts-1.7b",
            label: "qwen/qwen3-tts-1.7b",
            detail: "Compact"
        )
    ]

    public static func isPresetGeminiVoice(_ voice: String) -> Bool {
        geminiVoices.contains { $0.id == voice }
    }

    public static func isPresetOpenRouterModel(_ model: String) -> Bool {
        openRouterModels.contains { $0.id == model }
    }
}

/// Errors raised when reading or mutating TTS credentials in macOS Keychain.
public enum TTSSecretStoreError: Error, Sendable, Equatable, LocalizedError {
    case unsupportedProvider(TTSProvider)
    case keychainFailure(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unsupportedProvider(let provider):
            return "\(provider.displayName) does not require an API key."
        case .keychainFailure(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))."
        }
    }
}

/// Cached per-provider credential availability and source metadata so UI layers avoid per-render Keychain IPC.
public struct TTSCredentialSnapshot: Sendable, Equatable {
    public let hasAPIKey: Bool
    public let hasStoredKeychainKey: Bool
    public let sourceDescription: String

    public init(
        hasAPIKey: Bool,
        hasStoredKeychainKey: Bool,
        sourceDescription: String
    ) {
        self.hasAPIKey = hasAPIKey
        self.hasStoredKeychainKey = hasStoredKeychainKey
        self.sourceDescription = sourceDescription
    }
}

/// Secure credential store for cloud TTS API keys (Keychain-backed in production, in-memory in tests).
/// API keys are NEVER persisted to `state.json` or `UserDefaults`.
public protocol TTSSecretStoring: Sendable {
    func apiKey(for provider: TTSProvider) -> String?
    func saveAPIKey(_ apiKey: String, for provider: TTSProvider) throws
    func clearAPIKey(for provider: TTSProvider) throws
    func apiKeySourceDescription(for provider: TTSProvider) -> String
    func hasStoredKey(for provider: TTSProvider) -> Bool
    func credentialSnapshot(for provider: TTSProvider) -> TTSCredentialSnapshot
}

public extension TTSSecretStoring {
    func hasAPIKey(for provider: TTSProvider) -> Bool {
        guard let key = apiKey(for: provider) else { return false }
        return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func hasStoredKey(for provider: TTSProvider) -> Bool {
        hasAPIKey(for: provider)
    }

    func apiKeySourceDescription(for provider: TTSProvider) -> String {
        switch provider {
        case .onDevice:
            return "On-device (no key needed)"
        case .gemini, .openRouter:
            return hasAPIKey(for: provider) ? "Configured" : "Not set"
        }
    }

    func credentialSnapshot(for provider: TTSProvider) -> TTSCredentialSnapshot {
        TTSCredentialSnapshot(
            hasAPIKey: hasAPIKey(for: provider),
            hasStoredKeychainKey: hasStoredKey(for: provider),
            sourceDescription: apiKeySourceDescription(for: provider)
        )
    }
}

/// Production macOS Keychain-backed secret store (`Security.framework`, service `"com.saint.calilock.tts"`).
/// Falls back read-only to `GEMINI_API_KEY` / `GOOGLE_API_KEY` and `OPENROUTER_API_KEY` environment variables
/// when no Keychain entry exists.
public struct KeychainSecretStore: TTSSecretStoring, Sendable {
    public static let defaultService = "com.saint.calilock.tts"

    public let service: String
    private let environmentProvider: @Sendable () -> [String: String]

    public init(
        service: String = KeychainSecretStore.defaultService,
        environmentProvider: @escaping @Sendable () -> [String: String] = { ProcessInfo.processInfo.environment }
    ) {
        self.service = service
        self.environmentProvider = environmentProvider
    }

    public func apiKey(for provider: TTSProvider) -> String? {
        guard let account = Self.accountName(for: provider) else { return nil }
        if let keychainValue = readKeychainValue(account: account) {
            return keychainValue
        }
        return environmentFallback(for: provider)?.value
    }

    public func saveAPIKey(_ apiKey: String, for provider: TTSProvider) throws {
        guard let account = Self.accountName(for: provider) else {
            throw TTSSecretStoreError.unsupportedProvider(provider)
        }
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try clearAPIKey(for: provider)
            return
        }

        let data = Data(trimmed.utf8)
        let query = baseQuery(account: account)
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            addQuery[kSecAttrLabel as String] = "CaliLock \(provider.displayName) TTS API Key"
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw TTSSecretStoreError.keychainFailure(addStatus)
            }
            return
        }

        throw TTSSecretStoreError.keychainFailure(updateStatus)
    }

    public func clearAPIKey(for provider: TTSProvider) throws {
        guard let account = Self.accountName(for: provider) else { return }
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TTSSecretStoreError.keychainFailure(status)
        }
    }

    public func hasStoredKey(for provider: TTSProvider) -> Bool {
        guard let account = Self.accountName(for: provider) else { return false }
        return readKeychainValue(account: account) != nil
    }

    public func credentialSnapshot(for provider: TTSProvider) -> TTSCredentialSnapshot {
        guard let account = Self.accountName(for: provider) else {
            return TTSCredentialSnapshot(
                hasAPIKey: false,
                hasStoredKeychainKey: false,
                sourceDescription: "On-device (no key needed)"
            )
        }
        if readKeychainValue(account: account) != nil {
            return TTSCredentialSnapshot(
                hasAPIKey: true,
                hasStoredKeychainKey: true,
                sourceDescription: "Stored in Keychain"
            )
        }
        if let envMatch = environmentFallback(for: provider) {
            return TTSCredentialSnapshot(
                hasAPIKey: true,
                hasStoredKeychainKey: false,
                sourceDescription: "Environment (\(envMatch.variable))"
            )
        }
        return TTSCredentialSnapshot(
            hasAPIKey: false,
            hasStoredKeychainKey: false,
            sourceDescription: "Not set"
        )
    }

    public func apiKeySourceDescription(for provider: TTSProvider) -> String {
        credentialSnapshot(for: provider).sourceDescription
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private func readKeychainValue(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8)?
                  .trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        return value
    }

    private func environmentFallback(for provider: TTSProvider) -> (variable: String, value: String)? {
        let env = environmentProvider()
        let candidates: [String]
        switch provider {
        case .gemini:
            candidates = ["GEMINI_API_KEY", "GOOGLE_API_KEY"]
        case .openRouter:
            candidates = ["OPENROUTER_API_KEY"]
        case .onDevice:
            return nil
        }

        for name in candidates {
            if let raw = env[name]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                return (name, raw)
            }
        }
        return nil
    }

    private static func accountName(for provider: TTSProvider) -> String? {
        switch provider {
        case .gemini: "gemini_api_key"
        case .openRouter: "openrouter_api_key"
        case .onDevice: nil
        }
    }
}

/// Thread-safe in-memory `TTSSecretStoring` double for deterministic tests and isolated previews.
public final class InMemorySecretStore: TTSSecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [TTSProvider: String]
    private let environment: [String: String]

    public init(
        initialKeys: [TTSProvider: String] = [:],
        environment: [String: String] = [:]
    ) {
        self.storage = initialKeys.reduce(into: [:]) { acc, pair in
            let trimmed = pair.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, pair.key.requiresAPIKey {
                acc[pair.key] = trimmed
            }
        }
        self.environment = environment
    }

    public func apiKey(for provider: TTSProvider) -> String? {
        guard provider.requiresAPIKey else { return nil }
        if let stored = lock.withLock({ storage[provider] }) {
            return stored
        }
        return environmentFallback(for: provider)?.value
    }

    public func saveAPIKey(_ apiKey: String, for provider: TTSProvider) throws {
        guard provider.requiresAPIKey else {
            throw TTSSecretStoreError.unsupportedProvider(provider)
        }
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.withLock {
            if trimmed.isEmpty {
                storage.removeValue(forKey: provider)
            } else {
                storage[provider] = trimmed
            }
        }
    }

    public func clearAPIKey(for provider: TTSProvider) throws {
        lock.withLock {
            _ = storage.removeValue(forKey: provider)
        }
    }

    public func hasStoredKey(for provider: TTSProvider) -> Bool {
        guard provider.requiresAPIKey else { return false }
        return lock.withLock { storage[provider] != nil }
    }

    public func apiKeySourceDescription(for provider: TTSProvider) -> String {
        guard provider.requiresAPIKey else {
            return "On-device (no key needed)"
        }
        if lock.withLock({ storage[provider] != nil }) {
            return "Stored in Keychain"
        }
        if let envMatch = environmentFallback(for: provider) {
            return "Environment (\(envMatch.variable))"
        }
        return "Not set"
    }

    private func environmentFallback(for provider: TTSProvider) -> (variable: String, value: String)? {
        let candidates: [String]
        switch provider {
        case .gemini:
            candidates = ["GEMINI_API_KEY", "GOOGLE_API_KEY"]
        case .openRouter:
            candidates = ["OPENROUTER_API_KEY"]
        case .onDevice:
            return nil
        }

        for name in candidates {
            if let raw = environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                return (name, raw)
            }
        }
        return nil
    }
}

/// Voice coaching settings for Gemini 3.8 TTS, OpenRouter TTS, and on-device `AVSpeechSynthesizer` prompts.
/// API keys are intentionally excluded from this type and stored exclusively via `TTSSecretStoring`.
public struct AudioCoachConfiguration: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var speechRate: Float
    public var volume: Float
    public var voiceIdentifier: String?
    public var formFaultDebounceSeconds: TimeInterval
    public var announceRepCounts: Bool
    public var announceCountdownTransitions: Bool
    public var provider: TTSProvider
    public var geminiModel: String
    public var geminiVoice: String
    public var geminiStyle: String
    public var openRouterModel: String
    public var openRouterVoice: String
    public var openRouterSpeed: Double
    public var enableOnDeviceFallback: Bool

    public static let `default` = AudioCoachConfiguration()

    public init(
        isEnabled: Bool = true,
        speechRate: Float = 0.52,
        volume: Float = 0.9,
        voiceIdentifier: String? = nil,
        formFaultDebounceSeconds: TimeInterval = 4.0,
        announceRepCounts: Bool = true,
        announceCountdownTransitions: Bool = true,
        provider: TTSProvider = .gemini,
        geminiModel: String = TTSCatalog.defaultGeminiModel,
        geminiVoice: String = TTSCatalog.defaultGeminiVoice,
        geminiStyle: String = TTSCatalog.defaultGeminiStyle,
        openRouterModel: String = TTSCatalog.defaultOpenRouterModel,
        openRouterVoice: String = TTSCatalog.defaultOpenRouterVoice,
        openRouterSpeed: Double = TTSCatalog.defaultOpenRouterSpeed,
        enableOnDeviceFallback: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.speechRate = speechRate
        self.volume = volume
        self.voiceIdentifier = voiceIdentifier
        self.formFaultDebounceSeconds = max(0.5, formFaultDebounceSeconds)
        self.announceRepCounts = announceRepCounts
        self.announceCountdownTransitions = announceCountdownTransitions
        self.provider = provider
        self.geminiModel = geminiModel
        self.geminiVoice = geminiVoice
        self.geminiStyle = geminiStyle
        self.openRouterModel = openRouterModel
        self.openRouterVoice = openRouterVoice
        self.openRouterSpeed = min(max(openRouterSpeed, 0.25), 4.0)
        self.enableOnDeviceFallback = enableOnDeviceFallback
    }

    private enum CodingKeys: String, CodingKey {
        case isEnabled
        case speechRate
        case volume
        case voiceIdentifier
        case formFaultDebounceSeconds
        case announceRepCounts
        case announceCountdownTransitions
        case provider
        case geminiModel
        case geminiVoice
        case geminiStyle
        case openRouterModel
        case openRouterVoice
        case openRouterSpeed
        case enableOnDeviceFallback
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.speechRate = try container.decodeIfPresent(Float.self, forKey: .speechRate) ?? 0.52
        self.volume = try container.decodeIfPresent(Float.self, forKey: .volume) ?? 0.9
        self.voiceIdentifier = try container.decodeIfPresent(String.self, forKey: .voiceIdentifier)
        let rawDebounce = try container.decodeIfPresent(TimeInterval.self, forKey: .formFaultDebounceSeconds) ?? 4.0
        self.formFaultDebounceSeconds = max(0.5, rawDebounce)
        self.announceRepCounts = try container.decodeIfPresent(Bool.self, forKey: .announceRepCounts) ?? true
        self.announceCountdownTransitions = try container.decodeIfPresent(Bool.self, forKey: .announceCountdownTransitions) ?? true

        if let rawProvider = try container.decodeIfPresent(String.self, forKey: .provider),
           let parsedProvider = TTSProvider(rawValue: rawProvider) {
            self.provider = parsedProvider
        } else {
            self.provider = .gemini
        }

        self.geminiModel = try container.decodeIfPresent(String.self, forKey: .geminiModel) ?? TTSCatalog.defaultGeminiModel
        self.geminiVoice = try container.decodeIfPresent(String.self, forKey: .geminiVoice) ?? TTSCatalog.defaultGeminiVoice
        self.geminiStyle = try container.decodeIfPresent(String.self, forKey: .geminiStyle) ?? TTSCatalog.defaultGeminiStyle
        self.openRouterModel = try container.decodeIfPresent(String.self, forKey: .openRouterModel) ?? TTSCatalog.defaultOpenRouterModel
        self.openRouterVoice = try container.decodeIfPresent(String.self, forKey: .openRouterVoice) ?? TTSCatalog.defaultOpenRouterVoice
        let rawSpeed = try container.decodeIfPresent(Double.self, forKey: .openRouterSpeed) ?? TTSCatalog.defaultOpenRouterSpeed
        self.openRouterSpeed = min(max(rawSpeed, 0.25), 4.0)
        self.enableOnDeviceFallback = try container.decodeIfPresent(Bool.self, forKey: .enableOnDeviceFallback) ?? true
    }
}

/// macOS-specific application preferences stored alongside `UserProgressionProfile`.
public struct CaliLockAppPreferences: Codable, Sendable, Equatable {
    public var launchAtLoginEnabled: Bool
    public var deferDuringActiveCalls: Bool
    public var deferDuringCalendarMeetings: Bool
    public var preferContinuityCamera: Bool
    public var audioCoach: AudioCoachConfiguration
    public var showSkeletonOverlay: Bool
    public var showLiveCameraPreview: Bool
    /// Studio Black "Calm" readout: when `false` (default) the lock header shows only heart rate and
    /// form score; when `true` the sensor blend and camera FPS strip returns.
    public var showSensorDiagnostics: Bool

    public static let `default` = CaliLockAppPreferences()

    public init(
        launchAtLoginEnabled: Bool = false,
        deferDuringActiveCalls: Bool = true,
        deferDuringCalendarMeetings: Bool = true,
        preferContinuityCamera: Bool = false,
        audioCoach: AudioCoachConfiguration = .default,
        showSkeletonOverlay: Bool = true,
        showLiveCameraPreview: Bool = true,
        showSensorDiagnostics: Bool = false
    ) {
        self.launchAtLoginEnabled = launchAtLoginEnabled
        self.deferDuringActiveCalls = deferDuringActiveCalls
        self.deferDuringCalendarMeetings = deferDuringCalendarMeetings
        self.preferContinuityCamera = preferContinuityCamera
        self.audioCoach = audioCoach
        self.showSkeletonOverlay = showSkeletonOverlay
        self.showLiveCameraPreview = showLiveCameraPreview
        self.showSensorDiagnostics = showSensorDiagnostics
    }

    /// Tolerant decoding: a key missing from an older state file falls back to its default instead of
    /// failing the whole `CaliLockPersistedState` decode (which `loadState()` would turn into a reset).
    /// Encoding stays synthesized.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = CaliLockAppPreferences.default
        self.launchAtLoginEnabled = try container.decodeIfPresent(Bool.self, forKey: .launchAtLoginEnabled)
            ?? fallback.launchAtLoginEnabled
        self.deferDuringActiveCalls = try container.decodeIfPresent(Bool.self, forKey: .deferDuringActiveCalls)
            ?? fallback.deferDuringActiveCalls
        self.deferDuringCalendarMeetings = try container.decodeIfPresent(Bool.self, forKey: .deferDuringCalendarMeetings)
            ?? fallback.deferDuringCalendarMeetings
        self.preferContinuityCamera = try container.decodeIfPresent(Bool.self, forKey: .preferContinuityCamera)
            ?? fallback.preferContinuityCamera
        self.audioCoach = try container.decodeIfPresent(AudioCoachConfiguration.self, forKey: .audioCoach)
            ?? fallback.audioCoach
        self.showSkeletonOverlay = try container.decodeIfPresent(Bool.self, forKey: .showSkeletonOverlay)
            ?? fallback.showSkeletonOverlay
        self.showLiveCameraPreview = try container.decodeIfPresent(Bool.self, forKey: .showLiveCameraPreview)
            ?? fallback.showLiveCameraPreview
        self.showSensorDiagnostics = try container.decodeIfPresent(Bool.self, forKey: .showSensorDiagnostics)
            ?? fallback.showSensorDiagnostics
    }
}

/// Complete persisted macOS app state combining core progression profile and macOS preferences.
public struct CaliLockPersistedState: Codable, Sendable, Equatable {
    public var profile: UserProgressionProfile
    public var preferences: CaliLockAppPreferences
    public var lastSessionEndedAt: Date?
    public var snoozedUntil: Date?
    /// Proactive "Pause 1h" events: their own event type, never part of `profile.history`.
    public var pauseLog: [PauseLogEntry]
    /// When the app last started, so a relaunch later the same day can be told apart from the day's first launch.
    public var lastLaunchAt: Date?
    /// Cross-device completion token clearance horizon (iPhone completion keeps Mac clear until this time).
    public var remoteClearedUntil: Date?
    /// Recent completion token IDs already applied or published (capped at 64) to block replay across relaunches.
    public var appliedUnlockTokenIds: [UUID]

    public init(
        profile: UserProgressionProfile = UserProgressionProfile(),
        preferences: CaliLockAppPreferences = .default,
        lastSessionEndedAt: Date? = nil,
        snoozedUntil: Date? = nil,
        pauseLog: [PauseLogEntry] = [],
        lastLaunchAt: Date? = nil,
        remoteClearedUntil: Date? = nil,
        appliedUnlockTokenIds: [UUID] = []
    ) {
        self.profile = profile
        self.preferences = preferences
        self.lastSessionEndedAt = lastSessionEndedAt
        self.snoozedUntil = snoozedUntil
        self.pauseLog = pauseLog
        self.lastLaunchAt = lastLaunchAt
        self.remoteClearedUntil = remoteClearedUntil
        self.appliedUnlockTokenIds = Array(appliedUnlockTokenIds.suffix(64))
    }

    /// Tolerant decoding: only `profile` is required; every other key falls back to its default, so a
    /// state file written before a field existed never decodes as a failure (which `loadState()` would
    /// turn into a fresh default state, silently wiping profile and history). Encoding stays synthesized.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.profile = try container.decode(UserProgressionProfile.self, forKey: .profile)
        self.preferences = try container.decodeIfPresent(CaliLockAppPreferences.self, forKey: .preferences)
            ?? .default
        self.lastSessionEndedAt = try container.decodeIfPresent(Date.self, forKey: .lastSessionEndedAt)
        self.snoozedUntil = try container.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        // Element by element: one unreadable pause entry is dropped instead of resetting the whole state.
        self.pauseLog = (try? container.decodeIfPresent([LossyElement<PauseLogEntry>].self, forKey: .pauseLog))?
            .compactMap(\.value) ?? []
        self.lastLaunchAt = try container.decodeIfPresent(Date.self, forKey: .lastLaunchAt)
        self.remoteClearedUntil = try container.decodeIfPresent(Date.self, forKey: .remoteClearedUntil)
        let decodedTokenIds = (try? container.decodeIfPresent([LossyElement<UUID>].self, forKey: .appliedUnlockTokenIds))?
            .compactMap(\.value) ?? []
        self.appliedUnlockTokenIds = Array(decodedTokenIds.suffix(64))
    }
}

/// Decodes one array element, `nil` when it fails, so a single bad element never fails the array.
private struct LossyElement<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: any Decoder) throws { value = try? Value(from: decoder) }
}

/// Errors surfaced by `VisionPoseStreaming` implementations.
public enum VisionPipelineError: Error, Sendable, Equatable, LocalizedError {
    case cameraPermissionDenied
    case noCameraAvailable
    case captureSessionConfigurationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .cameraPermissionDenied:
            "Camera access was denied. Enable camera permission for CaliLock in System Settings."
        case .noCameraAvailable:
            "No compatible webcam or Continuity Camera was detected."
        case .captureSessionConfigurationFailed(let reason):
            "Camera capture session could not be configured: \(reason)"
        }
    }
}

// MARK: - Settings Store

/// Thread-safe JSON-backed persistence store for `CaliLockPersistedState`
/// supporting either an atomic JSON file URL or a `UserDefaults` suite.
public final class CaliLockSettingsStore: @unchecked Sendable {
    private enum Backend {
        case file(URL)
        case userDefaultsSuite(suiteName: String?, key: String)
        case userDefaultsInstance(UserDefaults, key: String)
    }

    private static let phraseAlphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    private let backend: Backend
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    /// Creates a store backed by a JSON file at `fileURL` (ideal for app support storage and tests).
    public init(fileURL: URL) {
        self.backend = .file(fileURL)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .secondsSince1970
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        self.decoder = dec
    }

    /// Creates a store backed by `UserDefaults` (standard or named suite for isolated tests).
    public init(
        userDefaultsSuiteName: String? = nil,
        storageKey: String = "com.saint.calilock.persistedState.v1"
    ) {
        self.backend = .userDefaultsSuite(suiteName: userDefaultsSuiteName, key: storageKey)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        self.decoder = dec
    }

    /// Creates a store backed by an injected `UserDefaults` instance (e.g. unit tests).
    public init(
        userDefaults: UserDefaults,
        storageKey: String = "com.saint.calilock.persistedState.v1"
    ) {
        self.backend = .userDefaultsInstance(userDefaults, key: storageKey)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .secondsSince1970
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .secondsSince1970
        self.decoder = dec
    }

    /// Default JSON file path in `~/Library/Application Support/CaliLock/state.json`.
    public static func defaultApplicationSupportURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("CaliLock", isDirectory: true)
            .appendingPathComponent("state.json", isDirectory: false)
    }

    /// Generates a random, human-typeable 32-character emergency recovery phrase
    /// formatted as `CL-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX`.
    public static func generateRecoveryPhrase() -> String {
        var generator = SystemRandomNumberGenerator()
        func chunk(_ length: Int) -> String {
            String((0..<length).map { _ in
                let idx = Int.random(in: 0..<phraseAlphabet.count, using: &generator)
                return phraseAlphabet[idx]
            })
        }
        return "CL-\(chunk(5))-\(chunk(5))-\(chunk(5))-\(chunk(5))-\(chunk(5))"
    }

    /// Validates a user-entered candidate phrase against an expected 32-character recovery phrase.
    public static func validateRecoveryPhrase(_ candidate: String, against expected: String) -> Bool {
        let normalizedCandidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedExpected = expected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedExpected.count == 32, normalizedCandidate.count == 32 else {
            return false
        }
        return normalizedCandidate == normalizedExpected
    }

    /// Validates `candidate` against the currently persisted profile's 32-character recovery phrase.
    public func validateRecoveryPhrase(_ candidate: String) -> Bool {
        let expected = loadProfile().emergencyRecoveryPhrase
        return Self.validateRecoveryPhrase(candidate, against: expected)
    }

    /// Loads persisted state, returning a clean default state with a valid 32-char recovery phrase if absent.
    public func loadState() -> CaliLockPersistedState {
        lock.lock()
        defer { lock.unlock() }

        guard let data = readRawDataLocked(),
              var state = try? decoder.decode(CaliLockPersistedState.self, from: data)
        else {
            return CaliLockPersistedState()
        }

        if state.profile.emergencyRecoveryPhrase.trimmingCharacters(in: .whitespacesAndNewlines).count != 32 {
            state.profile.emergencyRecoveryPhrase = UserProgressionProfile.defaultEmergencyRecoveryPhrase
        }
        return state
    }

    /// Persists the entire state atomically.
    public func saveState(_ state: CaliLockPersistedState) throws {
        lock.lock()
        defer { lock.unlock() }

        var sanitized = state
        if sanitized.profile.emergencyRecoveryPhrase.trimmingCharacters(in: .whitespacesAndNewlines).count != 32 {
            sanitized.profile.emergencyRecoveryPhrase = Self.generateRecoveryPhrase()
        }
        let data = try encoder.encode(sanitized)
        try writeRawDataLocked(data)
    }

    public func loadProfile() -> UserProgressionProfile {
        loadState().profile
    }

    public func loadPreferences() -> CaliLockAppPreferences {
        loadState().preferences
    }

    public func savePreferences(_ preferences: CaliLockAppPreferences) throws {
        var state = loadState()
        state.preferences = preferences
        try saveState(state)
    }

    /// Removes persisted state from the underlying file or `UserDefaults` key.
    public func reset() throws {
        lock.lock()
        defer { lock.unlock() }

        switch backend {
        case .file(let url):
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        case .userDefaultsSuite(let suiteName, let key):
            let defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
            defaults.removeObject(forKey: key)
        case .userDefaultsInstance(let defaults, let key):
            defaults.removeObject(forKey: key)
        }
    }

    private func readRawDataLocked() -> Data? {
        switch backend {
        case .file(let url):
            return try? Data(contentsOf: url)
        case .userDefaultsSuite(let suiteName, let key):
            let defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
            return defaults.data(forKey: key)
        case .userDefaultsInstance(let defaults, let key):
            return defaults.data(forKey: key)
        }
    }

    private func writeRawDataLocked(_ data: Data) throws {
        switch backend {
        case .file(let url):
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: [.atomic])
        case .userDefaultsSuite(let suiteName, let key):
            let defaults = suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
            defaults.set(data, forKey: key)
        case .userDefaultsInstance(let defaults, let key):
            defaults.set(data, forKey: key)
        }
    }
}

// MARK: - Service Protocols

/// Manages full-display `.screenSaver` kiosk overlay windows across every `NSScreen`,
/// `NSApplication.PresentationOptions`, and the 15-second emergency escape valve.
@MainActor
public protocol KioskLockControlling: AnyObject {
    var isLocked: Bool { get }
    var escapeProgress: EmergencyEscapeProgress { get }
    var onEscapeProgressChanged: (@MainActor @Sendable (EmergencyEscapeProgress) -> Void)? { get set }
    var onEmergencyEscapeTriggered: (@MainActor @Sendable (String) -> Void)? { get set }

    /// Raises borderless `.screenSaver` overlay windows across every connected `NSScreen`.
    /// `contentBuilder` receives `(screen, isPrimaryScreen)` and returns the hosted SwiftUI view.
    func lock(contentBuilder: @escaping @MainActor (NSScreen, Bool) -> AnyView)

    /// Tears down all overlay windows and restores default `NSApplication.PresentationOptions`.
    func unlock()

    /// Re-applies kiosk `PresentationOptions` and `.screenSaver` window ordering.
    func reassertKioskOptions()

    /// Validates a 32-character emergency recovery phrase and unlocks if valid.
    @discardableResult
    func submitRecoveryPhrase(_ candidate: String, expectedPhrase: String) -> Bool

    /// Releases the kiosk; `animated: true` fades the overlay windows out (only the end of the
    /// celebration animates; snooze, override, emergency escape, recovery phrase and termination stay instant).
    func unlock(animated: Bool)

    /// Plain Esc keyDown (none of Ctrl/Opt/Cmd, not a repeat) while locked. Returns `true` when the key was used;
    /// then it is swallowed (so AppKit never beeps), otherwise it passes through.
    var onPlainEscapeKeyDown: (@MainActor @Sendable () -> Bool)? { get set }
}

public extension KioskLockControlling {
    func unlock(animated: Bool) {
        unlock()
    }

    var onPlainEscapeKeyDown: (@MainActor @Sendable () -> Bool)? {
        get { nil }
        set {}
    }
}

/// Detects active macOS microphone/camera calls (CoreAudio) and busy EventKit calendar meetings
/// so locks automatically defer until 2 minutes after calls conclude.
public protocol ActiveCallDetecting: Sendable {
    func requestCalendarAccessIfNeeded() async -> Bool
    func currentStatus(at now: Date) async -> ActiveCallStatus
    /// Calendar permission as it stands now (no prompt); "no access" must never read as "no meetings".
    func calendarAccessState() -> CalendarAccessState
}

public extension ActiveCallDetecting {
    func calendarAccessState() -> CalendarAccessState { .notDetermined }
}

public enum CalendarAccessState: Sendable, Equatable {
    case notDetermined, granted, denied
}

/// Installs, queries, and removes `~/Library/LaunchAgents/com.saint.calilock.plist`.
public protocol LaunchAgentInstalling: Sendable {
    var label: String { get }
    var plistURL: URL { get }
    func status() -> LaunchAgentStatus
    func renderPlistData(executablePath: String) throws -> Data
    func install(executablePath: String, bootstrapWithLaunchctl: Bool) throws -> LaunchAgentStatus
    func uninstall(bootoutWithLaunchctl: Bool) throws -> LaunchAgentStatus
}

public extension LaunchAgentInstalling {
    func install(executablePath: String) throws -> LaunchAgentStatus {
        try install(executablePath: executablePath, bootstrapWithLaunchctl: true)
    }

    func uninstall() throws -> LaunchAgentStatus {
        try uninstall(bootoutWithLaunchctl: true)
    }
}

/// Streams 720p webcam / Continuity Camera frames through Apple Vision (`DetectHumanBodyPoseRequest`)
/// at 12 FPS (stepping down to 8 FPS on thermal throttling) into `PoseAngleEvaluator`.
@MainActor
public protocol VisionPoseStreaming: AnyObject {
    var isRunning: Bool { get }
    var thermalMode: CameraThermalMode { get }
    var activeCameraName: String? { get }
    var captureSession: AVCaptureSession? { get }

    func start(
        spec: VisionPoseSpec,
        preferContinuityCamera: Bool,
        onFrame: @escaping @MainActor @Sendable (VisionOverlayFrame) -> Void
    ) async throws

    func updateExerciseSpec(_ spec: VisionPoseSpec)
    func resetEvaluator()
    func stop()
}

/// Discovers Apple Watch `_calilock._tcp` Bonjour services via `NWBrowser`
/// and streams 1 Hz `WatchTelemetrySample` packets to `HybridFusionEngine`.
public protocol WatchTelemetryReceiving: Sendable {
    static var bonjourServiceType: String { get }

    func start(
        onSample: @escaping @Sendable (WatchTelemetrySample) -> Void,
        onStateChange: @escaping @Sendable (WatchConnectionState) -> Void
    )

    func stop()

    /// Pushes the lock session's state to the connected watch (dropped when no watch is connected).
    func send(cue: WatchSessionCue)

    /// Registers the handler for watch commands (heads-up choice, snooze). Survives `start()`/`stop()`.
    func setCommandHandler(_ handler: (@Sendable (WatchSessionCommand) -> Void)?)

    /// Replaces the TLS-PSK pairing key; a running receiver reconnects with it (or disconnects when `nil`).
    func updatePairingCredential(_ credential: WatchLANPairingCredential?)

    /// Keeps the passive local endpoint open between sessions when paired so the Watch can verify the link
    /// even when the Mac is unlocked (and macOS Firewall Stealth Mode would otherwise drop SYNs silently).
    func startStandby(onStateChange: @escaping @Sendable (WatchConnectionState) -> Void)

    /// Closes passive standby listening (called on app termination).
    func stopStandby()
}

public extension WatchTelemetryReceiving {
    static var bonjourServiceType: String { "_calilock._tcp" }
    func send(cue: WatchSessionCue) {}
    func setCommandHandler(_ handler: (@Sendable (WatchSessionCommand) -> Void)?) {}
    func updatePairingCredential(_ credential: WatchLANPairingCredential?) {}
    func startStandby(onStateChange: @escaping @Sendable (WatchConnectionState) -> Void) {}
    func stopStandby() {}
}

/// Cloud-first (Gemini 3.8 / OpenRouter) + on-device `AVSpeechSynthesizer` fallback voice coach
/// with debounced form-error cues and 3-2-1 station transition countdowns.
@MainActor
public protocol AudioCoaching: AnyObject {
    var configuration: AudioCoachConfiguration { get set }
    var lastPlaybackStatus: String { get }
    var onPlaybackStatusChanged: (@MainActor @Sendable (String) -> Void)? { get set }

    func announceRepCount(_ count: Int)
    func announceFormFault(_ fault: FormFault, at timestamp: TimeInterval)
    func announceCountdown(secondsRemaining: Int)
    func announceTransition(_ message: String)
    func speakImmediate(_ utterance: String)
    func stopSpeaking()
    func prewarmSessionCues(_ cues: [String])
    func clearAudioCache()
}

public extension AudioCoaching {
    var lastPlaybackStatus: String { "Ready" }
    var onPlaybackStatusChanged: (@MainActor @Sendable (String) -> Void)? {
        get { nil }
        set {}
    }
    func prewarmSessionCues(_ cues: [String]) {}
    func clearAudioCache() {}
}
