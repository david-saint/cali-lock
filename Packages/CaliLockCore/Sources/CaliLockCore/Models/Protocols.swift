import Foundation

/// Biomechanical pose evaluation contract for isotonic rep counting,
/// isometric hold timing, rhythmic cadence tracking, and real-time form checks.
public protocol PoseEvaluating: Sendable {
    /// Active exercise pose specification driving angle thresholds and form checks.
    var spec: VisionPoseSpec { get }

    /// Evaluates a single normalized pose frame and advances internal state.
    mutating func evaluate(frame: PoseFrame) -> PoseFrameResult

    /// Resets accumulated reps, hold time, cadence history, and phase state.
    mutating func reset()
}

/// Adaptive dual-mode sensor fusion contract combining Vision pose results
/// and Apple Watch biometric telemetry into a continuous unlock score.
public protocol HybridFusing: Sendable {
    /// Exercise currently being verified, supplying calibrated `poseWeight` / `watchWeight`.
    var exercise: ExerciseSpec { get }

    /// Target verified duration in seconds required to unlock the station/session.
    var targetDurationSeconds: TimeInterval { get }

    /// Minimum rolling fused effort score (`0...1`, default `0.72`) required for unlock.
    var unlockScoreThreshold: Double { get }

    /// Ingests the latest Vision pose evaluation and/or Apple Watch telemetry sample
    /// at a monotonic timestamp and produces an updated `FusionSnapshot`.
    mutating func ingest(
        pose: PoseFrameResult?,
        watch: WatchTelemetrySample?,
        at timestamp: TimeInterval
    ) -> FusionSnapshot

    /// Resets rolling effort accumulators and sensor-dropout state for a new station.
    mutating func reset()
}

/// Habit and biomechanical progression engine contract governing the 4-stage ladder,
/// tendon adaptation gating, 48-hour pattern recovery, graceful regression, and deloads.
public protocol ProgressionManaging: Sendable {
    /// Evaluates readiness gates, consecutive missed days, deload status, and Tier 4 tendon prep.
    func evaluateReadiness(
        for profile: UserProgressionProfile,
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> ReadinessEvaluation

    /// Returns a new profile with stage advancement, graceful 3-day regression,
    /// or post-regression stage restoration applied for `referenceDate`.
    func applyProgressionUpdate(
        to profile: UserProgressionProfile,
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> UserProgressionProfile

    /// Returns the set of strength movement patterns worked within the last 48 hours
    /// that should be rested during anchor circuit assembly.
    func patternsInRecovery(
        for profile: UserProgressionProfile,
        asOf referenceDate: Date
    ) -> Set<MovementPattern>

    /// Assembles a balanced workout plan (Anchor, Morning Warm-up, Exercise Snack, or Active Recovery)
    /// honoring stage rules, 48h pattern recovery, equipment flags, tendon prep, deload, and debt.
    func generateWorkoutPlan(
        kind: SessionKind,
        for profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> WorkoutPlan
}

public extension ProgressionManaging {
    func evaluateReadiness(
        for profile: UserProgressionProfile,
        asOf referenceDate: Date
    ) -> ReadinessEvaluation {
        evaluateReadiness(for: profile, asOf: referenceDate, calendar: .current)
    }

    func applyProgressionUpdate(
        to profile: UserProgressionProfile,
        asOf referenceDate: Date
    ) -> UserProgressionProfile {
        applyProgressionUpdate(to: profile, asOf: referenceDate, calendar: .current)
    }

    func generateWorkoutPlan(
        kind: SessionKind,
        for profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        asOf referenceDate: Date
    ) -> WorkoutPlan {
        generateWorkoutPlan(
            kind: kind,
            for: profile,
            catalog: catalog,
            asOf: referenceDate,
            calendar: .current
        )
    }
}

/// Lock scheduling, snooze allowance, exercise debt ledger, active-recovery swap,
/// and completion-token policy contract.
public protocol LockPolicyEvaluating: Sendable {
    /// Determines whether a lock should remain idle, enter 2-minute heads-up, engage,
    /// or defer (outside active hours, active call/meeting, or active snooze).
    func evaluateSchedule(
        for profile: UserProgressionProfile,
        now: Date,
        lastSessionEndedAt: Date?,
        snoozedUntil: Date?,
        notBefore: Date?,
        isInActiveCallOrMeeting: Bool,
        calendar: Calendar
    ) -> LockScheduleDecision

    /// Processes a snooze, debt-only override, active-recovery swap, or emergency escape request
    /// and returns the policy outcome along with the updated profile.
    func handleSnoozeOrOverride(
        request: SnoozeRequestKind,
        reasonTag: String?,
        for profile: UserProgressionProfile,
        now: Date,
        calendar: Calendar
    ) -> (outcome: SnoozeOutcome, updatedProfile: UserProgressionProfile)

    /// Builds a 1-tap gentle Active Recovery workout plan that still verifies movement for unlock.
    func activeRecoverySubstitution(
        for profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        asOf referenceDate: Date,
        calendar: Calendar
    ) -> WorkoutPlan

    /// Records a completed session into profile history, settles applicable exercise debt,
    /// and issues a cross-device `WorkoutCompletionToken`.
    func recordCompletion(
        entry: SessionLogEntry,
        for profile: UserProgressionProfile,
        sourceDeviceName: String,
        sensorMode: SensorMode,
        now: Date
    ) -> (token: WorkoutCompletionToken, updatedProfile: UserProgressionProfile)
}

public extension LockPolicyEvaluating {
    func evaluateSchedule(
        for profile: UserProgressionProfile,
        now: Date,
        lastSessionEndedAt: Date?,
        snoozedUntil: Date?,
        isInActiveCallOrMeeting: Bool,
        calendar: Calendar
    ) -> LockScheduleDecision {
        evaluateSchedule(
            for: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil,
            notBefore: nil,
            isInActiveCallOrMeeting: isInActiveCallOrMeeting,
            calendar: calendar
        )
    }

    func evaluateSchedule(
        for profile: UserProgressionProfile,
        now: Date,
        lastSessionEndedAt: Date?,
        snoozedUntil: Date?,
        isInActiveCallOrMeeting: Bool
    ) -> LockScheduleDecision {
        evaluateSchedule(
            for: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil,
            isInActiveCallOrMeeting: isInActiveCallOrMeeting,
            calendar: .current
        )
    }

    func handleSnoozeOrOverride(
        request: SnoozeRequestKind,
        reasonTag: String?,
        for profile: UserProgressionProfile,
        now: Date
    ) -> (outcome: SnoozeOutcome, updatedProfile: UserProgressionProfile) {
        handleSnoozeOrOverride(
            request: request,
            reasonTag: reasonTag,
            for: profile,
            now: now,
            calendar: .current
        )
    }

    func activeRecoverySubstitution(
        for profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        asOf referenceDate: Date
    ) -> WorkoutPlan {
        activeRecoverySubstitution(
            for: profile,
            catalog: catalog,
            asOf: referenceDate,
            calendar: .current
        )
    }
}
