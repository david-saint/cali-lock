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
///    with automatic HealthKit Workout Mirroring fallback when away from Wi-Fi or unpaired.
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
        /// `true` while the app keeps the Mac link up between workouts (foreground standby).
        public let isLinkStandby: Bool
        /// Latest session cue from the Mac, and when it arrived (manager clock). The UI decides freshness.
        public let sessionCue: WatchSessionCue?
        public let sessionCueReceivedAt: TimeInterval?
        /// Wrist beats counted this session (watch-only circuits).
        public let wristCadenceCount: Int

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
            lastErrorMessage: String?,
            isLinkStandby: Bool = false,
            sessionCue: WatchSessionCue? = nil,
            sessionCueReceivedAt: TimeInterval? = nil,
            wristCadenceCount: Int = 0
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
            self.isLinkStandby = isLinkStandby
            self.sessionCue = sessionCue
            self.sessionCueReceivedAt = sessionCueReceivedAt
            self.wristCadenceCount = wristCadenceCount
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
    /// Dedicated serial delivery queue so observers and side-effect calls never execute inside `queue`,
    /// preventing re-entrant `dispatch_sync` deadlocks and cross-queue lock inversion.
    private let callbackQueue = DispatchQueue(
        label: "com.saint.calilock.watch.workout.callbacks",
        qos: .userInitiated
    )

    // All mutable properties below are accessed exclusively on `queue`.
    private var sessionGeneration: UInt64 = 0
    private var phase: WatchWorkoutPhase = .idle
    private var isAutoTickerEnabled: Bool = false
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
    private var cadenceCounter = WristCadenceCounter()
    private var isLinkStandby: Bool = false
    private var isStreamerRunning: Bool = false
    /// Bumped on every streamer start/stop so route callbacks from an earlier run are ignored.
    private var streamerEpoch: UInt64 = 0
    private var sessionCue: WatchSessionCue?
    private var sessionCueReceivedAt: TimeInterval?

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

    /// Returns `true` when the internal 1 Hz telemetry ticker is currently armed.
    internal var isTelemetryTimerRunning: Bool {
        queue.sync { telemetryTimer != nil }
    }

    /// Registers callbacks invoked asynchronously on `callbackQueue` whenever workout state changes
    /// or a 1 Hz telemetry sample is emitted.
    public func setObservers(
        onStateChange: (@Sendable (StateSnapshot) -> Void)? = nil,
        onTelemetryUpdate: (@Sendable (WatchLiveTelemetryUpdate) -> Void)? = nil
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            self.onStateChange = onStateChange
            self.onTelemetryUpdate = onTelemetryUpdate
            if let onStateChange {
                let snapshot = self.buildSnapshotLocked()
                self.callbackQueue.async {
                    onStateChange(snapshot)
                }
            }
        }
    }

    /// Updates the TLS-PSK pairing credential forwarded to the underlying Bonjour streamer.
    public func updatePairingCredential(_ credential: WatchLANPairingCredential?) {
        streamer.updatePairingCredential(credential)
    }

    /// Asks for HealthKit access up front (no-op once decided), so the permission sheet never lands on top of a
    /// timed station when the first workout starts.
    public func requestHealthAuthorization() async throws {
        try await workoutBackend.requestAuthorization()
    }

    // MARK: - Mac Session Link

    /// Keeps the Bonjour listener up while the app is in the foreground so the Mac can send a heads-up
    /// before any workout starts. Safe to call repeatedly; a running workout keeps its own streamer.
    public func startLink() {
        queue.sync {
            guard !isLinkStandby else { return }
            isLinkStandby = true
            streamer.setLinkHandler { [weak self] cue in
                self?.handleSessionCue(cue)
            }
            if !isStreamerRunning {
                startStreamerLocked(mirroringFallback: nil)
            }
            notifyStateLocked()
        }
    }

    /// Leaves standby. The listener stays up only while a workout is active.
    public func stopLink() {
        queue.sync {
            guard isLinkStandby else { return }
            isLinkStandby = false
            streamer.setLinkHandler(nil)
            sessionCue = nil
            sessionCueReceivedAt = nil
            if !phase.isActive {
                stopStreamerLocked()
                transportRoute = .idle
            }
            notifyStateLocked()
        }
    }

    /// Sends a circuit choice or snooze to the Mac. Delivered only over a direct LAN peer.
    public func send(_ command: WatchSessionCommand) {
        streamer.send(command)
    }

    /// Forgets the last cue (for example after the person dismisses the proof screen).
    public func clearSessionCue() {
        queue.sync {
            sessionCue = nil
            sessionCueReceivedAt = nil
            notifyStateLocked()
        }
    }

    /// Restarts the wrist beat count (a new watch-only station).
    public func resetWristCadence() {
        queue.sync {
            cadenceCounter.reset()
            notifyStateLocked()
        }
    }

    /// Applies a cue from the Mac. Exposed for tests; live cues arrive through the streamer's link handler.
    public func handleSessionCue(_ cue: WatchSessionCue) {
        queue.async { [weak self] in
            guard let self, self.isLinkStandby || self.phase.isActive else { return }
            guard (try? cue.validated()) != nil else { return }
            if let current = self.sessionCue, cue.sentAt < current.sentAt { return }
            let previousStage = self.sessionCue?.stage
            self.sessionCue = cue
            self.sessionCueReceivedAt = self.clock()
            self.notifyStateLocked()

            guard previousStage != cue.stage, let event = WatchHapticEvent(stage: cue.stage) else { return }
            let hapticsPlayer = self.haptics
            self.callbackQueue.async {
                hapticsPlayer.play(event)
            }
        }
    }

    // MARK: - Session Lifecycle

    /// Requests HealthKit permission, starts `.functionalStrengthTraining` collection, begins
    /// 25 Hz wrist motion sampling, and advertises `_calilock._tcp` (TLS-PSK) with HealthKit mirroring fallback.
    public func startSession(
        exercise: ExerciseSpec? = nil,
        autoStartTicker: Bool = true
    ) async throws {
        // Atomic TOCTOU-free active check + generation bump + transition to `.authorizing`.
        let activeGeneration: UInt64 = try queue.sync {
            guard !phase.isActive else {
                throw WatchWorkoutError.sessionAlreadyRunning
            }
            sessionGeneration &+= 1
            let nextGen = sessionGeneration

            heartRateFilter.reset()
            motionCalculator.reset()
            latestRawHeartRateBPM = nil
            lastValidHeartRateTimestamp = nil
            lastFilterDisposition = nil
            totalActiveKcal = 0.0
            latestSample = nil
            lastErrorMessage = nil
            cadenceCounter.reset()
            if !isStreamerRunning {
                transportRoute = .idle
            }
            activeExercise = exercise
            isAutoTickerEnabled = autoStartTicker
            phase = .authorizing
            _ = heartRateFilter.setActiveExercise(exercise)
            notifyStateLocked()
            return nextGen
        }

        do {
            try await workoutBackend.requestAuthorization()
        } catch {
            queue.sync {
                guard sessionGeneration == activeGeneration, phase == .authorizing else { return }
                isAutoTickerEnabled = false
                phase = .failed
                lastErrorMessage = error.localizedDescription
                notifyStateLocked()
            }
            throw error
        }

        let stillAuthorizing: Bool = queue.sync {
            sessionGeneration == activeGeneration && phase == .authorizing
        }
        guard stillAuthorizing else { return }

        let restingHR = await workoutBackend.fetchLatestRestingHeartRateBPM()
        let proceedToStarting: Bool = queue.sync {
            guard sessionGeneration == activeGeneration, phase == .authorizing else {
                return false
            }
            if let restingHR, restingHR.isFinite, restingHR >= 30.0 && restingHR <= 130.0 {
                restingHeartRateBPM = restingHR
            }
            phase = .starting
            notifyStateLocked()
            return true
        }
        guard proceedToStarting else { return }

        do {
            try await workoutBackend.startWorkoutSession { [weak self] event in
                self?.handleRawWorkoutEvent(event)
            }
        } catch {
            queue.sync {
                guard sessionGeneration == activeGeneration, phase == .starting else { return }
                isAutoTickerEnabled = false
                phase = .failed
                lastErrorMessage = error.localizedDescription
                notifyStateLocked()
            }
            throw error
        }

        // Verify we were not stopped or superseded while awaiting startWorkoutSession().
        let startTransition: (proceed: Bool, shouldPlayWristWarning: Bool) = queue.sync {
            guard sessionGeneration == activeGeneration,
                  phase == .starting || phase == .running else {
                return (false, false)
            }
            phase = .running
            if isAutoTickerEnabled && telemetryTimer == nil {
                startTelemetryTimerLocked()
            }
            notifyStateLocked()
            return (true, heartRateFilter.activeReminder != nil)
        }

        guard startTransition.proceed else {
            // Session was cancelled/stopped mid-start; cleanly end the backend session we just started.
            try? await workoutBackend.endWorkoutSession()
            return
        }

        motionSampler.startSampling(
            updateIntervalSeconds: configuration.motionUpdateIntervalSeconds
        ) { [weak self] vector in
            self?.ingestWristAcceleration(vector)
        }

        // Guard against a concurrent stopSession() racing between setting `.running` and starting sensors.
        // Attaching the streamer happens in the same critical section so a racing stop can't leak it.
        let stillActive: Bool = queue.sync {
            guard sessionGeneration == activeGeneration && phase.isActive else { return false }
            if isStreamerRunning {
                // Linked standby: keep the Mac connection and only arm the mirroring fallback.
                streamer.setMirroringFallback(workoutBackend)
            } else {
                startStreamerLocked(mirroringFallback: workoutBackend)
            }
            return true
        }
        guard stillActive else {
            motionSampler.stopSampling()
            return
        }

        haptics.play(.workoutStarted)
        if startTransition.shouldPlayWristWarning {
            haptics.play(.wristPlacementWarning)
        }
    }

    /// Pauses workout collection, clears stale telemetry replay cache, and suspends 1 Hz transmission.
    public func pauseSession() async {
        let activeGeneration: UInt64? = queue.sync {
            guard phase == .running else { return nil }
            return sessionGeneration
        }
        guard let activeGeneration else { return }

        await workoutBackend.pauseWorkoutSession()

        let didPause: Bool = queue.sync {
            guard sessionGeneration == activeGeneration, phase == .running else {
                return false
            }
            phase = .paused
            latestSample = nil
            stopTelemetryTimerLocked()
            notifyStateLocked()
            return true
        }

        if didPause {
            streamer.clearLatestSample()
        }
    }

    /// Resumes a paused workout session and restarts 1 Hz telemetry transmission.
    public func resumeSession(autoStartTicker: Bool = true) async {
        let activeGeneration: UInt64? = queue.sync {
            guard phase == .paused else { return nil }
            return sessionGeneration
        }
        guard let activeGeneration else { return }

        await workoutBackend.resumeWorkoutSession()

        queue.sync {
            guard sessionGeneration == activeGeneration, phase == .paused else { return }
            phase = .running
            isAutoTickerEnabled = autoStartTicker
            if isAutoTickerEnabled && telemetryTimer == nil {
                startTelemetryTimerLocked()
            }
            notifyStateLocked()
        }
    }

    /// Ends the workout session, stops CoreMotion and Bonjour streaming, and finalizes HealthKit data.
    public func stopSession() async throws {
        let stopGeneration: UInt64? = queue.sync {
            guard phase.isActive else { return nil }
            sessionGeneration &+= 1
            let gen = sessionGeneration
            isAutoTickerEnabled = false
            phase = .stopping
            latestSample = nil
            stopTelemetryTimerLocked()
            notifyStateLocked()
            return gen
        }
        guard let stopGeneration else { return }

        motionSampler.stopSampling()
        queue.sync { releaseStreamerAfterSessionLocked() }

        do {
            try await workoutBackend.endWorkoutSession()
            let finalized: Bool = queue.sync {
                guard sessionGeneration == stopGeneration else { return false }
                phase = .ended
                if !isStreamerRunning { transportRoute = .idle }
                notifyStateLocked()
                return true
            }
            if finalized {
                haptics.play(.workoutEnded)
            }
        } catch {
            queue.sync {
                guard sessionGeneration == stopGeneration else { return }
                phase = .failed
                lastErrorMessage = error.localizedDescription
                if !isStreamerRunning { transportRoute = .idle }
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
            if self.cadenceCounter.ingest(vector) {
                self.notifyStateLocked()
            }
        }
    }

    /// Enqueues a raw HealthKit workout metric event onto the manager's serial state queue.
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
        var pendingDispatch: (
            update: WatchLiveTelemetryUpdate,
            sample: WatchTelemetrySample,
            callback: (@Sendable (WatchLiveTelemetryUpdate) -> Void)?
        )?
        var shouldClearStreamerCache = false

        queue.sync {
            guard phase == .running else { return }
            let wristRMS = motionCalculator.currentRMS(at: now)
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
            // clear stale latestSample so Watch UI reverts to `-- BPM` while keeping motion/kcal live,
            // and halt emission so Mac's HybridFusionEngine transitions cleanly to poseOnly.
            if hrAge > configuration.heartRateHardStaleSeconds {
                latestSample = nil
                shouldClearStreamerCache = true
                notifyStateLocked()
                return
            }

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
            // Capture callback inside `queue.sync` to prevent unsynchronized closure reads.
            pendingDispatch = (update, sample, onTelemetryUpdate)
            notifyStateLocked()
        }

        if shouldClearStreamerCache {
            streamer.clearLatestSample()
        }

        if let dispatch = pendingDispatch {
            streamer.publish(dispatch.sample)
            dispatch.callback?(dispatch.update)
            return dispatch.update
        }
        return nil
    }

    // MARK: - Internal Helpers (`queue`-isolated)

    private func processRawWorkoutEventLocked(_ event: RawWorkoutMetricEvent) {
        switch event {
        case .heartRate(let bpm, let timestamp):
            guard phase.isActive else { return }
            latestRawHeartRateBPM = bpm
            let result = heartRateFilter.ingest(rawBPM: bpm, at: timestamp)
            lastFilterDisposition = result.disposition
            if result.disposition.isAccepted {
                lastValidHeartRateTimestamp = timestamp
            }
            if result.triggeredReminder != nil {
                let hapticsPlayer = haptics
                callbackQueue.async {
                    hapticsPlayer.play(.wristPlacementWarning)
                }
            }
            notifyStateLocked()

        case .activeEnergy(let totalKcal, _):
            guard phase.isActive else { return }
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
            // Ignore stale delegate transitions when no workout session is active (e.g. failed/stopping/ended).
            guard phase.isActive else { return }
            guard newPhase != phase else { return }

            switch newPhase {
            case .running:
                phase = .running
                if isAutoTickerEnabled && telemetryTimer == nil {
                    startTelemetryTimerLocked()
                }
                notifyStateLocked()

            case .paused:
                phase = .paused
                latestSample = nil
                stopTelemetryTimerLocked()
                notifyStateLocked()
                let activeStreamer = streamer
                callbackQueue.async {
                    activeStreamer.clearLatestSample()
                }

            case .starting, .authorizing:
                phase = newPhase
                notifyStateLocked()

            case .ended, .idle, .stopping, .failed:
                // External HealthKit termination (e.g. another workout app took over):
                // tear down CoreMotion, Bonjour streamer, and timer so resources never leak.
                sessionGeneration &+= 1
                isAutoTickerEnabled = false
                phase = newPhase
                latestSample = nil
                if !isLinkStandby { transportRoute = .idle }
                stopTelemetryTimerLocked()
                notifyStateLocked()
                dispatchExternalResourceCleanupLocked()
            }

        case .sessionError(let message):
            guard phase.isActive else { return }
            sessionGeneration &+= 1
            isAutoTickerEnabled = false
            lastErrorMessage = message
            phase = .failed
            latestSample = nil
            if !isLinkStandby { transportRoute = .idle }
            stopTelemetryTimerLocked()
            notifyStateLocked()
            dispatchExternalResourceCleanupLocked()
        }
    }

    private func dispatchExternalResourceCleanupLocked() {
        let sampler = motionSampler
        callbackQueue.async {
            sampler.stopSampling()
        }
        releaseStreamerAfterSessionLocked()
    }

    // MARK: - Streamer Ownership

    private func startStreamerLocked(mirroringFallback: (any WorkoutMirroringTransport)?) {
        streamerEpoch &+= 1
        let epoch = streamerEpoch
        isStreamerRunning = true
        streamer.start(mirroringFallback: mirroringFallback) { [weak self] route in
            self?.handleTransportRouteChange(route, epoch: epoch)
        }
    }

    private func stopStreamerLocked() {
        guard isStreamerRunning else { return }
        streamerEpoch &+= 1
        isStreamerRunning = false
        streamer.clearLatestSample()
        streamer.stop()
    }

    /// After a workout: a linked app keeps the Mac connection and only drops the mirroring fallback.
    private func releaseStreamerAfterSessionLocked() {
        guard isStreamerRunning else { return }
        if isLinkStandby {
            streamer.clearLatestSample()
            streamer.setMirroringFallback(nil)
        } else {
            stopStreamerLocked()
        }
    }

    private func handleTransportRouteChange(_ route: WatchTransportRoute, epoch: UInt64) {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.streamerEpoch == epoch, self.isStreamerRunning else { return }
            let wasDirectLAN = self.transportRoute.isDirectLAN
            self.transportRoute = route
            self.notifyStateLocked()
            if !wasDirectLAN && route.isDirectLAN {
                let hapticsPlayer = self.haptics
                self.callbackQueue.async {
                    hapticsPlayer.play(.macConnected)
                }
            }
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
        let wristRMS = motionCalculator.currentRMS(at: now)
        guard let filteredBPM = heartRateFilter.currentFilteredBPM else { return }

        let hrAge: TimeInterval
        if let lastValidTS = lastValidHeartRateTimestamp, now >= lastValidTS {
            hrAge = now - lastValidTS
        } else {
            hrAge = 0.0
        }

        if hrAge > configuration.heartRateHardStaleSeconds {
            latestSample = nil
            notifyStateLocked()
            let activeStreamer = streamer
            callbackQueue.async {
                activeStreamer.clearLatestSample()
            }
            return
        }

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
        let telemetryCallback = onTelemetryUpdate
        let activeStreamer = streamer
        notifyStateLocked()

        // Publish and deliver observer callbacks strictly off `queue`.
        callbackQueue.async {
            activeStreamer.publish(sample)
            telemetryCallback?(update)
        }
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
            lastErrorMessage: lastErrorMessage,
            isLinkStandby: isLinkStandby,
            sessionCue: sessionCue,
            sessionCueReceivedAt: sessionCueReceivedAt,
            wristCadenceCount: cadenceCounter.count
        )
    }

    private func notifyStateLocked() {
        guard let callback = onStateChange else { return }
        let snapshot = buildSnapshotLocked()
        callbackQueue.async {
            callback(snapshot)
        }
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
    /// Tracks the specific `HKWorkoutSession` instance currently mirrored so stale async
    /// `startMirroring()` completions from an earlier workout never taint a later workout.
    private var mirroredSession: HKWorkoutSession?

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

        let workoutType = HKObjectType.workoutType()
        let typesToShare: Set<HKSampleType> = [
            workoutType
        ]
        let typesToRead: Set<HKObjectType> = [
            HKQuantityType(.heartRate),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.restingHeartRate),
            workoutType
        ]

        try await healthStore.requestAuthorization(toShare: typesToShare, read: typesToRead)

        // HKHealthStore.requestAuthorization succeeds without throwing even if the user taps
        // "Don't Allow"; verify workout share authorization explicitly so denial surfaces immediately.
        guard healthStore.authorizationStatus(for: workoutType) == .sharingAuthorized else {
            throw WatchWorkoutError.authorizationDenied
        }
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
            self.mirroredSession = nil
        }

        let startDate = Date()
        workoutSession.startActivity(with: startDate)

        do {
            try await liveBuilder.beginCollection(at: startDate)
        } catch {
            // Roll back cleanly so a failed start never leaks an HKWorkoutSession or fires stale callbacks.
            workoutSession.delegate = nil
            liveBuilder.delegate = nil
            lock.withLock {
                if self.session === workoutSession {
                    self.session = nil
                    self.builder = nil
                    self.onEvent = nil
                    self.mirroredSession = nil
                }
            }
            workoutSession.end()
            liveBuilder.discardWorkout()
            throw error
        }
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
        // Detach delegates and clear active references atomically before calling end() so
        // HealthKit teardown callbacks never flip `.stopping` -> `.ended` early or race a new session.
        let (activeSession, activeBuilder) = lock.withLock { () -> (HKWorkoutSession?, HKLiveWorkoutBuilder?) in
            let pair = (session, builder)
            session?.delegate = nil
            builder?.delegate = nil
            session = nil
            builder = nil
            onEvent = nil
            mirroredSession = nil
            return pair
        }

        let endDate = Date()
        activeSession?.end()

        if let activeBuilder {
            try await activeBuilder.endCollection(at: endDate)
            _ = try await activeBuilder.finishWorkout()
        }
    }

    // MARK: - WorkoutMirroringTransport

    public func startMirroring() async throws {
        let (activeSession, alreadyMirrored) = lock.withLock { () -> (HKWorkoutSession?, Bool) in
            guard let current = session else { return (nil, false) }
            return (current, mirroredSession === current)
        }
        guard let activeSession else {
            throw WatchWorkoutError.mirroringUnavailable("Workout session is not active.")
        }
        guard !alreadyMirrored else { return }

        do {
            try await activeSession.startMirroringToCompanionDevice()
        } catch {
            throw WatchWorkoutError.mirroringUnavailable(error.localizedDescription)
        }

        // Verify the same workout session is still active before recording mirrored state.
        let stillCurrent: Bool = lock.withLock {
            guard self.session === activeSession else { return false }
            self.mirroredSession = activeSession
            return true
        }
        guard stillCurrent else {
            throw WatchWorkoutError.mirroringUnavailable("Workout session ended during mirroring setup.")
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
        // when direct LAN resumes, MacBonjourStreamer stops dispatching mirrored payloads.
    }
}

extension HealthKitWorkoutBackend: HKWorkoutSessionDelegate {
    public func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        let callback: (@Sendable (RawWorkoutMetricEvent) -> Void)? = lock.withLock {
            guard self.session === workoutSession else { return nil }
            return onEvent
        }
        guard let callback else { return }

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
        callback(.sessionPhaseChanged(mappedPhase))
    }

    public func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: any Error) {
        let callback: (@Sendable (RawWorkoutMetricEvent) -> Void)? = lock.withLock {
            guard self.session === workoutSession else { return nil }
            return onEvent
        }
        callback?(.sessionError(error.localizedDescription))
    }
}

extension HealthKitWorkoutBackend: HKLiveWorkoutBuilderDelegate {
    public func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder,
        didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        let callback: (@Sendable (RawWorkoutMetricEvent) -> Void)? = lock.withLock {
            guard self.builder === workoutBuilder else { return nil }
            return onEvent
        }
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
        case .resetHeadsUp:
            hapticType = .notification
        case .stationStarted:
            hapticType = .start
        case .restStarted:
            hapticType = .directionDown
        case .resetComplete:
            hapticType = .success
        }
        DispatchQueue.main.async {
            WKInterfaceDevice.current().play(hapticType)
        }
    }
}

#endif
