import CaliLockCore
import Foundation

// MARK: - Celebration

/// Everything the celebration shows, captured once when a session completes. Only data the app
/// actually has: no streaks or invented numbers.
public struct SessionCelebration: Equatable, Sendable {
    /// When the celebration started (the completion time).
    public let startedAt: Date
    /// When the kiosk unlocks on its own; equal to `startedAt` on the zero-duration path.
    public let endsAt: Date
    public let kind: SessionKind
    /// Stations whose work phase was verified.
    public let stationsCompleted: Int
    /// Stations in the plan.
    public let totalStations: Int
    /// Distinct moves in the plan (`plan.moves.count`).
    public let moveCount: Int
    /// Rounds in the plan (`plan.roundCount`).
    public let roundCount: Int
    /// Verified work seconds of the completed stations (rests excluded); not the logged `durationSeconds`.
    public let movedSeconds: Int
    /// Sum of the final rep counts of completed rep-tracked (`.isotonicRep`) stations; `0` if none.
    public let verifiedRepCount: Int
    /// Mean camera form score over the completed stations; `nil` when no pose-quality samples were collected.
    public let averageFormScore: Double?
    /// Last Apple Watch heart rate (display only).
    public let heartRateBPM: Double?
    public let token: WorkoutCompletionToken

    public init(
        startedAt: Date,
        endsAt: Date,
        kind: SessionKind,
        stationsCompleted: Int,
        totalStations: Int,
        moveCount: Int,
        roundCount: Int,
        movedSeconds: Int,
        verifiedRepCount: Int,
        averageFormScore: Double?,
        heartRateBPM: Double?,
        token: WorkoutCompletionToken
    ) {
        self.startedAt = startedAt
        self.endsAt = endsAt
        self.kind = kind
        self.stationsCompleted = stationsCompleted
        self.totalStations = totalStations
        self.moveCount = moveCount
        self.roundCount = roundCount
        self.movedSeconds = movedSeconds
        self.verifiedRepCount = verifiedRepCount
        self.averageFormScore = averageFormScore
        self.heartRateBPM = heartRateBPM
        self.token = token
    }
}

// MARK: - Rest Screen

/// The set that just finished, shown on the rest screen ("Nice set." + what was done).
public struct CompletedSetSummary: Sendable, Equatable {
    public let stationIndex: Int
    public let exerciseId: String
    public let trackingMode: TrackingMode
    /// Final rep count of the set (meaningful for `.isotonicRep`).
    public let repCount: Int
    /// Valid hold seconds (meaningful for `.isometricHold`).
    public let holdSeconds: Int
    /// Rounded cadence in cycles per minute (meaningful for `.rhythmicCadence`).
    public let cadenceCPM: Int
    /// Mean camera form score of the set; `nil` when no pose-quality samples were collected.
    public let averageFormScore: Double?

    public init(
        stationIndex: Int,
        exerciseId: String,
        trackingMode: TrackingMode,
        repCount: Int,
        holdSeconds: Int,
        cadenceCPM: Int,
        averageFormScore: Double?
    ) {
        self.stationIndex = stationIndex
        self.exerciseId = exerciseId
        self.trackingMode = trackingMode
        self.repCount = repCount
        self.holdSeconds = holdSeconds
        self.cadenceCPM = cadenceCPM
        self.averageFormScore = averageFormScore
    }
}

// MARK: - Form Fault Latch

/// Debounces the raw per-frame form fault into the value the lock screen presents.
///
/// - A non-nil raw fault presents immediately.
/// - A fault with a different `id` swaps in immediately.
/// - The same `id` keeps the value captured when it was first presented, so 12 Hz angle changes
///   never re-notify observers.
/// - After the raw fault clears, the presented fault stays until `releaseDelay` has passed since it
///   was last seen (the coral edge's 0.6 s fade-out).
public struct FormFaultLatch: Sendable, Equatable {
    public static let releaseDelay: TimeInterval = 0.6

    public private(set) var presented: FormFault?
    private var lastSeenAt: TimeInterval?

    public init() {}

    /// Feeds one raw sample (`nil` = no fault this frame) and returns the fault to present.
    @discardableResult
    public mutating func ingest(_ rawFault: FormFault?, at monotonicTime: TimeInterval) -> FormFault? {
        if let rawFault {
            if presented?.id != rawFault.id {
                presented = rawFault
            }
            lastSeenAt = monotonicTime
            return presented
        }

        guard presented != nil else {
            lastSeenAt = nil
            return nil
        }
        let elapsed = monotonicTime - (lastSeenAt ?? monotonicTime)
        // A clock that ran backwards (mismatched domains) releases instead of pinning a stale fault.
        if elapsed >= Self.releaseDelay || elapsed < 0 {
            presented = nil
            lastSeenAt = nil
        }
        return presented
    }

    public mutating func reset() {
        presented = nil
        lastSeenAt = nil
    }
}
