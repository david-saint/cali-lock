import CaliLockCore
@testable import CaliLockWatchKit
import Foundation
import Testing

// MARK: - Deterministic Watch Hardware Doubles

private final class FakeWorkoutSessionBackend: WorkoutSessionBackend, @unchecked Sendable {
    private let lock = NSLock()

    var authorizationError: (any Error)?
    var startSessionError: (any Error)?
    var restingHRToReturn: Double? = 60.0
    var suspendNextAuthorization: Bool = false
    var suspendNextStartSession: Bool = false

    private(set) var authorizationRequestCount: Int = 0
    private(set) var startSessionCount: Int = 0
    private(set) var pauseCount: Int = 0
    private(set) var resumeCount: Int = 0
    private(set) var endSessionCount: Int = 0
    private(set) var mirroringStartCount: Int = 0
    private(set) var mirroredPayloads: [Data] = []
    private var eventCallback: (@Sendable (RawWorkoutMetricEvent) -> Void)?

    private var authContinuation: CheckedContinuation<Void, Never>?
    private var startContinuation: CheckedContinuation<Void, Never>?

    var hasSuspendedAuth: Bool {
        lock.withLock { authContinuation != nil }
    }

    var hasSuspendedStart: Bool {
        lock.withLock { startContinuation != nil }
    }

    func resumeSuspendedAuth() {
        let cont = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            let existing = authContinuation
            authContinuation = nil
            return existing
        }
        cont?.resume()
    }

    func resumeSuspendedStart() {
        let cont = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            let existing = startContinuation
            startContinuation = nil
            return existing
        }
        cont?.resume()
    }

    func requestAuthorization() async throws {
        let shouldSuspend: Bool = lock.withLock {
            authorizationRequestCount += 1
            if suspendNextAuthorization {
                suspendNextAuthorization = false
                return true
            }
            return false
        }
        if shouldSuspend {
            await withCheckedContinuation { continuation in
                lock.withLock { authContinuation = continuation }
            }
        }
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
        let shouldSuspend: Bool = lock.withLock {
            if suspendNextStartSession {
                suspendNextStartSession = false
                return true
            }
            return false
        }
        if shouldSuspend {
            await withCheckedContinuation { continuation in
                lock.withLock { startContinuation = continuation }
            }
        }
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
    private(set) var stopCount: Int = 0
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
            stopCount += 1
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
    private(set) var clearLatestSampleCount: Int = 0
    private(set) var lastUpdatedCredential: WatchLANPairingCredential?
    private(set) var hasMirroringFallback: Bool = false
    private(set) var publishedSamples: [WatchTelemetrySample] = []
    private var routeCallback: (@Sendable (WatchTransportRoute) -> Void)?

    func start(
        mirroringFallback: (any WorkoutMirroringTransport)?,
        onRouteChange: @escaping @Sendable (WatchTransportRoute) -> Void
    ) {
        lock.withLock {
            isStarted = true
            startCount += 1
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

    func clearLatestSample() {
        lock.withLock {
            clearLatestSampleCount += 1
        }
    }

    func updatePairingCredential(_ credential: WatchLANPairingCredential?) {
        lock.withLock {
            lastUpdatedCredential = credential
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

    private(set) var startCount: Int = 0
    private(set) var fallbackSwaps: [Bool] = []
    private(set) var sentCommands: [WatchSessionCommand] = []
    private var cueHandler: (@Sendable (WatchSessionCue) -> Void)?

    func setLinkHandler(_ onCue: (@Sendable (WatchSessionCue) -> Void)?) {
        lock.withLock { cueHandler = onCue }
    }

    func send(_ command: WatchSessionCommand) {
        lock.withLock { sentCommands.append(command) }
    }

    func setMirroringFallback(_ fallback: (any WorkoutMirroringTransport)?) {
        lock.withLock {
            fallbackSwaps.append(fallback != nil)
            hasMirroringFallback = fallback != nil
        }
    }

    var hasCueHandler: Bool {
        lock.withLock { cueHandler != nil }
    }

    func deliverCue(_ cue: WatchSessionCue) {
        let handler = lock.withLock { cueHandler }
        handler?(cue)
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
        let routeDeadline = Date().addingTimeInterval(1.0)
        while Date() < routeDeadline {
            if manager.currentState.transportRoute == .directLAN(peerCount: 1) &&
               haptics.events.contains(.macConnected) {
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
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

    @Test("Flags optical wrist-flexion spikes during high-risk exercise so HybridFusionEngine dampens credit")
    func wristFlexionSpikeDampensFusionAndTriggersReminder() async throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let highRisk = try #require(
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

        try await manager.startSession(exercise: highRisk, autoStartTicker: false)

        #expect(manager.currentState.activeReminder?.reason == .highRiskExercise)
        #expect(haptics.events.contains(.wristPlacementWarning))

        backend.emit(.heartRate(bpm: 92.0, timestamp: 100.0))
        motion.emit(AccelerationVector(x: 0.04, y: 0.01, z: 0.0, timestamp: 100.0))
        _ = manager.currentState
        let baseline = try #require(manager.emitTelemetryTick(at: 100.0))
        #expect(baseline.sample.heartRateBPM == 92.0)
        #expect(baseline.sample.isWristArtifactSuspected == false)

        backend.emit(.heartRate(bpm: 168.0, timestamp: 101.0))
        motion.emit(AccelerationVector(x: 0.04, y: 0.01, z: 0.0, timestamp: 101.0))
        _ = manager.currentState
        let spiked = try #require(manager.emitTelemetryTick(at: 101.0))
        #expect(spiked.sample.heartRateBPM == 92.0)
        #expect(spiked.sample.isWristArtifactSuspected == true)

        var fusion = HybridFusionEngine(exercise: highRisk, targetDurationSeconds: 30.0)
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

    @Test("Hard-stale HR cutoff clears latestSample, notifies Watch UI to '-- BPM', and keeps motion/kcal live")
    @MainActor
    func heartRateDropoutFlagHardStaleClearsStaleUISample() async throws {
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
        let viewModel = WatchSessionViewModel(
            manager: manager,
            exercises: [],
            pairingStore: InMemoryWatchLANPairingStore()
        )

        await viewModel.startWorkout(autoStartTicker: false)
        backend.emit(.heartRate(bpm: 110.0, timestamp: 10.0))
        backend.emit(.activeEnergy(totalKcal: 5.0, timestamp: 10.0))
        motion.emit(AccelerationVector(x: 0.25, y: 0.0, z: 0.0, timestamp: 12.0))
        _ = manager.currentState

        // Fresh at t=12s -> emits clean sample and populates Watch UI BPM.
        let fresh = try #require(manager.emitTelemetryTick(at: 12.0))
        #expect(fresh.sample.isWristArtifactSuspected == false)
        try await Task.sleep(for: .milliseconds(30))
        #expect(viewModel.filteredHeartRateBPM == 110.0)

        // Silent for 9s (t=19s >= 8s dropout threshold) -> still emits, flagged as artifact.
        let dropout = try #require(manager.emitTelemetryTick(at: 19.0))
        #expect(dropout.sample.isWristArtifactSuspected == true)

        // Silent for 16s (t=26s > 15s hard stale cutoff) while motion & kcal keep updating:
        backend.emit(.activeEnergy(totalKcal: 12.0, timestamp: 26.0))
        motion.emit(AccelerationVector(x: 0.42, y: 0.0, z: 0.0, timestamp: 26.0))
        _ = manager.currentState

        #expect(manager.emitTelemetryTick(at: 26.0) == nil)
        #expect(manager.currentState.latestSample == nil)
        #expect(streamer.clearLatestSampleCount >= 1)

        try await Task.sleep(for: .milliseconds(40))
        #expect(viewModel.filteredHeartRateBPM == nil)
        #expect(abs(viewModel.wristAccelRMS - 0.42) < 0.02)
        #expect(abs(viewModel.activeKcal - 12.0) < 0.1)
    }

    @Test("External HealthKit pause->resume restarts 1 Hz timer and external termination tears down sensors")
    func externalHealthKitTransitionsRestartTimerAndCleanUpResources() async throws {
        let backend = FakeWorkoutSessionBackend()
        let motion = FakeWristMotionSampler()
        let streamer = FakeTelemetryStreamer()

        let manager = CalisthenicsWorkoutManager(
            workoutBackend: backend,
            motionSampler: motion,
            streamer: streamer
        )

        try await manager.startSession(autoStartTicker: true)
        #expect(manager.isTelemetryTimerRunning == true)

        // External pause stops timer and clears replay cache.
        backend.emit(.sessionPhaseChanged(.paused))
        _ = manager.currentState
        #expect(manager.currentState.phase == .paused)
        #expect(manager.isTelemetryTimerRunning == false)

        let clearDeadline = Date().addingTimeInterval(1.0)
        while Date() < clearDeadline {
            if streamer.clearLatestSampleCount >= 1 { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(streamer.clearLatestSampleCount >= 1)

        // External HealthKit resume MUST restart the 1 Hz telemetry timer.
        backend.emit(.sessionPhaseChanged(.running))
        _ = manager.currentState
        #expect(manager.currentState.phase == .running)
        #expect(manager.isTelemetryTimerRunning == true)

        // External terminal transition (.ended) must stop motion, streamer, timer, and reset transportRoute.
        streamer.simulateRoute(.directLAN(peerCount: 1))
        _ = manager.currentState
        backend.emit(.sessionPhaseChanged(.ended))
        _ = manager.currentState

        let cleanupDeadline = Date().addingTimeInterval(1.0)
        while Date() < cleanupDeadline {
            if !motion.isSampling && !streamer.isStarted && manager.currentState.transportRoute == .idle {
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(manager.currentState.phase == .ended)
        #expect(manager.currentState.transportRoute == .idle)
        #expect(manager.isTelemetryTimerRunning == false)
        #expect(motion.isSampling == false)
        #expect(streamer.isStarted == false)

        // A stale late `.running` delegate callback after termination MUST be ignored.
        backend.emit(.sessionPhaseChanged(.running))
        _ = manager.currentState
        #expect(manager.currentState.phase == .ended)
        #expect(manager.isTelemetryTimerRunning == false)
    }

    @Test("Concurrent startSession throws sessionAlreadyRunning and mid-start stopSession rolls back cleanly")
    func startSessionTOCTOUAndMidStartCancellationGuard() async throws {
        let backend = FakeWorkoutSessionBackend()
        backend.suspendNextAuthorization = true
        let motion = FakeWristMotionSampler()
        let streamer = FakeTelemetryStreamer()

        let manager = CalisthenicsWorkoutManager(
            workoutBackend: backend,
            motionSampler: motion,
            streamer: streamer
        )

        let firstStart = Task {
            try await manager.startSession(autoStartTicker: false)
        }

        let authWait = Date().addingTimeInterval(1.0)
        while Date() < authWait {
            if backend.hasSuspendedAuth { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(backend.hasSuspendedAuth == true)

        // Concurrent second start while first is authorizing MUST throw sessionAlreadyRunning immediately.
        await #expect(throws: WatchWorkoutError.sessionAlreadyRunning) {
            try await manager.startSession(autoStartTicker: false)
        }

        // Now suspend inside startWorkoutSession() and cancel via stopSession() mid-flight.
        backend.suspendNextStartSession = true
        backend.resumeSuspendedAuth()

        let startWait = Date().addingTimeInterval(1.0)
        while Date() < startWait {
            if backend.hasSuspendedStart { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(backend.hasSuspendedStart == true)

        try await manager.stopSession()
        backend.resumeSuspendedStart()
        try await firstStart.value

        // Cancelled start MUST NOT leave CoreMotion/Bonjour running or flip phase back to `.running`.
        #expect(manager.currentState.phase == .ended)
        #expect(motion.isSampling == false)
        #expect(streamer.isStarted == false)
        #expect(backend.endSessionCount >= 2) // 1 from stopSession + 1 rollback of late-started session
    }

    @Test("Observer callbacks run off-queue so re-entrant manager API calls never deadlock")
    func reentrantManagerObserversDoNotDeadlock() async throws {
        let backend = FakeWorkoutSessionBackend()
        let motion = FakeWristMotionSampler()
        let streamer = FakeTelemetryStreamer()

        let manager = CalisthenicsWorkoutManager(
            workoutBackend: backend,
            motionSampler: motion,
            streamer: streamer
        )

        final class FlagBox: @unchecked Sendable {
            private let lock = NSLock()
            var stateSawTick = false
            var telemetrySawTick = false
            func markState() { lock.withLock { stateSawTick = true } }
            func markTelemetry() { lock.withLock { telemetrySawTick = true } }
            var bothSeen: Bool { lock.withLock { stateSawTick && telemetrySawTick } }
        }
        let flags = FlagBox()

        manager.setObservers(
            onStateChange: { _ in
                // Re-entrant synchronous queue.sync calls MUST NOT deadlock.
                _ = manager.currentState
                flags.markState()
            },
            onTelemetryUpdate: { _ in
                _ = manager.currentState
                manager.dismissWristPlacementReminder()
                flags.markTelemetry()
            }
        )

        try await manager.startSession(autoStartTicker: false)
        backend.emit(.heartRate(bpm: 112.0, timestamp: 10.0))
        _ = manager.currentState
        _ = manager.emitTelemetryTick(at: 10.0)

        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            if flags.bothSeen { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(flags.bothSeen == true)
    }

    @Test("Idle preview exercise selection and reminder dismissal never revert to ended workout's exercise")
    @MainActor
    func idlePreviewExerciseAndReminderNotRevertedByInactiveSnapshots() async throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let lowRiskSquat = try #require(catalog.exercise(withID: "squat_bodyweight_t2"))
        let highRiskPushup = try #require(
            catalog.exercise(withID: "pushup_incline_t2")
                ?? catalog.exercises.first(where: { $0.watchSpec.wristFlexionArtifactRisk == .high })
        )

        let backend = FakeWorkoutSessionBackend()
        let motion = FakeWristMotionSampler()
        let streamer = FakeTelemetryStreamer()
        let pairingStore = InMemoryWatchLANPairingStore()
        let manager = CalisthenicsWorkoutManager(
            workoutBackend: backend,
            motionSampler: motion,
            streamer: streamer
        )

        let viewModel = WatchSessionViewModel(
            manager: manager,
            exercises: catalog.exercises,
            pairingStore: pairingStore
        )

        // Complete a workout on lowRiskSquat so manager.activeExercise retains lowRiskSquat.
        viewModel.selectExercise(lowRiskSquat)
        await viewModel.startWorkout(autoStartTicker: false)
        try await Task.sleep(for: .milliseconds(30))
        await viewModel.endWorkout()
        try await Task.sleep(for: .milliseconds(30))
        #expect(viewModel.phase == .ended)

        // While idle/ended, pick highRiskPushup -> shows preview reminder.
        viewModel.selectExercise(highRiskPushup)
        #expect(viewModel.activeExercise?.id == highRiskPushup.id)
        #expect(viewModel.activeReminder != nil)

        // Dismiss preview reminder -> MUST NOT call manager or revert activeExercise to lowRiskSquat!
        viewModel.dismissReminder()
        try await Task.sleep(for: .milliseconds(40))
        #expect(viewModel.activeReminder == nil)
        #expect(viewModel.activeExercise?.id == highRiskPushup.id)

        // Re-select highRiskPushup and force an idle manager snapshot (e.g. resting HR update).
        viewModel.selectExercise(highRiskPushup)
        #expect(viewModel.activeReminder != nil)
        manager.handleRawWorkoutEvent(.restingHeartRate(bpm: 58.0))
        try await Task.sleep(for: .milliseconds(40))
        #expect(viewModel.activeExercise?.id == highRiskPushup.id)
        #expect(viewModel.activeReminder != nil)
        #expect(viewModel.restingHeartRateBPM == 58.0)

        // Verify pairing passcode save/clear wiring on WatchSessionViewModel.
        #expect(viewModel.isLANPaired == false)
        #expect(viewModel.savePairingPasscode("123") == false) // too short
        #expect(viewModel.pairingErrorMessage != nil)
        #expect(viewModel.savePairingPasscode("cali-9988") == true)
        #expect(viewModel.isLANPaired == true)
        #expect(streamer.lastUpdatedCredential != nil)
        viewModel.clearPairingPasscode()
        #expect(viewModel.isLANPaired == false)
        #expect(streamer.lastUpdatedCredential == nil)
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

        let viewModel = WatchSessionViewModel(
            manager: manager,
            exercises: catalog.exercises,
            pairingStore: InMemoryWatchLANPairingStore()
        )
        viewModel.selectExercise(highRisk)
        #expect(viewModel.activeExercise?.id == highRisk.id)
        #expect(viewModel.activeReminder != nil)

        await viewModel.startWorkout(autoStartTicker: false)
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
        let deniedVM = WatchSessionViewModel(
            manager: deniedManager,
            exercises: [],
            pairingStore: InMemoryWatchLANPairingStore()
        )
        await deniedVM.startWorkout(autoStartTicker: false)
        try await Task.sleep(for: .milliseconds(20))
        #expect(deniedVM.phase == .failed)
        #expect(deniedVM.errorMessage == WatchWorkoutError.authorizationDenied.localizedDescription)
    }
}

// MARK: - Mac Session Link Standby

@Suite("CalisthenicsWorkoutManager Mac link standby")
struct CalisthenicsWorkoutManagerLinkTests {
    private func cue(_ stage: WatchSessionCue.Stage, sentAt: TimeInterval) -> WatchSessionCue {
        WatchSessionCue(stage: stage, sessionTitle: "Reset", secondsRemaining: 20, phaseDurationSeconds: 30, sentAt: sentAt)
    }

    private func settle(_ manager: CalisthenicsWorkoutManager) async throws {
        // Two hops: streamer callback -> manager queue -> callback queue.
        try await Task.sleep(for: .milliseconds(40))
        _ = manager.currentState
    }

    @Test("Standby keeps one listener across a whole workout and swaps only the mirroring fallback")
    func standbySurvivesWorkout() async throws {
        let backend = FakeWorkoutSessionBackend()
        let streamer = FakeTelemetryStreamer()
        let manager = CalisthenicsWorkoutManager(
            workoutBackend: backend,
            motionSampler: FakeWristMotionSampler(),
            streamer: streamer
        )

        manager.startLink()
        manager.startLink()
        #expect(streamer.startCount == 1)
        #expect(streamer.hasMirroringFallback == false)
        #expect(streamer.hasCueHandler)

        try await manager.startSession(autoStartTicker: false)
        #expect(streamer.startCount == 1)
        #expect(streamer.fallbackSwaps == [true])

        try await manager.stopSession()
        #expect(streamer.stopCount == 0)
        #expect(streamer.fallbackSwaps == [true, false])
        #expect(streamer.isStarted)

        streamer.simulateRoute(.directLAN(peerCount: 1))
        try await settle(manager)
        #expect(manager.currentState.transportRoute == .directLAN(peerCount: 1))

        manager.stopLink()
        #expect(streamer.stopCount == 1)
        #expect(streamer.hasCueHandler == false)
        try await settle(manager)
        #expect(manager.currentState.transportRoute == .idle)
    }

    @Test("Without standby a workout owns the streamer exactly as before")
    func unlinkedWorkout() async throws {
        let streamer = FakeTelemetryStreamer()
        let manager = CalisthenicsWorkoutManager(
            workoutBackend: FakeWorkoutSessionBackend(),
            motionSampler: FakeWristMotionSampler(),
            streamer: streamer
        )
        try await manager.startSession(autoStartTicker: false)
        #expect(streamer.startCount == 1)
        #expect(streamer.hasMirroringFallback)
        try await manager.stopSession()
        #expect(streamer.stopCount == 1)
        #expect(streamer.fallbackSwaps.isEmpty)
    }

    @Test("Cues are kept newest-first, announce stage changes with haptics, and are ignored when unlinked")
    func cueHandling() async throws {
        let streamer = FakeTelemetryStreamer()
        let haptics = SpyHapticsPlayer()
        let manager = CalisthenicsWorkoutManager(
            workoutBackend: FakeWorkoutSessionBackend(),
            motionSampler: FakeWristMotionSampler(),
            streamer: streamer,
            haptics: haptics,
            clock: { 500 }
        )

        manager.handleSessionCue(cue(.headsUp, sentAt: 10))
        try await settle(manager)
        #expect(manager.currentState.sessionCue == nil)

        manager.startLink()
        streamer.deliverCue(cue(.headsUp, sentAt: 10))
        streamer.deliverCue(cue(.headsUp, sentAt: 11))
        streamer.deliverCue(cue(.work, sentAt: 12))
        streamer.deliverCue(cue(.rest, sentAt: 9))
        try await settle(manager)

        let state = manager.currentState
        #expect(state.sessionCue?.stage == .work)
        #expect(state.sessionCue?.sentAt == 12)
        #expect(state.sessionCueReceivedAt == 500)
        #expect(state.isLinkStandby)
        #expect(haptics.events == [.resetHeadsUp, .stationStarted])

        manager.send(.choose(.floor, at: 13))
        #expect(streamer.sentCommands == [.choose(.floor, at: 13)])

        manager.clearSessionCue()
        #expect(manager.currentState.sessionCue == nil)
    }

    @Test("Wrist beats count only while running and reset per station")
    func cadence() async throws {
        let manager = CalisthenicsWorkoutManager(
            workoutBackend: FakeWorkoutSessionBackend(),
            motionSampler: FakeWristMotionSampler(),
            streamer: FakeTelemetryStreamer()
        )
        func swing(from start: Double) {
            for i in 0..<100 {
                let t = start + Double(i) / 25
                let g = 0.9 * abs(sin(Double.pi * 1.6 * t))
                manager.ingestWristAcceleration(AccelerationVector(x: g, y: 0, z: 0, timestamp: t))
            }
        }
        swing(from: 0)
        try await settle(manager)
        #expect(manager.currentState.wristCadenceCount == 0)

        try await manager.startSession(autoStartTicker: false)
        swing(from: 10)
        try await settle(manager)
        #expect(manager.currentState.wristCadenceCount >= 5)

        manager.resetWristCadence()
        #expect(manager.currentState.wristCadenceCount == 0)
        try await manager.stopSession()
    }
}
