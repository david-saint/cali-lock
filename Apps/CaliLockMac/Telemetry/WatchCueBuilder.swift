import CaliLockCore
import Foundation

// MARK: - Mac → Watch Session Cues

/// Turns the lock session's state into `WatchSessionCue`s for the watch's Coach + Pulse screens.
/// Pure so every mapping (titles, counts, coach lines, the verified score) is testable without the coordinator.
public enum WatchCueBuilder {
    /// The watch rejects strings longer than this (`WatchSessionCue.validated()`).
    static let maxTextLength = 160
    static let restCoachFallback = "Breathe in for four, out for six."

    /// Short title shown on the watch, e.g. "Ignition · 5 min" or "Exercise snack".
    public static func sessionTitle(kind: SessionKind, stage: ProgressionStage, durationSeconds: Int?) -> String {
        let name: String = switch kind {
        case .anchor: stage.displayName
        case .morningWarmup: "Morning warm-up"
        case .exerciseSnack: "Exercise snack"
        case .activeRecovery: "Active recovery"
        }
        guard let durationSeconds, durationSeconds >= 60 else { return name }
        let minutes = Int((Double(durationSeconds) / 60).rounded(.up))
        return "\(name) · \(minutes) min"
    }

    /// The two-minute warning: the edge counts down to the lock.
    public static func headsUp(
        kind: SessionKind,
        stage: ProgressionStage,
        triggerAt: Date,
        now: Date,
        leadSeconds: TimeInterval = LockPolicyEngine.headsUpLeadSeconds
    ) -> WatchSessionCue {
        WatchSessionCue(
            stage: .headsUp,
            sessionTitle: sessionTitle(kind: kind, stage: stage, durationSeconds: nil),
            secondsRemaining: max(0, triggerAt.timeIntervalSince(now)),
            phaseDurationSeconds: leadSeconds,
            sentAt: now.timeIntervalSince1970
        )
    }

    /// A work or rest interval of the running plan, or `nil` when the index is out of range.
    public static func station(
        plan: WorkoutPlan,
        stage: ProgressionStage,
        index: Int,
        phase: StationPhase,
        phaseRemainingSeconds: Int,
        repCount: Int,
        heldSeconds: Double?,
        exercise: ExerciseSpec?,
        nextExercise: ExerciseSpec?,
        isCameraActive: Bool,
        now: Date
    ) -> WatchSessionCue? {
        guard plan.stations.indices.contains(index) else { return nil }
        let station = plan.stations[index]
        let next = plan.stations.indices.contains(index + 1) ? plan.stations[index + 1] : nil
        let isHold = exercise?.visionSpec.trackingMode == .isometricHold

        var cue = WatchSessionCue(
            stage: phase == .work ? .work : .rest,
            sessionTitle: sessionTitle(kind: plan.kind, stage: stage, durationSeconds: plan.totalDurationSeconds),
            secondsRemaining: Double(max(0, phaseRemainingSeconds)),
            phaseDurationSeconds: Double(max(0, phase == .work ? station.workSeconds : station.restSeconds)),
            exerciseID: station.exerciseId,
            exerciseName: ExerciseNaming.shortName(id: station.exerciseId, name: station.exerciseName),
            stationIndex: index + 1,
            stationCount: plan.stations.count,
            nextExerciseID: next?.exerciseId,
            nextExerciseName: next.map { ExerciseNaming.shortName(id: $0.exerciseId, name: $0.exerciseName) },
            isCameraActive: isCameraActive,
            sentAt: now.timeIntervalSince1970
        )

        switch phase {
        case .work:
            // Only camera counts travel; with the camera off the watch counts its own wrist beats.
            if isCameraActive {
                if isHold {
                    cue.holdSeconds = max(0, (heldSeconds ?? 0).isFinite ? (heldSeconds ?? 0) : 0)
                } else {
                    cue.repCount = max(0, repCount)
                }
            }
            cue.coachLine = trimmed(exercise?.coaching.framingCue)
        case .rest:
            cue.coachLine = trimmed(nextExercise?.coaching.framingCue) ?? restCoachFallback
        }
        return cue
    }

    /// The verified finish shown on the proof screen.
    public static func finish(
        celebration: SessionCelebration,
        stage: ProgressionStage,
        verifiedFraction: Double?,
        dayNumber: Int,
        now: Date
    ) -> WatchSessionCue {
        let percent = verifiedFraction.flatMap { $0.isFinite ? Int((min(1, max(0, $0)) * 100).rounded()) : nil }
        return WatchSessionCue(
            stage: .finish,
            sessionTitle: sessionTitle(kind: celebration.kind, stage: stage, durationSeconds: nil),
            stationIndex: min(celebration.stationsCompleted, celebration.totalStations),
            stationCount: celebration.totalStations,
            verifiedPercent: percent,
            totalReps: max(0, celebration.verifiedRepCount),
            sessionSeconds: Double(max(0, celebration.movedSeconds)),
            dayNumber: dayNumber > 0 ? dayNumber : nil,
            sentAt: now.timeIntervalSince1970
        )
    }

    /// Nothing pending: sends the watch back to its home screen (and ends a watch workout mid-session).
    public static func idle(now: Date) -> WatchSessionCue {
        WatchSessionCue(stage: .idle, sessionTitle: "CaliLock", sentAt: now.timeIntervalSince1970)
    }

    /// Maps a watch choice onto the Mac's environment mode (`nil` for Go gentle, which is a recovery swap).
    public static func environmentMode(for choice: WatchSessionChoice) -> WorkoutEnvironmentMode? {
        switch choice {
        case .floor: .floor
        case .standingQuiet: .standingQuiet
        case .gentle: nil
        }
    }

    private static func trimmed(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        guard text.count > maxTextLength else { return text }
        return String(text.prefix(maxTextLength - 1)) + "…"
    }
}
