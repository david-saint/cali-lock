import Foundation
import Testing
@testable import CaliLockCore

@Suite("ProgressionEngine & LockPolicyEngine Suite")
struct ProgressionEngineTests {
    // MARK: - Self-Contained Synthetic Catalog Fixture

    /// Builds a self-contained in-memory `CalisthenicsCatalog` covering all 6 movement patterns × 4 tiers,
    /// optional Tier 4 pull-up bar and parallettes exercises (`minWeeksTendonPrep: 6`),
    /// floor-mat vs. standing-quiet flags, and gentle active-recovery exercises.
    private static func makeSyntheticCatalog() -> CalisthenicsCatalog {
        let defaultPose = VisionPoseSpec(
            cameraView: .side,
            trackingMode: .isotonicRep,
            primaryTriplet: [.shoulder, .elbow, .wrist],
            sideSelection: .higherConfidence,
            upThresholdDeg: 160,
            downThresholdDeg: 90,
            hysteresisDeg: 10,
            minRepDurationSec: 1.2,
            maxRepDurationSec: 8.0,
            formChecks: [],
            minJointConfidence: 0.55
        )
        let holdPose = VisionPoseSpec(
            cameraView: .side,
            trackingMode: .isometricHold,
            primaryTriplet: [.shoulder, .hip, .ankle],
            sideSelection: .higherConfidence,
            holdMinValidDeg: 160,
            holdMaxValidDeg: 185,
            minJointConfidence: 0.55
        )
        let cadencePose = VisionPoseSpec(
            cameraView: .front,
            trackingMode: .rhythmicCadence,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .both,
            targetCadenceCyclesPerMin: 60,
            cadenceAmplitudeMinDeg: 25,
            minJointConfidence: 0.50
        )

        let defaultWatch = WatchBiometricSpec(
            expectedMET: 3.5,
            poseWeight: 0.70,
            watchWeight: 0.30,
            targetHRDeltaOverRestingBPM: 18,
            wristFlexionArtifactRisk: .low,
            expectedWristAccelBand: .lowCyclic
        )
        let coaching = CoachingGuidance(
            framingCue: "Stand clearly in frame.",
            cues: ["Move with smooth, controlled tempo."]
        )

        func spec(
            id: String,
            name: String,
            pattern: MovementPattern,
            tier: Int,
            equipment: [EquipmentFlag] = [.none],
            quiet: Bool = true,
            mat: Bool = false,
            tendonWeeks: Int = 0,
            activeRecovery: Bool = false,
            pose: VisionPoseSpec? = nil
        ) -> ExerciseSpec {
            ExerciseSpec(
                id: id,
                name: name,
                pattern: pattern,
                tier: tier,
                equipment: equipment,
                quietApartmentSafe: quiet,
                requiresFloorMat: mat,
                minWeeksTendonPrep: tendonWeeks,
                isActiveRecovery: activeRecovery,
                visionSpec: pose ?? defaultPose,
                watchSpec: defaultWatch,
                coaching: coaching
            )
        }

        let exercises: [ExerciseSpec] = [
            // Push (Tiers 1–4 + Optional Parallettes Tier 4)
            spec(id: "pushup_wall_t1", name: "Wall Push-Up", pattern: .push, tier: 1),
            spec(id: "pushup_incline_t2", name: "Incline Desk Push-Up", pattern: .push, tier: 2, tendonWeeks: 1),
            spec(id: "pushup_standard_t3", name: "Standard Push-Up", pattern: .push, tier: 3, mat: true, tendonWeeks: 3),
            spec(id: "pushup_diamond_t4", name: "Diamond Push-Up", pattern: .push, tier: 4, mat: true, tendonWeeks: 6),
            spec(id: "dip_parallette_t4", name: "Parallette Dip", pattern: .push, tier: 4, equipment: [.parallettes], tendonWeeks: 6),

            // Pull & Posture (Tiers 1–4 + Optional Pull-Up Bar Tier 4)
            spec(id: "wall_angels_t1", name: "Standing Wall Angels", pattern: .pull, tier: 1, activeRecovery: true),
            spec(id: "scap_retraction_t2", name: "Standing Scapular Retractions", pattern: .pull, tier: 2, tendonWeeks: 1),
            spec(id: "prone_ytw_t3", name: "Prone Floor Y-T-W Raises", pattern: .pull, tier: 3, mat: true, tendonWeeks: 2),
            spec(id: "towel_row_t4", name: "Towel Doorway Row", pattern: .pull, tier: 4, tendonWeeks: 6),
            spec(id: "pullup_bar_t4", name: "Pull-Up", pattern: .pull, tier: 4, equipment: [.pullUpBar], tendonWeeks: 6),

            // Squat (Tiers 1–4)
            spec(id: "box_squat_t1", name: "Chair-Assisted Box Squat", pattern: .squat, tier: 1),
            spec(id: "bodyweight_squat_t2", name: "Full Bodyweight Squat", pattern: .squat, tier: 2, tendonWeeks: 1),
            spec(id: "split_squat_t3", name: "Static Split Squat", pattern: .squat, tier: 3, tendonWeeks: 3),
            spec(id: "reverse_lunge_t4", name: "Reverse Lunge", pattern: .squat, tier: 4, tendonWeeks: 6),

            // Hinge (Tiers 1–4)
            spec(id: "hip_hinge_t1", name: "Standing Hip Hinge", pattern: .hinge, tier: 1, activeRecovery: true),
            spec(id: "glute_bridge_t2", name: "Floor Glute Bridge", pattern: .hinge, tier: 2, mat: true, tendonWeeks: 1),
            spec(id: "march_bridge_t3", name: "March Glute Bridge", pattern: .hinge, tier: 3, mat: true, tendonWeeks: 3),
            spec(id: "single_leg_bridge_t4", name: "Single-Leg Glute Bridge", pattern: .hinge, tier: 4, mat: true, tendonWeeks: 6),

            // Core (Tiers 1–4)
            spec(id: "dead_bug_t1", name: "Dead Bug", pattern: .core, tier: 1, mat: true, pose: holdPose),
            spec(id: "bird_dog_t2", name: "Bird-Dog Hold", pattern: .core, tier: 2, mat: true, tendonWeeks: 1, pose: holdPose),
            spec(id: "forearm_plank_t3", name: "Forearm Plank", pattern: .core, tier: 3, mat: true, tendonWeeks: 2, pose: holdPose),
            spec(id: "hollow_hold_t4", name: "Hollow Body Hold", pattern: .core, tier: 4, mat: true, tendonWeeks: 6, pose: holdPose),

            // Cardio & Mobility (Tiers 1–4, plus a noisy exercise to verify apartment-quiet filtering)
            spec(id: "march_rolls_t1", name: "March-in-Place + Shoulder Rolls", pattern: .cardioMobility, tier: 1, activeRecovery: true, pose: cadencePose),
            spec(id: "step_jacks_t2", name: "Quiet Step-Jacks", pattern: .cardioMobility, tier: 2, tendonWeeks: 1, pose: cadencePose),
            spec(id: "high_knee_march_t3", name: "High-Knee March", pattern: .cardioMobility, tier: 3, tendonWeeks: 3, pose: cadencePose),
            spec(id: "mountain_climbers_t4", name: "Quiet Mountain Climbers", pattern: .cardioMobility, tier: 4, mat: true, tendonWeeks: 6, pose: cadencePose),
            spec(id: "jump_squat_loud_t3", name: "Jump Squat (Loud)", pattern: .squat, tier: 3, quiet: false, tendonWeeks: 3)
        ]

        return CalisthenicsCatalog(version: "1.0.0-test", exercises: exercises)
    }

    private static func makeUTCCalendar() throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
        return calendar
    }

    private static func makeDate(
        _ year: Int,
        _ month: Int,
        _ day: Int,
        hour: Int = 9,
        minute: Int = 0,
        second: Int = 0,
        calendar: Calendar
    ) throws -> Date {
        try #require(
            calendar.date(
                from: DateComponents(
                    year: year,
                    month: month,
                    day: day,
                    hour: hour,
                    minute: minute,
                    second: second
                )
            )
        )
    }

    // MARK: - 1. 8-Week (56 Virtual Days) Sedentary Beginner Simulator

    @Test("8-week (56 virtual days) sedentary beginner progression simulator")
    func eightWeekSedentaryBeginnerSimulator() throws {
        let calendar = try Self.makeUTCCalendar()
        let catalog = Self.makeSyntheticCatalog()
        let progression = ProgressionEngine()
        let policy = LockPolicyEngine(progressionEngine: progression, calendar: calendar)

        // Monday 2026-01-05 09:00 UTC
        let startDate = try Self.makeDate(2026, 1, 5, hour: 9, minute: 0, calendar: calendar)

        // Beginner enables optional gear toggles up front; tendon-prep gate MUST still block
        // Tier 4 pull-up & parallette exercises until Week 6 (Day 42).
        var profile = UserProgressionProfile(
            currentStage: .ignition,
            startedAt: startDate,
            equipment: UserEquipmentConfig(
                hasPullUpBar: true,
                hasParallettes: true,
                hasFloorMat: true,
                quietApartmentOnly: true
            ),
            activeHours: .defaultSchedule
        )

        var promotedToMomentumDay: Int?
        var promotedToResilienceDay: Int?
        var promotedToMasteryDay: Int?
        var sawDeloadInWeek5 = false
        var sawOptionalGearAtOrAfterWeek6 = false
        var previousAnchorStrengthPatterns: Set<MovementPattern> = []

        for day in 0..<56 {
            let anchorTime = try #require(calendar.date(byAdding: .day, value: day, to: startDate))
            let morningTime = anchorTime
            let afternoonTime = anchorTime.addingTimeInterval(4 * 3_600) // 13:00 UTC

            // Apply start-of-day progression update.
            let stageBefore = profile.currentStage
            profile = progression.applyProgressionUpdate(to: profile, asOf: morningTime, calendar: calendar)

            if stageBefore == .ignition && profile.currentStage == .momentum {
                promotedToMomentumDay = day
            } else if stageBefore == .momentum && profile.currentStage == .resilience {
                promotedToResilienceDay = day
            } else if stageBefore == .resilience && profile.currentStage == .mastery {
                promotedToMasteryDay = day
            }

            let readiness = progression.evaluateReadiness(for: profile, asOf: morningTime, calendar: calendar)

            // Verify 6-week tendon-prep lock boundary.
            if day < 42 {
                #expect(readiness.tier4Unlocked == false, "Tier 4 must remain locked before Day 42 (day \(day))")
                #expect(profile.currentStage < .mastery, "Cannot promote to Stage 4 before 6 weeks tendon prep (day \(day))")
            } else {
                #expect(readiness.tier4Unlocked == true, "Tier 4 tendon prep must unlock at Day 42+ (day \(day))")
            }

            // Verify 5th-week deload detection (Week 5 = days 28...34).
            let expectedDeload = (28...34).contains(day)
            #expect(readiness.isDeloadWeek == expectedDeload, "Deload mismatch on day \(day)")

            // In Stage 3 (Daily Wave), also execute the 5-minute morning warm-up.
            if profile.currentStage.includesMorningWarmup {
                let warmupPlan = progression.generateWorkoutPlan(
                    kind: .morningWarmup,
                    for: profile,
                    catalog: catalog,
                    asOf: morningTime,
                    calendar: calendar
                )
                let expectedWarmupSeconds = expectedDeload ? 210 : 300
                #expect(warmupPlan.totalDurationSeconds == expectedWarmupSeconds)
                #expect(!warmupPlan.stations.isEmpty)
                let warmupEntry = SessionLogEntry(
                    date: morningTime,
                    kind: .morningWarmup,
                    stageAtSession: profile.currentStage,
                    exerciseIds: warmupPlan.stations.map(\.exerciseId),
                    patternsWorked: warmupPlan.scheduledPatterns,
                    durationSeconds: warmupPlan.totalDurationSeconds,
                    completed: true,
                    averageFormScore: 0.90,
                    averageFusedScore: 0.85,
                    reportedRPE: 4
                )
                let (warmupToken, afterWarmup) = policy.recordCompletion(
                    entry: warmupEntry,
                    for: profile,
                    sourceDeviceName: "MacBook Pro",
                    sensorMode: .bothActive,
                    now: morningTime
                )
                #expect(LockPolicyEngine.verifyToken(warmupToken))
                profile = afterWarmup
            }

            // Generate daily anchor workout plan.
            let anchorPlan = progression.generateWorkoutPlan(
                kind: .anchor,
                for: profile,
                catalog: catalog,
                asOf: afternoonTime,
                calendar: calendar
            )

            #expect(!anchorPlan.stations.isEmpty)
            let summedStationDuration = anchorPlan.stations.reduce(0) { $0 + $1.totalSeconds }
            #expect(summedStationDuration == anchorPlan.totalDurationSeconds)

            // Verify exact anchor duration (including −30% deload in Week 5).
            let expectedBase = profile.currentStage.anchorDurationMinutes * 60
            let expectedTotal = expectedDeload
                ? Int((Double(expectedBase) * 0.70).rounded())
                : expectedBase
            #expect(anchorPlan.totalDurationSeconds == expectedTotal, "Unexpected duration on day \(day)")
            #expect(anchorPlan.isDeloadAdjusted == expectedDeload)

            if expectedDeload {
                sawDeloadInWeek5 = true
            }

            // Verify Tier 4 & optional gear enforcement.
            for station in anchorPlan.stations {
                let spec = try #require(catalog.exercise(withID: station.exerciseId))
                #expect(spec.quietApartmentSafe == true)
                if day < 42 {
                    #expect(station.tier <= 3, "Tier 4 exercise \(station.exerciseId) leaked before Week 6 on day \(day)")
                    #expect(!spec.requiresOptionalGear, "Optional gear \(station.exerciseId) leaked before Week 6 on day \(day)")
                }
                if day >= 42 && spec.requiresOptionalGear {
                    sawOptionalGearAtOrAfterWeek6 = true
                }
            }

            // Verify 48-hour movement-pattern rotation (zero strength pattern overlap on consecutive days).
            let currentStrengthPatterns = Set(anchorPlan.scheduledPatterns.filter(\.isStrengthPattern))
            #expect(!currentStrengthPatterns.isEmpty)
            if day > 0 {
                let overlap = previousAnchorStrengthPatterns.intersection(currentStrengthPatterns)
                #expect(overlap.isEmpty, "48h pattern recovery violated on day \(day): overlap \(overlap)")
            }
            previousAnchorStrengthPatterns = currentStrengthPatterns

            // Record completed anchor session with solid beginner form and RPE.
            let entry = SessionLogEntry(
                date: afternoonTime,
                kind: .anchor,
                stageAtSession: profile.currentStage,
                exerciseIds: anchorPlan.stations.map(\.exerciseId),
                patternsWorked: anchorPlan.scheduledPatterns,
                durationSeconds: anchorPlan.totalDurationSeconds,
                completed: true,
                averageFormScore: 0.88,
                averageFusedScore: 0.84,
                reportedRPE: 6,
                snoozeCountBeforeCompletion: 0
            )
            let (token, updatedProfile) = policy.recordCompletion(
                entry: entry,
                for: profile,
                sourceDeviceName: "MacBook Pro",
                sensorMode: .bothActive,
                now: afternoonTime
            )
            #expect(LockPolicyEngine.verifyToken(token))
            profile = updatedProfile
        }

        // Assert full 4-stage journey succeeded cleanly within 8 weeks.
        #expect(promotedToMomentumDay == 8, "Should promote Stage 1 → 2 after 8 completed days (Days 0..7)")
        #expect(promotedToResilienceDay == 18, "Should promote Stage 2 → 3 after 10 completed 10m anchors (Days 8..17)")
        #expect(promotedToMasteryDay == 42, "Should promote Stage 3 → 4 at Day 42 (6 weeks tendon prep elapsed)")
        #expect(profile.currentStage == .mastery)
        #expect(sawDeloadInWeek5 == true)
        #expect(sawOptionalGearAtOrAfterWeek6 == true)
    }

    // MARK: - 2. Stage 1 → 2 Readiness Gate Blockers

    @Test("Stage 1 → 2 gate blocks on < 8/10 days, avg RPE > 7.0, or snooze rate >= 25%")
    func stage1ReadinessGateBlockers() throws {
        let calendar = try Self.makeUTCCalendar()
        let progression = ProgressionEngine()
        let start = try Self.makeDate(2026, 1, 5, hour: 9, minute: 0, calendar: calendar)

        func makeStage1History(
            daysCompleted: Int,
            rpe: Int?,
            snoozedDays: Int
        ) throws -> [SessionLogEntry] {
            var entries: [SessionLogEntry] = []
            for day in 0..<daysCompleted {
                let date = try #require(calendar.date(byAdding: .day, value: day, to: start))
                entries.append(
                    SessionLogEntry(
                        date: date,
                        kind: .anchor,
                        stageAtSession: .ignition,
                        exerciseIds: ["pushup_wall_t1"],
                        patternsWorked: [.push],
                        durationSeconds: 300,
                        completed: true,
                        averageFormScore: 0.85,
                        averageFusedScore: 0.82,
                        reportedRPE: rpe,
                        snoozeCountBeforeCompletion: day < snoozedDays ? 1 : 0
                    )
                )
            }
            return entries
        }

        let evalDate = try #require(calendar.date(byAdding: .day, value: 9, to: start))

        // Only 7 of 10 days -> blocked.
        let sevenDays = UserProgressionProfile(
            currentStage: .ignition,
            startedAt: start,
            history: try makeStage1History(daysCompleted: 7, rpe: 6, snoozedDays: 0)
        )
        let eval7 = progression.evaluateReadiness(for: sevenDays, asOf: evalDate, calendar: calendar)
        #expect(eval7.isReadyToAdvance == false)
        #expect(eval7.rollingCompletionRate == 0.7)

        // 8 of 10 days but avg RPE 8.0 (> 7.0) -> blocked.
        let highRPE = UserProgressionProfile(
            currentStage: .ignition,
            startedAt: start,
            history: try makeStage1History(daysCompleted: 8, rpe: 8, snoozedDays: 0)
        )
        let evalRPE = progression.evaluateReadiness(for: highRPE, asOf: evalDate, calendar: calendar)
        #expect(evalRPE.isReadyToAdvance == false)
        #expect(evalRPE.rollingAverageRPE == 8.0)

        // 8 of 10 days, RPE 6.0, but 2 snoozes / 8 sessions = 25% (must be < 25%) -> blocked.
        let highSnooze = UserProgressionProfile(
            currentStage: .ignition,
            startedAt: start,
            history: try makeStage1History(daysCompleted: 8, rpe: 6, snoozedDays: 2)
        )
        let evalSnooze = progression.evaluateReadiness(for: highSnooze, asOf: evalDate, calendar: calendar)
        #expect(evalSnooze.isReadyToAdvance == false)
        #expect(evalSnooze.rollingSnoozeRate == 0.25)

        // 8 of 10 days, no RPE logged (`nil`), 1 snooze / 8 sessions = 12.5% -> PASSES!
        let unloggedRPE = UserProgressionProfile(
            currentStage: .ignition,
            startedAt: start,
            history: try makeStage1History(daysCompleted: 8, rpe: nil, snoozedDays: 1)
        )
        let evalPass = progression.evaluateReadiness(for: unloggedRPE, asOf: evalDate, calendar: calendar)
        #expect(evalPass.isReadyToAdvance == true)
        #expect(evalPass.recommendedStage == .momentum)
        #expect(evalPass.rollingAverageRPE == nil)
    }

    // MARK: - 3. Stage 2 → 3 Readiness Gate Blockers

    @Test("Stage 2 → 3 gate blocks on < 10 anchors, avg form < 0.80, or debt > 4m")
    func stage2ReadinessGateBlockers() throws {
        let calendar = try Self.makeUTCCalendar()
        let progression = ProgressionEngine()
        let start = try Self.makeDate(2026, 1, 5, hour: 9, minute: 0, calendar: calendar)

        func makeStage2Anchors(count: Int, duration: Int = 600, form: Double = 0.85) throws -> [SessionLogEntry] {
            var entries: [SessionLogEntry] = []
            for day in 0..<count {
                let date = try #require(calendar.date(byAdding: .day, value: day, to: start))
                entries.append(
                    SessionLogEntry(
                        date: date,
                        kind: .anchor,
                        stageAtSession: .momentum,
                        exerciseIds: ["pushup_incline_t2"],
                        patternsWorked: [.push],
                        durationSeconds: duration,
                        completed: true,
                        averageFormScore: form,
                        averageFusedScore: 0.82
                    )
                )
            }
            return entries
        }

        let evalDate = try #require(calendar.date(byAdding: .day, value: 10, to: start))

        // 9 × 10m anchors + 5 × 5m anchors -> blocked (5m anchors do not count toward 10m+ requirement).
        var mixedHistory = try makeStage2Anchors(count: 9, duration: 600, form: 0.90)
        mixedHistory.append(contentsOf: try makeStage2Anchors(count: 5, duration: 300, form: 0.95))
        let insufficientCount = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: start,
            history: mixedHistory
        )
        #expect(progression.evaluateReadiness(for: insufficientCount, asOf: evalDate, calendar: calendar).isReadyToAdvance == false)

        // 10 × 10m anchors but form score 0.78 (< 0.80) -> blocked.
        let lowForm = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: start,
            history: try makeStage2Anchors(count: 10, form: 0.78)
        )
        let evalForm = progression.evaluateReadiness(for: lowForm, asOf: evalDate, calendar: calendar)
        #expect(evalForm.isReadyToAdvance == false)
        #expect(evalForm.rollingAverageFormScore < 0.80)

        // 10 × 10m anchors, form 0.85, but debt 6 min (> 4 min) -> blocked.
        let highDebt = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: start,
            exerciseDebtMinutes: 6,
            history: try makeStage2Anchors(count: 10, form: 0.85)
        )
        #expect(progression.evaluateReadiness(for: highDebt, asOf: evalDate, calendar: calendar).isReadyToAdvance == false)

        // 10 × 10m anchors, form 0.85, debt 4 min (<= 4 min) -> PASSES!
        let passing = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: start,
            exerciseDebtMinutes: 4,
            history: try makeStage2Anchors(count: 10, form: 0.85)
        )
        let evalPass = progression.evaluateReadiness(for: passing, asOf: evalDate, calendar: calendar)
        #expect(evalPass.isReadyToAdvance == true)
        #expect(evalPass.recommendedStage == .resilience)
    }

    // MARK: - 4. Stage 3 → 4 Tendon Prep & Optional Gear Gate

    @Test("A timer-run anchor (no form check) stays out of the Stage 2 form gate; old logs count as measured")
    func unmeasuredAnchorSkipsFormGate() throws {
        let calendar = try Self.makeUTCCalendar()
        let start = try Self.makeDate(2026, 1, 5, hour: 9, minute: 0, calendar: calendar)
        var history: [SessionLogEntry] = []
        for day in 0..<10 {
            let date = try #require(calendar.date(byAdding: .day, value: day, to: start))
            history.append(SessionLogEntry(
                date: date, kind: .anchor, stageAtSession: .momentum, exerciseIds: ["pushup_incline_t2"],
                patternsWorked: [.push], durationSeconds: 600,
                averageFormScore: day == 9 ? 0 : 0.88, formMeasured: day != 9, averageFusedScore: 0.82
            ))
        }
        let evalDate = try #require(calendar.date(byAdding: .day, value: 10, to: start))
        let profile = UserProgressionProfile(currentStage: .momentum, startedAt: start, history: history)
        let readiness = ProgressionEngine().evaluateReadiness(for: profile, asOf: evalDate, calendar: calendar)
        #expect(abs(readiness.rollingAverageFormScore - 0.88) < 1e-9)
        #expect(!readiness.unmetCriteria.contains { $0.contains("form score") })

        var json = try #require(String(data: JSONEncoder().encode(history[0]), encoding: .utf8))
        json = json.replacingOccurrences(of: "\"formMeasured\":true,", with: "")
            .replacingOccurrences(of: ",\"formMeasured\":true", with: "")
        #expect(!json.contains("formMeasured"))
        let decoded = try JSONDecoder().decode(SessionLogEntry.self, from: Data(json.utf8))
        #expect(decoded.formMeasured == nil)
    }

    @Test("Tendon-prep gate blocks Stage 4 & optional gear until Week 6 (42 days) and honors gear toggles")
    func tendonPrepAndOptionalGearGate() throws {
        let calendar = try Self.makeUTCCalendar()
        let catalog = Self.makeSyntheticCatalog()
        let progression = ProgressionEngine()
        let start = try Self.makeDate(2026, 1, 5, hour: 9, minute: 0, calendar: calendar)

        // Log 15 completed 15m anchors across Days 25..39.
        var history: [SessionLogEntry] = []
        for day in 25..<40 {
            let date = try #require(calendar.date(byAdding: .day, value: day, to: start))
            history.append(
                SessionLogEntry(
                    date: date,
                    kind: .anchor,
                    stageAtSession: .resilience,
                    exerciseIds: ["pushup_standard_t3"],
                    patternsWorked: [.push],
                    durationSeconds: 900,
                    completed: true,
                    averageFormScore: 0.90,
                    averageFusedScore: 0.88
                )
            )
        }

        let gearEnabled = UserEquipmentConfig(
            hasPullUpBar: true,
            hasParallettes: true,
            hasFloorMat: true,
            quietApartmentOnly: true
        )

        var profile = UserProgressionProfile(
            currentStage: .resilience,
            startedAt: start,
            equipment: gearEnabled,
            history: history
        )

        // Day 41 (5 weeks + 6 days): still < 42 days -> Stage 4 blocked & tier4Unlocked == false.
        let day41 = try #require(calendar.date(byAdding: .day, value: 41, to: start))
        let eval41 = progression.evaluateReadiness(for: profile, asOf: day41, calendar: calendar)
        #expect(eval41.weeksTendonPrepElapsed == 5)
        #expect(eval41.tier4Unlocked == false)
        #expect(eval41.isReadyToAdvance == false)

        // Even if manually forced into .mastery at Week 3, Tier 4 and optional gear MUST stay blocked!
        let prematureMastery = UserProgressionProfile(
            currentStage: .mastery,
            startedAt: start,
            equipment: gearEnabled
        )
        let day21 = try #require(calendar.date(byAdding: .day, value: 21, to: start))
        let prematurePlan = progression.generateWorkoutPlan(
            kind: .anchor,
            for: prematureMastery,
            catalog: catalog,
            asOf: day21,
            calendar: calendar
        )
        #expect(prematurePlan.stations.allSatisfy { $0.tier <= 3 })
        #expect(prematurePlan.stations.allSatisfy { !(catalog.exercise(withID: $0.exerciseId)?.requiresOptionalGear ?? true) })

        // Day 42 (6 full weeks = 42 days): unlocks Stage 4 + Tier 4!
        let day42 = try #require(calendar.date(byAdding: .day, value: 42, to: start))
        // Add Day 41 completion so consecutive missed days stays 0.
        profile.history.append(
            SessionLogEntry(
                date: day41,
                kind: .anchor,
                stageAtSession: .resilience,
                exerciseIds: ["pull_day"],
                patternsWorked: [.pull, .hinge, .core],
                durationSeconds: 900,
                completed: true,
                averageFormScore: 0.90,
                averageFusedScore: 0.88
            )
        )
        let eval42 = progression.evaluateReadiness(for: profile, asOf: day42, calendar: calendar)
        #expect(eval42.weeksTendonPrepElapsed == 6)
        #expect(eval42.tier4Unlocked == true)
        #expect(eval42.isReadyToAdvance == true)
        #expect(eval42.recommendedStage == .mastery)

        profile = progression.applyProgressionUpdate(to: profile, asOf: day42, calendar: calendar)
        #expect(profile.currentStage == .mastery)

        // With gear enabled: Split A picks Parallette Dip; next day Split B picks Pull-Up!
        let splitAWithGear = progression.generateWorkoutPlan(
            kind: .anchor,
            for: profile,
            catalog: catalog,
            asOf: day42,
            calendar: calendar
        )
        #expect(splitAWithGear.stations.contains { $0.exerciseId == "dip_parallette_t4" })

        profile.history.append(
            SessionLogEntry(
                date: day42,
                kind: .anchor,
                stageAtSession: .mastery,
                exerciseIds: splitAWithGear.stations.map(\.exerciseId),
                patternsWorked: splitAWithGear.scheduledPatterns,
                durationSeconds: splitAWithGear.totalDurationSeconds,
                completed: true
            )
        )
        let day43 = try #require(calendar.date(byAdding: .day, value: 43, to: start))
        let splitBWithGear = progression.generateWorkoutPlan(
            kind: .anchor,
            for: profile,
            catalog: catalog,
            asOf: day43,
            calendar: calendar
        )
        #expect(splitBWithGear.stations.contains { $0.exerciseId == "pullup_bar_t4" })

        // With gear toggles disabled: Tier 4 bodyweight exercises ARE allowed, optional gear NEVER selected!
        var bodyweightProfile = profile
        bodyweightProfile.equipment = UserEquipmentConfig(
            hasPullUpBar: false,
            hasParallettes: false,
            hasFloorMat: true,
            quietApartmentOnly: true
        )
        let bwSplitB = progression.generateWorkoutPlan(
            kind: .anchor,
            for: bodyweightProfile,
            catalog: catalog,
            asOf: day43,
            calendar: calendar
        )
        #expect(bwSplitB.stations.contains { $0.tier == 4 })
        #expect(bwSplitB.stations.allSatisfy { !(catalog.exercise(withID: $0.exerciseId)?.requiresOptionalGear ?? true) })
    }

    // MARK: - 5. 48-Hour Movement-Pattern Recovery & Standing-Quiet / No-Mat Filtering

    @Test("48-hour recovery boundary and standing-quiet / no-floor-mat constraints")
    func fortyEightHourRecoveryAndEquipmentConstraints() throws {
        let calendar = try Self.makeUTCCalendar()
        let catalog = Self.makeSyntheticCatalog()
        let progression = ProgressionEngine()
        let day0 = try Self.makeDate(2026, 1, 5, hour: 10, minute: 0, calendar: calendar)

        let anchorEntry = SessionLogEntry(
            date: day0,
            kind: .anchor,
            stageAtSession: .momentum,
            exerciseIds: ["pushup_incline_t2", "bodyweight_squat_t2"],
            patternsWorked: [.push, .squat, .cardioMobility],
            durationSeconds: 600,
            completed: true
        )
        // A snack working pull should NOT place pull into 48h recovery.
        let snackEntry = SessionLogEntry(
            date: day0.addingTimeInterval(3_600),
            kind: .exerciseSnack,
            stageAtSession: .momentum,
            exerciseIds: ["wall_angels_t1"],
            patternsWorked: [.pull],
            durationSeconds: 75,
            completed: true
        )

        let profile = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: day0,
            equipment: UserEquipmentConfig(
                hasPullUpBar: false,
                hasParallettes: false,
                hasFloorMat: false,
                quietApartmentOnly: true
            ),
            history: [anchorEntry, snackEntry]
        )

        // At 47h 59m: push & squat still recovering; cardioMobility and snack's pull are NOT in recovery.
        let before48h = day0.addingTimeInterval(48 * 3_600 - 60)
        let recoveringBefore = progression.patternsInRecovery(for: profile, asOf: before48h)
        #expect(recoveringBefore == [.push, .squat])

        // At exactly 48h 00m: recovered!
        let at48h = day0.addingTimeInterval(48 * 3_600)
        #expect(progression.patternsInRecovery(for: profile, asOf: at48h).isEmpty)

        // Plan generated at 24h with hasFloorMat == false must avoid push/squat AND exclude all floor-mat exercises.
        let at24h = day0.addingTimeInterval(24 * 3_600)
        let standingQuietPlan = progression.generateWorkoutPlan(
            kind: .anchor,
            for: profile,
            catalog: catalog,
            asOf: at24h,
            calendar: calendar
        )
        #expect(!standingQuietPlan.stations.isEmpty)
        #expect(Set(standingQuietPlan.scheduledPatterns).isDisjoint(with: [.push, .squat]))
        for station in standingQuietPlan.stations {
            let spec = try #require(catalog.exercise(withID: station.exerciseId))
            #expect(spec.requiresFloorMat == false)
            #expect(spec.quietApartmentSafe == true)
        }
    }

    // MARK: - 6. 5th-Week Deload (−30% Volume)

    @Test("Every 5th training week triggers −30% deload volume across stages")
    func fifthWeekDeloadReducesVolumeByThirtyPercent() throws {
        let calendar = try Self.makeUTCCalendar()
        let catalog = Self.makeSyntheticCatalog()
        let progression = ProgressionEngine()
        let start = try Self.makeDate(2026, 1, 5, hour: 9, minute: 0, calendar: calendar)

        let week4Day = try #require(calendar.date(byAdding: .day, value: 27, to: start))  // Day 27 (Week 4)
        let week5Day = try #require(calendar.date(byAdding: .day, value: 28, to: start))  // Day 28 (Week 5)
        let week6Day = try #require(calendar.date(byAdding: .day, value: 35, to: start))  // Day 35 (Week 6)
        let week10Day = try #require(calendar.date(byAdding: .day, value: 63, to: start)) // Day 63 (Week 10)

        let stage4Profile = UserProgressionProfile(currentStage: .mastery, startedAt: start)

        #expect(progression.evaluateReadiness(for: stage4Profile, asOf: week4Day, calendar: calendar).isDeloadWeek == false)
        #expect(progression.evaluateReadiness(for: stage4Profile, asOf: week5Day, calendar: calendar).isDeloadWeek == true)
        #expect(progression.evaluateReadiness(for: stage4Profile, asOf: week6Day, calendar: calendar).isDeloadWeek == false)
        #expect(progression.evaluateReadiness(for: stage4Profile, asOf: week10Day, calendar: calendar).isDeloadWeek == true)

        let normalPlan = progression.generateWorkoutPlan(
            kind: .anchor,
            for: stage4Profile,
            catalog: catalog,
            asOf: week6Day,
            calendar: calendar
        )
        let deloadPlan = progression.generateWorkoutPlan(
            kind: .anchor,
            for: stage4Profile,
            catalog: catalog,
            asOf: week10Day,
            calendar: calendar
        )

        #expect(normalPlan.isDeloadAdjusted == false)
        #expect(normalPlan.totalDurationSeconds == 900)
        #expect(deloadPlan.isDeloadAdjusted == true)
        #expect(deloadPlan.totalDurationSeconds == 630) // exact −30% of 900s
        #expect(deloadPlan.stations.reduce(0) { $0 + $1.totalSeconds } == 630)

        // Also check Stage 1 (300 -> 210) and Stage 2 (600 -> 420).
        let stage1Deload = progression.generateWorkoutPlan(
            kind: .anchor,
            for: UserProgressionProfile(currentStage: .ignition, startedAt: start),
            catalog: catalog,
            asOf: week5Day,
            calendar: calendar
        )
        let stage2Deload = progression.generateWorkoutPlan(
            kind: .anchor,
            for: UserProgressionProfile(currentStage: .momentum, startedAt: start),
            catalog: catalog,
            asOf: week5Day,
            calendar: calendar
        )
        #expect(stage1Deload.totalDurationSeconds == 210)
        #expect(stage1Deload.stations.reduce(0) { $0 + $1.totalSeconds } == 210)
        #expect(stage2Deload.totalDurationSeconds == 420)
        #expect(stage2Deload.stations.reduce(0) { $0 + $1.totalSeconds } == 420)
    }

    // MARK: - 7. Graceful Regression (3 Missed Days) + 3-Day Re-entry Restoration

    @Test("Graceful regression after 3 consecutive missed days and smooth restoration after 3 re-entry days")
    func gracefulRegressionAndReentryRestoration() throws {
        let calendar = try Self.makeUTCCalendar()
        let catalog = Self.makeSyntheticCatalog()
        let progression = ProgressionEngine()
        let policy = LockPolicyEngine(progressionEngine: progression, calendar: calendar)
        let start = try Self.makeDate(2026, 1, 5, hour: 9, minute: 0, calendar: calendar)

        // User completes Day 0 in Stage 3 (.resilience).
        var profile = UserProgressionProfile(
            currentStage: .resilience,
            startedAt: start,
            history: [
                SessionLogEntry(
                    date: start,
                    kind: .anchor,
                    stageAtSession: .resilience,
                    exerciseIds: ["pushup_standard_t3"],
                    patternsWorked: [.push],
                    durationSeconds: 900,
                    completed: true
                )
            ]
        )

        // Day 3 (missed Days 1 and 2 = only 2 missed days) -> NO regression yet!
        let day3 = try #require(calendar.date(byAdding: .day, value: 3, to: start))
        let evalDay3 = progression.evaluateReadiness(for: profile, asOf: day3, calendar: calendar)
        #expect(evalDay3.consecutiveMissedDays == 2)
        #expect(evalDay3.shouldRegress == false)

        // Day 4 (missed Days 1, 2, 3 = 3 consecutive missed days) -> Graceful Regression triggers!
        let day4 = try #require(calendar.date(byAdding: .day, value: 4, to: start))
        let evalDay4 = progression.evaluateReadiness(for: profile, asOf: day4, calendar: calendar)
        #expect(evalDay4.consecutiveMissedDays == 3)
        #expect(evalDay4.shouldRegress == true)
        #expect(evalDay4.recommendedStage == .momentum)

        profile = progression.applyProgressionUpdate(to: profile, asOf: day4, calendar: calendar)
        #expect(profile.currentStage == .momentum)
        #expect(profile.stageBeforeRegression == .resilience)
        #expect(profile.regressionDaysRemaining == 3)

        // Re-running applyProgressionUpdate on the same day must be idempotent (no double drop).
        let idempotent = progression.applyProgressionUpdate(to: profile, asOf: day4, calendar: calendar)
        #expect(idempotent.currentStage == .momentum)
        #expect(idempotent.regressionDaysRemaining == 3)

        // Re-entry plans carry isRegressionAdjusted == true.
        let reentryPlan = progression.generateWorkoutPlan(
            kind: .anchor,
            for: profile,
            catalog: catalog,
            asOf: day4,
            calendar: calendar
        )
        #expect(reentryPlan.isRegressionAdjusted == true)
        #expect(reentryPlan.stage == .momentum)

        // Complete Re-entry Day 1 (Day 4): 3 -> 2.
        let (_, afterDay4) = policy.recordCompletion(
            entry: SessionLogEntry(
                date: day4,
                kind: .anchor,
                stageAtSession: .momentum,
                exerciseIds: ["pushup_incline_t2"],
                patternsWorked: [.push],
                durationSeconds: 600,
                completed: true
            ),
            for: profile,
            sourceDeviceName: "MacBook Pro",
            sensorMode: .bothActive,
            now: day4
        )
        profile = afterDay4
        #expect(profile.regressionDaysRemaining == 2)
        #expect(profile.currentStage == .momentum)

        // Second session on the SAME day (Day 4) must NOT double-credit re-entry days.
        let (_, afterSameDayExtra) = policy.recordCompletion(
            entry: SessionLogEntry(
                date: day4.addingTimeInterval(3_600),
                kind: .activeRecovery,
                stageAtSession: .momentum,
                exerciseIds: ["wall_angels_t1"],
                patternsWorked: [.pull],
                durationSeconds: 180,
                completed: true,
                usedActiveRecoverySwap: true
            ),
            for: profile,
            sourceDeviceName: "MacBook Pro",
            sensorMode: .poseOnly,
            now: day4.addingTimeInterval(3_600)
        )
        profile = afterSameDayExtra
        #expect(profile.regressionDaysRemaining == 2)

        // Calling applyProgressionUpdate after recordCompletion must NOT double-decrement.
        profile = progression.applyProgressionUpdate(to: profile, asOf: day4.addingTimeInterval(7_200), calendar: calendar)
        #expect(profile.regressionDaysRemaining == 2)

        // Complete Re-entry Day 2 (Day 5): 2 -> 1.
        let day5 = try #require(calendar.date(byAdding: .day, value: 5, to: start))
        let (_, afterDay5) = policy.recordCompletion(
            entry: SessionLogEntry(
                date: day5,
                kind: .anchor,
                stageAtSession: .momentum,
                exerciseIds: ["scap_retraction_t2"],
                patternsWorked: [.pull],
                durationSeconds: 600,
                completed: true
            ),
            for: profile,
            sourceDeviceName: "MacBook Pro",
            sensorMode: .bothActive,
            now: day5
        )
        profile = afterDay5
        #expect(profile.regressionDaysRemaining == 1)
        #expect(profile.currentStage == .momentum)

        // Complete Re-entry Day 3 (Day 6): 1 -> 0 and smoothly restores .resilience!
        let day6 = try #require(calendar.date(byAdding: .day, value: 6, to: start))
        let (_, afterDay6) = policy.recordCompletion(
            entry: SessionLogEntry(
                date: day6,
                kind: .anchor,
                stageAtSession: .momentum,
                exerciseIds: ["bodyweight_squat_t2"],
                patternsWorked: [.squat],
                durationSeconds: 600,
                completed: true
            ),
            for: profile,
            sourceDeviceName: "MacBook Pro",
            sensorMode: .bothActive,
            now: day6
        )
        profile = afterDay6
        #expect(profile.regressionDaysRemaining == 0)
        #expect(profile.stageBeforeRegression == nil)
        #expect(profile.currentStage == .resilience)

        // Stage 1 floor check: missing 3 days at .ignition stays at .ignition.
        let ignitionProfile = UserProgressionProfile(currentStage: .ignition, startedAt: start)
        let regressedIgnition = progression.applyProgressionUpdate(to: ignitionProfile, asOf: day4, calendar: calendar)
        #expect(regressedIgnition.currentStage == .ignition)
        #expect(regressedIgnition.regressionDaysRemaining == 3)
        #expect(regressedIgnition.stageBeforeRegression == .ignition)
    }

    // MARK: - 8. Stage-Coupled Snoozes, Debt Cap, Anchor Paydown & Emergency Escape

    @Test("Stage-coupled snooze rules, Exercise Debt accrual, cap enforcement, paydown, and emergency escape")
    func snoozeRulesDebtCapAndAnchorPaydown() throws {
        let calendar = try Self.makeUTCCalendar()
        let catalog = Self.makeSyntheticCatalog()
        let progression = ProgressionEngine()
        let policy = LockPolicyEngine(progressionEngine: progression, calendar: calendar)
        let now = try Self.makeDate(2026, 1, 12, hour: 11, minute: 0, calendar: calendar)

        // Stage 1 (Soft): 2 free snoozes/day (15m each), 3rd adds +2m debt.
        var s1 = UserProgressionProfile(currentStage: .ignition, startedAt: now)
        let (s1First, s1After1) = policy.handleSnoozeOrOverride(request: .freeOrDebtSnooze, reasonTag: nil, for: s1, now: now, calendar: calendar)
        #expect(s1First.granted == true)
        #expect(s1First.usedFreeSnooze == true)
        #expect(s1First.deferralDurationMinutes == 15)
        #expect(s1First.addedDebtMinutes == 0)
        #expect(s1First.freeSnoozesRemainingToday == 1)

        let (s1Second, s1After2) = policy.handleSnoozeOrOverride(request: .freeOrDebtSnooze, reasonTag: nil, for: s1After1, now: now.addingTimeInterval(900), calendar: calendar)
        #expect(s1Second.granted == true)
        #expect(s1Second.usedFreeSnooze == true)
        #expect(s1Second.addedDebtMinutes == 0)
        #expect(s1Second.freeSnoozesRemainingToday == 0)

        let (s1Third, s1After3) = policy.handleSnoozeOrOverride(request: .freeOrDebtSnooze, reasonTag: nil, for: s1After2, now: now.addingTimeInterval(1_800), calendar: calendar)
        #expect(s1Third.granted == true)
        #expect(s1Third.usedFreeSnooze == false)
        #expect(s1Third.addedDebtMinutes == 2)
        #expect(s1After3.exerciseDebtMinutes == 2)
        s1 = s1After3

        // Stage 2 (Firm): 1 free snooze/day; 2nd adds +2m debt; cap stops runaway debt at 10m.
        var s2 = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: now,
            exerciseDebtMinutes: 6,
            maxExerciseDebtMinutes: 10
        )
        let (s2First, s2After1) = policy.handleSnoozeOrOverride(request: .freeOrDebtSnooze, reasonTag: nil, for: s2, now: now, calendar: calendar)
        #expect(s2First.granted == true)
        #expect(s2First.usedFreeSnooze == true)
        #expect(s2First.addedDebtMinutes == 0)
        #expect(s2First.freeSnoozesRemainingToday == 0)

        let (s2Second, s2After2) = policy.handleSnoozeOrOverride(request: .freeOrDebtSnooze, reasonTag: nil, for: s2After1, now: now.addingTimeInterval(900), calendar: calendar)
        #expect(s2Second.granted == true)
        #expect(s2Second.usedFreeSnooze == false)
        #expect(s2Second.addedDebtMinutes == 2)
        #expect(s2After2.exerciseDebtMinutes == 8)

        let (s2Third, s2After3) = policy.handleSnoozeOrOverride(request: .freeOrDebtSnooze, reasonTag: nil, for: s2After2, now: now.addingTimeInterval(1_800), calendar: calendar)
        #expect(s2Third.granted == true)
        #expect(s2Third.addedDebtMinutes == 2)
        #expect(s2After3.exerciseDebtMinutes == 10)

        // At 10/10 cap -> DENIED! Debt never spirals past cap.
        let (s2AtCap, s2AfterCap) = policy.handleSnoozeOrOverride(request: .freeOrDebtSnooze, reasonTag: nil, for: s2After3, now: now.addingTimeInterval(2_700), calendar: calendar)
        #expect(s2AtCap.granted == false)
        #expect(s2AtCap.addedDebtMinutes == 0)
        #expect(s2AfterCap.exerciseDebtMinutes == 10)
        #expect(s2AtCap.denialReason != nil)
        s2 = s2AfterCap

        // Anchor plan incorporates carried debt (+10m on 10m base = 20m = 1200s) and completion pays it down!
        let debtPlan = progression.generateWorkoutPlan(kind: .anchor, for: s2, catalog: catalog, asOf: now, calendar: calendar)
        #expect(debtPlan.debtMinutesIncluded == 10)
        #expect(debtPlan.totalDurationSeconds == 1_200)

        let (_, s2PaidDown) = policy.recordCompletion(
            entry: SessionLogEntry(
                date: now.addingTimeInterval(3_600),
                kind: .anchor,
                stageAtSession: .momentum,
                exerciseIds: debtPlan.stations.map(\.exerciseId),
                patternsWorked: debtPlan.scheduledPatterns,
                durationSeconds: debtPlan.totalDurationSeconds,
                completed: true
            ),
            for: s2,
            sourceDeviceName: "MacBook Pro",
            sensorMode: .bothActive,
            now: now.addingTimeInterval(3_600)
        )
        #expect(s2PaidDown.exerciseDebtMinutes == 0)

        // Stage 3 / 4 (Strict): 0 free snoozes; debt-only override requires reasonTag, max 1/day, +2m debt.
        var s3 = UserProgressionProfile(currentStage: .resilience, startedAt: now)
        let (s3FreeDenied, _) = policy.handleSnoozeOrOverride(request: .freeOrDebtSnooze, reasonTag: nil, for: s3, now: now, calendar: calendar)
        #expect(s3FreeDenied.granted == false)
        #expect(s3FreeDenied.freeSnoozesRemainingToday == 0)

        let (s3EmptyReasonDenied, _) = policy.handleSnoozeOrOverride(request: .debtOnlyOverride, reasonTag: "   ", for: s3, now: now, calendar: calendar)
        #expect(s3EmptyReasonDenied.granted == false)
        #expect(s3EmptyReasonDenied.requiresReasonTag == true)

        let (s3Override1, s3AfterOverride1) = policy.handleSnoozeOrOverride(request: .debtOnlyOverride, reasonTag: "production incident", for: s3, now: now, calendar: calendar)
        #expect(s3Override1.granted == true)
        #expect(s3Override1.addedDebtMinutes == 2)
        #expect(s3Override1.requiresHoldSeconds == 30)
        #expect(s3AfterOverride1.exerciseDebtMinutes == 2)
        s3 = s3AfterOverride1

        // 2nd debt-only override on the SAME day -> denied (max 1/day).
        let (s3Override2Denied, s3AfterDenied) = policy.handleSnoozeOrOverride(request: .debtOnlyOverride, reasonTag: "still debugging", for: s3, now: now.addingTimeInterval(3_600), calendar: calendar)
        #expect(s3Override2Denied.granted == false)
        #expect(s3AfterDenied.exerciseDebtMinutes == 2)

        // Emergency escape ALWAYS logs cleanly and releases without crashing even in Stage 4 at debt cap.
        let s4Capped = UserProgressionProfile(currentStage: .mastery, startedAt: now, exerciseDebtMinutes: 10, maxExerciseDebtMinutes: 10)
        let (escapeOutcome, s4AfterEscape) = policy.handleSnoozeOrOverride(
            request: .emergencyEscape,
            reasonTag: "urgent medical call",
            for: s4Capped,
            now: now,
            calendar: calendar
        )
        #expect(escapeOutcome.granted == true)
        #expect(escapeOutcome.addedDebtMinutes == 0)
        #expect(escapeOutcome.requiresHoldSeconds == 15)
        #expect(s4AfterEscape.history.last?.usedEmergencyOverride == true)
        #expect(s4AfterEscape.history.last?.overrideReason == "urgent medical call")
        #expect(s1.exerciseDebtMinutes == 2)
    }

    // MARK: - 9. Active Hours, Active Calls, 2-Min Heads-Up, Stage Cadence & Active Recovery Swap

    @Test("Schedule policy enforces active hours, active calls, 2-min heads-up, stage cadence, and Active Recovery swap")
    func schedulePolicyAndActiveRecoverySwap() throws {
        let calendar = try Self.makeUTCCalendar()
        let catalog = Self.makeSyntheticCatalog()
        let progression = ProgressionEngine()
        let policy = LockPolicyEngine(progressionEngine: progression, calendar: calendar)

        // Monday 2026-01-12
        let mon0859 = try Self.makeDate(2026, 1, 12, hour: 8, minute: 59, calendar: calendar)
        let mon0900 = try Self.makeDate(2026, 1, 12, hour: 9, minute: 0, calendar: calendar)
        let mon1057 = try Self.makeDate(2026, 1, 12, hour: 10, minute: 57, calendar: calendar)
        let mon1058 = try Self.makeDate(2026, 1, 12, hour: 10, minute: 58, calendar: calendar)
        let mon1100 = try Self.makeDate(2026, 1, 12, hour: 11, minute: 0, calendar: calendar)
        let mon2100 = try Self.makeDate(2026, 1, 12, hour: 21, minute: 0, calendar: calendar)
        let sat1200 = try Self.makeDate(2026, 1, 17, hour: 12, minute: 0, calendar: calendar)

        let stage1Profile = UserProgressionProfile(
            currentStage: .ignition,
            startedAt: mon0900,
            activeHours: ActiveHoursSchedule(
                weekdayStartMinute: 9 * 60,
                weekdayEndMinute: 21 * 60,
                enableWeekendLocks: false
            )
        )

        // Outside active hours (08:59, 21:00, Saturday when weekend disabled).
        let beforeWindow = policy.evaluateSchedule(for: stage1Profile, now: mon0859, lastSessionEndedAt: nil, snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(beforeWindow.action == .deferred)
        #expect(beforeWindow.deferralReason == .outsideActiveHours)
        #expect(beforeWindow.nextTriggerDate == mon0900)

        let afterWindow = policy.evaluateSchedule(for: stage1Profile, now: mon2100, lastSessionEndedAt: nil, snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(afterWindow.action == .deferred)
        #expect(afterWindow.deferralReason == .outsideActiveHours)

        let weekendOff = policy.evaluateSchedule(for: stage1Profile, now: sat1200, lastSessionEndedAt: nil, snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(weekendOff.action == .deferred)
        #expect(weekendOff.deferralReason == .outsideActiveHours)

        // Mandatory 2-minute heads-up window (Stage 1 interval = 120m from 09:00 -> trigger at 11:00).
        let idleBeforeHeadsUp = policy.evaluateSchedule(for: stage1Profile, now: mon1057, lastSessionEndedAt: mon0900, snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(idleBeforeHeadsUp.action == .none)
        #expect(idleBeforeHeadsUp.nextTriggerDate == mon1100)

        let headsUp = policy.evaluateSchedule(for: stage1Profile, now: mon1058, lastSessionEndedAt: mon0900, snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(headsUp.action == .headsUp)
        #expect(headsUp.headsUpLeadSeconds == 120)
        #expect(headsUp.sessionKind == .anchor)

        let engage = policy.evaluateSchedule(for: stage1Profile, now: mon1100, lastSessionEndedAt: mon0900, snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(engage.action == .engageLock)
        #expect(engage.sessionKind == .anchor)

        // Active call / mic / camera / calendar meeting defers lock by >= 2 minutes.
        let inCall = policy.evaluateSchedule(for: stage1Profile, now: mon1100, lastSessionEndedAt: mon0900, snoozedUntil: nil, isInActiveCallOrMeeting: true, calendar: calendar)
        #expect(inCall.action == .deferred)
        #expect(inCall.deferralReason == .activeCallOrCamera)
        #expect(inCall.nextTriggerDate == mon1100.addingTimeInterval(120))

        // Active snooze defers until snoozedUntil, then engages once snooze expires.
        let snoozeEnd = mon1100.addingTimeInterval(15 * 60)
        let snoozed = policy.evaluateSchedule(for: stage1Profile, now: mon1100.addingTimeInterval(300), lastSessionEndedAt: mon0900, snoozedUntil: snoozeEnd, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(snoozed.action == .deferred)
        #expect(snoozed.deferralReason == .snoozed)
        #expect(snoozed.nextTriggerDate == snoozeEnd)

        let afterSnooze = policy.evaluateSchedule(for: stage1Profile, now: snoozeEnd, lastSessionEndedAt: mon0900, snoozedUntil: snoozeEnd, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(afterSnooze.action == .engageLock)

        // Stage 3 Daily Wave scheduling: morning warmup before noon, snack between, afternoon anchor after noon.
        var stage3Profile = UserProgressionProfile(currentStage: .resilience, startedAt: mon0900)
        let mon1015 = try Self.makeDate(2026, 1, 12, hour: 10, minute: 15, calendar: calendar) // +75m from 09:00
        let morningDecision = policy.evaluateSchedule(for: stage3Profile, now: mon1015, lastSessionEndedAt: nil, snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(morningDecision.action == .engageLock)
        #expect(morningDecision.sessionKind == .morningWarmup)

        stage3Profile.history.append(
            SessionLogEntry(
                date: mon1015,
                kind: .morningWarmup,
                stageAtSession: .resilience,
                exerciseIds: ["march_rolls_t1"],
                patternsWorked: [.cardioMobility],
                durationSeconds: 300,
                completed: true
            )
        )
        let mon1135 = try Self.makeDate(2026, 1, 12, hour: 11, minute: 35, calendar: calendar)
        let midMorningSnack = policy.evaluateSchedule(for: stage3Profile, now: mon1135, lastSessionEndedAt: mon1015.addingTimeInterval(300), snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(midMorningSnack.action == .engageLock)
        #expect(midMorningSnack.sessionKind == .exerciseSnack)

        let mon1300 = try Self.makeDate(2026, 1, 12, hour: 13, minute: 0, calendar: calendar)
        let afternoonAnchor = policy.evaluateSchedule(for: stage3Profile, now: mon1300, lastSessionEndedAt: mon1135, snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar)
        #expect(afternoonAnchor.action == .engageLock)
        #expect(afternoonAnchor.sessionKind == .anchor)

        // 1-tap Active Recovery swap works with 0 debt and produces a verified gentle mobility plan.
        let (swapOutcome, _) = policy.handleSnoozeOrOverride(request: .activeRecoverySwap, reasonTag: nil, for: stage3Profile, now: mon1300, calendar: calendar)
        #expect(swapOutcome.granted == true)
        #expect(swapOutcome.swappedToActiveRecovery == true)
        #expect(swapOutcome.addedDebtMinutes == 0)

        let recoveryPlan = policy.activeRecoverySubstitution(for: stage3Profile, catalog: catalog, asOf: mon1300, calendar: calendar)
        #expect(recoveryPlan.kind == .activeRecovery)
        #expect(!recoveryPlan.stations.isEmpty)
        #expect(recoveryPlan.debtMinutesIncluded == 0)
        #expect(recoveryPlan.stations.allSatisfy { catalog.exercise(withID: $0.exerciseId)?.isActiveRecovery == true })
    }

    // MARK: - 10. Deterministic Signed WorkoutCompletionToken & Exercise Snack Durations

    @Test("Completion token signing is deterministic, tamper-evident, and snacks scale 60/75/90s by stage")
    func completionTokenAndSnackDurations() throws {
        let calendar = try Self.makeUTCCalendar()
        let catalog = Self.makeSyntheticCatalog()
        let progression = ProgressionEngine()
        let policy = LockPolicyEngine(progressionEngine: progression, calendar: calendar)
        let now = try Self.makeDate(2026, 1, 12, hour: 14, minute: 0, calendar: calendar)

        // Verify snack durations match stage ladder: 60s, 75s, 90s, 90s.
        let expectedSnackSeconds: [(ProgressionStage, Int)] = [
            (.ignition, 60),
            (.momentum, 75),
            (.resilience, 90),
            (.mastery, 90)
        ]
        for (stage, seconds) in expectedSnackSeconds {
            let profile = UserProgressionProfile(currentStage: stage, startedAt: now)
            let snack = progression.generateWorkoutPlan(kind: .exerciseSnack, for: profile, catalog: catalog, asOf: now, calendar: calendar)
            #expect(snack.kind == .exerciseSnack)
            #expect(snack.totalDurationSeconds == seconds)
            #expect(snack.stations.reduce(0) { $0 + $1.totalSeconds } == seconds)
        }

        // Verify deterministic SHA-256 token signature & tamper detection.
        let fixedEntryID = UUID()
        let entry = SessionLogEntry(
            id: fixedEntryID,
            date: now,
            kind: .anchor,
            stageAtSession: .mastery,
            exerciseIds: ["pushup_diamond_t4"],
            patternsWorked: [.push],
            durationSeconds: 900,
            completed: true,
            averageFormScore: 0.92,
            averageFusedScore: 0.89
        )
        let profile = UserProgressionProfile(
            currentStage: .mastery,
            startedAt: now,
            customSnackIntervalMinutes: 75
        )

        let (tokenA, _) = policy.recordCompletion(entry: entry, for: profile, sourceDeviceName: "MacBook Pro", sensorMode: .bothActive, now: now)
        let (tokenB, _) = policy.recordCompletion(entry: entry, for: profile, sourceDeviceName: "MacBook Pro", sensorMode: .bothActive, now: now)

        #expect(tokenA.signature.hasPrefix("sha256:"))
        #expect(tokenA.signature.count == 7 + 64)
        #expect(tokenA.signature == tokenB.signature)
        #expect(tokenA.validUntil == now.addingTimeInterval(75 * 60))
        #expect(LockPolicyEngine.verifyToken(tokenA) == true)

        let tampered = WorkoutCompletionToken(
            id: tokenA.id,
            sessionId: tokenA.sessionId,
            kind: tokenA.kind,
            stage: tokenA.stage,
            completedAt: tokenA.completedAt,
            validUntil: tokenA.validUntil,
            sourceDeviceName: tokenA.sourceDeviceName,
            verifiedDurationSeconds: 120, // altered!
            averageFusedScore: tokenA.averageFusedScore,
            sensorMode: tokenA.sensorMode,
            signature: tokenA.signature
        )
        #expect(LockPolicyEngine.verifyToken(tampered) == false)
    }

    // MARK: - 11. Edge Cases: Partial & Deload Debt Paydown, Next-Day Override Reset, Direct Re-entry & Empty Catalog

    @Test("Edge cases: partial/deload debt paydown, next-day strict override reset, direct re-entry, custom cadence, empty catalog")
    func edgeCasesDebtPaydownOverrideResetAndResilience() throws {
        let calendar = try Self.makeUTCCalendar()
        let catalog = Self.makeSyntheticCatalog()
        let progression = ProgressionEngine()
        let policy = LockPolicyEngine(progressionEngine: progression, calendar: calendar)

        let start = try Self.makeDate(2026, 1, 5, hour: 9, minute: 0, calendar: calendar)
        let week5Day = try #require(calendar.date(byAdding: .day, value: 28, to: start))

        // Partial paydown: 6m debt in Stage 2 (600s base); 720s anchor pays down 2m -> 4m remaining.
        // Snacks and Active Recovery must NOT pay down anchor debt.
        var debtProfile = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: start,
            exerciseDebtMinutes: 6,
            maxExerciseDebtMinutes: 10
        )
        let (_, afterSnack) = policy.recordCompletion(
            entry: SessionLogEntry(
                date: start,
                kind: .exerciseSnack,
                stageAtSession: .momentum,
                exerciseIds: ["step_jacks_t2"],
                patternsWorked: [.cardioMobility],
                durationSeconds: 75,
                completed: true
            ),
            for: debtProfile,
            sourceDeviceName: "MacBook Pro",
            sensorMode: .poseOnly,
            now: start
        )
        #expect(afterSnack.exerciseDebtMinutes == 6)

        let (_, afterPartialAnchor) = policy.recordCompletion(
            entry: SessionLogEntry(
                date: start.addingTimeInterval(3_600),
                kind: .anchor,
                stageAtSession: .momentum,
                exerciseIds: ["pushup_incline_t2"],
                patternsWorked: [.push],
                durationSeconds: 720, // 600s base + 120s debt
                completed: true
            ),
            for: afterSnack,
            sourceDeviceName: "MacBook Pro",
            sensorMode: .bothActive,
            now: start.addingTimeInterval(3_600)
        )
        #expect(afterPartialAnchor.exerciseDebtMinutes == 4)

        // Deload + debt paydown in Week 5: Stage 2 deload base is 420s + 4m debt = 660s -> pays down all 4m to 0.
        debtProfile = afterPartialAnchor
        let deloadDebtPlan = progression.generateWorkoutPlan(
            kind: .anchor,
            for: debtProfile,
            catalog: catalog,
            asOf: week5Day,
            calendar: calendar
        )
        #expect(deloadDebtPlan.isDeloadAdjusted == true)
        #expect(deloadDebtPlan.debtMinutesIncluded == 4)
        #expect(deloadDebtPlan.totalDurationSeconds == 660)

        let (_, afterDeloadDebtAnchor) = policy.recordCompletion(
            entry: SessionLogEntry(
                date: week5Day,
                kind: .anchor,
                stageAtSession: .momentum,
                exerciseIds: deloadDebtPlan.stations.map(\.exerciseId),
                patternsWorked: deloadDebtPlan.scheduledPatterns,
                durationSeconds: deloadDebtPlan.totalDurationSeconds,
                completed: true
            ),
            for: debtProfile,
            sourceDeviceName: "MacBook Pro",
            sensorMode: .bothActive,
            now: week5Day
        )
        #expect(afterDeloadDebtAnchor.exerciseDebtMinutes == 0)

        // Strict daily override limit resets on the next calendar day.
        let day1 = try Self.makeDate(2026, 1, 12, hour: 11, minute: 0, calendar: calendar)
        let day2 = try Self.makeDate(2026, 1, 13, hour: 11, minute: 0, calendar: calendar)
        let stage4 = UserProgressionProfile(
            currentStage: .mastery,
            startedAt: start,
            customSnackIntervalMinutes: 80
        )
        let (ov1, stage4AfterDay1) = policy.handleSnoozeOrOverride(request: .debtOnlyOverride, reasonTag: "client demo", for: stage4, now: day1, calendar: calendar)
        #expect(ov1.granted == true)
        let (ov1Second, _) = policy.handleSnoozeOrOverride(request: .debtOnlyOverride, reasonTag: "second ask", for: stage4AfterDay1, now: day1.addingTimeInterval(1_800), calendar: calendar)
        #expect(ov1Second.granted == false)
        let (ov2NextDay, stage4AfterDay2) = policy.handleSnoozeOrOverride(request: .debtOnlyOverride, reasonTag: "release freeze", for: stage4AfterDay1, now: day2, calendar: calendar)
        #expect(ov2NextDay.granted == true)
        #expect(stage4AfterDay2.exerciseDebtMinutes == 4)

        // Stage 4 custom snack cadence (80m from 09:00 -> 10:20 trigger; 10:18 -> headsUp; 10:20 -> engageLock).
        let day1At0900 = try Self.makeDate(2026, 1, 12, hour: 9, minute: 0, calendar: calendar)
        let day1At1018 = try Self.makeDate(2026, 1, 12, hour: 10, minute: 18, calendar: calendar)
        let day1At1020 = try Self.makeDate(2026, 1, 12, hour: 10, minute: 20, calendar: calendar)
        #expect(policy.evaluateSchedule(for: stage4, now: day1At1018, lastSessionEndedAt: day1At0900, snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar).action == .headsUp)
        #expect(policy.evaluateSchedule(for: stage4, now: day1At1020, lastSessionEndedAt: day1At0900, snoozedUntil: nil, isInActiveCallOrMeeting: false, calendar: calendar).action == .engageLock)

        // Direct-history re-entry restoration via applyProgressionUpdate without recordCompletion.
        var directRegressed = UserProgressionProfile(
            currentStage: .mastery,
            startedAt: start,
            history: [
                SessionLogEntry(date: start, kind: .anchor, stageAtSession: .mastery, exerciseIds: ["a"], patternsWorked: [.push], durationSeconds: 900, completed: true)
            ]
        )
        let day4 = try #require(calendar.date(byAdding: .day, value: 4, to: start))
        directRegressed = progression.applyProgressionUpdate(to: directRegressed, asOf: day4, calendar: calendar)
        #expect(directRegressed.currentStage == .resilience)
        #expect(directRegressed.regressionDaysRemaining == 3)
        for offset in 4...6 {
            let d = try #require(calendar.date(byAdding: .day, value: offset, to: start))
            directRegressed.history.append(
                SessionLogEntry(date: d, kind: .anchor, stageAtSession: .resilience, exerciseIds: ["a"], patternsWorked: [.push], durationSeconds: 900, completed: true)
            )
        }
        let day6 = try #require(calendar.date(byAdding: .day, value: 6, to: start))
        directRegressed = progression.applyProgressionUpdate(to: directRegressed, asOf: day6, calendar: calendar)
        #expect(directRegressed.currentStage == .mastery)
        #expect(directRegressed.regressionDaysRemaining == 0)
        #expect(directRegressed.stageBeforeRegression == nil)

        // Empty catalog resilience across all 4 session kinds (never crashes).
        let emptyCatalog = CalisthenicsCatalog(version: "0.0.0", exercises: [])
        for kind in SessionKind.allCases {
            let emptyPlan = progression.generateWorkoutPlan(kind: kind, for: stage4, catalog: emptyCatalog, asOf: day1, calendar: calendar)
            #expect(emptyPlan.stations.isEmpty)
            #expect(emptyPlan.totalDurationSeconds == 0)
        }
    }
}
