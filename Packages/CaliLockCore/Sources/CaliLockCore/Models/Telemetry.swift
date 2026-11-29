import Foundation

/// Concrete anatomical joint key in normalized camera coordinates.
public enum BodyJointKey: String, Codable, Sendable, Equatable, Hashable, CaseIterable, CodingKeyRepresentable {
    case leftShoulder
    case rightShoulder
    case leftElbow
    case rightElbow
    case leftWrist
    case rightWrist
    case leftHip
    case rightHip
    case leftKnee
    case rightKnee
    case leftAnkle
    case rightAnkle
    case nose
    case neck
    case root

    /// Resolves a side-agnostic `GenericJoint` into a concrete `BodyJointKey` for the given side.
    public static func resolve(_ joint: GenericJoint, side: BodySide) -> BodyJointKey {
        switch (joint, side) {
        case (.shoulder, .left): .leftShoulder
        case (.shoulder, .right): .rightShoulder
        case (.elbow, .left): .leftElbow
        case (.elbow, .right): .rightElbow
        case (.wrist, .left): .leftWrist
        case (.wrist, .right): .rightWrist
        case (.hip, .left): .leftHip
        case (.hip, .right): .rightHip
        case (.knee, .left): .leftKnee
        case (.knee, .right): .rightKnee
        case (.ankle, .left): .leftAnkle
        case (.ankle, .right): .rightAnkle
        case (.nose, _): .nose
        case (.neck, _): .neck
        case (.root, _): .root
        }
    }
}

/// Normalized 2D/3D anatomical joint coordinate with detection confidence (`0...1`).
public struct JointPoint: Codable, Sendable, Equatable, Hashable {
    public let x: Double
    public let y: Double
    public let z: Double?
    public let confidence: Double

    public init(
        x: Double,
        y: Double,
        z: Double? = nil,
        confidence: Double = 1.0
    ) {
        self.x = x
        self.y = y
        self.z = z
        self.confidence = confidence
    }
}

/// Snapshot of all detected human body pose joints at a given monotonic timestamp (seconds).
public struct PoseFrame: Codable, Sendable, Equatable {
    public let timestamp: TimeInterval
    public let joints: [BodyJointKey: JointPoint]

    public init(
        timestamp: TimeInterval,
        joints: [BodyJointKey: JointPoint]
    ) {
        self.timestamp = timestamp
        self.joints = joints
    }

    /// Convenience lookup resolving a `GenericJoint` for a specified body side.
    public func joint(_ generic: GenericJoint, side: BodySide) -> JointPoint? {
        joints[BodyJointKey.resolve(generic, side: side)]
    }
}

/// Active biomechanical form deviation observed on a pose frame.
public struct FormFault: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let measuredAngleDeg: Double
    public let faultCue: String

    public init(
        id: String,
        measuredAngleDeg: Double,
        faultCue: String
    ) {
        self.id = id
        self.measuredAngleDeg = measuredAngleDeg
        self.faultCue = faultCue
    }
}

/// Current state-machine phase reported by `PoseEvaluating`.
public enum RepPhase: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case neutral
    case descending
    case bottom
    case ascending
    case holding
    case cadenceActive
    case occluded
}

/// Output of evaluating a single `PoseFrame` against an exercise's `VisionPoseSpec`.
public struct PoseFrameResult: Codable, Sendable, Equatable {
    public let timestamp: TimeInterval
    public let trackingMode: TrackingMode
    public let primaryAngleDeg: Double?
    public let phase: RepPhase
    public let repCount: Int
    public let repIncremented: Bool
    public let validHoldSeconds: TimeInterval
    public let cadenceCyclesPerMinute: Double
    public let activeFaults: [FormFault]
    public let frameQualityScore: Double
    public let isPoseVisible: Bool
    public let averageConfidence: Double

    public init(
        timestamp: TimeInterval,
        trackingMode: TrackingMode,
        primaryAngleDeg: Double? = nil,
        phase: RepPhase,
        repCount: Int = 0,
        repIncremented: Bool = false,
        validHoldSeconds: TimeInterval = 0,
        cadenceCyclesPerMinute: Double = 0,
        activeFaults: [FormFault] = [],
        frameQualityScore: Double = 0,
        isPoseVisible: Bool = true,
        averageConfidence: Double = 1.0
    ) {
        self.timestamp = timestamp
        self.trackingMode = trackingMode
        self.primaryAngleDeg = primaryAngleDeg
        self.phase = phase
        self.repCount = repCount
        self.repIncremented = repIncremented
        self.validHoldSeconds = validHoldSeconds
        self.cadenceCyclesPerMinute = cadenceCyclesPerMinute
        self.activeFaults = activeFaults
        self.frameQualityScore = frameQualityScore
        self.isPoseVisible = isPoseVisible
        self.averageConfidence = averageConfidence
    }
}

/// Live biometric packet streamed from Apple Watch (`HKWorkoutSession` + `CMMotionManager`).
public struct WatchTelemetrySample: Codable, Sendable, Equatable {
    public let timestamp: TimeInterval
    public let heartRateBPM: Double
    public let restingHeartRateBPM: Double?
    public let wristAccelRMS: Double
    public let activeKcal: Double
    public let isWristArtifactSuspected: Bool

    public init(
        timestamp: TimeInterval,
        heartRateBPM: Double,
        restingHeartRateBPM: Double? = nil,
        wristAccelRMS: Double,
        activeKcal: Double = 0,
        isWristArtifactSuspected: Bool = false
    ) {
        self.timestamp = timestamp
        self.heartRateBPM = heartRateBPM
        self.restingHeartRateBPM = restingHeartRateBPM
        self.wristAccelRMS = wristAccelRMS
        self.activeKcal = activeKcal
        self.isWristArtifactSuspected = isWristArtifactSuspected
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp
        case heartRateBPM
        case restingHeartRateBPM
        case wristAccelRMS
        case activeKcal
        case isWristArtifactSuspected
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.timestamp = try container.decode(TimeInterval.self, forKey: .timestamp)
        self.heartRateBPM = try container.decode(Double.self, forKey: .heartRateBPM)
        self.restingHeartRateBPM = try container.decodeIfPresent(Double.self, forKey: .restingHeartRateBPM)
        self.wristAccelRMS = try container.decode(Double.self, forKey: .wristAccelRMS)
        self.activeKcal = try container.decode(Double.self, forKey: .activeKcal)
        self.isWristArtifactSuspected = try container.decodeIfPresent(Bool.self, forKey: .isWristArtifactSuspected) ?? false
    }
}

/// Active sensor fusion operating mode based on live availability of Vision and Watch streams.
public enum SensorMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case bothActive
    case poseOnly
    case watchOnly
    case degradedUnavailable
}

/// Output snapshot produced by `HybridFusing` after combining Vision pose and Watch biometrics.
public struct FusionSnapshot: Codable, Sendable, Equatable {
    public let timestamp: TimeInterval
    public let sensorMode: SensorMode
    public let effectivePoseWeight: Double
    public let effectiveWatchWeight: Double
    public let poseQualityScore: Double
    public let biometricEffortScore: Double
    public let fusedScore: Double
    public let rollingAverageScore: Double
    public let elapsedValidSeconds: TimeInterval
    public let targetDurationSeconds: TimeInterval
    public let isUnlockThresholdMet: Bool
    public let statusBanner: String?
    public let isStationaryHRSpoofSuspected: Bool

    public init(
        timestamp: TimeInterval,
        sensorMode: SensorMode,
        effectivePoseWeight: Double,
        effectiveWatchWeight: Double,
        poseQualityScore: Double,
        biometricEffortScore: Double,
        fusedScore: Double,
        rollingAverageScore: Double,
        elapsedValidSeconds: TimeInterval,
        targetDurationSeconds: TimeInterval,
        isUnlockThresholdMet: Bool,
        statusBanner: String? = nil,
        isStationaryHRSpoofSuspected: Bool = false
    ) {
        self.timestamp = timestamp
        self.sensorMode = sensorMode
        self.effectivePoseWeight = effectivePoseWeight
        self.effectiveWatchWeight = effectiveWatchWeight
        self.poseQualityScore = poseQualityScore
        self.biometricEffortScore = biometricEffortScore
        self.fusedScore = fusedScore
        self.rollingAverageScore = rollingAverageScore
        self.elapsedValidSeconds = elapsedValidSeconds
        self.targetDurationSeconds = targetDurationSeconds
        self.isUnlockThresholdMet = isUnlockThresholdMet
        self.statusBanner = statusBanner
        self.isStationaryHRSpoofSuspected = isStationaryHRSpoofSuspected
    }
}
