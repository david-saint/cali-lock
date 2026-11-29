import Foundation

/// Adaptive dual-mode sensor fusion engine combining Vision pose quality (`PoseFrameResult`)
/// and Apple Watch biometric telemetry (`WatchTelemetrySample`) into a continuous unlock score:
///
///     S = w_pose * P_quality + w_watch * B_effort
///
/// Automatically re-weights on Watch disconnect (`poseOnly`) or Camera occlusion (`watchOnly`),
/// rejects stationary elevated-HR spoofing, and conservatively handles optical wrist-flexion artifacts.
public struct HybridFusionEngine: HybridFusing, Sendable {
    public let exercise: ExerciseSpec
    public let targetDurationSeconds: TimeInterval
    public let unlockScoreThreshold: Double
    public let defaultRestingHeartRateBPM: Double
    public let sensorStalenessTimeout: TimeInterval

    // MARK: - Status Banners

    public static let poseOnlyBanner = "Watch offline — Camera verification active"
    public static let watchOnlyBanner = "Camera occluded — Watch verification active"
    public static let degradedBanner = "Sensors unavailable — Step into camera view or wear Apple Watch"

    // MARK: - Internal State

    private struct ScoreSample: Sendable {
        let timestamp: TimeInterval
        let duration: TimeInterval
        let score: Double
    }

    private var lastPose: PoseFrameResult?
    private var lastPoseTimestamp: TimeInterval?
    private var isPoseExplicitlyOccluded: Bool = false

    private var lastWatch: WatchTelemetrySample?
    private var lastWatchTimestamp: TimeInterval?

    private var lastTimestamp: TimeInterval?
    private var lastActiveTimestamp: TimeInterval?
    private var elapsedValidSeconds: TimeInterval = 0.0
    private var scoreHistory: [ScoreSample] = []

    public init(
        exercise: ExerciseSpec,
        targetDurationSeconds: TimeInterval,
        unlockScoreThreshold: Double = 0.72,
        defaultRestingHeartRateBPM: Double = 65.0,
        sensorStalenessTimeout: TimeInterval = 4.0
    ) {
        self.exercise = exercise
        self.targetDurationSeconds = max(0.0, targetDurationSeconds)
        self.unlockScoreThreshold = Self.clamp01(unlockScoreThreshold)
        self.defaultRestingHeartRateBPM = max(30.0, defaultRestingHeartRateBPM)
        self.sensorStalenessTimeout = max(0.5, sensorStalenessTimeout)
    }

    // MARK: - HybridFusing

    public mutating func ingest(
        pose: PoseFrameResult?,
        watch: WatchTelemetrySample?,
        at timestamp: TimeInterval
    ) -> FusionSnapshot {
        // 1. Update cached live streams.
        if let pose {
            if pose.isPoseVisible && pose.phase != .occluded {
                lastPose = pose
                lastPoseTimestamp = timestamp
                isPoseExplicitlyOccluded = false
            } else {
                lastPose = nil
                lastPoseTimestamp = nil
                isPoseExplicitlyOccluded = true
            }
        }

        if let watch {
            lastWatch = watch
            lastWatchTimestamp = timestamp
        }

        // 2. Determine stream freshness against staleness timeout.
        let poseActive: Bool = {
            guard !isPoseExplicitlyOccluded,
                  lastPose != nil,
                  let poseTS = lastPoseTimestamp else {
                return false
            }
            let age = timestamp - poseTS
            return age >= 0 && age <= sensorStalenessTimeout
        }()

        let watchActive: Bool = {
            guard lastWatch != nil,
                  let watchTS = lastWatchTimestamp else {
                return false
            }
            let age = timestamp - watchTS
            return age >= 0 && age <= sensorStalenessTimeout
        }()

        // 3. Select operating mode, normalized weights, and status banner.
        let sensorMode: SensorMode
        let effectivePoseWeight: Double
        let effectiveWatchWeight: Double
        let statusBanner: String?

        switch (poseActive, watchActive) {
        case (true, true):
            sensorMode = .bothActive
            let (pw, ww) = calibratedWeights()
            effectivePoseWeight = pw
            effectiveWatchWeight = ww
            statusBanner = nil

        case (true, false):
            sensorMode = .poseOnly
            effectivePoseWeight = 1.0
            effectiveWatchWeight = 0.0
            statusBanner = Self.poseOnlyBanner

        case (false, true):
            sensorMode = .watchOnly
            effectivePoseWeight = 0.0
            effectiveWatchWeight = 1.0
            statusBanner = Self.watchOnlyBanner

        case (false, false):
            sensorMode = .degradedUnavailable
            effectivePoseWeight = 0.0
            effectiveWatchWeight = 0.0
            statusBanner = Self.degradedBanner
        }

        // 4. Score individual modalities.
        let poseQualityScore: Double = poseActive
            ? Self.clamp01(lastPose?.frameQualityScore ?? 0.0)
            : 0.0

        let biometricEval: (score: Double, spoofSuspected: Bool) = watchActive
            ? evaluateBiometricEffort(sample: lastWatch!)
            : (0.0, false)

        let biometricEffortScore = biometricEval.score
        let isStationaryHRSpoofSuspected = biometricEval.spoofSuspected

        let fusedScore = Self.clamp01(
            effectivePoseWeight * poseQualityScore + effectiveWatchWeight * biometricEffortScore
        )

        // 5. Accumulate valid elapsed time and update rolling score window.
        let dtFromLast: TimeInterval = {
            guard let prev = lastTimestamp, timestamp > prev else { return 0.0 }
            return timestamp - prev
        }()

        if sensorMode == .degradedUnavailable {
            // Pause valid time accumulation without polluting valid-work average.
            lastActiveTimestamp = nil
        } else {
            let isRejectedWatchOnlySpoof = (sensorMode == .watchOnly && isStationaryHRSpoofSuspected)

            if isRejectedWatchOnlySpoof {
                // Reject elapsed valid time credit during stationary Watch-only spoof,
                // while recording the zero score so the rolling average drops.
                lastActiveTimestamp = nil
                let cappedSpoofDuration = min(dtFromLast, sensorStalenessTimeout)
                recordScoreSample(timestamp: timestamp, duration: cappedSpoofDuration, score: 0.0)
            } else {
                let activeDelta: TimeInterval
                if let prevActive = lastActiveTimestamp {
                    if timestamp > prevActive {
                        let gap = timestamp - prevActive
                        if gap <= sensorStalenessTimeout {
                            activeDelta = gap
                            elapsedValidSeconds += activeDelta
                        } else {
                            // Do not credit unverified gaps (e.g. camera stall / app suspend);
                            // re-anchor cleanly at the new timestamp.
                            activeDelta = 0.0
                        }
                        lastActiveTimestamp = timestamp
                    } else {
                        activeDelta = 0.0
                    }
                } else {
                    activeDelta = 0.0
                    lastActiveTimestamp = timestamp
                }
                recordScoreSample(timestamp: timestamp, duration: activeDelta, score: fusedScore)
            }
        }

        if let prev = lastTimestamp {
            lastTimestamp = max(prev, timestamp)
        } else {
            lastTimestamp = timestamp
        }

        let rollingAverageScore = computeRollingAverageScore(at: timestamp)

        let epsilon = 1e-9
        let isUnlockThresholdMet: Bool
        if sensorMode == .degradedUnavailable {
            isUnlockThresholdMet = false
        } else if targetDurationSeconds <= 0 {
            isUnlockThresholdMet = !scoreHistory.isEmpty && (rollingAverageScore + epsilon >= unlockScoreThreshold)
        } else {
            isUnlockThresholdMet =
                (elapsedValidSeconds + epsilon >= targetDurationSeconds) &&
                (rollingAverageScore + epsilon >= unlockScoreThreshold)
        }

        return FusionSnapshot(
            timestamp: timestamp,
            sensorMode: sensorMode,
            effectivePoseWeight: effectivePoseWeight,
            effectiveWatchWeight: effectiveWatchWeight,
            poseQualityScore: poseQualityScore,
            biometricEffortScore: biometricEffortScore,
            fusedScore: fusedScore,
            rollingAverageScore: rollingAverageScore,
            elapsedValidSeconds: elapsedValidSeconds,
            targetDurationSeconds: targetDurationSeconds,
            isUnlockThresholdMet: isUnlockThresholdMet,
            statusBanner: statusBanner,
            isStationaryHRSpoofSuspected: isStationaryHRSpoofSuspected
        )
    }

    public mutating func reset() {
        lastPose = nil
        lastPoseTimestamp = nil
        isPoseExplicitlyOccluded = false

        lastWatch = nil
        lastWatchTimestamp = nil

        lastTimestamp = nil
        lastActiveTimestamp = nil
        elapsedValidSeconds = 0.0
        scoreHistory = []
    }

    // MARK: - Scoring & Weight Helpers

    private func calibratedWeights() -> (pose: Double, watch: Double) {
        let rawPose = max(0.0, exercise.watchSpec.poseWeight)
        let rawWatch = max(0.0, exercise.watchSpec.watchWeight)
        let total = rawPose + rawWatch
        guard total > 0.0 else { return (0.5, 0.5) }
        return (rawPose / total, rawWatch / total)
    }

    private func evaluateBiometricEffort(sample: WatchTelemetrySample) -> (score: Double, spoofSuspected: Bool) {
        guard sample.heartRateBPM.isFinite, sample.wristAccelRMS.isFinite else {
            return (0.0, false)
        }

        let restingHR: Double = {
            if let provided = sample.restingHeartRateBPM, provided.isFinite, provided > 0 {
                return provided
            }
            return defaultRestingHeartRateBPM
        }()

        let hrDelta = max(0.0, sample.heartRateBPM - restingHR)
        let targetHRDelta = max(1.0, exercise.watchSpec.targetHRDeltaOverRestingBPM)
        let hrRatio = hrDelta / targetHRDelta
        let hrScore = Self.clamp01(hrRatio)

        let minWristRMS = max(0.0, exercise.watchSpec.effectiveMinWristAccelRMS)
        let wristRMS = max(0.0, sample.wristAccelRMS)
        let meetsMotionFloor = wristRMS >= minWristRMS

        // Stationary HR spoof check: HR elevated >= 50% of target delta while wrist is stationary.
        if hrRatio >= 0.50 && !meetsMotionFloor {
            return (0.0, true)
        }

        var effortScore: Double
        if !meetsMotionFloor {
            // Low HR and below movement floor (genuinely idle / resting).
            let floorFraction = minWristRMS > 0 ? Self.clamp01(wristRMS / minWristRMS) : 0.0
            effortScore = Self.clamp01(hrScore * floorFraction * 0.25)
        } else {
            // Movement floor satisfied: combine HR lift (primary) with wrist motion intensity.
            // Requiring 70% HR + 30% motion ensures wrist-shaking at resting HR (~0.30) cannot unlock.
            let motionExcessDenom = max(0.5 * minWristRMS, 0.01)
            let motionBonus = Self.clamp01((wristRMS - minWristRMS) / motionExcessDenom)
            let motionScore = 0.75 + 0.25 * motionBonus
            effortScore = Self.clamp01(0.70 * hrScore + 0.30 * motionScore)
        }

        // Conservative handling of suspected optical wrist-flexion artifacts:
        // dampen biometric credit so untrusted optical spikes cannot unlock Watch-only.
        if sample.isWristArtifactSuspected {
            effortScore = min(effortScore * 0.50, 0.50)
        }

        return (Self.clamp01(effortScore), false)
    }

    private mutating func recordScoreSample(timestamp: TimeInterval, duration: TimeInterval, score: Double) {
        scoreHistory.append(
            ScoreSample(timestamp: timestamp, duration: max(0.0, duration), score: Self.clamp01(score))
        )

        let rollingWindow = max(targetDurationSeconds, 1.0)
        let cutoff = timestamp - rollingWindow
        if scoreHistory.count > 1 {
            scoreHistory.removeAll { $0.timestamp < cutoff }
        }
    }

    private func computeRollingAverageScore(at timestamp: TimeInterval) -> Double {
        guard !scoreHistory.isEmpty else { return 0.0 }

        let rollingWindow = max(targetDurationSeconds, 1.0)
        let cutoff = timestamp - rollingWindow
        let relevant = scoreHistory.filter { $0.timestamp >= cutoff }
        let samples = relevant.isEmpty ? [scoreHistory.last!] : relevant

        var weightedSum = 0.0
        var totalDuration = 0.0
        for sample in samples {
            weightedSum += sample.score * sample.duration
            totalDuration += sample.duration
        }

        if totalDuration > 0.0 {
            return Self.clamp01(weightedSum / totalDuration)
        } else {
            let unweightedSum = samples.reduce(0.0) { $0 + $1.score }
            return Self.clamp01(unweightedSum / Double(samples.count))
        }
    }

    private static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(1.0, max(0.0, value))
    }
}
