import CaliLockCore
import Foundation

/// Outcome of evaluating a single raw optical heart-rate reading through `HeartRateArtifactFilter`.
public enum HeartRateSampleDisposition: Sendable, Equatable {
    /// Sample passed physiological bounds and delta-jump guards and entered the rolling median window.
    case accepted
    /// Raw reading was NaN or infinite.
    case rejectedNonFinite
    /// Raw reading fell outside valid physiological bounds (`40...210 BPM` by default).
    case rejectedOutOfBounds(bpm: Double)
    /// Raw reading jumped by more than `maxDeltaJumpBPM` (`35 BPM` by default) relative to the last accepted sample.
    case rejectedSpikeJump(deltaBPM: Double)

    public var isAccepted: Bool {
        if case .accepted = self {
            return true
        }
        return false
    }
}

/// Output produced for each incoming raw heart-rate measurement.
public struct HeartRateFilterOutput: Sendable, Equatable {
    public let timestamp: TimeInterval
    public let rawBPM: Double
    /// Median-smoothed heart rate in BPM, holding the last stable filtered reading during transient
    /// optical artifacts, or `nil` if no valid reading has been observed yet.
    public let filteredBPM: Double?
    public let disposition: HeartRateSampleDisposition
    /// `true` when optical wrist-flexion spikes or sensor dropouts are actively detected.
    public let isWristArtifactSuspected: Bool
    /// Number of consecutive rejected samples since the last accepted heart-rate reading.
    public let consecutiveArtifactCount: Int
    /// Non-nil when sustained artifacts or a high-risk exercise warrants a wrist-placement reminder.
    public let triggeredReminder: WristPlacementReminder?

    public init(
        timestamp: TimeInterval,
        rawBPM: Double,
        filteredBPM: Double?,
        disposition: HeartRateSampleDisposition,
        isWristArtifactSuspected: Bool,
        consecutiveArtifactCount: Int,
        triggeredReminder: WristPlacementReminder? = nil
    ) {
        self.timestamp = timestamp
        self.rawBPM = rawBPM
        self.filteredBPM = filteredBPM
        self.disposition = disposition
        self.isWristArtifactSuspected = isWristArtifactSuspected
        self.consecutiveArtifactCount = consecutiveArtifactCount
        self.triggeredReminder = triggeredReminder
    }
}

/// Deterministic optical heart-rate artifact filter tailored for bodyweight calisthenics.
///
/// Push-ups, planks, dips, and pull-ups tense forearm flexors and compress the dorsal wrist
/// capillary bed, causing optical PPG sensors on Apple Watch to produce sudden spikes or dropouts.
///
/// Filtering pipeline:
/// 1. **Finite & Physiological Bounds Guard:** Rejects non-finite readings and values outside `40...210 BPM`.
/// 2. **Delta-Jump Guard:** Rejects single-step jumps exceeding `maxDeltaJumpBPM` (`35 BPM` default)
///    within the stale-reset horizon (`30 s` default).
/// 3. **Rolling Median Smoothing:** Computes the median of the trailing `medianWindowSize` (`5` default)
///    accepted readings to suppress sub-threshold jitter without phase-lagging gradual HR climbs.
/// 4. **High-Risk Wrist-Placement Advisory:** Prompts the user to slide the Apple Watch 1 inch above
///    the wrist bone when starting a `.high` wrist-flexion artifact risk exercise or when sustained
///    optical artifacts occur mid-set.
public struct HeartRateArtifactFilter: Sendable, Equatable {
    public static let wristPlacementGuidance =
        "Slide your Apple Watch 1 inch above the wrist bone for steady heart-rate readings."

    public struct Configuration: Sendable, Equatable {
        public let minValidBPM: Double
        public let maxValidBPM: Double
        public let maxDeltaJumpBPM: Double
        public let medianWindowSize: Int
        public let staleResetIntervalSeconds: TimeInterval
        public let sustainedArtifactReminderThreshold: Int

        public static let `default` = Configuration()

        public init(
            minValidBPM: Double = 40.0,
            maxValidBPM: Double = 210.0,
            maxDeltaJumpBPM: Double = 35.0,
            medianWindowSize: Int = 5,
            staleResetIntervalSeconds: TimeInterval = 30.0,
            sustainedArtifactReminderThreshold: Int = 3
        ) {
            let safeMin = minValidBPM.isFinite ? max(20.0, minValidBPM) : 40.0
            let safeMax = maxValidBPM.isFinite ? max(safeMin + 10.0, maxValidBPM) : 210.0
            self.minValidBPM = safeMin
            self.maxValidBPM = safeMax
            self.maxDeltaJumpBPM = maxDeltaJumpBPM.isFinite ? max(5.0, maxDeltaJumpBPM) : 35.0

            let clampedWindow = max(1, medianWindowSize)
            self.medianWindowSize = clampedWindow.isMultiple(of: 2) ? clampedWindow + 1 : clampedWindow

            self.staleResetIntervalSeconds = staleResetIntervalSeconds.isFinite
                ? max(5.0, staleResetIntervalSeconds)
                : 30.0
            self.sustainedArtifactReminderThreshold = max(1, sustainedArtifactReminderThreshold)
        }
    }

    public let configuration: Configuration

    // MARK: - Filter State

    private var acceptedWindow: [Double] = []
    private var lastAcceptedBPM: Double?
    private var lastAcceptedTimestamp: TimeInterval?
    private var lastFilteredBPM: Double?

    public private(set) var consecutiveArtifactCount: Int = 0
    public private(set) var totalAcceptedCount: Int = 0
    public private(set) var totalRejectedCount: Int = 0

    // MARK: - Wrist-Placement Reminder State

    public private(set) var activeExercise: ExerciseSpec?
    public private(set) var activeReminder: WristPlacementReminder?
    private var remindedExerciseIDs: Set<String> = []
    private var reactiveArtifactReminderSentForCurrentExercise: Bool = false

    public init(configuration: Configuration = .default) {
        self.configuration = configuration
    }

    /// Most recent rolling-median filtered heart rate in BPM, if at least one valid sample has been accepted.
    public var currentFilteredBPM: Double? {
        lastFilteredBPM
    }

    /// Indicates whether the most recent reading(s) exhibited suspected wrist-flexion optical artifacts.
    public var isWristArtifactSuspected: Bool {
        consecutiveArtifactCount > 0
    }

    /// Number of accepted readings currently held in the rolling median buffer.
    public var bufferedSampleCount: Int {
        acceptedWindow.count
    }

    /// Updates the currently active exercise and returns a proactive wrist-placement reminder
    /// if the exercise carries `.high` wrist-flexion artifact risk and has not already been prompted
    /// during this session.
    @discardableResult
    public mutating func setActiveExercise(_ exercise: ExerciseSpec?) -> WristPlacementReminder? {
        let previousID = activeExercise?.id
        activeExercise = exercise

        if exercise?.id != previousID {
            reactiveArtifactReminderSentForCurrentExercise = false
            // Clear prior exercise-specific proactive banner when moving to a low/medium-risk move.
            if activeReminder?.exerciseID != exercise?.id {
                activeReminder = nil
            }
        }

        guard let exercise else {
            return nil
        }

        guard exercise.watchSpec.wristFlexionArtifactRisk == .high else {
            return nil
        }

        guard !remindedExerciseIDs.contains(exercise.id) else {
            return nil
        }

        remindedExerciseIDs.insert(exercise.id)
        let reminder = WristPlacementReminder(
            id: "high-risk-\(exercise.id)",
            exerciseID: exercise.id,
            exerciseName: exercise.name,
            reason: .highRiskExercise,
            headline: "Slide Watch Up 1 Inch",
            message: Self.wristPlacementGuidance
        )
        activeReminder = reminder
        return reminder
    }

    /// Dismisses the currently visible wrist-placement reminder without re-triggering the same
    /// proactive prompt for the current exercise.
    public mutating func dismissReminder() {
        activeReminder = nil
    }

    /// Processes a raw optical heart-rate reading and returns the filtered BPM, disposition,
    /// artifact flag, and any reactive wrist-placement reminder.
    public mutating func ingest(rawBPM: Double, at timestamp: TimeInterval) -> HeartRateFilterOutput {
        guard rawBPM.isFinite, timestamp.isFinite else {
            return recordRejection(
                rawBPM: rawBPM,
                timestamp: timestamp,
                disposition: .rejectedNonFinite
            )
        }

        // 1. Physiological bounds check (40...210 BPM).
        guard rawBPM >= configuration.minValidBPM && rawBPM <= configuration.maxValidBPM else {
            return recordRejection(
                rawBPM: rawBPM,
                timestamp: timestamp,
                disposition: .rejectedOutOfBounds(bpm: rawBPM)
            )
        }

        // 2. Stale-gap recovery: if sensor has been silent longer than staleResetIntervalSeconds,
        //    re-anchor the delta baseline cleanly so legitimate post-gap HR changes are accepted.
        if let lastTS = lastAcceptedTimestamp,
           timestamp > lastTS,
           (timestamp - lastTS) > configuration.staleResetIntervalSeconds {
            acceptedWindow.removeAll(keepingCapacity: true)
            lastAcceptedBPM = nil
        }

        // 3. Delta-jump guard (maxDeltaJumpBPM = 35 BPM).
        if let baselineBPM = lastAcceptedBPM {
            let delta = abs(rawBPM - baselineBPM)
            if delta > configuration.maxDeltaJumpBPM {
                return recordRejection(
                    rawBPM: rawBPM,
                    timestamp: timestamp,
                    disposition: .rejectedSpikeJump(deltaBPM: delta)
                )
            }
        }

        // 4. Sample accepted -> update rolling median window and clear artifact state.
        acceptedWindow.append(rawBPM)
        if acceptedWindow.count > configuration.medianWindowSize {
            acceptedWindow.removeFirst(acceptedWindow.count - configuration.medianWindowSize)
        }

        lastAcceptedBPM = rawBPM
        lastAcceptedTimestamp = timestamp
        consecutiveArtifactCount = 0
        totalAcceptedCount += 1

        let medianBPM = Self.median(of: acceptedWindow)
        lastFilteredBPM = medianBPM

        return HeartRateFilterOutput(
            timestamp: timestamp,
            rawBPM: rawBPM,
            filteredBPM: medianBPM,
            disposition: .accepted,
            isWristArtifactSuspected: false,
            consecutiveArtifactCount: 0,
            triggeredReminder: nil
        )
    }

    /// Resets all heart-rate smoothing buffers, counters, and reminder history for a fresh workout.
    public mutating func reset() {
        acceptedWindow.removeAll(keepingCapacity: false)
        lastAcceptedBPM = nil
        lastAcceptedTimestamp = nil
        lastFilteredBPM = nil
        consecutiveArtifactCount = 0
        totalAcceptedCount = 0
        totalRejectedCount = 0
        activeExercise = nil
        activeReminder = nil
        remindedExerciseIDs.removeAll(keepingCapacity: false)
        reactiveArtifactReminderSentForCurrentExercise = false
    }

    // MARK: - Internal Helpers

    private mutating func recordRejection(
        rawBPM: Double,
        timestamp: TimeInterval,
        disposition: HeartRateSampleDisposition
    ) -> HeartRateFilterOutput {
        consecutiveArtifactCount += 1
        totalRejectedCount += 1

        var triggeredReminder: WristPlacementReminder?
        if consecutiveArtifactCount >= configuration.sustainedArtifactReminderThreshold,
           !reactiveArtifactReminderSentForCurrentExercise {
            reactiveArtifactReminderSentForCurrentExercise = true
            let exerciseID = activeExercise?.id
            if let exerciseID {
                remindedExerciseIDs.insert(exerciseID)
            }
            let reminder = WristPlacementReminder(
                id: "artifact-\(exerciseID ?? "general")-\(totalRejectedCount)",
                exerciseID: exerciseID,
                exerciseName: activeExercise?.name,
                reason: .sustainedWristArtifact,
                headline: "Check Watch Position",
                message: Self.wristPlacementGuidance
            )
            activeReminder = reminder
            triggeredReminder = reminder
        }

        return HeartRateFilterOutput(
            timestamp: timestamp,
            rawBPM: rawBPM,
            filteredBPM: lastFilteredBPM,
            disposition: disposition,
            isWristArtifactSuspected: true,
            consecutiveArtifactCount: consecutiveArtifactCount,
            triggeredReminder: triggeredReminder
        )
    }

    private static func median(of values: [Double]) -> Double {
        precondition(!values.isEmpty)
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) * 0.5
        }
        return sorted[mid]
    }
}
