import CaliLockCore
import CaliLockWatchKit
import Foundation
import Testing

// MARK: - Deterministic Watch Hardware Doubles

private final class FakeWorkoutSessionBackend: WorkoutSessionBackend, @unchecked Sendable {
    private let lock = NSLock()

    var authorizationError: (any Error)?
    var startSessionError: (any Error)?
    var restingHRToReturn: Double? = 60.0

    private(set) var authorizationRequestCount: Int = 0
    private(set) var startSessionCount: Int = 0
    private(set) var pauseCount: Int = 0
    private(set) var resumeCount: Int = 0
    private(set) var endSessionCount: Int = 0
    private(set) var mirroringStartCount: Int = 0
    private(set) var mirroredPayloads: [Data] = []
    private var eventCallback: (@Sendable (RawWorkoutMetricEvent) -> Void)?

    func requestAuthorization() async throws {
        lock.withLock { authorizationRequestCount += 1 }
        if let error = authorizationError {
            throw error
        }
    }

    func fetchLatestRestingHeartRateBPM() async -> Double? {
        restingHRToReturn
    }

    func startWorkoutSession(
        onEvent: @escaping @Sendable (RawWorkoutMetricEvent) -> Void
    ) async throws {
        if let error = startSessionError {
            throw error
        }
        lock.withLock {
            startSessionCount += 1
            eventCallback = onEvent
        }
    }

    func pauseWorkoutSession() async {
        lock.withLock { pauseCount += 1 }
    }

    func resumeWorkoutSession() async {
        lock.withLock { resumeCount += 1 }
    }

    func endWorkoutSession() async throws {
        lock.withLock {
            endSessionCount += 1
            eventCallback = nil
        }
    }

    func startMirroring() async throws {
        lock.withLock { mirroringStartCount += 1 }
    }

    func sendMirroredTelemetry(_ payload: Data) async throws {
        lock.withLock { mirroredPayloads.append(payload) }
    }

    func stopMirroring() async {}

    func emit(_ event: RawWorkoutMetricEvent) {
        let cb = lock.withLock { eventCallback }
        cb?(event)
    }
}

private final class FakeWristMotionSampler: WristMotionSampling, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var isSampling: Bool = false
    private(set) var requestedInterval: TimeInterval?
    private var callback: (@Sendable (AccelerationVector) -> Void)?

    func startSampling(
        updateIntervalSeconds: TimeInterval,
        onAcceleration: @escaping @Sendable (AccelerationVector) -> Void
    ) {
        lock.withLock {
            isSampling = true
            requestedInterval = updateIntervalSeconds
            callback = onAcceleration
        }
    }

    func stopSampling() {
        lock.withLock {
            isSampling = false
            callback = nil
        }
    }

    func emit(_ vector: AccelerationVector) {
        let cb = lock.withLock { callback }
        cb?(vector)
    }
}

private final class FakeTelemetryStreamer: WatchTelemetryStreaming, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var isStarted: Bool = false
    private(set) var stopCount: Int = 0
    private(set) var hasMirroringFallback: Bool = false
    private(set) var publishedSamples: [WatchTelemetrySample] = []
    private var routeCallback: (@Sendable (WatchTransportRoute) -> Void)?

    func start(
        mirroringFallback: (any WorkoutMirroringTransport)?,
        onRouteChange: @escaping @Sendable (WatchTransportRoute) -> Void
    ) {
        lock.withLock {
            isStarted = true
            hasMirroringFallback = (mirroringFallback != nil)
            routeCallback = onRouteChange
        }
        onRouteChange(.advertisingLAN)
    }

    func publish(_ sample: WatchTelemetrySample) {
        lock.withLock {
            publishedSamples.append(sample)
        }
    }

    func stop() {
        let cb: (@Sendable (WatchTransportRoute) -> Void)? = lock.withLock {
            isStarted = false
            stopCount += 1
            let existing = routeCallback
            routeCallback = nil
            return existing
        }
        cb?(.idle)
    }

    func simulateRoute(_ route: WatchTransportRoute) {
        let cb = lock.withLock { routeCallback }
        cb?(route)
    }
}

private final class SpyHapticsPlayer: WatchHapticsPlaying, @unchecked Sendable {
    private let lock = NSLock()
    private var played: [WatchHapticEvent] = []

    func play(_ event: WatchHapticEvent) {
        lock.withLock { played.append(event) }
    }

    var events: [WatchHapticEvent] {
        lock.withLock { played }
    }
}

// MARK: - CalisthenicsWorkoutManager & HybridFusionEngine End-to-End Tests

@Suite("CalisthenicsWorkoutManager & WatchSessionViewModel Integration Tests")
struct CalisthenicsWorkoutManagerTests {

    @Test("Streams clean filtered 1 Hz biometrics that integrate end-to-end with HybridFusionEngine")
    func workoutManagerStreamsCleanSamplesToHybridFusion() async throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let squat = try #require(catalog.exercise(withID: "squat_bodyweight_t2"))

        let backend = FakeWorkoutSessionBackend()
        backend.restingHRToReturn = 60.0
        let motion = FakeWristMotionSampler()
        let streamer = FakeTelemetryStreamer()
        let haptics = SpyHapticsPlayer()

        let manager = CalisthenicsWorkoutManager(
            workoutBackend: backend,
            motionSampler: motion,
            streamer: streamer,
            haptics: haptics
        )

        try await manager.startSession(exercise: squat, autoStartTicker: false)

        #expect(backend.authorizationRequestCount == 1)
        #expect(backend.startSessionCount == 1)
        #expect(motion.isSampling == true)
        #expect(streamer.isStarted == true)
        #expect(streamer.hasMirroringFallback == true)
        #expect(haptics.events.contains(.workoutStarted))

        // Before first optical HR reading arrives, tick emits nil (never sends 0 BPM).
        #expect(manager.emitTelemetryTick(at: 1000.0) == nil)
        #expect(streamer.publishedSamples.isEmpty)

        // Simulate Mac connecting over direct LAN.
        streamer.simulateRoute(.directLAN(peerCount: 1))
        #expect(manager.currentState.transportRoute == .directLAN(peerCount: 1))
        #expect(haptics.events.contains(.macConnected))

        // Run 16 seconds of valid squat biometrics (Watch-only mode in HybridFusionEngine).
        var fusion = HybridFusionEngine(
            exercise: squat,
            targetDurationSeconds: 15.0,
            defaultRestingHeartRateBPM: 60.0
        )

        var lastFusionSnap: FusionSnapshot?
        for sec in 0...15 {
            let t = 1000.0 + Double(sec)
            let targetHR = 60.0 + squat.watchSpec.targetHRDeltaOverRestingBPM + 4.0
            backend.emit(.heartRate(bpm: targetHR, timestamp: t))
            backend.emit(.activeEnergy(totalKcal: Double(sec) * 0.6, timestamp: t))
            motion.emit(AccelerationVector(x: 0.30, y: 0.15, z: 0.05, timestamp: t))

            // Drain async queue ingestion via synchronous state read, then step 1 Hz tick.
            _ = manager.currentState
            let update = try #require(manager.emitTelemetryTick(at: t))
            #expect(update.sample.restingHeartRateBPM == 60.0)
            #expect(update.sample.isWristArtifactSuspected == false)
            #expect(update.sample.wristAccelRMS > squat.watchSpec.effectiveMinWristAccelRMS)

            lastFusionSnap = fusion.ingest(pose: nil, watch: update.sample, at: t)
        }

        #expect(streamer.publishedSamples.count == 16)
        #expect(lastFusionSnap?.sensorMode == .watchOnly)
        #expect(lastFusionSnap?.isStationaryHRSpoofSuspected == false)
        #expect(lastFusionSnap?.isUnlockThresholdMet == true)

        try await manager.stopSession()
        #expect(backend.endSessionCount == 1)
        #expect(motion.isSampling == false)
        #expect(streamer.stopCount == 1)
        #expect(haptics.events.contains(.workoutEnded))
        #expect(manager.currentState.phase == .ended)
    }

    @Test("Flags optical wrist-flexion spikes during high-risk plank so HybridFusionEngine dampens credit")
    func wristFlexionSpikeDampensFusionAndTriggersReminder() async throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let plank = try #require(
            catalog.exercises.first(where: { $0.watchSpec.wristFlexionArtifactRisk == .high })
        )

        let backend = FakeWorkoutSessionBackend()
        backend.restingHRToReturn = 62.0
        let motion = FakeWristMotionSampler()
        let streamer = FakeTelemetryStreamer()
        let haptics = SpyHapticsPlayer()

        let manager = CalisthenicsWorkoutManager(
            workoutBackend: backend,
            motionSampler: motion,
            streamer: streamer,
            haptics: haptics
        )

        try await manager.startSession(exercise: plank, autoStartTicker: false)

        // Starting a high-risk exercise proactively sets the wrist-placement reminder and plays haptic.
        #expect(manager.currentState.activeReminder?.reason == .highRiskExercise)
        #expect(haptics.events.contains(.wristPlacementWarning))

        // Establish steady 92 BPM baseline with minimal isometric wrist motion.
        backend.emit(.heartRate(bpm: 92.0, timestamp: 100.0))
        motion.emit(AccelerationVector(x: 0.04, y: 0.01, z: 0.0, timestamp: 100.0))
        _ = manager.currentState
        let baseline = try #require(manager.emitTelemetryTick(at: 100.0))
        #expect(baseline.sample.heartRateBPM == 92.0)
        #expect(baseline.sample.isWristArtifactSuspected == false)

        // Sudden wrist-flexion optical spike to 168 BPM (+76 BPM jump) must be rejected & flagged.
        backend.emit(.heartRate(bpm: 168.0, timestamp: 101.0))
        motion.emit(AccelerationVector(x: 0.04, y: 0.01, z: 0.0, timestamp: 101.0))
        _ = manager.currentState
        let spiked = try #require(manager.emitTelemetryTick(at: 101.0))
        #expect(spiked.sample.heartRateBPM == 92.0) // Held stable baseline, NOT 168!
        #expect(spiked.sample.isWristArtifactSuspected == true)

        // Feed into HybridFusionEngine (watch-only) and verify conservative dampening (<= 0.50).
        var fusion = HybridFusionEngine(exercise: plank, targetDurationSeconds: 30.0)
        let snap = fusion.ingest(pose: nil, watch: spiked.sample, at: 101.0)
        #expect(snap.biometricEffortScore <= 0.50)
    }

    @Test("Stationary elevated HR without wrist motion is caught as spoof by HybridFusionEngine")
    func stationaryElevatedHRRejectedAsSpoof() async throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let squat = try #require(catalog.exercise(withID: "squat_bodyweight_t2"))

        let backend = FakeWorkoutSessionBackend()
        backend.restingHRToReturn = 60.0
        let motion = FakeWristMotionSampler()
        let streamer = FakeTelemetryStreamer()

        let manager = CalisthenicsWorkoutManager(
            workoutBackend: backend,
            motionSampler: motion,
            streamer: streamer
        )

        try await manager.startSession(exercise: squat, autoStartTicker: false)
        var fusion = HybridFusionEngine(
            exercise: squat,
            targetDurationSeconds: 10.0,
            defaultRestingHeartRateBPM: 60.0
        )

        var lastSnap: FusionSnapshot?
        for sec in 0...10 {
            let t = 500.0 + Double(sec)
            backend.emit(.heartRate(bpm: 118.0, timestamp: t))
            motion.emit(AccelerationVector(x: 0.0, y: 0.0, z: 0.0, timestamp: t))
            _ = manager.currentState
            let update = try #require(manager.emitTelemetryTick(at: t))
            #expect(update.sample.wristAccelRMS == 0.0)
            lastSnap = fusion.ingest(pose: nil, watch: update.sample, at: t)
        }

        #expect(lastSnap?.sensorMode == .watchOnly)
        #expect(lastSnap?.isStationaryHRSpoofSuspected == true)
        #expect(lastSnap?.isUnlockThresholdMet == false)
    }

    @Test("Prolonged HR dropout flags artifact then halts emission so Mac degrades gracefully to poseOnly")
    func heartRateDropoutFlagAndHardStaleCutoff() async throws {
        let backend = FakeWorkoutSessionBackend()
        let motion = FakeWristMotionSampler()
        let streamer = FakeTelemetryStreamer()

        let manager = CalisthenicsWorkoutManager(
            configuration: .init(
                heartRateDropoutArtifactSeconds: 8.0,
                heartRateHardStaleSeconds: 15.0
            ),
            workoutBackend: backend,
            motionSampler: motion,
            streamer: streamer
        )

        try await manager.startSession(autoStartTicker: false)
        backend.emit(.heartRate(bpm: 110.0, timestamp: 10.0))
        _ = manager.currentState

        // Fresh at t=12s -> no artifact.
        let fresh = try #require(manager.emitTelemetryTick(at: 12.0))
        #expect(fresh.sample.isWristArtifactSuspected == false)

        // Silent for 9s (t=19s >= 8s dropout threshold) -> still emits, flagged as artifact.
        let dropout = try #require(manager.emitTelemetryTick(at: 19.0))
        #expect(dropout.sample.isWristArtifactSuspected == true)

        // Silent for 16s (t=26s > 15s hard stale cutoff) -> emission halts cleanly.
        #expect(manager.emitTelemetryTick(at: 26.0) == nil)
    }

    @Test("WatchSessionViewModel coordinates start, pause, resume, reminder dismissal, and auth failures")
    @MainActor
    func viewModelLifecycleAndErrorHandling() async throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let highRisk = try #require(
            catalog.exercises.first(where: { $0.watchSpec.wristFlexionArtifactRisk == .high })
        )

        let backend = FakeWorkoutSessionBackend()
        let motion = FakeWristMotionSampler()
        let streamer = FakeTelemetryStreamer()
        let manager = CalisthenicsWorkoutManager(
            workoutBackend: backend,
            motionSampler: motion,
            streamer: streamer
        )

        let viewModel = WatchSessionViewModel(manager: manager, exercises: catalog.exercises)
        viewModel.selectExercise(highRisk)
        #expect(viewModel.activeExercise?.id == highRisk.id)
        #expect(viewModel.activeReminder != nil)

        await viewModel.startWorkout(autoStartTicker: false)
        // Allow MainActor state-sync task to flush.
        try await Task.sleep(for: .milliseconds(30))
        #expect(viewModel.phase == .running)
        #expect(viewModel.isWorkoutRunning == true)

        viewModel.dismissReminder()
        try await Task.sleep(for: .milliseconds(20))
        #expect(viewModel.activeReminder == nil)

        await viewModel.togglePause(autoStartTicker: false)
        try await Task.sleep(for: .milliseconds(20))
        #expect(viewModel.phase == .paused)

        await viewModel.togglePause(autoStartTicker: false)
        try await Task.sleep(for: .milliseconds(20))
        #expect(viewModel.phase == .running)

        await viewModel.endWorkout()
        try await Task.sleep(for: .milliseconds(20))
        #expect(viewModel.phase == .ended)
        #expect(viewModel.isWorkoutRunning == false)

        // Authorization failure surfaces human-readable error message cleanly.
        let deniedBackend = FakeWorkoutSessionBackend()
        deniedBackend.authorizationError = WatchWorkoutError.authorizationDenied
        let deniedManager = CalisthenicsWorkoutManager(
            workoutBackend: deniedBackend,
            motionSampler: FakeWristMotionSampler(),
            streamer: FakeTelemetryStreamer()
        )
        let deniedVM = WatchSessionViewModel(manager: deniedManager, exercises: [])
        await deniedVM.startWorkout(autoStartTicker: false)
        try await Task.sleep(for: .milliseconds(20))
        #expect(deniedVM.phase == .failed)
        #expect(deniedVM.errorMessage == WatchWorkoutError.authorizationDenied.localizedDescription)
    }
}
