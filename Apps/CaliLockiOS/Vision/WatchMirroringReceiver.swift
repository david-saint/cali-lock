import CaliLockCore
import Foundation
#if os(iOS) && canImport(HealthKit)
import HealthKit
#endif

// MARK: - Mirror Payload Decoder

public enum WatchMirrorPayloadError: Error, Equatable, Sendable {
    case emptyPayload
    case invalidJSON
    case nonFiniteField(String)
    case outOfBoundsHeartRate(Double)
}

/// Decodes `WatchTelemetrySample` payloads sent by `CaliLockWatch` over `HKWorkoutSession` mirroring
/// (`WatchTelemetryPacketEncoder.encodeMirrorPayload`).
public enum WatchMirrorPayloadDecoder {
    private static let maxPayloadBytes = 16_384

    public static func decode(_ data: Data) throws -> WatchTelemetrySample {
        guard !data.isEmpty, data.count <= maxPayloadBytes else {
            throw WatchMirrorPayloadError.emptyPayload
        }
        let sample: WatchTelemetrySample
        do {
            sample = try JSONDecoder().decode(WatchTelemetrySample.self, from: data)
        } catch {
            throw WatchMirrorPayloadError.invalidJSON
        }
        try validate(sample)
        return sample
    }

    public static func validate(_ sample: WatchTelemetrySample) throws {
        guard sample.timestamp.isFinite else {
            throw WatchMirrorPayloadError.nonFiniteField("timestamp")
        }
        guard sample.heartRateBPM.isFinite else {
            throw WatchMirrorPayloadError.nonFiniteField("heartRateBPM")
        }
        guard sample.heartRateBPM > 25 && sample.heartRateBPM < 240 else {
            throw WatchMirrorPayloadError.outOfBoundsHeartRate(sample.heartRateBPM)
        }
        if let resting = sample.restingHeartRateBPM, !resting.isFinite {
            throw WatchMirrorPayloadError.nonFiniteField("restingHeartRateBPM")
        }
        guard sample.wristAccelRMS.isFinite, sample.wristAccelRMS >= 0 else {
            throw WatchMirrorPayloadError.nonFiniteField("wristAccelRMS")
        }
        guard sample.activeKcal.isFinite, sample.activeKcal >= 0 else {
            throw WatchMirrorPayloadError.nonFiniteField("activeKcal")
        }
    }
}

// MARK: - Protocol

/// Receives mirrored Apple Watch workout telemetry on iOS via HealthKit Workout Mirroring.
public protocol WatchMirroringReceiving: AnyObject, Sendable {
    var onTelemetrySample: (@Sendable (WatchTelemetrySample) -> Void)? { get set }
    var onMirroringStateChange: (@Sendable (Bool) -> Void)? { get set }

    func start()
    func stop()
    func fetchRestingHeartRateBPM() async -> Double?
}

/// Safe no-op receiver used in demo mode, previews, and macOS SwiftPM tests.
public final class NoOpWatchMirroringReceiver: WatchMirroringReceiving, @unchecked Sendable {
    private let lock = NSLock()
    private var sampleHandler: (@Sendable (WatchTelemetrySample) -> Void)?
    private var stateHandler: (@Sendable (Bool) -> Void)?

    public init() {}

    public var onTelemetrySample: (@Sendable (WatchTelemetrySample) -> Void)? {
        get { lock.withLock { sampleHandler } }
        set { lock.withLock { sampleHandler = newValue } }
    }

    public var onMirroringStateChange: (@Sendable (Bool) -> Void)? {
        get { lock.withLock { stateHandler } }
        set { lock.withLock { stateHandler = newValue } }
    }

    public func start() {}
    public func stop() {}
    public func fetchRestingHeartRateBPM() async -> Double? { nil }
}

// MARK: - Live HealthKit Workout Mirroring Receiver (iOS)

#if os(iOS) && canImport(HealthKit)
/// Attaches to `HKHealthStore.workoutSessionMirroringStartHandler` so when `CaliLockWatch` falls back
/// to HealthKit Workout Mirroring (away from Mac LAN), its 1 Hz `WatchTelemetrySample` JSON payloads
/// stream directly into iOS `HybridFusionEngine`.
public final class HealthKitWatchMirroringReceiver: NSObject, WatchMirroringReceiving, @unchecked Sendable {
    private let lock = NSLock()
    private let healthStore: HKHealthStore?
    private var activeSession: HKWorkoutSession?
    private var sampleHandler: (@Sendable (WatchTelemetrySample) -> Void)?
    private var stateHandler: (@Sendable (Bool) -> Void)?
    private var isStarted = false

    public override init() {
        self.healthStore = HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil
        super.init()
    }

    public var onTelemetrySample: (@Sendable (WatchTelemetrySample) -> Void)? {
        get { lock.withLock { sampleHandler } }
        set { lock.withLock { sampleHandler = newValue } }
    }

    public var onMirroringStateChange: (@Sendable (Bool) -> Void)? {
        get { lock.withLock { stateHandler } }
        set { lock.withLock { stateHandler = newValue } }
    }

    public func start() {
        guard let healthStore else { return }
        let shouldInstall = lock.withLock { () -> Bool in
            guard !isStarted else { return false }
            isStarted = true
            return true
        }
        guard shouldInstall else { return }

        healthStore.workoutSessionMirroringStartHandler = { [weak self] mirroredSession in
            self?.attach(mirroredSession)
        }
    }

    public func stop() {
        let (store, previous) = lock.withLock { () -> (HKHealthStore?, HKWorkoutSession?) in
            isStarted = false
            let old = activeSession
            activeSession = nil
            return (healthStore, old)
        }
        store?.workoutSessionMirroringStartHandler = nil
        previous?.delegate = nil
        onMirroringStateChange?(false)
    }

    public func fetchRestingHeartRateBPM() async -> Double? {
        guard let healthStore,
              let restingType = HKQuantityType.quantityType(forIdentifier: .restingHeartRate) else {
            return nil
        }
        return await withCheckedContinuation { continuation in
            let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
            let query = HKSampleQuery(
                sampleType: restingType,
                predicate: nil,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                guard let sample = samples?.first as? HKQuantitySample else {
                    continuation.resume(returning: nil)
                    return
                }
                let unit = HKUnit.count().unitDivided(by: .minute())
                let bpm = sample.quantity.doubleValue(for: unit)
                continuation.resume(returning: (35...120).contains(bpm) ? bpm : nil)
            }
            healthStore.execute(query)
        }
    }

    /// Processes a batch of mirrored payloads (exposed internally for unit tests).
    internal func ingestMirroredData(_ dataList: [Data]) {
        let handler = onTelemetrySample
        guard let handler else { return }
        for data in dataList {
            if let sample = try? WatchMirrorPayloadDecoder.decode(data) {
                handler(sample)
            }
        }
    }

    private func attach(_ session: HKWorkoutSession) {
        let stateCallback = lock.withLock { () -> (@Sendable (Bool) -> Void)? in
            activeSession?.delegate = nil
            activeSession = session
            session.delegate = self
            return stateHandler
        }
        stateCallback?(true)
    }
}

extension HealthKitWatchMirroringReceiver: HKWorkoutSessionDelegate {
    public func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        switch toState {
        case .ended, .stopped:
            let callback = lock.withLock { () -> (@Sendable (Bool) -> Void)? in
                if activeSession === workoutSession {
                    activeSession = nil
                }
                return stateHandler
            }
            callback?(false)
        case .running, .prepared:
            onMirroringStateChange?(true)
        default:
            break
        }
    }

    public func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        let callback = lock.withLock { () -> (@Sendable (Bool) -> Void)? in
            if activeSession === workoutSession {
                activeSession = nil
            }
            return stateHandler
        }
        callback?(false)
    }

    public func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didReceiveDataFromRemoteWorkoutSession dataList: [Data]
    ) {
        ingestMirroredData(dataList)
    }
}
#endif
