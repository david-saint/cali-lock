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

    private let manager: CalisthenicsWorkoutManager

    public init(
        manager: CalisthenicsWorkoutManager,
        exercises: [ExerciseSpec]? = nil
    ) {
        self.manager = manager
        if let exercises {
            self.catalogExercises = exercises
        } else {
            self.catalogExercises = (try? CalisthenicsCatalog.loadBundled().exercises) ?? []
        }

        // Default to the first high-clarity Tier 1 movement if catalog loaded cleanly.
        self.activeExercise = catalogExercises.first(where: { $0.id == "squat_box_t1" })
            ?? catalogExercises.first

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

    public var heartRateDeltaOverResting: Int? {
        guard let hr = filteredHeartRateBPM, let resting = restingHeartRateBPM else {
            return nil
        }
        return Int((hr - resting).rounded())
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
        manager.dismissWristPlacementReminder()
    }

    // MARK: - Snapshot Reconciliation

    private func apply(snapshot: CalisthenicsWorkoutManager.StateSnapshot) {
        if phase != snapshot.phase {
            phase = snapshot.phase
        }
        if transportRoute != snapshot.transportRoute {
            transportRoute = snapshot.transportRoute
        }
        if let exercise = snapshot.activeExercise, activeExercise?.id != exercise.id {
            activeExercise = exercise
        }

        let nextBPM = snapshot.latestSample?.heartRateBPM
        if filteredHeartRateBPM != nextBPM {
            filteredHeartRateBPM = nextBPM
        }

        if restingHeartRateBPM != snapshot.restingHeartRateBPM {
            restingHeartRateBPM = snapshot.restingHeartRateBPM
        }

        let nextRMS = snapshot.latestSample?.wristAccelRMS ?? snapshot.currentWristAccelRMS
        if abs(wristAccelRMS - nextRMS) > 0.005 {
            wristAccelRMS = nextRMS
        }

        let nextKcal = snapshot.latestSample?.activeKcal ?? snapshot.totalActiveKcal
        if abs(activeKcal - nextKcal) > 0.05 {
            activeKcal = nextKcal
        }

        let nextArtifact = snapshot.latestSample?.isWristArtifactSuspected ?? false
        if isWristArtifactSuspected != nextArtifact {
            isWristArtifactSuspected = nextArtifact
        }

        if activeReminder != snapshot.activeReminder {
            activeReminder = snapshot.activeReminder
        }

        if errorMessage != snapshot.lastErrorMessage {
            errorMessage = snapshot.lastErrorMessage
        }
    }
}
