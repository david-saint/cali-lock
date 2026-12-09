import Foundation
import simd

/// Pure-math biomechanical pose evaluator implementing isotonic rep counting,
/// isometric hold timing, rhythmic cadence tracking, and per-frame form checks
/// against an exercise's `VisionPoseSpec`.
public struct PoseAngleEvaluator: PoseEvaluating, Sendable {
    public let spec: VisionPoseSpec

    // MARK: - Internal State

    private struct ResolvedTriplet: Sendable {
        let angleDeg: Double
        let averageConfidence: Double
    }

    private enum IsotonicState: Sendable {
        case neutral
        case descending
        case bottom
        case ascending
    }

    private enum CadenceTrend: Sendable {
        case unknown
        case rising
        case falling
    }

    // Shared tracking state
    private var lastFrameTimestamp: TimeInterval?
    private var lastPrimaryAngleDeg: Double?
    private var firstVisibleTimestamp: TimeInterval?

    // Isotonic rep state
    private var isotonicState: IsotonicState = .neutral
    private var hasSeenTopPosition: Bool = false
    private var lastAtTopTimestamp: TimeInterval?
    private var repStartTimestamp: TimeInterval?
    private var lastCompletedRepTimestamp: TimeInterval?
    private var repCount: Int = 0
    private var consecutiveRejectedAttempts: Int = 0

    // Isometric hold state
    private var validHoldSeconds: TimeInterval = 0
    private var lastValidHoldTimestamp: TimeInterval?

    // Rhythmic cadence state
    private var cadenceTrend: CadenceTrend = .unknown
    private var cadenceInitialMinAngle: Double?
    private var cadenceInitialMinTimestamp: TimeInterval?
    private var cadenceInitialMaxAngle: Double?
    private var cadenceInitialMaxTimestamp: TimeInterval?
    private var cadenceExtremeAngle: Double?
    private var cadenceExtremeTimestamp: TimeInterval?
    private var cadenceExtremaTimestamps: [TimeInterval] = []

    /// Maximum gap between consecutive valid isometric hold frames that may be credited
    /// toward `validHoldSeconds`. Larger gaps (e.g. camera stall or app suspend) re-anchor
    /// without crediting unverified time.
    public let maxHoldFrameGapSeconds: TimeInterval

    /// Rolling window duration (seconds) used to compute `cadenceCyclesPerMinute`.
    private let cadenceWindowSeconds: TimeInterval = 10.0

    /// Minimum spacing between confirmed extrema (prevents high-frequency sensor glitch spikes).
    private let minHalfCycleSeconds: TimeInterval = 0.15

    public init(
        spec: VisionPoseSpec,
        maxHoldFrameGapSeconds: TimeInterval = 2.0
    ) {
        self.spec = spec
        self.maxHoldFrameGapSeconds = max(0.1, maxHoldFrameGapSeconds)
    }

    // MARK: - Static Geometry

    /// Computes the interior angle (in degrees, `[0, 180]`) at vertex `b`
    /// formed by rays `b -> a` and `b -> c` using `simd` vectors.
    /// Uses 3D vectors (`SIMD3<Double>`) when all three points carry `z` coordinates,
    /// and 2D vectors (`SIMD2<Double>`) otherwise.
    /// Returns `0.0` safely for degenerate zero-length or non-finite inputs.
    public static func calculateAngle(a: JointPoint, b: JointPoint, c: JointPoint) -> Double {
        guard a.x.isFinite, a.y.isFinite,
              b.x.isFinite, b.y.isFinite,
              c.x.isFinite, c.y.isFinite else {
            return 0.0
        }

        let cosTheta: Double
        if let az = a.z, let bz = b.z, let cz = c.z,
           az.isFinite, bz.isFinite, cz.isFinite {
            let va = SIMD3<Double>(a.x, a.y, az)
            let vb = SIMD3<Double>(b.x, b.y, bz)
            let vc = SIMD3<Double>(c.x, c.y, cz)

            let ba = va - vb
            let bc = vc - vb
            let lenBA = simd_length(ba)
            let lenBC = simd_length(bc)
            guard lenBA > 1e-12, lenBC > 1e-12 else { return 0.0 }
            cosTheta = simd_dot(ba, bc) / (lenBA * lenBC)
        } else {
            let va = SIMD2<Double>(a.x, a.y)
            let vb = SIMD2<Double>(b.x, b.y)
            let vc = SIMD2<Double>(c.x, c.y)

            let ba = va - vb
            let bc = vc - vb
            let lenBA = simd_length(ba)
            let lenBC = simd_length(bc)
            guard lenBA > 1e-12, lenBC > 1e-12 else { return 0.0 }
            cosTheta = simd_dot(ba, bc) / (lenBA * lenBC)
        }

        guard cosTheta.isFinite else { return 0.0 }
        let clampedCos = min(1.0, max(-1.0, cosTheta))
        let degrees = acos(clampedCos) * (180.0 / .pi)
        return min(180.0, max(0.0, degrees))
    }

    // MARK: - PoseEvaluating

    public mutating func evaluate(frame: PoseFrame) -> PoseFrameResult {
        let timestamp = frame.timestamp
        defer {
            if let previous = lastFrameTimestamp {
                lastFrameTimestamp = max(previous, timestamp)
            } else {
                lastFrameTimestamp = timestamp
            }
        }

        guard let primary = resolveTriplet(spec.primaryTriplet, in: frame, mode: spec.sideSelection) else {
            // Pause active isometric hold accumulation cleanly across occlusion.
            lastValidHoldTimestamp = nil
            lastPrimaryAngleDeg = nil
            let occludedConfidence = observedPrimaryConfidence(in: frame)
            return PoseFrameResult(
                timestamp: timestamp,
                trackingMode: spec.trackingMode,
                primaryAngleDeg: nil,
                phase: .occluded,
                repCount: repCount,
                repIncremented: false,
                validHoldSeconds: validHoldSeconds,
                cadenceCyclesPerMinute: 0.0,
                activeFaults: [],
                frameQualityScore: 0.0,
                isPoseVisible: false,
                averageConfidence: occludedConfidence
            )
        }

        if firstVisibleTimestamp == nil {
            firstVisibleTimestamp = timestamp
        }

        let activeFaults = evaluateFormChecks(in: frame)
        let confidenceFactor = normalizedConfidenceFactor(primary.averageConfidence)

        let result: PoseFrameResult
        switch spec.trackingMode {
        case .isotonicRep:
            result = evaluateIsotonic(
                angleDeg: primary.angleDeg,
                averageConfidence: primary.averageConfidence,
                confidenceFactor: confidenceFactor,
                activeFaults: activeFaults,
                timestamp: timestamp
            )
        case .isometricHold:
            result = evaluateIsometricHold(
                angleDeg: primary.angleDeg,
                averageConfidence: primary.averageConfidence,
                confidenceFactor: confidenceFactor,
                activeFaults: activeFaults,
                timestamp: timestamp
            )
        case .rhythmicCadence:
            result = evaluateRhythmicCadence(
                angleDeg: primary.angleDeg,
                averageConfidence: primary.averageConfidence,
                confidenceFactor: confidenceFactor,
                activeFaults: activeFaults,
                timestamp: timestamp
            )
        }
        lastPrimaryAngleDeg = primary.angleDeg
        return result
    }

    public mutating func reset() {
        lastFrameTimestamp = nil
        lastPrimaryAngleDeg = nil
        firstVisibleTimestamp = nil

        isotonicState = .neutral
        hasSeenTopPosition = false
        lastAtTopTimestamp = nil
        repStartTimestamp = nil
        lastCompletedRepTimestamp = nil
        repCount = 0
        consecutiveRejectedAttempts = 0

        validHoldSeconds = 0
        lastValidHoldTimestamp = nil

        cadenceTrend = .unknown
        cadenceInitialMinAngle = nil
        cadenceInitialMinTimestamp = nil
        cadenceInitialMaxAngle = nil
        cadenceInitialMaxTimestamp = nil
        cadenceExtremeAngle = nil
        cadenceExtremeTimestamp = nil
        cadenceExtremaTimestamps = []
    }

    // MARK: - Tracking Mode Evaluators

    private mutating func evaluateIsotonic(
        angleDeg: Double,
        averageConfidence: Double,
        confidenceFactor: Double,
        activeFaults: [FormFault],
        timestamp: TimeInterval
    ) -> PoseFrameResult {
        let upThreshold = spec.upThresholdDeg ?? 155.0
        let downThreshold = spec.downThresholdDeg ?? 95.0
        let thresholdSpan = max(0.0, upThreshold - downThreshold)
        let hysteresis = min(max(0.0, spec.hysteresisDeg ?? 10.0), thresholdSpan * 0.45)
        let minRepDuration = max(0.0, spec.minRepDurationSec ?? 1.0)
        let maxRepDuration = max(minRepDuration, spec.maxRepDurationSec ?? 10.0)

        let descendTrigger = upThreshold - hysteresis
        let ascendTrigger = downThreshold + hysteresis

        let angularVelocityDegPerSec: Double = {
            guard let prevAngle = lastPrimaryAngleDeg,
                  let prevTimestamp = lastFrameTimestamp,
                  timestamp > prevTimestamp else {
                return 0.0
            }
            return (angleDeg - prevAngle) / (timestamp - prevTimestamp)
        }()

        var repIncremented = false

        if spec.startsFlexed {
            // Bottom-start isotonic exercises (e.g., W-Y reach, donkey kick, chair step-up) begin in the
            // flexed position (<= downThreshold), extend through >= upThreshold (turnaround `.bottom`),
            // and complete Rep 1 on returning to <= downThreshold.
            switch isotonicState {
            case .neutral:
                if angleDeg <= downThreshold {
                    hasSeenTopPosition = true
                    if lastAtTopTimestamp == nil || angularVelocityDegPerSec <= 5.0 {
                        lastAtTopTimestamp = timestamp
                    }
                } else if hasSeenTopPosition {
                    if angleDeg >= upThreshold {
                        // Sparse frame jumped directly from start into peak extension.
                        repStartTimestamp = lastAtTopTimestamp ?? timestamp
                        isotonicState = .bottom
                    } else if angleDeg >= ascendTrigger {
                        repStartTimestamp = lastAtTopTimestamp ?? timestamp
                        isotonicState = .ascending
                    } else if angularVelocityDegPerSec <= 5.0 {
                        // Holding steady in the deadband between downThreshold and ascendTrigger.
                        lastAtTopTimestamp = timestamp
                    }
                }

            case .ascending:
                if angleDeg >= upThreshold {
                    isotonicState = .bottom
                } else if angleDeg <= downThreshold {
                    // Returned to start without reaching full peak — shallow half-rep rejected.
                    isotonicState = .neutral
                    lastAtTopTimestamp = timestamp
                    repStartTimestamp = nil
                    consecutiveRejectedAttempts += 1
                }

            case .bottom:
                if angleDeg <= downThreshold {
                    // Sparse frame jumped directly from peak back to flexed start.
                    repIncremented = finalizeRepAttempt(
                        at: timestamp,
                        minDuration: minRepDuration,
                        maxDuration: maxRepDuration
                    )
                    isotonicState = .neutral
                    lastAtTopTimestamp = timestamp
                    repStartTimestamp = nil
                } else if angleDeg <= descendTrigger {
                    isotonicState = .descending
                }

            case .descending:
                if angleDeg <= downThreshold {
                    repIncremented = finalizeRepAttempt(
                        at: timestamp,
                        minDuration: minRepDuration,
                        maxDuration: maxRepDuration
                    )
                    isotonicState = .neutral
                    lastAtTopTimestamp = timestamp
                    repStartTimestamp = nil
                } else if angleDeg >= upThreshold {
                    // Extended back into peak before finishing the return.
                    isotonicState = .bottom
                }
            }
        } else {
            switch isotonicState {
            case .neutral:
                if angleDeg >= upThreshold {
                    hasSeenTopPosition = true
                    // Advance the rep-start anchor while stationary or extending at the top;
                    // freeze it as soon as deliberate downward flexion begins (> 5 deg/sec).
                    if lastAtTopTimestamp == nil || angularVelocityDegPerSec >= -5.0 {
                        lastAtTopTimestamp = timestamp
                    }
                } else if hasSeenTopPosition {
                    if angleDeg <= downThreshold {
                        // Sparse frame jumped directly from neutral into bottom.
                        repStartTimestamp = lastAtTopTimestamp ?? timestamp
                        isotonicState = .bottom
                    } else if angleDeg <= descendTrigger {
                        repStartTimestamp = lastAtTopTimestamp ?? timestamp
                        isotonicState = .descending
                    } else if angularVelocityDegPerSec >= -5.0 {
                        // Standing steady in the deadband between upThreshold and descendTrigger.
                        lastAtTopTimestamp = timestamp
                    }
                }

            case .descending:
                if angleDeg <= downThreshold {
                    isotonicState = .bottom
                } else if angleDeg >= upThreshold {
                    // Returned to top without reaching bottom depth — shallow half-rep rejected.
                    isotonicState = .neutral
                    lastAtTopTimestamp = timestamp
                    repStartTimestamp = nil
                    consecutiveRejectedAttempts += 1
                }

            case .bottom:
                if angleDeg >= upThreshold {
                    // Sparse frame jumped directly from bottom back to lockout.
                    repIncremented = finalizeRepAttempt(
                        at: timestamp,
                        minDuration: minRepDuration,
                        maxDuration: maxRepDuration
                    )
                    isotonicState = .neutral
                    lastAtTopTimestamp = timestamp
                    repStartTimestamp = nil
                } else if angleDeg >= ascendTrigger {
                    isotonicState = .ascending
                }

            case .ascending:
                if angleDeg >= upThreshold {
                    repIncremented = finalizeRepAttempt(
                        at: timestamp,
                        minDuration: minRepDuration,
                        maxDuration: maxRepDuration
                    )
                    isotonicState = .neutral
                    lastAtTopTimestamp = timestamp
                    repStartTimestamp = nil
                } else if angleDeg <= downThreshold {
                    // Dropped back into the bottom before finishing lockout.
                    isotonicState = .bottom
                }
            }
        }

        let phase: RepPhase
        switch isotonicState {
        case .neutral: phase = .neutral
        case .descending: phase = .descending
        case .bottom: phase = .bottom
        case .ascending: phase = .ascending
        }

        let activityScore = isotonicActivityScore(
            phase: phase,
            repIncremented: repIncremented,
            timestamp: timestamp,
            maxRepDuration: maxRepDuration
        )
        let formFactor = formAdherenceFactor(for: activeFaults)
        let qualityScore = Self.clamp01(activityScore * formFactor * confidenceFactor)

        return PoseFrameResult(
            timestamp: timestamp,
            trackingMode: .isotonicRep,
            primaryAngleDeg: angleDeg,
            phase: phase,
            repCount: repCount,
            repIncremented: repIncremented,
            validHoldSeconds: 0.0,
            cadenceCyclesPerMinute: 0.0,
            activeFaults: activeFaults,
            frameQualityScore: qualityScore,
            isPoseVisible: true,
            averageConfidence: averageConfidence
        )
    }

    private mutating func finalizeRepAttempt(
        at timestamp: TimeInterval,
        minDuration: TimeInterval,
        maxDuration: TimeInterval
    ) -> Bool {
        guard let start = repStartTimestamp else {
            consecutiveRejectedAttempts += 1
            return false
        }
        let duration = timestamp - start
        let epsilon = 1e-9
        if duration + epsilon >= minDuration && duration - epsilon <= maxDuration {
            repCount += 1
            lastCompletedRepTimestamp = timestamp
            consecutiveRejectedAttempts = 0
            return true
        } else {
            consecutiveRejectedAttempts += 1
            return false
        }
    }

    private func isotonicActivityScore(
        phase: RepPhase,
        repIncremented: Bool,
        timestamp: TimeInterval,
        maxRepDuration: TimeInterval
    ) -> Double {
        if repIncremented {
            return 1.0
        }

        // Suppress quality while user is repeatedly performing rejected shakes or half-reps
        // until they complete a valid rep.
        if consecutiveRejectedAttempts > 0 {
            return phase == .neutral ? 0.20 : 0.30
        }

        switch phase {
        case .bottom:
            if let start = repStartTimestamp, (timestamp - start) > maxRepDuration {
                return 0.25
            }
            return 1.0

        case .ascending:
            if let start = repStartTimestamp, (timestamp - start) > maxRepDuration {
                return 0.25
            }
            return 0.95

        case .descending:
            if let start = repStartTimestamp, (timestamp - start) > maxRepDuration {
                return 0.25
            }
            return 0.85

        case .neutral:
            if let lastRep = lastCompletedRepTimestamp {
                let idle = max(0.0, timestamp - lastRep)
                let grace = max(2.5, min(maxRepDuration, 4.0))
                if idle <= 2.0 {
                    return 0.90
                } else if idle <= grace {
                    let t = (idle - 2.0) / max(0.01, grace - 2.0)
                    return 0.90 - t * 0.55
                } else {
                    return 0.15
                }
            } else {
                let sinceStart = max(0.0, timestamp - (firstVisibleTimestamp ?? timestamp))
                if sinceStart <= 1.5 {
                    return 0.75
                } else if sinceStart <= 3.0 {
                    let t = (sinceStart - 1.5) / 1.5
                    return 0.75 - t * 0.60
                } else {
                    return 0.10
                }
            }

        case .holding, .cadenceActive, .occluded:
            return 0.0
        }
    }

    private mutating func evaluateIsometricHold(
        angleDeg: Double,
        averageConfidence: Double,
        confidenceFactor: Double,
        activeFaults: [FormFault],
        timestamp: TimeInterval
    ) -> PoseFrameResult {
        let minDeg = spec.holdMinValidDeg ?? 160.0
        let maxDeg = spec.holdMaxValidDeg ?? 185.0

        let isAligned = angleDeg >= minDeg && angleDeg <= maxDeg
        let hasCriticalFault = !activeFaults.isEmpty
        let isValidHold = isAligned && !hasCriticalFault

        let phase: RepPhase
        let qualityScore: Double

        if isValidHold {
            if let prev = lastValidHoldTimestamp {
                if timestamp > prev {
                    let delta = timestamp - prev
                    if delta <= maxHoldFrameGapSeconds {
                        validHoldSeconds += delta
                    }
                    lastValidHoldTimestamp = timestamp
                }
            } else {
                lastValidHoldTimestamp = timestamp
            }
            phase = .holding
            qualityScore = Self.clamp01(1.0 * confidenceFactor)
        } else {
            lastValidHoldTimestamp = nil
            phase = .neutral

            let formFactor = formAdherenceFactor(for: activeFaults)
            if !isAligned {
                let drift = angleDeg < minDeg ? (minDeg - angleDeg) : (angleDeg - maxDeg)
                let alignmentScore = max(0.0, 0.40 * (1.0 - min(drift / 25.0, 1.0)))
                qualityScore = Self.clamp01(alignmentScore * formFactor * confidenceFactor)
            } else {
                // Primary angle is aligned, but an active form fault blocks hold accumulation.
                let faultCappedScore = max(0.10, 0.45 - 0.15 * Double(max(0, activeFaults.count - 1)))
                qualityScore = Self.clamp01(faultCappedScore * confidenceFactor)
            }
        }

        return PoseFrameResult(
            timestamp: timestamp,
            trackingMode: .isometricHold,
            primaryAngleDeg: angleDeg,
            phase: phase,
            repCount: 0,
            repIncremented: false,
            validHoldSeconds: validHoldSeconds,
            cadenceCyclesPerMinute: 0.0,
            activeFaults: activeFaults,
            frameQualityScore: qualityScore,
            isPoseVisible: true,
            averageConfidence: averageConfidence
        )
    }

    private mutating func evaluateRhythmicCadence(
        angleDeg: Double,
        averageConfidence: Double,
        confidenceFactor: Double,
        activeFaults: [FormFault],
        timestamp: TimeInterval
    ) -> PoseFrameResult {
        let minAmplitude = max(1.0, spec.cadenceAmplitudeMinDeg ?? 20.0)
        let targetCPM = Self.targetCadenceCPM(spec)

        // ZigZag hysteresis extremum detector: confirms peaks and troughs only when
        // the signal reverses by at least `cadenceAmplitudeMinDeg`.
        // In `.unknown`, tracks both running min and running max so oscillations that start
        // near their midpoint with `minAmplitude <= peakToPeak < 2 * minAmplitude` still lock on.
        switch cadenceTrend {
        case .unknown:
            if let initMin = cadenceInitialMinAngle, let initMax = cadenceInitialMaxAngle {
                if angleDeg < initMin {
                    cadenceInitialMinAngle = angleDeg
                    cadenceInitialMinTimestamp = timestamp
                }
                if angleDeg > initMax {
                    cadenceInitialMaxAngle = angleDeg
                    cadenceInitialMaxTimestamp = timestamp
                }

                if let minAngle = cadenceInitialMinAngle,
                   let minTime = cadenceInitialMinTimestamp,
                   angleDeg - minAngle >= minAmplitude {
                    // Confirmed trough at `minTime`, now rising.
                    recordCadenceExtremum(at: minTime)
                    cadenceTrend = .rising
                    cadenceExtremeAngle = angleDeg
                    cadenceExtremeTimestamp = timestamp
                } else if let maxAngle = cadenceInitialMaxAngle,
                          let maxTime = cadenceInitialMaxTimestamp,
                          maxAngle - angleDeg >= minAmplitude {
                    // Confirmed peak at `maxTime`, now falling.
                    recordCadenceExtremum(at: maxTime)
                    cadenceTrend = .falling
                    cadenceExtremeAngle = angleDeg
                    cadenceExtremeTimestamp = timestamp
                }
            } else {
                cadenceInitialMinAngle = angleDeg
                cadenceInitialMinTimestamp = timestamp
                cadenceInitialMaxAngle = angleDeg
                cadenceInitialMaxTimestamp = timestamp
            }

        case .rising:
            if let extreme = cadenceExtremeAngle, let extremeTime = cadenceExtremeTimestamp {
                if angleDeg > extreme {
                    cadenceExtremeAngle = angleDeg
                    cadenceExtremeTimestamp = timestamp
                } else if extreme - angleDeg >= minAmplitude {
                    // Confirmed peak at `extremeTime`, reversed into falling.
                    recordCadenceExtremum(at: extremeTime)
                    cadenceTrend = .falling
                    cadenceExtremeAngle = angleDeg
                    cadenceExtremeTimestamp = timestamp
                }
            } else {
                cadenceExtremeAngle = angleDeg
                cadenceExtremeTimestamp = timestamp
            }

        case .falling:
            if let extreme = cadenceExtremeAngle, let extremeTime = cadenceExtremeTimestamp {
                if angleDeg < extreme {
                    cadenceExtremeAngle = angleDeg
                    cadenceExtremeTimestamp = timestamp
                } else if angleDeg - extreme >= minAmplitude {
                    // Confirmed trough at `extremeTime`, reversed into rising.
                    recordCadenceExtremum(at: extremeTime)
                    cadenceTrend = .rising
                    cadenceExtremeAngle = angleDeg
                    cadenceExtremeTimestamp = timestamp
                }
            } else {
                cadenceExtremeAngle = angleDeg
                cadenceExtremeTimestamp = timestamp
            }
        }

        // Prune extrema outside the rolling window.
        let windowCutoff = timestamp - cadenceWindowSeconds
        cadenceExtremaTimestamps.removeAll { $0 < windowCutoff }

        let staleTimeout = max(2.5, (60.0 / targetCPM) * 2.0)
        let cpm = computeRollingCadenceCPM(at: timestamp, staleTimeout: staleTimeout)

        let phase: RepPhase = cpm > 0.0 ? .cadenceActive : .neutral
        let cadenceQuality = cadenceQualityScore(cpm: cpm, targetCPM: targetCPM)
        let formFactor = formAdherenceFactor(for: activeFaults)
        let qualityScore = Self.clamp01(cadenceQuality * formFactor * confidenceFactor)

        return PoseFrameResult(
            timestamp: timestamp,
            trackingMode: .rhythmicCadence,
            primaryAngleDeg: angleDeg,
            phase: phase,
            repCount: 0,
            repIncremented: false,
            validHoldSeconds: 0.0,
            cadenceCyclesPerMinute: cpm,
            activeFaults: activeFaults,
            frameQualityScore: qualityScore,
            isPoseVisible: true,
            averageConfidence: averageConfidence
        )
    }

    private mutating func recordCadenceExtremum(at extremumTimestamp: TimeInterval) {
        if let last = cadenceExtremaTimestamps.last {
            guard extremumTimestamp - last >= minHalfCycleSeconds else { return }
        }
        cadenceExtremaTimestamps.append(extremumTimestamp)
    }

    private func computeRollingCadenceCPM(at timestamp: TimeInterval, staleTimeout: TimeInterval) -> Double {
        guard cadenceExtremaTimestamps.count >= 2,
              let first = cadenceExtremaTimestamps.first,
              let last = cadenceExtremaTimestamps.last else {
            return 0.0
        }

        let sinceLast = max(0.0, timestamp - last)
        guard sinceLast <= staleTimeout else {
            return 0.0
        }

        let halfCycles = Double(cadenceExtremaTimestamps.count - 1)
        let fullCycles = halfCycles * 0.5
        let extremaSpan = last - first
        guard extremaSpan > 0 else { return 0.0 }

        let avgHalfPeriod = extremaSpan / halfCycles
        // Smoothly decay cadence if the user slows down or stops before hitting staleTimeout.
        let effectiveSpan = sinceLast > (avgHalfPeriod * 1.5)
            ? max(extremaSpan, timestamp - first)
            : extremaSpan

        return (fullCycles / effectiveSpan) * 60.0
    }

    /// Cadence-to-target ratios that score full marks: a little slow through clearly brisk.
    public static let fullScoreCadenceBand: ClosedRange<Double> = 0.85...1.50

    /// Whether a rhythmic station's live cadence is on target, i.e. inside the full-score band of the spec's target
    /// rate. The app's on-target highlight uses this, so it never shows a pass the form score does not give.
    public static func isCadenceInTarget(_ cpm: Double?, spec: VisionPoseSpec?) -> Bool {
        guard let cpm else { return false }
        return fullScoreCadenceBand.contains(cpm / targetCadenceCPM(spec))
    }

    private static func targetCadenceCPM(_ spec: VisionPoseSpec?) -> Double {
        max(1.0, spec?.targetCadenceCyclesPerMin ?? 60.0)
    }

    private func cadenceQualityScore(cpm: Double, targetCPM: Double) -> Double {
        guard cpm > 0.0 else { return 0.0 }
        let ratio = cpm / targetCPM
        let band = Self.fullScoreCadenceBand
        if ratio < band.lowerBound {
            return Self.clamp01(ratio / band.lowerBound)
        } else if ratio <= band.upperBound {
            return 1.0
        } else {
            return max(0.30, 1.0 - (ratio - band.upperBound) * 0.50)
        }
    }

    // MARK: - Joint Resolution & Form Checks

    private func resolveSingleSide(
        _ triplet: [GenericJoint],
        side: BodySide,
        in frame: PoseFrame
    ) -> ResolvedTriplet? {
        guard triplet.count == 3 else { return nil }
        guard let a = frame.joint(triplet[0], side: side),
              let b = frame.joint(triplet[1], side: side),
              let c = frame.joint(triplet[2], side: side) else {
            return nil
        }

        let minConf = spec.minJointConfidence
        guard a.confidence >= minConf,
              b.confidence >= minConf,
              c.confidence >= minConf,
              a.x.isFinite, a.y.isFinite,
              b.x.isFinite, b.y.isFinite,
              c.x.isFinite, c.y.isFinite else {
            return nil
        }

        let angle = Self.calculateAngle(a: a, b: b, c: c)
        let avgConf = Self.clamp01((a.confidence + b.confidence + c.confidence) / 3.0)
        return ResolvedTriplet(angleDeg: angle, averageConfidence: avgConf)
    }

    private func resolveTriplet(
        _ triplet: [GenericJoint],
        in frame: PoseFrame,
        mode: SideSelection
    ) -> ResolvedTriplet? {
        guard triplet.count == 3 else { return nil }

        switch mode {
        case .left:
            return resolveSingleSide(triplet, side: .left, in: frame)

        case .right:
            return resolveSingleSide(triplet, side: .right, in: frame)

        case .higherConfidence:
            let left = resolveSingleSide(triplet, side: .left, in: frame)
            let right = resolveSingleSide(triplet, side: .right, in: frame)
            switch (left, right) {
            case let (l?, r?):
                return l.averageConfidence >= r.averageConfidence ? l : r
            case let (l?, nil):
                return l
            case let (nil, r?):
                return r
            case (nil, nil):
                return nil
            }

        case .both:
            guard let left = resolveSingleSide(triplet, side: .left, in: frame),
                  let right = resolveSingleSide(triplet, side: .right, in: frame) else {
                return nil
            }
            return ResolvedTriplet(
                angleDeg: (left.angleDeg + right.angleDeg) * 0.5,
                averageConfidence: (left.averageConfidence + right.averageConfidence) * 0.5
            )

        case .bilateralAverage:
            let left = resolveSingleSide(triplet, side: .left, in: frame)
            let right = resolveSingleSide(triplet, side: .right, in: frame)
            switch (left, right) {
            case let (l?, r?):
                return ResolvedTriplet(
                    angleDeg: (l.angleDeg + r.angleDeg) * 0.5,
                    averageConfidence: (l.averageConfidence + r.averageConfidence) * 0.5
                )
            case let (l?, nil):
                return l
            case let (nil, r?):
                return r
            case (nil, nil):
                return nil
            }
        }
    }

    private func evaluateFormChecks(in frame: PoseFrame) -> [FormFault] {
        var faults: [FormFault] = []

        for rule in spec.formChecks {
            guard rule.triplet.count == 3 else { continue }

            switch spec.sideSelection {
            case .both:
                let left = resolveSingleSide(rule.triplet, side: .left, in: frame)
                let right = resolveSingleSide(rule.triplet, side: .right, in: frame)
                let candidates = [left, right].compactMap { $0 }
                guard !candidates.isEmpty else { continue }

                // Report the side with the largest out-of-bounds deviation if either side fails.
                var worstViolation: (angle: Double, deviation: Double)?
                for candidate in candidates {
                    let deviation = angleDeviation(
                        candidate.angleDeg,
                        minValid: rule.minValidDeg,
                        maxValid: rule.maxValidDeg
                    )
                    if deviation > 0 {
                        if let existing = worstViolation {
                            if deviation > existing.deviation {
                                worstViolation = (candidate.angleDeg, deviation)
                            }
                        } else {
                            worstViolation = (candidate.angleDeg, deviation)
                        }
                    }
                }
                if let violation = worstViolation {
                    faults.append(
                        FormFault(
                            id: rule.id,
                            measuredAngleDeg: violation.angle,
                            faultCue: rule.faultCue
                        )
                    )
                }

            case .left, .right, .higherConfidence, .bilateralAverage:
                guard let resolved = resolveTriplet(rule.triplet, in: frame, mode: spec.sideSelection) else {
                    continue
                }
                if resolved.angleDeg < rule.minValidDeg || resolved.angleDeg > rule.maxValidDeg {
                    faults.append(
                        FormFault(
                            id: rule.id,
                            measuredAngleDeg: resolved.angleDeg,
                            faultCue: rule.faultCue
                        )
                    )
                }
            }
        }

        return faults
    }

    private func angleDeviation(_ angle: Double, minValid: Double, maxValid: Double) -> Double {
        if angle < minValid {
            return minValid - angle
        } else if angle > maxValid {
            return angle - maxValid
        }
        return 0.0
    }

    private func formAdherenceFactor(for faults: [FormFault]) -> Double {
        guard !faults.isEmpty else { return 1.0 }
        var totalPenalty = 0.0
        for fault in faults {
            if let rule = spec.formChecks.first(where: { $0.id == fault.id }) {
                let deviation = angleDeviation(
                    fault.measuredAngleDeg,
                    minValid: rule.minValidDeg,
                    maxValid: rule.maxValidDeg
                )
                let severityExtra = min(0.20, (deviation / 25.0) * 0.20)
                totalPenalty += 0.30 + severityExtra
            } else {
                totalPenalty += 0.35
            }
        }
        return max(0.10, 1.0 - totalPenalty)
    }

    private func normalizedConfidenceFactor(_ averageConfidence: Double) -> Double {
        let minConf = Self.clamp01(spec.minJointConfidence)
        let denom = max(0.01, 1.0 - minConf)
        let normalized = Self.clamp01((averageConfidence - minConf) / denom)
        return 0.90 + 0.10 * normalized
    }

    private func observedPrimaryConfidence(in frame: PoseFrame) -> Double {
        guard spec.primaryTriplet.count == 3 else { return 0.0 }

        func meanConfidence(for side: BodySide) -> Double {
            let sum = spec.primaryTriplet.reduce(0.0) { partial, joint in
                let conf = frame.joint(joint, side: side)?.confidence ?? 0.0
                return partial + Self.clamp01(conf)
            }
            return sum / 3.0
        }

        switch spec.sideSelection {
        case .left:
            return meanConfidence(for: .left)
        case .right:
            return meanConfidence(for: .right)
        case .higherConfidence:
            return max(meanConfidence(for: .left), meanConfidence(for: .right))
        case .both, .bilateralAverage:
            return (meanConfidence(for: .left) + meanConfidence(for: .right)) * 0.5
        }
    }

    private static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(1.0, max(0.0, value))
    }
}
