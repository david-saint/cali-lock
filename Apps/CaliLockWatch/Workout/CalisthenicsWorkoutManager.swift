import CaliLockCore
import Foundation
#if os(watchOS)
import CoreMotion
import HealthKit
import WatchKit
#endif

// MARK: - Calisthenics Workout Manager

/// Coordinates the Apple Watch calisthenics verification pipeline:
/// 1. Runs an `HKWorkoutSession` (`.functionalStrengthTraining`) + `HKLiveWorkoutBuilder`
///    via `WorkoutSessionBackend`.
/// 2. Samples gravity-free 3-axis wrist acceleration (`CMMotionManager`) into `WristMotionRMSCalculator`.
/// 3. Cleans optical heart-rate readings through `HeartRateArtifactFilter` (`maxDeltaJump = 35 BPM`,
///    rolling median smoothing, `40...210 BPM` physiological bounds) and triggers wrist-placement
///    reminders on high-risk exercises or sustained wrist-flexion artifacts.
/// 4. Publishes 1 Hz `WatchTelemetrySample` packets to `MacBonjourStreamer` (`_calilock._tcp`),
///    with automatic HealthKit Workout Mirroring fallback when away from Wi-Fi.
public final class CalisthenicsWorkoutManager: @unchecked Sendable {
    public struct Configuration: Sendable, Equatable {
        /// Telemetry publication cadence in seconds (`1.0 s` = 1 Hz).
        public let telemetryIntervalSeconds: TimeInterval
        /// CoreMotion sampling period in seconds (`0.04 s` = 25 Hz).
        public let motionUpdateIntervalSeconds: TimeInterval
        /// Duration without a fresh accepted HR reading before flagging suspected optical dropout.
        public let heartRateDropoutArtifactSeconds: TimeInterval
        /// Duration without any valid HR reading before pausing telemetry emission so Mac degrades cleanly.
        public let heartRateHardStaleSeconds: TimeInterval
        /// Optical HR artifact filter configuration.
        public let heartRateFilter: HeartRateArtifactFilter.Configuration
        /// Rolling wrist RMS window duration in seconds.
        public let motionWindowSeconds: TimeInterval

        public static let `default` = Configuration()

        public init(
            telemetryIntervalSeconds: TimeInterval = 1.0,
            motionUpdateIntervalSeconds: TimeInterval = 0.04,
            heartRateDropoutArtifactSeconds: TimeInterval = 8.0,
            heartRateHardStaleSeconds: TimeInterval = 18.0,
            heartRateFilter: HeartRateArtifactFilter.Configuration = .default,
            motionWindowSeconds: TimeInterval = 1.5
        ) {
            self.telemetryIntervalSeconds = max(0.25, telemetryIntervalSeconds)
            self.motionUpdateIntervalSeconds = max(0.01, motionUpdateIntervalSeconds)
            self.heartRateDropoutArtifactSeconds = max(2.0, heartRateDropoutArtifactSeconds)
            self.heartRateHardStaleSeconds = max(
                self.heartRateDropoutArtifactSeconds + 1.0,
                heartRateHardStaleSeconds
            )
            self.heartRateFilter = heartRateFilter
            self.motionWindowSeconds = max(0.25, motionWindowSeconds)
        }
    }

    /// Snapshot of the manager's live observable state.
    public struct StateSnapshot: Sendable, Equatable {
        public let phase: WatchWorkoutPhase
        public let transportRoute: WatchTransportRoute
        public let activeExercise: ExerciseSpec?
        public let latestSample: WatchTelemetrySample?
        public let rawHeartRateBPM: Double?
        public let restingHeartRateBPM: Double?
        public let currentWristAccelRMS: Double
        public let totalActiveKcal: Double
        public let activeReminder: WristPlacementReminder?
        public let lastErrorMessage: String?

        public static let idle = StateSnapshot(
            phase: .idle,
            transportRoute: .idle,
            activeExercise: nil,
            latestSample: nil,
            rawHeartRateBPM: nil,
            restingHeartRateBPM: nil,
            currentWristAccelRMS: 0.0,
            totalActiveKcal: 0.0,
            activeReminder: nil,
            lastErrorMessage: nil
        )

        public init(
            phase: WatchWorkoutPhase,
            transportRoute: WatchTransportRoute,
            activeExercise: ExerciseSpec?,
            latestSample: WatchTelemetrySample?,
            rawHeartRateBPM: Double?,
            restingHeartRateBPM: Double?,
            currentWristAccelRMS: Double,
            totalActiveKcal: Double,
            activeReminder: WristPlacementReminder?,
            lastErrorMessage: String?
        ) {
            self.phase = phase
            self.transportRoute = transportRoute
            self.activeExercise = activeExercise
            self.latestSample = latestSample
            self.rawHeartRateBPM = rawHeartRateBPM
            self.restingHeartRateBPM = restingHeartRateBPM
            self.currentWristAccelRMS = currentWristAccelRMS
            self.totalActiveKcal = totalActiveKcal
            self.activeReminder = activeReminder
            self.lastErrorMessage = lastErrorMessage
        }
    }

    public let configuration: Configuration

    private let workoutBackend: any WorkoutSessionBackend
    private let motionSampler: any WristMotionSampling
    private let streamer: any WatchTelemetryStreaming
    private let haptics: any WatchHapticsPlaying
    private let clock: @Sendable () -> TimeInterval

    private let queue = DispatchQueue(
        label: "com.saint.calilock.watch.workout.manager",
        qos: .userInitiated
    )

    // State below is accessed exclusively on `queue`.
    private var phase: WatchWorkoutPhase = .idle
    private var transportRoute: WatchTransportRoute = .idle
    private var heartRateFilter: HeartRateArtifactFilter
    private var motionCalculator: WristMotionRMSCalculator
    private var activeExercise: ExerciseSpec?
    private var restingHeartRateBPM: Double?
    private var latestRawHeartRateBPM: Double?
    private var lastValidHeartRateTimestamp: TimeInterval?
    private var lastFilterDisposition: HeartRateSampleDisposition?
    private var totalActiveKcal: Double = 0.0
    private var latestSample: WatchTelemetrySample?
    private var lastErrorMessage: String?
    private var telemetryTimer: DispatchSourceTimer?

    private var onTelemetryUpdate: (@Sendable (WatchLiveTelemetryUpdate) -> Void)?
    private var onStateChange: (@Sendable (StateSnapshot) -> Void)?

    public init(
        configuration: Configuration = .default,
        workoutBackend: any WorkoutSessionBackend,
        motionSampler: any WristMotionSampling,
        streamer: any WatchTelemetryStreaming = MacBonjourStreamer(),
        haptics: any WatchHapticsPlaying = NoOpWatchHapticsPlayer(),
        clock: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 }
    ) {
        self.configuration = configuration
        self.workoutBackend = workoutBackend
        self.motionSampler = motionSampler
        self.streamer = streamer
        self.haptics = haptics
        self.clock = clock
        self.heartRateFilter = HeartRateArtifactFilter(configuration: configuration.heartRateFilter)
        self.motionCalculator = WristMotionRMSCalculator(
            windowDurationSeconds: configuration.motionWindowSeconds
        )
    }

    #if os(watchOS)
    /// Convenience initializer wiring live Apple Watch `HKWorkoutSession`, `CMMotionManager`,
    /// `MacBonjourStreamer`, and `WKInterfaceDevice` haptics.
    public convenience init(
        configuration: Configuration = .default
    ) {
        self.init(
            configuration: configuration,
            workoutBackend: HealthKitWorkoutBackend(),
            motionSampler: CoreMotionWristSampler(),
            streamer: MacBonjourStreamer(),
            haptics: WatchKitHapticsPlayer()
        )
    }
    #endif

    deinit {
        telemetryTimer?.setEventHandler {}
        telemetryTimer?.cancel()
    }

    // MARK: - Observation & Snapshot

    /// Returns a synchronous snapshot of current workout and telemetry state.
    public var currentState: StateSnapshot {
        queue.sync { buildSnapshotLocked() }
    }

    /// Registers callbacks invoked whenever workout state changes or a 1 Hz sample is emitted.
    public func setObservers(
        onStateChange: (@Sendable (StateSnapshot) -> Void)? = nil,
        onTelemetryUpdate: (@Sendable (WatchLiveTelemetryUpdate) -> Void)? = nil
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.onStateChange = onStateChange
            self.onTelemetryUpdate = onTelemetryUpdate
            onStateChange?(self.buildSnapshotLocked())
        }
    }

    // MARK: - Session Lifecycle

    /// Requests HealthKit permission, starts `.functionalStrengthTraining` collection, begins
    /// 25 Hz wrist motion sampling, and advertises `_calilock._tcp` with HealthKit mirroring fallback.
    public func startSession(
        exercise: ExerciseSpec? = nil,
        autoStartTicker: Bool = true
    ) async throws {
        let alreadyActive: Bool = queue.sync { phase.isActive }
        guard !alreadyActive else {
            throw WatchWorkoutError.sessionAlreadyRunning
        }

        queue.sync {
            heartRateFilter.reset()
            motionCalculator.reset()
            latestRawHeartRateBPM = nil
            lastValidHeartRateTimestamp = nil
            lastFilterDisposition = nil
            totalActiveKcal = 0.0
            latestSample = nil
            lastErrorMessage = nil
            activeExercise = exercise
            phase = .authorizing
            if let reminder = heartRateFilter.setActiveExercise(exercise) {
                _ = reminder
            }
            notifyStateLocked()
        }

        do {
            try await workoutBackend.requestAuthorization()
        } catch {
            queue.sync {
                phase = .failed
                lastErrorMessage = error.localizedDescription
                notifyStateLocked()
            }
            throw error
        }

        let restingHR = await workoutBackend.fetchLatestRestingHeartRateBPM()
        queue.sync {
            if let restingHR, restingHR.isFinite, restingHR >= 30.0 && restingHR <= 130.0 {
                restingHeartRateBPM = restingHR
            }
            phase = .starting
            notifyStateLocked()
        }

        do {
            try await workoutBackend.startWorkoutSession { [weak self] event in
                self?.handleRawWorkoutEvent(event)
            }
        } catch {
            queue.sync {
                phase = .failed
                lastErrorMessage = error.localizedDescription
                notifyStateLocked()
            }
            throw error
        }

        motionSampler.startSampling(
            updateIntervalSeconds: configuration.motionUpdateIntervalSeconds
        ) { [weak self] vector in
            self?.ingestWristAcceleration(vector)
        }

        streamer.start(mirroringFallback: workoutBackend) { [weak self] route in
            self?.handleTransportRouteChange(route)
        }

        let shouldPlayWristWarning: Bool = queue.sync {
            phase = .running
            if autoStartTicker {
                startTelemetryTimerLocked()
            }
            notifyStateLocked()
            return heartRateFilter.activeReminder != nil
        }

        haptics.play(.workoutStarted)
        if shouldPlayWristWarning {
            haptics.play(.wristPlacementWarning)
        }
    }

    /// Pauses workout collection and suspends 1 Hz telemetry transmission.
    public func pauseSession() async {
        let canPause: Bool = queue.sync { phase == .running }
        guard canPause else { return }

        await workoutBackend.pauseWorkoutSession()
        queue.sync {
            phase = .paused
            stopTelemetryTimerLocked()
            notifyStateLocked()
        }
    }

    /// Resumes a paused workout session and restarts 1 Hz telemetry transmission.
    public func resumeSession(autoStartTicker: Bool = true) async {
        let canResume: Bool = queue.sync { phase == .paused }
        guard canResume else { return }

        await workoutBackend.resumeWorkoutSession()
        queue.sync {
            phase = .running
            if autoStartTicker {
                startTelemetryTimerLocked()
            }
            notifyStateLocked()
        }
    }

    /// Ends the workout session, stops CoreMotion and Bonjour streaming, and finalizes HealthKit data.
    public func stopSession() async throws {
        let shouldStop: Bool = queue.sync {
            guard phase.isActive else { return false }
            phase = .stopping
            stopTelemetryTimerLocked()
            notifyStateLocked()
            return true
        }
        guard shouldStop else { return }

        motionSampler.stopSampling()
        streamer.stop()

        do {
            try await workoutBackend.endWorkoutSession()
            queue.sync {
                phase = .ended
                transportRoute = .idle
                notifyStateLocked()
            }
            haptics.play(.workoutEnded)
        } catch {
            queue.sync {
                phase = .failed
                lastErrorMessage = error.localizedDescription
                transportRoute = .idle
                notifyStateLocked()
            }
            throw error
        }
    }

    // MARK: - Active Exercise & Wrist Reminder Control

    /// Updates the current calisthenics exercise. Triggers a wrist-placement reminder and subtle
    /// haptic tap if the exercise carries `.high` wrist-flexion optical artifact risk.
    @discardableResult
    public func selectExercise(_ exercise: ExerciseSpec?) -> WristPlacementReminder? {
        let reminder: WristPlacementReminder? = queue.sync {
            activeExercise = exercise
            let triggered = heartRateFilter.setActiveExercise(exercise)
            notifyStateLocked()
            return triggered
        }
        if reminder != nil {
            haptics.play(.wristPlacementWarning)
        }
        return reminder
    }

    /// Dismisses any visible wrist-placement reminder banner.
    public func dismissWristPlacementReminder() {
        queue.sync {
            heartRateFilter.dismissReminder()
            notifyStateLocked()
        }
    }

    // MARK: - Sensor Ingestion & Deterministic Tick API

    /// Feeds a gravity-free wrist user-acceleration sample into the rolling RMS calculator.
    public func ingestWristAcceleration(_ vector: AccelerationVector) {
        queue.async { [weak self] in
            guard let self, self.phase == .running else { return }
            self.motionCalculator.ingestUserAcceleration(vector)
        }
    }

    /// Processes a raw HealthKit workout metric event synchronously on the manager's queue.
    public func handleRawWorkoutEvent(_ event: RawWorkoutMetricEvent) {
        queue.async { [weak self] in
            guard let self else { return }
            self.processRawWorkoutEventLocked(event)
        }
    }

    /// Evaluates and publishes a single 1 Hz telemetry tick at `timestamp`.
    /// Exposed publicly so unit tests can step the pipeline deterministically without timers.
    @discardableResult
    public func emitTelemetryTick(at timestamp: TimeInterval? = nil) -> WatchLiveTelemetryUpdate? {
        let now = timestamp ?? clock()
        var pendingUpdate: (WatchLiveTelemetryUpdate, WatchTelemetrySample)?

        queue.sync {
            guard phase == .running else { return }
            guard let filteredBPM = heartRateFilter.currentFilteredBPM else {
                // Wait for the first valid optical HR lock rather than transmitting 0 BPM.
                return
            }

            let hrAge: TimeInterval
            if let lastValidTS = lastValidHeartRateTimestamp, now >= lastValidTS {
                hrAge = now - lastValidTS
            } else {
                hrAge = 0.0
            }

            // If optical HR has gone completely silent past the hard staleness threshold,
            // pause emission so Mac's HybridFusionEngine transitions cleanly to poseOnly.
            if hrAge > configuration.heartRateHardStaleSeconds {
                return
            }

            let wristRMS = motionCalculator.currentRMS(at: now)
            let isDropoutArtifact = hrAge >= configuration.heartRateDropoutArtifactSeconds
            let isArtifactSuspected = heartRateFilter.isWristArtifactSuspected || isDropoutArtifact

            let sample = WatchTelemetrySample(
                timestamp: now,
                heartRateBPM: filteredBPM,
                restingHeartRateBPM: restingHeartRateBPM,
                wristAccelRMS: wristRMS,
                activeKcal: totalActiveKcal,
                isWristArtifactSuspected: isArtifactSuspected
            )
            latestSample = sample

            let update = WatchLiveTelemetryUpdate(
                sample: sample,
                rawHeartRateBPM: latestRawHeartRateBPM,
                lastFilterDisposition: lastFilterDisposition,
                activeExercise: activeExercise,
                wristPlacementReminder: heartRateFilter.activeReminder
            )
            pendingUpdate = (update, sample)
            notifyStateLocked()
        }

        if let (update, sample) = pendingUpdate {
            streamer.publish(sample)
            onTelemetryUpdate?(update)
            return update
        }
        return nil
    }

    // MARK: - Internal Helpers (`queue`-isolated)

    private func processRawWorkoutEventLocked(_ event: RawWorkoutMetricEvent) {
        switch event {
        case .heartRate(let bpm, let timestamp):
            latestRawHeartRateBPM = bpm
            let result = heartRateFilter.ingest(rawBPM: bpm, at: timestamp)
            lastFilterDisposition = result.disposition
            if result.disposition.isAccepted {
                lastValidHeartRateTimestamp = timestamp
            }
            if result.triggeredReminder != nil {
                haptics.play(.wristPlacementWarning)
            }
            notifyStateLocked()

        case .activeEnergy(let totalKcal, _):
            if totalKcal.isFinite, totalKcal >= 0 {
                totalActiveKcal = max(totalActiveKcal, totalKcal)
                notifyStateLocked()
            }

        case .restingHeartRate(let bpm):
            if bpm.isFinite, bpm >= 30.0 && bpm <= 130.0 {
                restingHeartRateBPM = bpm
                notifyStateLocked()
            }

        case .sessionPhaseChanged(let newPhase):
            if newPhase != phase {
                phase = newPhase
                if newPhase != .running {
                    stopTelemetryTimerLocked()
                }
                notifyStateLocked()
            }

        case .sessionError(let message):
            lastErrorMessage = message
            phase = .failed
            stopTelemetryTimerLocked()
            notifyStateLocked()
        }
    }

    private func handleTransportRouteChange(_ route: WatchTransportRoute) {
        let shouldPlayConnectedHaptic: Bool = queue.sync {
            let wasDirectLAN = transportRoute.isDirectLAN
            transportRoute = route
            notifyStateLocked()
            return !wasDirectLAN && route.isDirectLAN
        }
        if shouldPlayConnectedHaptic {
            haptics.play(.macConnected)
        }
    }

    private func startTelemetryTimerLocked() {
        stopTelemetryTimerLocked()

        let timer = DispatchSource.makeTimerSource(queue: queue)
        let intervalNS = max(250_000_000, Int(configuration.telemetryIntervalSeconds * 1_000_000_000))
        timer.schedule(
            deadline: .now() + .nanoseconds(intervalNS),
            repeating: .nanoseconds(intervalNS),
            leeway: .milliseconds(50)
        )
        timer.setEventHandler { [weak self] in
            self?.emitTickFromTimerLocked()
        }
        telemetryTimer = timer
        timer.resume()
    }

    private func emitTickFromTimerLocked() {
        guard phase == .running else { return }
        let now = clock()
        guard let filteredBPM = heartRateFilter.currentFilteredBPM else { return }

        let hrAge: TimeInterval
        if let lastValidTS = lastValidHeartRateTimestamp, now >= lastValidTS {
            hrAge = now - lastValidTS
        } else {
            hrAge = 0.0
        }
        guard hrAge <= configuration.heartRateHardStaleSeconds else { return }

        let wristRMS = motionCalculator.currentRMS(at: now)
        let isArtifactSuspected =
            heartRateFilter.isWristArtifactSuspected ||
            hrAge >= configuration.heartRateDropoutArtifactSeconds

        let sample = WatchTelemetrySample(
            timestamp: now,
            heartRateBPM: filteredBPM,
            restingHeartRateBPM: restingHeartRateBPM,
            wristAccelRMS: wristRMS,
            activeKcal: totalActiveKcal,
            isWristArtifactSuspected: isArtifactSuspected
        )
        latestSample = sample

        let update = WatchLiveTelemetryUpdate(
            sample: sample,
            rawHeartRateBPM: latestRawHeartRateBPM,
            lastFilterDisposition: lastFilterDisposition,
            activeExercise: activeExercise,
            wristPlacementReminder: heartRateFilter.activeReminder
        )
        notifyStateLocked()

        let telemetryCallback = onTelemetryUpdate
        streamer.publish(sample)
        telemetryCallback?(update)
    }

    private func stopTelemetryTimerLocked() {
        telemetryTimer?.setEventHandler {}
        telemetryTimer?.cancel()
        telemetryTimer = nil
    }

    private func buildSnapshotLocked() -> StateSnapshot {
        StateSnapshot(
            phase: phase,
            transportRoute: transportRoute,
            activeExercise: activeExercise,
            latestSample: latestSample,
            rawHeartRateBPM: latestRawHeartRateBPM,
            restingHeartRateBPM: restingHeartRateBPM,
            currentWristAccelRMS: motionCalculator.latestRMS,
            totalActiveKcal: totalActiveKcal,
            activeReminder: heartRateFilter.activeReminder,
            lastErrorMessage: lastErrorMessage
        )
    }

    private func notifyStateLocked() {
        onStateChange?(buildSnapshotLocked())
    }
}

// MARK: - Live watchOS Hardware Backends

#if os(watchOS)

/// Live Apple Watch HealthKit backend running `HKWorkoutSession` (`.functionalStrengthTraining`)
/// and `HKLiveWorkoutBuilder`, with built-in watchOS 10+ Workout Mirroring fallback support.
public final class HealthKitWorkoutBackend: NSObject, WorkoutSessionBackend, @unchecked Sendable {
    private let healthStore: HKHealthStore
    private let lock = NSLock()

    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var onEvent: (@Sendable (RawWorkoutMetricEvent) -> Void)?
    private var isMirroringStarted: Bool = false

    private static let bpmUnit = HKUnit.count().unitDivided(by: .minute())
    private static let kcalUnit = HKUnit.kilocalorie()

    public init(healthStore: HKHealthStore = HKHealthStore()) {
        self.healthStore = healthStore
        super.init()
    }

    public func requestAuthorization() async throws {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw WatchWorkoutError.healthKitUnavailable
        }

        let typesToShare: Set<HKSampleType> = [
            HKObjectType.workoutType()
        ]
        let typesToRead: Set<HKObjectType> = [
            HKQuantityType(.heartRate),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.restingHeartRate),
            HKObjectType.workoutType()
        ]

        try await healthStore.requestAuthorization(toShare: typesToShare, read: typesToRead)
    }

    public func fetchLatestRestingHeartRateBPM() async -> Double? {
        guard HKHealthStore.isHealthDataAvailable() else { return nil }
        let restingType = HKQuantityType(.restingHeartRate)
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)

        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: restingType,
                predicate: nil,
                limit: 1,
                sortDescriptors: [sort]
            ) { _, samples, _ in
                guard let quantitySample = samples?.first as? HKQuantitySample else {
                    continuation.resume(returning: nil)
                    return
                }
                let bpm = quantitySample.quantity.doubleValue(for: Self.bpmUnit)
                continuation.resume(returning: bpm.isFinite ? bpm : nil)
            }
            healthStore.execute(query)
        }
    }

    public func startWorkoutSession(
        onEvent: @escaping @Sendable (RawWorkoutMetricEvent) -> Void
    ) async throws {
        guard HKHealthStore.isHealthDataAvailable() else {
            throw WatchWorkoutError.healthKitUnavailable
        }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .functionalStrengthTraining
        configuration.locationType = .indoor

        let workoutSession: HKWorkoutSession
        do {
            workoutSession = try HKWorkoutSession(healthStore: healthStore, configuration: configuration)
        } catch {
            throw WatchWorkoutError.sessionStartFailed(error.localizedDescription)
        }

        let liveBuilder = workoutSession.associatedWorkoutBuilder()
        liveBuilder.dataSource = HKLiveWorkoutDataSource(
            healthStore: healthStore,
            workoutConfiguration: configuration
        )

        workoutSession.delegate = self
        liveBuilder.delegate = self

        lock.withLock {
            self.session = workoutSession
            self.builder = liveBuilder
            self.onEvent = onEvent
            self.isMirroringStarted = false
        }

        let startDate = Date()
        workoutSession.startActivity(with: startDate)
        try await liveBuilder.beginCollection(at: startDate)
    }

    public func pauseWorkoutSession() async {
        let activeSession = lock.withLock { session }
        activeSession?.pause()
    }

    public func resumeWorkoutSession() async {
        let activeSession = lock.withLock { session }
        activeSession?.resume()
    }

    public func endWorkoutSession() async throws {
        let (activeSession, activeBuilder) = lock.withLock { () -> (HKWorkoutSession?, HKLiveWorkoutBuilder?) in
            let pair = (session, builder)
            session = nil
            builder = nil
            isMirroringStarted = false
            return pair
        }

        let endDate = Date()
        activeSession?.end()

        if let activeBuilder {
            try await activeBuilder.endCollection(at: endDate)
            _ = try await activeBuilder.finishWorkout()
        }

        lock.withLock {
            onEvent = nil
        }
    }

    // MARK: - WorkoutMirroringTransport

    public func startMirroring() async throws {
        let (activeSession, alreadyStarted) = lock.withLock { (session, isMirroringStarted) }
        guard let activeSession else {
            throw WatchWorkoutError.mirroringUnavailable("Workout session is not active.")
        }
        guard !alreadyStarted else { return }

        do {
            try await activeSession.startMirroringToCompanionDevice()
            lock.withLock {
                isMirroringStarted = true
            }
        } catch {
            throw WatchWorkoutError.mirroringUnavailable(error.localizedDescription)
        }
    }

    public func sendMirroredTelemetry(_ payload: Data) async throws {
        let activeSession = lock.withLock { session }
        guard let activeSession else {
            throw WatchWorkoutError.mirroringUnavailable("Workout session is not active.")
        }
        try await activeSession.sendToRemoteWorkoutSession(data: payload)
    }

    public func stopMirroring() async {
        // HealthKit keeps the mirrored workout session paired for the workout lifetime;
        // when direct LAN resumes, MacBonjourStreamer simply stops dispatching mirrored payloads.
    }
}

extension HealthKitWorkoutBackend: HKWorkoutSessionDelegate {
    public func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        let callback = lock.withLock { onEvent }
        let mappedPhase: WatchWorkoutPhase
        switch toState {
        case .notStarted: mappedPhase = .idle
        case .prepared: mappedPhase = .starting
        case .running: mappedPhase = .running
        case .paused: mappedPhase = .paused
        case .stopped: mappedPhase = .stopping
        case .ended: mappedPhase = .ended
        @unknown default: return
        }
        callback?(.sessionPhaseChanged(mappedPhase))
    }

    public func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        let callback = lock.withLock { onEvent }
        callback?(.sessionError(error.localizedDescription))
    }
}

extension HealthKitWorkoutBackend: HKLiveWorkoutBuilderDelegate {
    public func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder,
        didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        let callback = lock.withLock { onEvent }
        guard let callback else { return }

        let hrType = HKQuantityType(.heartRate)
        if collectedTypes.contains(hrType),
           let stats = workoutBuilder.statistics(for: hrType),
           let quantity = stats.mostRecentQuantity() {
            let bpm = quantity.doubleValue(for: Self.bpmUnit)
            let timestamp = stats.mostRecentQuantityDateInterval()?.end.timeIntervalSince1970
                ?? Date().timeIntervalSince1970
            callback(.heartRate(bpm: bpm, timestamp: timestamp))
        }

        let energyType = HKQuantityType(.activeEnergyBurned)
        if collectedTypes.contains(energyType),
           let stats = workoutBuilder.statistics(for: energyType),
           let sum = stats.sumQuantity() {
            let kcal = sum.doubleValue(for: Self.kcalUnit)
            let timestamp = stats.mostRecentQuantityDateInterval()?.end.timeIntervalSince1970
                ?? Date().timeIntervalSince1970
            callback(.activeEnergy(totalKcal: kcal, timestamp: timestamp))
        }
    }

    public func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}

/// Live Apple Watch `CMMotionManager` wrist-motion sampler.
/// Prefers sensor-fused `CMDeviceMotion.userAcceleration` (gravity removed) and falls back to
/// raw accelerometer data with a high-pass gravity estimator if device motion is unavailable.
public final class CoreMotionWristSampler: WristMotionSampling, @unchecked Sendable {
    private let motionManager = CMMotionManager()
    private let operationQueue: OperationQueue
    private let lock = NSLock()
    private var gravityFallback = WristMotionRMSCalculator()

    public init() {
        let queue = OperationQueue()
        queue.name = "com.saint.calilock.watch.motion"
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        self.operationQueue = queue
    }

    public func startSampling(
        updateIntervalSeconds: TimeInterval,
        onAcceleration: @escaping @Sendable (AccelerationVector) -> Void
    ) {
        stopSampling()
        let clampedInterval = max(0.01, updateIntervalSeconds)

        if motionManager.isDeviceMotionAvailable {
            motionManager.deviceMotionUpdateInterval = clampedInterval
            motionManager.startDeviceMotionUpdates(to: operationQueue) { motion, _ in
                guard let motion else { return }
                let accel = motion.userAcceleration
                onAcceleration(
                    AccelerationVector(
                        x: accel.x,
                        y: accel.y,
                        z: accel.z,
                        timestamp: Date().timeIntervalSince1970
                    )
                )
            }
        } else if motionManager.isAccelerometerAvailable {
            lock.withLock { gravityFallback.reset() }
            motionManager.accelerometerUpdateInterval = clampedInterval
            motionManager.startAccelerometerUpdates(to: operationQueue) { [weak self] data, _ in
                guard let self, let data else { return }
                let now = Date().timeIntervalSince1970
                let raw = AccelerationVector(
                    x: data.acceleration.x,
                    y: data.acceleration.y,
                    z: data.acceleration.z,
                    timestamp: now
                )
                let userVector = self.lock.withLock { self.gravityFallback.isolateUserAcceleration(from: raw) }
                onAcceleration(userVector)
            }
        }
    }

    public func stopSampling() {
        motionManager.stopDeviceMotionUpdates()
        motionManager.stopAccelerometerUpdates()
    }
}

/// Live Apple Watch haptics adapter backed by `WKInterfaceDevice.current()`.
public struct WatchKitHapticsPlayer: WatchHapticsPlaying {
    public init() {}

    public func play(_ event: WatchHapticEvent) {
        let hapticType: WKHapticType
        switch event {
        case .workoutStarted:
            hapticType = .start
        case .wristPlacementWarning:
            hapticType = .notification
        case .macConnected:
            hapticType = .click
        case .workoutEnded:
            hapticType = .stop
        }
        DispatchQueue.main.async {
            WKInterfaceDevice.current().play(hapticType)
        }
    }
}

#endif
