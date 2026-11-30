import CaliLockCore
import Foundation

// MARK: - Telemetry Wire Framing

/// Errors thrown while encoding or validating watch biometric telemetry packets.
public enum WatchTelemetryEncodingError: Error, Sendable, Equatable, LocalizedError {
    case nonFiniteField(String)
    case payloadExceedsMaxLineBytes(actual: Int, limit: Int)

    public var errorDescription: String? {
        switch self {
        case .nonFiniteField(let field):
            return "Watch telemetry field '\(field)' must be finite before transmission."
        case .payloadExceedsMaxLineBytes(let actual, let limit):
            return "Encoded telemetry packet (\(actual) bytes) exceeds line limit (\(limit) bytes)."
        }
    }
}

/// Wire-format encoder for `WatchTelemetrySample` matching `CaliLockMac`'s `WatchPacketLineParser`
/// (`_calilock._tcp` newline-delimited JSON) and HealthKit Workout Mirroring payloads.
public enum WatchTelemetryPacketEncoder {
    /// Bonjour service type discovered by `CaliLockMac`'s `WatchLANReceiver`.
    public static let bonjourServiceType = "_calilock._tcp"

    /// Maximum line length accepted by `CaliLockMac`'s `WatchPacketLineParser`.
    public static let maxLineBytes = 16_384

    /// Validates that all numeric fields in a `WatchTelemetrySample` are finite.
    public static func validate(_ sample: WatchTelemetrySample) throws {
        guard sample.timestamp.isFinite else {
            throw WatchTelemetryEncodingError.nonFiniteField("timestamp")
        }
        guard sample.heartRateBPM.isFinite else {
            throw WatchTelemetryEncodingError.nonFiniteField("heartRateBPM")
        }
        if let resting = sample.restingHeartRateBPM, !resting.isFinite {
            throw WatchTelemetryEncodingError.nonFiniteField("restingHeartRateBPM")
        }
        guard sample.wristAccelRMS.isFinite else {
            throw WatchTelemetryEncodingError.nonFiniteField("wristAccelRMS")
        }
        guard sample.activeKcal.isFinite else {
            throw WatchTelemetryEncodingError.nonFiniteField("activeKcal")
        }
    }

    /// Encodes a `WatchTelemetrySample` as a single compact UTF-8 JSON object terminated by `\n`.
    public static func encodeNDJSONLine(_ sample: WatchTelemetrySample) throws -> Data {
        try validate(sample)
        let encoder = JSONEncoder()
        var payload = try encoder.encode(sample)
        guard payload.count <= maxLineBytes else {
            throw WatchTelemetryEncodingError.payloadExceedsMaxLineBytes(
                actual: payload.count,
                limit: maxLineBytes
            )
        }
        payload.append(0x0A) // '\n'
        return payload
    }

    /// Encodes a `WatchTelemetrySample` as compact UTF-8 JSON for `HKWorkoutSession` mirroring.
    public static func encodeMirrorPayload(_ sample: WatchTelemetrySample) throws -> Data {
        try validate(sample)
        let encoder = JSONEncoder()
        return try encoder.encode(sample)
    }

    /// Decodes a `WatchTelemetrySample` from a single JSON or mirrored payload.
    public static func decodePayload(_ data: Data) throws -> WatchTelemetrySample {
        let decoder = JSONDecoder()
        return try decoder.decode(WatchTelemetrySample.self, from: data)
    }
}

// MARK: - Transport & Workout Lifecycle States

/// Active telemetry transport path from Apple Watch to Mac / companion iPhone.
public enum WatchTransportRoute: Codable, Sendable, Equatable, Hashable {
    case idle
    case advertisingLAN
    case directLAN(peerCount: Int)
    case healthKitMirroringFallback(reason: String)
    case failed(String)

    /// Returns `true` when telemetry is actively being delivered to a receiver.
    public var isDeliveringTelemetry: Bool {
        switch self {
        case .directLAN(let peerCount):
            return peerCount > 0
        case .healthKitMirroringFallback:
            return true
        case .idle, .advertisingLAN, .failed:
            return false
        }
    }

    /// Returns `true` when connected directly to a Mac over Bonjour LAN / AWDL.
    public var isDirectLAN: Bool {
        if case .directLAN(let peerCount) = self, peerCount > 0 {
            return true
        }
        return false
    }

    /// Returns `true` when operating over the HealthKit Workout Mirroring fallback path.
    public var isMirroringFallback: Bool {
        if case .healthKitMirroringFallback = self {
            return true
        }
        return false
    }

    /// Human-readable status string for watchOS UI and diagnostics.
    public var statusLabel: String {
        switch self {
        case .idle:
            return "Standby"
        case .advertisingLAN:
            return "Waiting for Mac…"
        case .directLAN(let peerCount):
            return peerCount <= 1 ? "Mac LAN · Live" : "Mac LAN (\(peerCount)) · Live"
        case .healthKitMirroringFallback:
            return "Watch Mirror · Fallback"
        case .failed(let message):
            return "Link error: \(message)"
        }
    }

    /// Compact pill label suited for narrow Apple Watch displays.
    public var compactLabel: String {
        switch self {
        case .idle:
            return "Off"
        case .advertisingLAN:
            return "Searching"
        case .directLAN:
            return "Mac LAN"
        case .healthKitMirroringFallback:
            return "HK Mirror"
        case .failed:
            return "Error"
        }
    }
}

/// Lifecycle state of the watchOS calisthenics workout session.
public enum WatchWorkoutPhase: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case idle
    case authorizing
    case starting
    case running
    case paused
    case stopping
    case ended
    case failed

    public var isActive: Bool {
        switch self {
        case .authorizing, .starting, .running, .paused:
            return true
        case .idle, .stopping, .ended, .failed:
            return false
        }
    }
}

/// Errors surfaced by watchOS HealthKit workout and sensor infrastructure.
public enum WatchWorkoutError: Error, Sendable, Equatable, LocalizedError {
    case healthKitUnavailable
    case authorizationDenied
    case sessionAlreadyRunning
    case sessionNotRunning
    case sessionStartFailed(String)
    case mirroringUnavailable(String)
    case listenerStartFailed(String)

    public var errorDescription: String? {
        switch self {
        case .healthKitUnavailable:
            return "HealthKit workout sessions are unavailable on this device."
        case .authorizationDenied:
            return "HealthKit permission is required to stream live heart rate during calisthenics."
        case .sessionAlreadyRunning:
            return "A calisthenics workout session is already running."
        case .sessionNotRunning:
            return "No active calisthenics workout session is running."
        case .sessionStartFailed(let reason):
            return "Could not start Apple Watch workout session: \(reason)"
        case .mirroringUnavailable(let reason):
            return "HealthKit Workout Mirroring fallback is unavailable: \(reason)"
        case .listenerStartFailed(let reason):
            return "Could not start local Bonjour listener: \(reason)"
        }
    }
}

/// Contextual wrist-placement nudge displayed on watchOS when wrist flexion threatens optical HR accuracy.
public struct WristPlacementReminder: Codable, Sendable, Equatable, Hashable, Identifiable {
    public enum TriggerReason: String, Codable, Sendable, Equatable, Hashable {
        case highRiskExercise
        case sustainedWristArtifact
    }

    public let id: String
    public let exerciseID: String?
    public let exerciseName: String?
    public let reason: TriggerReason
    public let headline: String
    public let message: String

    public init(
        id: String,
        exerciseID: String?,
        exerciseName: String?,
        reason: TriggerReason,
        headline: String = "Adjust Watch Fit",
        message: String = HeartRateArtifactFilter.wristPlacementGuidance
    ) {
        self.id = id
        self.exerciseID = exerciseID
        self.exerciseName = exerciseName
        self.reason = reason
        self.headline = headline
        self.message = message
    }
}

/// 3-axis acceleration vector expressed in units of gravity (`G`).
public struct AccelerationVector: Codable, Sendable, Equatable, Hashable {
    public let x: Double
    public let y: Double
    public let z: Double
    public let timestamp: TimeInterval

    public init(x: Double, y: Double, z: Double, timestamp: TimeInterval) {
        self.x = x
        self.y = y
        self.z = z
        self.timestamp = timestamp
    }

    /// True when all coordinates and the timestamp are finite numbers.
    public var isFinite: Bool {
        x.isFinite && y.isFinite && z.isFinite && timestamp.isFinite
    }
}

/// Raw physiological update delivered by HealthKit (`HKLiveWorkoutBuilder`) or a test double.
public enum RawWorkoutMetricEvent: Sendable, Equatable {
    case heartRate(bpm: Double, timestamp: TimeInterval)
    case activeEnergy(totalKcal: Double, timestamp: TimeInterval)
    case restingHeartRate(bpm: Double)
    case sessionPhaseChanged(WatchWorkoutPhase)
    case sessionError(String)
}

/// Snapshot published at 1 Hz by `CalisthenicsWorkoutManager` combining filtered HR,
/// wrist motion RMS, cumulative active energy, and optional wrist-placement guidance.
public struct WatchLiveTelemetryUpdate: Sendable, Equatable {
    public let sample: WatchTelemetrySample
    public let rawHeartRateBPM: Double?
    public let lastFilterDisposition: HeartRateSampleDisposition?
    public let activeExercise: ExerciseSpec?
    public let wristPlacementReminder: WristPlacementReminder?

    public init(
        sample: WatchTelemetrySample,
        rawHeartRateBPM: Double? = nil,
        lastFilterDisposition: HeartRateSampleDisposition? = nil,
        activeExercise: ExerciseSpec? = nil,
        wristPlacementReminder: WristPlacementReminder? = nil
    ) {
        self.sample = sample
        self.rawHeartRateBPM = rawHeartRateBPM
        self.lastFilterDisposition = lastFilterDisposition
        self.activeExercise = activeExercise
        self.wristPlacementReminder = wristPlacementReminder
    }
}

// MARK: - Testable Service Protocols

/// Abstraction for HealthKit Workout Mirroring (`HKWorkoutSession.startMirroringToCompanionDevice`
/// and `sendToRemoteWorkoutSession(data:)`) so `MacBonjourStreamer` can automatically fall back
/// when direct LAN / Wi-Fi is unavailable without tight coupling to watchOS-only HealthKit symbols.
public protocol WorkoutMirroringTransport: Sendable {
    /// Initiates mirroring of the active workout session to the companion iPhone.
    func startMirroring() async throws

    /// Transmits a serialized JSON telemetry payload to the mirrored companion session.
    func sendMirroredTelemetry(_ payload: Data) async throws

    /// Stops mirroring cleanup hooks when direct LAN resumes or the session ends.
    func stopMirroring() async
}

/// Abstraction over `HKWorkoutSession` + `HKLiveWorkoutBuilder` + resting HR lookup.
public protocol WorkoutSessionBackend: WorkoutMirroringTransport, Sendable {
    /// Requests HealthKit read/share permissions required for functional strength workouts.
    func requestAuthorization() async throws

    /// Queries the user's most recent resting heart rate baseline (`HKQuantityType.restingHeartRate`), if available.
    func fetchLatestRestingHeartRateBPM() async -> Double?

    /// Starts a `.functionalStrengthTraining` workout session and live builder, forwarding raw metric events.
    func startWorkoutSession(
        onEvent: @escaping @Sendable (RawWorkoutMetricEvent) -> Void
    ) async throws

    /// Pauses the active workout session.
    func pauseWorkoutSession() async

    /// Resumes a paused workout session.
    func resumeWorkoutSession() async

    /// Ends and finishes collecting the active workout session.
    func endWorkoutSession() async throws
}

/// Abstraction over `CMMotionManager` wrist acceleration streaming.
public protocol WristMotionSampling: Sendable {
    /// Starts streaming user acceleration vectors (gravity removed) at `updateIntervalSeconds`.
    func startSampling(
        updateIntervalSeconds: TimeInterval,
        onAcceleration: @escaping @Sendable (AccelerationVector) -> Void
    )

    /// Stops motion sampling and releases accelerometer/device-motion resources.
    func stopSampling()
}

/// Abstraction over `MacBonjourStreamer` for coordinator/view-model injection.
public protocol WatchTelemetryStreaming: Sendable {
    /// Starts advertising `_calilock._tcp` over LAN/AWDL with optional HealthKit mirroring fallback.
    func start(
        mirroringFallback: (any WorkoutMirroringTransport)?,
        onRouteChange: @escaping @Sendable (WatchTransportRoute) -> Void
    )

    /// Publishes a 1 Hz `WatchTelemetrySample` over direct LAN (preferred) or mirroring fallback.
    func publish(_ sample: WatchTelemetrySample)

    /// Clears any cached most-recent sample so paused or stale readings are never replayed to new peers.
    func clearLatestSample()

    /// Updates the TLS-PSK pairing credential used to authenticate direct LAN connections.
    func updatePairingCredential(_ credential: WatchLANPairingCredential?)

    /// Stops advertising, closes connected peers, and tears down fallback state.
    func stop()

    /// Registers the handler for session cues the Mac sends back over the link (`nil` to clear).
    func setLinkHandler(_ onCue: (@Sendable (WatchSessionCue) -> Void)?)

    /// Sends a user action (a circuit choice or a snooze) to the connected Mac.
    func send(_ command: WatchSessionCommand)

    /// Replaces the mirroring fallback on a running link without restarting it.
    func setMirroringFallback(_ fallback: (any WorkoutMirroringTransport)?)
}

public extension WatchTelemetryStreaming {
    func clearLatestSample() {}
    func updatePairingCredential(_ credential: WatchLANPairingCredential?) {}
    func setLinkHandler(_ onCue: (@Sendable (WatchSessionCue) -> Void)?) {}
    func send(_ command: WatchSessionCommand) {}
    func setMirroringFallback(_ fallback: (any WorkoutMirroringTransport)?) {}
}

/// Haptic cues played on Apple Watch (e.g., workout start, wrist-placement nudge, workout end).
public enum WatchHapticEvent: String, Sendable, Equatable {
    case workoutStarted
    case wristPlacementWarning
    case macConnected
    case workoutEnded
    /// The Mac says a reset is coming (the heads-up screen).
    case resetHeadsUp
    /// A work station begins.
    case stationStarted
    /// Rest begins.
    case restStarted
    /// The circuit is verified and the Mac unlocked.
    case resetComplete

    /// The haptic that announces a Mac cue stage, or `nil` for stages that stay silent.
    public init?(stage: WatchSessionCue.Stage) {
        switch stage {
        case .headsUp: self = .resetHeadsUp
        case .work: self = .stationStarted
        case .rest: self = .restStarted
        case .finish: self = .resetComplete
        case .idle: return nil
        }
    }
}

/// Abstraction over `WKInterfaceDevice.current().play(...)` for testable haptics.
public protocol WatchHapticsPlaying: Sendable {
    func play(_ event: WatchHapticEvent)
}

/// No-op haptic player used in unit tests and non-watchOS builds.
public struct NoOpWatchHapticsPlayer: WatchHapticsPlaying {
    public init() {}
    public func play(_ event: WatchHapticEvent) {}
}
