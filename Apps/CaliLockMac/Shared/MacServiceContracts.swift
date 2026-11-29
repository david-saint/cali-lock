import AppKit
import AVFoundation
import CaliLockCore
import Foundation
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
        postCallCooldownSeconds: TimeInterval = 120.0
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

    public var statusLabel: String {
        switch self {
        case .disconnected:
            "Watch offline"
        case .searching:
            "Searching for Apple Watch…"
        case .connected(let peerName):
            "Connected to \(peerName)"
        case .failed(let message):
            "Watch error: \(message)"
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

/// Voice coaching settings for on-device `AVSpeechSynthesizer` prompts.
public struct AudioCoachConfiguration: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var speechRate: Float
    public var volume: Float
    public var voiceIdentifier: String?
    public var formFaultDebounceSeconds: TimeInterval
    public var announceRepCounts: Bool
    public var announceCountdownTransitions: Bool

    public static let `default` = AudioCoachConfiguration()

    public init(
        isEnabled: Bool = true,
        speechRate: Float = 0.52,
        volume: Float = 0.9,
        voiceIdentifier: String? = nil,
        formFaultDebounceSeconds: TimeInterval = 4.0,
        announceRepCounts: Bool = true,
        announceCountdownTransitions: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.speechRate = speechRate
        self.volume = volume
        self.voiceIdentifier = voiceIdentifier
        self.formFaultDebounceSeconds = max(0.5, formFaultDebounceSeconds)
        self.announceRepCounts = announceRepCounts
        self.announceCountdownTransitions = announceCountdownTransitions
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

    public static let `default` = CaliLockAppPreferences()

    public init(
        launchAtLoginEnabled: Bool = false,
        deferDuringActiveCalls: Bool = true,
        deferDuringCalendarMeetings: Bool = true,
        preferContinuityCamera: Bool = false,
        audioCoach: AudioCoachConfiguration = .default,
        showSkeletonOverlay: Bool = true,
        showLiveCameraPreview: Bool = true
    ) {
        self.launchAtLoginEnabled = launchAtLoginEnabled
        self.deferDuringActiveCalls = deferDuringActiveCalls
        self.deferDuringCalendarMeetings = deferDuringCalendarMeetings
        self.preferContinuityCamera = preferContinuityCamera
        self.audioCoach = audioCoach
        self.showSkeletonOverlay = showSkeletonOverlay
        self.showLiveCameraPreview = showLiveCameraPreview
    }
}

/// Complete persisted macOS app state combining core progression profile and macOS preferences.
public struct CaliLockPersistedState: Codable, Sendable, Equatable {
    public var profile: UserProgressionProfile
    public var preferences: CaliLockAppPreferences
    public var lastSessionEndedAt: Date?
    public var snoozedUntil: Date?

    public init(
        profile: UserProgressionProfile = UserProgressionProfile(),
        preferences: CaliLockAppPreferences = .default,
        lastSessionEndedAt: Date? = nil,
        snoozedUntil: Date? = nil
    ) {
        self.profile = profile
        self.preferences = preferences
        self.lastSessionEndedAt = lastSessionEndedAt
        self.snoozedUntil = snoozedUntil
    }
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

    public func saveProfile(_ profile: UserProgressionProfile) throws {
        var state = loadState()
        state.profile = profile
        try saveState(state)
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
}

/// Detects active macOS microphone/camera calls (CoreAudio) and busy EventKit calendar meetings
/// so locks automatically defer until 2 minutes after calls conclude.
public protocol ActiveCallDetecting: Sendable {
    func requestCalendarAccessIfNeeded() async -> Bool
    func currentStatus(at now: Date) async -> ActiveCallStatus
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
}

public extension WatchTelemetryReceiving {
    static var bonjourServiceType: String { "_calilock._tcp" }
}

/// On-device `AVSpeechSynthesizer` voice coach with debounced form-error cues
/// and 3-2-1 station transition countdowns.
@MainActor
public protocol AudioCoaching: AnyObject {
    var configuration: AudioCoachConfiguration { get set }

    func announceRepCount(_ count: Int)
    func announceFormFault(_ fault: FormFault, at timestamp: TimeInterval)
    func announceCountdown(secondsRemaining: Int)
    func announceTransition(_ message: String)
    func speakImmediate(_ utterance: String)
    func stopSpeaking()
}
