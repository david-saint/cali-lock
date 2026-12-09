import Foundation
import Testing
@testable import CaliLockCore

@Suite("CalisthenicsCatalog v1 Integrity & Validation Suite")
struct CatalogValidationTests {
    private static let weightEpsilon = 0.0001

    private func loadBundledCatalog() throws -> CalisthenicsCatalog {
        try CalisthenicsCatalog.loadBundled()
    }

    @Test("Catalog version is 1.0.0 with exact 64 exercises (60 zero-equip quiet + 4 optional gear)")
    func exactExerciseCountsAndEquipmentSplit() throws {
        let catalog = try loadBundledCatalog()
        #expect(catalog.version == "1.0.0")
        #expect(catalog.exercises.count == 64)

        let ids = catalog.exercises.map(\.id)
        #expect(Set(ids).count == catalog.exercises.count, "Every exercise must have a unique ID")
        #expect(ids.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })

        let names = catalog.exercises.map(\.name)
        #expect(Set(names).count == catalog.exercises.count, "Every exercise must have a unique display name")
        #expect(names.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })

        let zeroEquipmentBaseline = catalog.exercises.filter {
            $0.equipment == [.none] && $0.quietApartmentSafe && !$0.requiresOptionalGear
        }
        let optionalGearUnlocks = catalog.exercises.filter(\.requiresOptionalGear)

        #expect(zeroEquipmentBaseline.count == 60)
        #expect(optionalGearUnlocks.count == 4)
        #expect(zeroEquipmentBaseline.count + optionalGearUnlocks.count == catalog.exercises.count)

        for exercise in catalog.exercises {
            #expect(!exercise.equipment.isEmpty, "\(exercise.id) must declare at least one EquipmentFlag")
            if exercise.requiresOptionalGear {
                #expect(!exercise.equipment.contains(.none), "\(exercise.id) must not mix .none with optional gear")
                #expect(exercise.tier == 4, "\(exercise.id) optional gear unlock must be Tier 4")
                #expect(exercise.minWeeksTendonPrep >= 6, "\(exercise.id) optional gear unlock must require >= 6 weeks tendon prep")
                #expect(exercise.quietApartmentSafe, "\(exercise.id) should remain apartment-quiet when unlocked")
            }
        }

        let pullUpBarExercises = optionalGearUnlocks.filter { $0.equipment.contains(.pullUpBar) }
        let paralletteExercises = optionalGearUnlocks.filter { $0.equipment.contains(.parallettes) }
        #expect(pullUpBarExercises.count == 2)
        #expect(paralletteExercises.count == 2)
    }

    @Test("All 6 movement patterns span all 4 leverage tiers including zero-equipment baseline coverage")
    func fullPatternAndTierCoverage() throws {
        let catalog = try loadBundledCatalog()

        for exercise in catalog.exercises {
            #expect((1...4).contains(exercise.tier), "\(exercise.id) has out-of-range tier \(exercise.tier)")
        }

        for pattern in MovementPattern.allCases {
            for tier in 1...4 {
                let matches = catalog.exercises.filter { $0.pattern == pattern && $0.tier == tier }
                #expect(!matches.isEmpty, "Missing catalog coverage for pattern \(pattern.rawValue) tier \(tier)")

                let zeroEquipMatches = matches.filter { !$0.requiresOptionalGear }
                #expect(
                    !zeroEquipMatches.isEmpty,
                    "Zero-equipment users must have at least one exercise in \(pattern.rawValue) tier \(tier)"
                )
            }
        }

        let trackingModesPresent = Set(catalog.exercises.map(\.visionSpec.trackingMode))
        #expect(trackingModesPresent == Set(TrackingMode.allCases))
    }

    @Test("Progression and regression references have zero broken links, stay within pattern, and contain zero cycles")
    func progressionGraphIntegrityAndAcyclicity() throws {
        let catalog = try loadBundledCatalog()
        let byID = Dictionary(uniqueKeysWithValues: catalog.exercises.map { ($0.id, $0) })

        for exercise in catalog.exercises {
            if let regID = exercise.regressionId {
                let regression = try #require(
                    byID[regID],
                    "\(exercise.id) references missing regressionId '\(regID)'"
                )
                #expect(regID != exercise.id, "\(exercise.id) must not regress to itself")
                #expect(
                    regression.pattern == exercise.pattern,
                    "\(exercise.id) regression '\(regID)' crosses movement patterns"
                )
                #expect(
                    regression.tier <= exercise.tier,
                    "\(exercise.id) (T\(exercise.tier)) regresses to higher tier '\(regID)' (T\(regression.tier))"
                )
                #expect(
                    regression.minWeeksTendonPrep <= exercise.minWeeksTendonPrep,
                    "\(exercise.id) regresses to higher tendon prep '\(regID)'"
                )
                if !exercise.requiresOptionalGear {
                    #expect(
                        !regression.requiresOptionalGear,
                        "Zero-equipment exercise \(exercise.id) must not regress to optional-gear exercise '\(regID)'"
                    )
                }
                #expect(catalog.regression(for: exercise)?.id == regID)
            }

            if let progID = exercise.progressionId {
                let progression = try #require(
                    byID[progID],
                    "\(exercise.id) references missing progressionId '\(progID)'"
                )
                #expect(progID != exercise.id, "\(exercise.id) must not progress to itself")
                #expect(
                    progression.pattern == exercise.pattern,
                    "\(exercise.id) progression '\(progID)' crosses movement patterns"
                )
                #expect(
                    progression.tier >= exercise.tier,
                    "\(exercise.id) (T\(exercise.tier)) progresses to lower tier '\(progID)' (T\(progression.tier))"
                )
                #expect(
                    progression.minWeeksTendonPrep >= exercise.minWeeksTendonPrep,
                    "\(exercise.id) progresses to lower tendon prep '\(progID)'"
                )
                #expect(catalog.progression(for: exercise)?.id == progID)
            }

            if let regID = exercise.regressionId, let progID = exercise.progressionId {
                #expect(regID != progID, "\(exercise.id) has identical regressionId and progressionId")
            }

            if exercise.tier == 1 {
                #expect(exercise.regressionId == nil, "Tier 1 exercise \(exercise.id) should not have a regressionId")
                #expect(exercise.progressionId != nil, "Tier 1 exercise \(exercise.id) should have a progressionId")
            }
        }

        // Verify zero cycles when traversing progressionId edges.
        for start in catalog.exercises {
            var visited: Set<String> = [start.id]
            var current = start
            while let nextID = current.progressionId {
                #expect(
                    visited.insert(nextID).inserted,
                    "Progression cycle detected starting at \(start.id) revisiting \(nextID)"
                )
                current = try #require(byID[nextID])
            }
        }

        // Verify zero cycles when traversing regressionId edges.
        for start in catalog.exercises {
            var visited: Set<String> = [start.id]
            var current = start
            while let prevID = current.regressionId {
                #expect(
                    visited.insert(prevID).inserted,
                    "Regression cycle detected starting at \(start.id) revisiting \(prevID)"
                )
                current = try #require(byID[prevID])
            }
        }
    }

    @Test("All WatchBiometricSpec weights sum to 1.0 and physiological ranges are valid")
    func biometricWeightsAndRangesValid() throws {
        let catalog = try loadBundledCatalog()

        for exercise in catalog.exercises {
            let watch = exercise.watchSpec
            let weightSum = watch.poseWeight + watch.watchWeight
            #expect(
                abs(weightSum - 1.0) < Self.weightEpsilon,
                "\(exercise.id) weights sum to \(weightSum), expected 1.0"
            )
            #expect(watch.poseWeight >= 0.0 && watch.poseWeight <= 1.0, "\(exercise.id) poseWeight out of bounds")
            #expect(watch.watchWeight >= 0.0 && watch.watchWeight <= 1.0, "\(exercise.id) watchWeight out of bounds")
            #expect(watch.expectedMET > 1.0 && watch.expectedMET <= 15.0, "\(exercise.id) unrealistic MET \(watch.expectedMET)")
            #expect(
                watch.targetHRDeltaOverRestingBPM > 0 && watch.targetHRDeltaOverRestingBPM <= 90,
                "\(exercise.id) invalid targetHRDeltaOverRestingBPM \(watch.targetHRDeltaOverRestingBPM)"
            )
            #expect(watch.effectiveMinWristAccelRMS > 0, "\(exercise.id) effectiveMinWristAccelRMS must be positive")
        }
    }

    @Test("Calibrated sensor anchor exercises and pushup_incline_t2 schema match docs/implementation_plan.md verbatim")
    func calibratedAnchorWeightsAndVerbatimPlanExample() throws {
        let catalog = try loadBundledCatalog()

        // 1. Forearm Plank: 0.85 Pose / 0.15 Watch, isometricHold 165...185
        let plank = try #require(catalog.exercise(withID: "forearm_plank_t3"))
        #expect(plank.pattern == .core)
        #expect(plank.tier == 3)
        #expect(plank.visionSpec.trackingMode == .isometricHold)
        #expect(plank.visionSpec.holdMinValidDeg == 165)
        #expect(plank.visionSpec.holdMaxValidDeg == 185)
        #expect(abs(plank.watchSpec.poseWeight - 0.85) < Self.weightEpsilon)
        #expect(abs(plank.watchSpec.watchWeight - 0.15) < Self.weightEpsilon)

        // 2. Incline Desk Push-Up (pushup_incline_t2): verbatim match to implementation plan example
        let inclinePushUp = try #require(catalog.exercise(withID: "pushup_incline_t2"))
        #expect(inclinePushUp.name == "Incline Desk Push-Up")
        #expect(inclinePushUp.pattern == .push)
        #expect(inclinePushUp.tier == 2)
        #expect(inclinePushUp.equipment == [.none])
        #expect(inclinePushUp.quietApartmentSafe == true)
        #expect(inclinePushUp.requiresFloorMat == false)
        #expect(inclinePushUp.minWeeksTendonPrep == 1)
        #expect(inclinePushUp.regressionId == "pushup_wall_t1")
        #expect(inclinePushUp.progressionId == "pushup_standard_t3")
        #expect(inclinePushUp.isActiveRecovery == false)
        #expect(inclinePushUp.visionSpec.cameraView == .side)
        #expect(inclinePushUp.visionSpec.trackingMode == .isotonicRep)
        #expect(inclinePushUp.visionSpec.primaryTriplet == [.shoulder, .elbow, .wrist])
        #expect(inclinePushUp.visionSpec.sideSelection == .higherConfidence)
        #expect(inclinePushUp.visionSpec.upThresholdDeg == 155)
        #expect(inclinePushUp.visionSpec.downThresholdDeg == 95)
        #expect(inclinePushUp.visionSpec.hysteresisDeg == 12)
        #expect(inclinePushUp.visionSpec.minRepDurationSec == 1.2)
        #expect(inclinePushUp.visionSpec.maxRepDurationSec == 8.0)
        #expect(inclinePushUp.visionSpec.minJointConfidence == 0.55)
        #expect(inclinePushUp.visionSpec.formChecks == [
            FormCheckRule(
                id: "plank_line",
                triplet: [.shoulder, .hip, .ankle],
                minValidDeg: 155,
                maxValidDeg: 185,
                faultCue: "Keep your hips in line. Don’t let them sag."
            )
        ])
        #expect(inclinePushUp.watchSpec.expectedMET == 3.8)
        #expect(abs(inclinePushUp.watchSpec.poseWeight - 0.70) < Self.weightEpsilon)
        #expect(abs(inclinePushUp.watchSpec.watchWeight - 0.30) < Self.weightEpsilon)
        #expect(inclinePushUp.watchSpec.targetHRDeltaOverRestingBPM == 18)
        #expect(inclinePushUp.watchSpec.wristFlexionArtifactRisk == .high)
        #expect(inclinePushUp.watchSpec.expectedWristAccelBand == .lowCyclic)
        #expect(inclinePushUp.watchSpec.minWristAccelRMS == nil)
        #expect(inclinePushUp.coaching.framingCue == "Stand side-on to the camera with your hands on a sturdy desk edge.")
        #expect(inclinePushUp.coaching.cues == [
            "Brace your core and keep a straight line from heels to shoulders.",
            "Lower your chest smoothly for two seconds until your elbows pass 90 degrees."
        ])

        // 3. Full Bodyweight Squat: 0.65 Pose / 0.35 Watch
        let bodyweightSquat = try #require(catalog.exercise(withID: "squat_bodyweight_t2"))
        #expect(bodyweightSquat.pattern == .squat)
        #expect(bodyweightSquat.tier == 2)
        #expect(abs(bodyweightSquat.watchSpec.poseWeight - 0.65) < Self.weightEpsilon)
        #expect(abs(bodyweightSquat.watchSpec.watchWeight - 0.35) < Self.weightEpsilon)

        // 4. Quiet Mountain Climbers: 0.45 Pose / 0.55 Watch
        let mountainClimbers = try #require(catalog.exercise(withID: "mountain_climbers_quiet_t4"))
        #expect(mountainClimbers.pattern == .cardioMobility)
        #expect(mountainClimbers.tier == 4)
        #expect(mountainClimbers.visionSpec.trackingMode == .rhythmicCadence)
        #expect(abs(mountainClimbers.watchSpec.poseWeight - 0.45) < Self.weightEpsilon)
        #expect(abs(mountainClimbers.watchSpec.watchWeight - 0.55) < Self.weightEpsilon)

        // 5. Pull-Up: 0.30 Pose / 0.70 Watch (optional pull-up bar, >= 6w tendon prep)
        let pullUp = try #require(catalog.exercise(withID: "pullup_strict_t4"))
        #expect(pullUp.pattern == .pull)
        #expect(pullUp.tier == 4)
        #expect(pullUp.equipment == [.pullUpBar])
        #expect(pullUp.minWeeksTendonPrep >= 6)
        #expect(abs(pullUp.watchSpec.poseWeight - 0.30) < Self.weightEpsilon)
        #expect(abs(pullUp.watchSpec.watchWeight - 0.70) < Self.weightEpsilon)
    }

    @Test("Every VisionPoseSpec has valid triplets, form checks, confidence, and mode-specific angle thresholds")
    func visionPoseSpecsValidForAllTrackingModes() throws {
        let catalog = try loadBundledCatalog()

        for exercise in catalog.exercises {
            let vision = exercise.visionSpec

            #expect(vision.primaryTriplet.count == 3, "\(exercise.id) primaryTriplet must have 3 joints")
            #expect(
                Set(vision.primaryTriplet).count == 3,
                "\(exercise.id) primaryTriplet must contain 3 distinct joints"
            )
            #expect(
                vision.minJointConfidence > 0.0 && vision.minJointConfidence <= 1.0,
                "\(exercise.id) minJointConfidence out of (0, 1]"
            )

            let formCheckIDs = vision.formChecks.map(\.id)
            #expect(
                Set(formCheckIDs).count == formCheckIDs.count,
                "\(exercise.id) has duplicate formCheck IDs"
            )
            for check in vision.formChecks {
                #expect(!check.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(check.triplet.count == 3, "\(exercise.id).\(check.id) triplet must have 3 joints")
                #expect(
                    Set(check.triplet).count == 3,
                    "\(exercise.id).\(check.id) triplet must contain 3 distinct joints"
                )
                #expect(
                    check.minValidDeg >= 0 && check.minValidDeg < check.maxValidDeg && check.maxValidDeg <= 190,
                    "\(exercise.id).\(check.id) invalid range [\(check.minValidDeg), \(check.maxValidDeg)]"
                )
                #expect(!check.faultCue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            switch vision.trackingMode {
            case .isotonicRep:
                let down = try #require(vision.downThresholdDeg, "\(exercise.id) missing downThresholdDeg")
                let up = try #require(vision.upThresholdDeg, "\(exercise.id) missing upThresholdDeg")
                let hysteresis = try #require(vision.hysteresisDeg, "\(exercise.id) missing hysteresisDeg")
                let minRep = try #require(vision.minRepDurationSec, "\(exercise.id) missing minRepDurationSec")
                let maxRep = try #require(vision.maxRepDurationSec, "\(exercise.id) missing maxRepDurationSec")

                #expect(down > 0 && down < up && up <= 185, "\(exercise.id) invalid down/up thresholds \(down)/\(up)")
                #expect(hysteresis > 0, "\(exercise.id) hysteresisDeg must be positive")
                #expect(
                    down + hysteresis < up - hysteresis,
                    "\(exercise.id) hysteresis (\(hysteresis)) overlaps threshold gap (\(down)...\(up))"
                )
                #expect(minRep >= 1.0, "\(exercise.id) minRepDurationSec (\(minRep)) must be >= 1.0")
                #expect(maxRep > minRep, "\(exercise.id) maxRepDurationSec (\(maxRep)) must exceed minRepDurationSec (\(minRep))")
                #expect(vision.holdMinValidDeg == nil && vision.holdMaxValidDeg == nil)
                #expect(vision.targetCadenceCyclesPerMin == nil && vision.cadenceAmplitudeMinDeg == nil)

            case .isometricHold:
                let holdMin = try #require(vision.holdMinValidDeg, "\(exercise.id) missing holdMinValidDeg")
                let holdMax = try #require(vision.holdMaxValidDeg, "\(exercise.id) missing holdMaxValidDeg")

                #expect(holdMin > 0 && holdMin < holdMax && holdMax <= 190, "\(exercise.id) invalid hold bounds \(holdMin)...\(holdMax)")
                #expect(vision.upThresholdDeg == nil && vision.downThresholdDeg == nil)
                #expect(vision.targetCadenceCyclesPerMin == nil && vision.cadenceAmplitudeMinDeg == nil)

            case .rhythmicCadence:
                let targetCadence = try #require(
                    vision.targetCadenceCyclesPerMin,
                    "\(exercise.id) missing targetCadenceCyclesPerMin"
                )
                let minAmplitude = try #require(
                    vision.cadenceAmplitudeMinDeg,
                    "\(exercise.id) missing cadenceAmplitudeMinDeg"
                )

                #expect(targetCadence > 0 && targetCadence <= 200, "\(exercise.id) unrealistic targetCadence \(targetCadence)")
                #expect(minAmplitude > 0 && minAmplitude < 180, "\(exercise.id) invalid cadenceAmplitudeMinDeg \(minAmplitude)")
                #expect(vision.upThresholdDeg == nil && vision.downThresholdDeg == nil)
                #expect(vision.holdMinValidDeg == nil && vision.holdMaxValidDeg == nil)
            }
        }
    }

    @Test("Tendon adaptation gating blocks Tier 4 and optional gear before Week 6 and unlocks at Week 6+")
    func tendonPrepAndEquipmentEligibility() throws {
        let catalog = try loadBundledCatalog()
        let fullGear = UserEquipmentConfig(
            hasPullUpBar: true,
            hasParallettes: true,
            hasFloorMat: true,
            quietApartmentOnly: true
        )

        // Day 1 (Week 0) beginners must have Tier 1 coverage across all 6 patterns.
        for pattern in MovementPattern.allCases {
            let week0Tier1 = catalog.eligibleExercises(
                pattern: pattern,
                minTier: 1,
                maxTier: 1,
                equipment: .bodyweightOnly,
                weeksTendonPrep: 0
            )
            #expect(!week0Tier1.isEmpty, "Week 0 beginner lacks eligible Tier 1 exercise for \(pattern.rawValue)")
        }

        // Optional gear and Tier 4 exercises are blocked before Week 6 even with full gear enabled.
        let week5Tier4 = catalog.eligibleExercises(
            minTier: 4,
            maxTier: 4,
            equipment: fullGear,
            weeksTendonPrep: 5
        )
        #expect(week5Tier4.isEmpty, "Tier 4 and optional gear exercises must stay locked before 6 weeks tendon prep")

        // At Week 6+, full gear unlocks all 4 optional gear exercises; bodyweightOnly unlocks none of them.
        let week6Bodyweight = catalog.eligibleExercises(
            minTier: 1,
            maxTier: 4,
            equipment: .bodyweightOnly,
            weeksTendonPrep: 6
        )
        #expect(week6Bodyweight.count == 60)
        #expect(week6Bodyweight.allSatisfy { !$0.requiresOptionalGear })

        let week6FullGear = catalog.eligibleExercises(
            minTier: 1,
            maxTier: 4,
            equipment: fullGear,
            weeksTendonPrep: 6
        )
        #expect(week6FullGear.count == catalog.exercises.count)
        #expect(week6FullGear.filter(\.requiresOptionalGear).count == 4)
    }

    @Test("Active recovery swaps cover all 6 movement patterns with gentle zero-equipment exercises")
    func activeRecoveryCoverageAcrossPatterns() throws {
        let catalog = try loadBundledCatalog()
        let activeRecovery = catalog.activeRecoveryExercises

        #expect(activeRecovery.count >= 6)
        let coveredPatterns = Set(activeRecovery.map(\.pattern))
        #expect(coveredPatterns == Set(MovementPattern.allCases))

        for exercise in activeRecovery {
            #expect(!exercise.requiresOptionalGear, "Active recovery \(exercise.id) must not require optional gear")
            #expect(exercise.quietApartmentSafe, "Active recovery \(exercise.id) must be apartment-quiet")
            #expect(exercise.tier <= 3, "Active recovery \(exercise.id) should be gentle (Tier 1-3)")
        }

        // Standing-only (no floor mat) users still have rich Active Recovery options.
        let standingActiveRecovery = activeRecovery.filter { !$0.requiresFloorMat }
        #expect(standingActiveRecovery.count >= 5)
    }

    @Test("Every exercise provides non-empty framingCue and coaching cues and full catalog round-trips Codable")
    func coachingQualityAndCodableRoundTrip() throws {
        let catalog = try loadBundledCatalog()

        for exercise in catalog.exercises {
            let framing = exercise.coaching.framingCue.trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(framing.count >= 15, "\(exercise.id) framingCue is too brief")
            #expect(exercise.coaching.cues.count >= 2, "\(exercise.id) must provide at least 2 coaching cues")
            for cue in exercise.coaching.cues {
                #expect(cue.trimmingCharacters(in: .whitespacesAndNewlines).count >= 12)
            }
        }

        let encoded = try JSONEncoder().encode(catalog)
        let decoded = try CalisthenicsCatalog.load(from: encoded)
        #expect(decoded == catalog)
    }

    @Test("Every coach line (cue, framingCue, faultCue) is a spoken sentence: full stop, no em dash, curly apostrophes")
    func coachLinesReadAsSentences() throws {
        let catalog = try loadBundledCatalog()
        let lines = catalog.exercises.flatMap { exercise in
            [exercise.coaching.framingCue] + exercise.coaching.cues + exercise.visionSpec.formChecks.map(\.faultCue)
        }
        #expect(lines.count == 320)
        for line in lines {
            #expect(line.last.map { ".!?".contains($0) } == true, "\(line)")
            #expect(!line.contains("—"), "\(line)")
            #expect(!line.contains("'"), "\(line)")
            #expect(!line.contains("to camera"), "\(line)")
        }
    }
}
