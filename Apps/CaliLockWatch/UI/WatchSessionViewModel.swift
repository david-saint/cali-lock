import CaliLockCore
import Foundation
import Observation

/// Main-actor observable coordinator driving the watchOS calisthenics workout view.
@MainActor
@Observable
public final class WatchSessionViewModel {
    // MARK: - Observable UI State

    public private(set) var phase: WatchWorkoutPhase = .idle
    public private(set) var transportRoute: WatchTransportRoute = .idle
    public private(set) var activeExercise: ExerciseSpec?
    public private(set) var catalogExercises: [ExerciseSpec] = []

    public private(set) var filteredHeartRateBPM: Double?
    public private(set) var restingHeartRateBPM: Double?
    public private(set) var wristAccelRMS: Double = 0.0
    public private(set) var activeKcal: Double = 0.0
    public private(set) var isWristArtifactSuspected: Bool = false
    public private(set) var activeReminder: WristPlacementReminder?
    public private(set) var errorMessage: String?
    public private(set) var isTransitioning: Bool = false
    public private(set) var sessionStartedAt: Date?

    public private(set) var isLANPaired: Bool = false
    public private(set) var pairingErrorMessage: String?

    // Mac session link (Coach + Pulse screens)
    public private(set) var sessionCue: WatchSessionCue?
    public private(set) var sessionCueReceivedAt: TimeInterval?
    public private(set) var wristCadenceCount: Int = 0
    public private(set) var isLinkStandby: Bool = false
    /// Mean filtered heart rate across this workout, for the proof screen.
    public private(set) var averageHeartRateBPM: Double?
    /// The heads-up choice the person made, until the Mac moves on.
    public private(set) var pendingChoice: WatchSessionChoice?

    private var hasRequestedHealthAuthorization = false
    private var heartRateSum: Double = 0
    private var heartRateSampleCount: Int = 0
    private var lastAveragedSampleTimestamp: TimeInterval?

    private let manager: CalisthenicsWorkoutManager
    private let pairingStore: any WatchLANPairingProviding

    public init(
        manager: CalisthenicsWorkoutManager,
        exercises: [ExerciseSpec]? = nil,
        pairingStore: any WatchLANPairingProviding = KeychainWatchLANPairingStore()
    ) {
        self.manager = manager
        self.pairingStore = pairingStore
        if let exercises {
            self.catalogExercises = exercises
        } else {
            self.catalogExercises = (try? CalisthenicsCatalog.loadBundled().exercises) ?? []
        }

        // Default to the first high-clarity Tier 1 movement if catalog loaded cleanly.
        self.activeExercise = catalogExercises.first(where: { $0.id == "squat_box_t1" })
            ?? catalogExercises.first

        if let existingCredential = pairingStore.loadCredential() {
            self.isLANPaired = true
            self.manager.updatePairingCredential(existingCredential)
        }

        self.manager.setObservers(
            onStateChange: { [weak self] snapshot in
                Task { @MainActor [weak self] in
                    self?.apply(snapshot: snapshot)
                }
            },
            onTelemetryUpdate: nil
        )
    }

    #if os(watchOS)
    /// Convenience initializer using live Apple Watch HealthKit, CoreMotion, and Bonjour services.
    public convenience init() {
        self.init(manager: CalisthenicsWorkoutManager())
    }
    #endif

    // MARK: - Derived Readouts

    public var isWorkoutRunning: Bool {
        phase == .running || phase == .paused
    }

    public var isHighWristRiskExercise: Bool {
        activeExercise?.watchSpec.wristFlexionArtifactRisk == .high
    }

    /// The screen to show at `now`. Pure; see ``WatchScreenResolver``.
    public func screen(at now: Date) -> WatchScreen {
        WatchScreenResolver.resolve(WatchScreenInput(
            phase: phase,
            route: transportRoute,
            isPaired: isLANPaired,
            cue: sessionCue,
            cueReceivedAt: sessionCueReceivedAt,
            reminder: activeReminder,
            now: now.timeIntervalSince1970
        ))
    }

    /// Target beats for a watch-only station.
    public static let watchOnlyTargetBeats = 40

    public var heartRateDeltaOverResting: Int? {
        guard let hr = filteredHeartRateBPM, let resting = restingHeartRateBPM else {
            return nil
        }
        return Int((hr - resting).rounded())
    }

    #if DEBUG
    /// Simulator test hook: `-CaliPairingCode K7QF9-MX2HD` pairs at launch without typing on the watch keyboard.
    public func applyDebugLaunchOptions(_ defaults: UserDefaults = .standard) {
        if let code = defaults.string(forKey: "CaliPairingCode"), !code.isEmpty {
            savePairingPasscode(code)
        }
    }
    #endif

    // MARK: - Link Actions

    /// Keeps the Mac link listening while the app is on screen.
    public func appBecameActive() {
        manager.startLink()
        guard !hasRequestedHealthAuthorization else { return }
        hasRequestedHealthAuthorization = true
        Task { try? await manager.requestHealthAuthorization() }
    }

    /// Drops standby when the app leaves the screen (a running workout keeps its own link).
    public func appResignedActive() {
        manager.stopLink()
    }

    /// Answers the heads-up: tells the Mac which circuit, and starts the heart-rate workout right away so
    /// the first station already has a pulse.
    public func choose(_ choice: WatchSessionChoice) async {
        pendingChoice = choice
        manager.send(.choose(choice, at: Date().timeIntervalSince1970))
        if !phase.isActive {
            await startWorkout()
        }
    }

    /// Asks the Mac for its snooze (the Mac decides whether one is left).
    public func snooze() {
        manager.send(.snooze(at: Date().timeIntervalSince1970))
    }

    /// Closes the proof screen.
    public func dismissProof() {
        manager.clearSessionCue()
        sessionCue = nil
        sessionCueReceivedAt = nil
        pendingChoice = nil
    }

    /// Starts a workout the watch runs on its own, counting wrist cadence.
    public func startWatchOnly() async {
        await startWorkout()
        manager.resetWristCadence()
    }

    // MARK: - Actions

    public func startWorkout(autoStartTicker: Bool = true) async {
        guard !isTransitioning else { return }
        isTransitioning = true
        errorMessage = nil
        defer { isTransitioning = false }

        do {
            try await manager.startSession(
                exercise: activeExercise,
                autoStartTicker: autoStartTicker
            )
            sessionStartedAt = Date()
            heartRateSum = 0
            heartRateSampleCount = 0
            lastAveragedSampleTimestamp = nil
            averageHeartRateBPM = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func togglePause(autoStartTicker: Bool = true) async {
        guard !isTransitioning else { return }
        isTransitioning = true
        defer { isTransitioning = false }

        switch phase {
        case .running:
            await manager.pauseSession()
        case .paused:
            await manager.resumeSession(autoStartTicker: autoStartTicker)
        default:
            break
        }
    }

    public func endWorkout() async {
        guard !isTransitioning else { return }
        isTransitioning = true
        defer { isTransitioning = false }

        do {
            try await manager.stopSession()
            sessionStartedAt = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public func selectExercise(_ exercise: ExerciseSpec?) {
        activeExercise = exercise
        if phase.isActive {
            manager.selectExercise(exercise)
        } else if let exercise, exercise.watchSpec.wristFlexionArtifactRisk == .high {
            activeReminder = WristPlacementReminder(
                id: "preview-high-risk-\(exercise.id)",
                exerciseID: exercise.id,
                exerciseName: exercise.name,
                reason: .highRiskExercise,
                headline: "Slide Watch Up 1 Inch",
                message: HeartRateArtifactFilter.wristPlacementGuidance
            )
        } else {
            activeReminder = nil
        }
    }

    public func dismissReminder() {
        activeReminder = nil
        // Only propagate dismissal to manager during an active workout; while idle this
        // avoids triggering an inactive manager snapshot carrying the prior workout's exercise.
        if phase.isActive {
            manager.dismissWristPlacementReminder()
        }
    }

    @discardableResult
    public func savePairingPasscode(_ passcode: String) -> Bool {
        do {
            let credential = try WatchLANPairingCredential(pairingCode: passcode)
            try pairingStore.saveCredential(credential)
            manager.updatePairingCredential(credential)
            isLANPaired = true
            pairingErrorMessage = nil
            return true
        } catch {
            pairingErrorMessage = error.localizedDescription
            return false
        }
    }

    public func clearPairingPasscode() {
        do {
            try pairingStore.clearCredential()
            manager.updatePairingCredential(nil)
            isLANPaired = false
            pairingErrorMessage = nil
        } catch {
            pairingErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Snapshot Reconciliation

    private func apply(snapshot: CalisthenicsWorkoutManager.StateSnapshot) {
        let wasActive = phase.isActive

        if phase != snapshot.phase {
            phase = snapshot.phase
        }
        if transportRoute != snapshot.transportRoute {
            transportRoute = snapshot.transportRoute
        }

        // Only reconcile exercise & reminder from manager snapshots while a workout is active;
        // inactive snapshots (initial observer registration or trailing post-stop callbacks)
        // must never revert a newly picked idle exercise or wipe its preview wrist reminder.
        if snapshot.phase.isActive {
            if let exercise = snapshot.activeExercise, activeExercise?.id != exercise.id {
                activeExercise = exercise
            }
            if activeReminder != snapshot.activeReminder {
                activeReminder = snapshot.activeReminder
            }
        } else if wasActive {
            // Clear any in-session reminder only on the transition out of an active workout.
            if activeReminder != nil {
                activeReminder = nil
            }
            sessionStartedAt = nil
        }

        let nextBPM = snapshot.latestSample?.heartRateBPM
        if filteredHeartRateBPM != nextBPM {
            filteredHeartRateBPM = nextBPM
        }

        if restingHeartRateBPM != snapshot.restingHeartRateBPM {
            restingHeartRateBPM = snapshot.restingHeartRateBPM
        }

        let nextRMS = snapshot.latestSample?.wristAccelRMS ?? snapshot.currentWristAccelRMS
        if abs(wristAccelRMS - nextRMS) > 0.005 || (nextRMS == 0.0 && wristAccelRMS != 0.0) {
            wristAccelRMS = nextRMS
        }

        let nextKcal = snapshot.latestSample?.activeKcal ?? snapshot.totalActiveKcal
        if abs(activeKcal - nextKcal) > 0.05 || (nextKcal == 0.0 && activeKcal != 0.0) {
            activeKcal = nextKcal
        }

        let nextArtifact = snapshot.latestSample?.isWristArtifactSuspected ?? false
        if isWristArtifactSuspected != nextArtifact {
            isWristArtifactSuspected = nextArtifact
        }

        if errorMessage != snapshot.lastErrorMessage {
            errorMessage = snapshot.lastErrorMessage
        }

        if let sample = snapshot.latestSample, snapshot.phase.isActive,
           sample.timestamp != lastAveragedSampleTimestamp, !sample.isWristArtifactSuspected {
            lastAveragedSampleTimestamp = sample.timestamp
            heartRateSum += sample.heartRateBPM
            heartRateSampleCount += 1
            averageHeartRateBPM = heartRateSum / Double(heartRateSampleCount)
        }

        if wristCadenceCount != snapshot.wristCadenceCount {
            wristCadenceCount = snapshot.wristCadenceCount
        }
        if isLinkStandby != snapshot.isLinkStandby {
            isLinkStandby = snapshot.isLinkStandby
        }
        applyCue(snapshot.sessionCue, receivedAt: snapshot.sessionCueReceivedAt)
    }

    /// The Mac drives the workout: a station starts the heart-rate session if the person chose on the Mac,
    /// and the verified finish ends it so HealthKit saves exactly what the proof screen shows.
    private func applyCue(_ cue: WatchSessionCue?, receivedAt: TimeInterval?) {
        let previousStage = sessionCue?.stage
        if sessionCue != cue { sessionCue = cue }
        if sessionCueReceivedAt != receivedAt { sessionCueReceivedAt = receivedAt }
        guard let cue, cue.stage != previousStage else { return }

        switch cue.stage {
        case .work, .rest:
            pendingChoice = nil
            if !phase.isActive, !isTransitioning {
                Task { await self.startWorkout() }
            }
        case .finish:
            pendingChoice = nil
            if phase.isActive {
                Task { await self.endWorkout() }
            }
        case .idle:
            pendingChoice = nil
            // The Mac ended the session early (snooze, escape): stop the heart-rate workout it started.
            if previousStage == .work || previousStage == .rest, phase.isActive {
                Task { await self.endWorkout() }
            }
        case .headsUp:
            break
        }
    }
}
