import Foundation

/// High-level calisthenics movement patterns used to rotate load and enforce
/// 48-hour recovery between heavy sessions.
public enum MovementPattern: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case push
    case pull
    case squat
    case hinge
    case core
    case cardioMobility

    /// Human-readable display label for coaching and planning surfaces.
    public var displayName: String {
        switch self {
        case .push: "Push"
        case .pull: "Pull & Posture"
        case .squat: "Squat"
        case .hinge: "Hinge"
        case .core: "Core"
        case .cardioMobility: "Cardio & Mobility"
        }
    }

    /// Indicates whether this pattern counts as a primary strength pattern subject to
    /// 48-hour recovery rotation between anchor sessions.
    public var isStrengthPattern: Bool {
        self != .cardioMobility
    }
}

/// Optional equipment requirements for an exercise.
public enum EquipmentFlag: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case none
    case pullUpBar
    case parallettes

    /// Returns `true` for optional gear (`pullUpBar`, `parallettes`) that must be
    /// explicitly enabled by the user and gated behind tendon adaptation.
    public var requiresOptionalGear: Bool {
        switch self {
        case .none: false
        case .pullUpBar, .parallettes: true
        }
    }
}

/// Side-agnostic anatomical landmarks referenced in `CalisthenicsCatalog.json`.
public enum GenericJoint: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case shoulder
    case elbow
    case wrist
    case hip
    case knee
    case ankle
    case neck
    case nose
    case root

    /// Whether this joint has distinct left and right anatomical sides.
    public var isBilateral: Bool {
        switch self {
        case .shoulder, .elbow, .wrist, .hip, .knee, .ankle:
            true
        case .neck, .nose, .root:
            false
        }
    }
}

/// Left or right side of the body for resolving bilateral joints.
public enum BodySide: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case left
    case right
}

/// Expected camera orientation relative to the user for optimal Vision tracking.
public enum CameraView: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case side
    case front
    case frontOrSide
    case diagonal
}

/// Biomechanical evaluation strategy for an exercise.
public enum TrackingMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case isotonicRep
    case isometricHold
    case rhythmicCadence
}

/// Rule specifying which side(s) of bilateral joint triplets to evaluate.
public enum SideSelection: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case higherConfidence
    case both
    case left
    case right
    case bilateralAverage
}

/// Risk of optical heart-rate distortion from wrist flexion or isometric grip tension.
public enum WristFlexionArtifactRisk: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case low
    case medium
    case high
}

/// Expected wrist accelerometer RMS activity band for an exercise.
public enum WristAccelBand: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case minimal
    case lowCyclic = "low_cyclic"
    case moderateCyclic = "moderate_cyclic"
    case highCyclic = "high_cyclic"
    case dynamic

    /// Fallback minimum wrist accelerometer RMS threshold (in G) used when an exercise
    /// does not specify an explicit `minWristAccelRMS`.
    public var defaultMinWristAccelRMS: Double {
        switch self {
        case .minimal: 0.02
        case .lowCyclic: 0.08
        case .moderateCyclic: 0.15
        case .highCyclic: 0.25
        case .dynamic: 0.35
        }
    }
}

/// Secondary joint-angle constraint checked on each frame to detect form faults.
public struct FormCheckRule: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let triplet: [GenericJoint]
    public let minValidDeg: Double
    public let maxValidDeg: Double
    public let faultCue: String

    public init(
        id: String,
        triplet: [GenericJoint],
        minValidDeg: Double,
        maxValidDeg: Double,
        faultCue: String
    ) {
        self.id = id
        self.triplet = triplet
        self.minValidDeg = minValidDeg
        self.maxValidDeg = maxValidDeg
        self.faultCue = faultCue
    }
}

/// Machine-readable Apple Vision joint-angle specification for an exercise.
public struct VisionPoseSpec: Codable, Sendable, Equatable, Hashable {
    public let cameraView: CameraView
    public let trackingMode: TrackingMode
    public let primaryTriplet: [GenericJoint]
    public let sideSelection: SideSelection
    public let upThresholdDeg: Double?
    public let downThresholdDeg: Double?
    public let hysteresisDeg: Double?
    public let minRepDurationSec: Double?
    public let maxRepDurationSec: Double?
    public let holdMinValidDeg: Double?
    public let holdMaxValidDeg: Double?
    public let targetCadenceCyclesPerMin: Double?
    public let cadenceAmplitudeMinDeg: Double?
    public let formChecks: [FormCheckRule]
    public let minJointConfidence: Double
    public let startsFlexed: Bool

    public init(
        cameraView: CameraView,
        trackingMode: TrackingMode,
        primaryTriplet: [GenericJoint],
        sideSelection: SideSelection,
        upThresholdDeg: Double? = nil,
        downThresholdDeg: Double? = nil,
        hysteresisDeg: Double? = nil,
        minRepDurationSec: Double? = nil,
        maxRepDurationSec: Double? = nil,
        holdMinValidDeg: Double? = nil,
        holdMaxValidDeg: Double? = nil,
        targetCadenceCyclesPerMin: Double? = nil,
        cadenceAmplitudeMinDeg: Double? = nil,
        formChecks: [FormCheckRule] = [],
        minJointConfidence: Double = 0.55,
        startsFlexed: Bool = false
    ) {
        self.cameraView = cameraView
        self.trackingMode = trackingMode
        self.primaryTriplet = primaryTriplet
        self.sideSelection = sideSelection
        self.upThresholdDeg = upThresholdDeg
        self.downThresholdDeg = downThresholdDeg
        self.hysteresisDeg = hysteresisDeg
        self.minRepDurationSec = minRepDurationSec
        self.maxRepDurationSec = maxRepDurationSec
        self.holdMinValidDeg = holdMinValidDeg
        self.holdMaxValidDeg = holdMaxValidDeg
        self.targetCadenceCyclesPerMin = targetCadenceCyclesPerMin
        self.cadenceAmplitudeMinDeg = cadenceAmplitudeMinDeg
        self.formChecks = formChecks
        self.minJointConfidence = minJointConfidence
        self.startsFlexed = startsFlexed
    }

    private enum CodingKeys: String, CodingKey {
        case cameraView
        case trackingMode
        case primaryTriplet
        case sideSelection
        case upThresholdDeg
        case downThresholdDeg
        case hysteresisDeg
        case minRepDurationSec
        case maxRepDurationSec
        case holdMinValidDeg
        case holdMaxValidDeg
        case targetCadenceCyclesPerMin
        case cadenceAmplitudeMinDeg
        case formChecks
        case minJointConfidence
        case startsFlexed
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.cameraView = try container.decode(CameraView.self, forKey: .cameraView)
        self.trackingMode = try container.decode(TrackingMode.self, forKey: .trackingMode)
        self.primaryTriplet = try container.decode([GenericJoint].self, forKey: .primaryTriplet)
        self.sideSelection = try container.decode(SideSelection.self, forKey: .sideSelection)
        self.upThresholdDeg = try container.decodeIfPresent(Double.self, forKey: .upThresholdDeg)
        self.downThresholdDeg = try container.decodeIfPresent(Double.self, forKey: .downThresholdDeg)
        self.hysteresisDeg = try container.decodeIfPresent(Double.self, forKey: .hysteresisDeg)
        self.minRepDurationSec = try container.decodeIfPresent(Double.self, forKey: .minRepDurationSec)
        self.maxRepDurationSec = try container.decodeIfPresent(Double.self, forKey: .maxRepDurationSec)
        self.holdMinValidDeg = try container.decodeIfPresent(Double.self, forKey: .holdMinValidDeg)
        self.holdMaxValidDeg = try container.decodeIfPresent(Double.self, forKey: .holdMaxValidDeg)
        self.targetCadenceCyclesPerMin = try container.decodeIfPresent(Double.self, forKey: .targetCadenceCyclesPerMin)
        self.cadenceAmplitudeMinDeg = try container.decodeIfPresent(Double.self, forKey: .cadenceAmplitudeMinDeg)
        self.formChecks = try container.decodeIfPresent([FormCheckRule].self, forKey: .formChecks) ?? []
        self.minJointConfidence = try container.decode(Double.self, forKey: .minJointConfidence)
        self.startsFlexed = try container.decodeIfPresent(Bool.self, forKey: .startsFlexed) ?? false
    }
}

/// Physiological and biometric fusion parameters for Apple Watch verification.
public struct WatchBiometricSpec: Codable, Sendable, Equatable, Hashable {
    public let expectedMET: Double
    public let poseWeight: Double
    public let watchWeight: Double
    public let targetHRDeltaOverRestingBPM: Double
    public let wristFlexionArtifactRisk: WristFlexionArtifactRisk
    public let expectedWristAccelBand: WristAccelBand
    public let minWristAccelRMS: Double?

    public init(
        expectedMET: Double,
        poseWeight: Double,
        watchWeight: Double,
        targetHRDeltaOverRestingBPM: Double,
        wristFlexionArtifactRisk: WristFlexionArtifactRisk,
        expectedWristAccelBand: WristAccelBand,
        minWristAccelRMS: Double? = nil
    ) {
        self.expectedMET = expectedMET
        self.poseWeight = poseWeight
        self.watchWeight = watchWeight
        self.targetHRDeltaOverRestingBPM = targetHRDeltaOverRestingBPM
        self.wristFlexionArtifactRisk = wristFlexionArtifactRisk
        self.expectedWristAccelBand = expectedWristAccelBand
        self.minWristAccelRMS = minWristAccelRMS
    }

    /// Minimum wrist accelerometer RMS used for stationary-HR spoof rejection,
    /// falling back to the band's default threshold when `minWristAccelRMS` is `nil`.
    public var effectiveMinWristAccelRMS: Double {
        minWristAccelRMS ?? expectedWristAccelBand.defaultMinWristAccelRMS
    }
}

/// Framing guidance and voice/text form cues for an exercise.
public struct CoachingGuidance: Codable, Sendable, Equatable, Hashable {
    public let framingCue: String
    public let cues: [String]

    public init(framingCue: String, cues: [String]) {
        self.framingCue = framingCue
        self.cues = cues
    }
}

/// Complete specification of a curated calisthenics exercise in `CalisthenicsCatalog`.
public struct ExerciseSpec: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let pattern: MovementPattern
    public let tier: Int
    public let equipment: [EquipmentFlag]
    public let quietApartmentSafe: Bool
    public let requiresFloorMat: Bool
    public let minWeeksTendonPrep: Int
    public let regressionId: String?
    public let progressionId: String?
    public let isActiveRecovery: Bool
    public let visionSpec: VisionPoseSpec
    public let watchSpec: WatchBiometricSpec
    public let coaching: CoachingGuidance

    public init(
        id: String,
        name: String,
        pattern: MovementPattern,
        tier: Int,
        equipment: [EquipmentFlag],
        quietApartmentSafe: Bool,
        requiresFloorMat: Bool,
        minWeeksTendonPrep: Int,
        regressionId: String? = nil,
        progressionId: String? = nil,
        isActiveRecovery: Bool = false,
        visionSpec: VisionPoseSpec,
        watchSpec: WatchBiometricSpec,
        coaching: CoachingGuidance
    ) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.tier = tier
        self.equipment = equipment
        self.quietApartmentSafe = quietApartmentSafe
        self.requiresFloorMat = requiresFloorMat
        self.minWeeksTendonPrep = minWeeksTendonPrep
        self.regressionId = regressionId
        self.progressionId = progressionId
        self.isActiveRecovery = isActiveRecovery
        self.visionSpec = visionSpec
        self.watchSpec = watchSpec
        self.coaching = coaching
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case pattern
        case tier
        case equipment
        case quietApartmentSafe
        case requiresFloorMat
        case minWeeksTendonPrep
        case regressionId
        case progressionId
        case isActiveRecovery
        case visionSpec
        case watchSpec
        case coaching
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.pattern = try container.decode(MovementPattern.self, forKey: .pattern)
        self.tier = try container.decode(Int.self, forKey: .tier)
        self.equipment = try container.decode([EquipmentFlag].self, forKey: .equipment)
        self.quietApartmentSafe = try container.decode(Bool.self, forKey: .quietApartmentSafe)
        self.requiresFloorMat = try container.decode(Bool.self, forKey: .requiresFloorMat)
        self.minWeeksTendonPrep = try container.decode(Int.self, forKey: .minWeeksTendonPrep)
        self.regressionId = try container.decodeIfPresent(String.self, forKey: .regressionId)
        self.progressionId = try container.decodeIfPresent(String.self, forKey: .progressionId)
        self.isActiveRecovery = try container.decodeIfPresent(Bool.self, forKey: .isActiveRecovery) ?? false
        self.visionSpec = try container.decode(VisionPoseSpec.self, forKey: .visionSpec)
        self.watchSpec = try container.decode(WatchBiometricSpec.self, forKey: .watchSpec)
        self.coaching = try container.decode(CoachingGuidance.self, forKey: .coaching)
    }

    /// Returns `true` if this exercise requires optional gear such as a pull-up bar or parallettes.
    public var requiresOptionalGear: Bool {
        equipment.contains(where: \.requiresOptionalGear)
    }

    /// Returns `true` if the user satisfies all equipment, apartment-quiet, floor-mat,
    /// and tendon-prep prerequisites for this exercise.
    public func isEligible(
        for equipmentConfig: UserEquipmentConfig,
        weeksTendonPrep: Int
    ) -> Bool {
        guard weeksTendonPrep >= minWeeksTendonPrep else { return false }
        guard equipmentConfig.supports(equipment) else { return false }
        if equipmentConfig.quietApartmentOnly && !quietApartmentSafe {
            return false
        }
        if !equipmentConfig.hasFloorMat && requiresFloorMat {
            return false
        }
        return true
    }
}

/// Errors thrown while loading the bundled or external calisthenics catalog.
public enum CatalogError: Error, Sendable, Equatable, LocalizedError {
    case bundledResourceNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .bundledResourceNotFound(let resourceName):
            "Bundled catalog resource '\(resourceName)' could not be located in CaliLockCore."
        }
    }
}

/// Root container for `CalisthenicsCatalog.json`, with lookup and filtering helpers.
public struct CalisthenicsCatalog: Codable, Sendable, Equatable {
    public let version: String
    public let exercises: [ExerciseSpec]

    public init(version: String, exercises: [ExerciseSpec]) {
        self.version = version
        self.exercises = exercises
    }

    /// Loads and decodes the bundled `CalisthenicsCatalog.json` resource from `Bundle.module`.
    public static func loadBundled() throws -> CalisthenicsCatalog {
        guard let url = Bundle.module.url(forResource: "CalisthenicsCatalog", withExtension: "json") else {
            throw CatalogError.bundledResourceNotFound("CalisthenicsCatalog.json")
        }
        let data = try Data(contentsOf: url)
        return try load(from: data)
    }

    /// Decodes a `CalisthenicsCatalog` from raw UTF-8 JSON data.
    public static func load(from data: Data) throws -> CalisthenicsCatalog {
        let decoder = JSONDecoder()
        return try decoder.decode(CalisthenicsCatalog.self, from: data)
    }

    /// Looks up an exercise by its unique identifier.
    public func exercise(withID id: String) -> ExerciseSpec? {
        exercises.first { $0.id == id }
    }

    /// Returns the immediate regression exercise for `exercise`, if linked and present.
    public func regression(for exercise: ExerciseSpec) -> ExerciseSpec? {
        guard let regressionId = exercise.regressionId else { return nil }
        return self.exercise(withID: regressionId)
    }

    /// Returns the immediate progression exercise for `exercise`, if linked and present.
    public func progression(for exercise: ExerciseSpec) -> ExerciseSpec? {
        guard let progressionId = exercise.progressionId else { return nil }
        return self.exercise(withID: progressionId)
    }

    /// Returns all exercises matching a given movement pattern.
    public func exercises(for pattern: MovementPattern) -> [ExerciseSpec] {
        exercises.filter { $0.pattern == pattern }
    }

    /// Returns all exercises at a specific leverage tier (`1...4`).
    public func exercises(inTier tier: Int) -> [ExerciseSpec] {
        exercises.filter { $0.tier == tier }
    }

    /// Returns exercises designated for gentle active-recovery swaps.
    public var activeRecoveryExercises: [ExerciseSpec] {
        exercises.filter(\.isActiveRecovery)
    }

    /// Returns all exercises eligible for the given tier range, equipment, and tendon preparation.
    public func eligibleExercises(
        pattern: MovementPattern? = nil,
        minTier: Int = 1,
        maxTier: Int = 4,
        equipment: UserEquipmentConfig = .bodyweightOnly,
        weeksTendonPrep: Int = 0
    ) -> [ExerciseSpec] {
        exercises.filter { exercise in
            if let pattern, exercise.pattern != pattern {
                return false
            }
            guard exercise.tier >= minTier && exercise.tier <= maxTier else {
                return false
            }
            return exercise.isEligible(for: equipment, weeksTendonPrep: weeksTendonPrep)
        }
    }
}
