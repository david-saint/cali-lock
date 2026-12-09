import Foundation
import Testing
@testable import CaliLockCore

@Suite("Exercise snack rotation")
struct ExerciseSnackRotationTests {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func makeProfile(
        stage: ProgressionStage,
        daysElapsed: Int = 0,
        hasFloorMat: Bool = true,
        quietApartmentOnly: Bool = true,
        hasPullUpBar: Bool = false,
        hasParallettes: Bool = false,
        history: [SessionLogEntry] = []
    ) -> (UserProgressionProfile, Date) {
        let now = calendar.date(byAdding: .day, value: daysElapsed, to: start)!
        let profile = UserProgressionProfile(
            currentStage: stage,
            startedAt: start,
            equipment: UserEquipmentConfig(
                hasPullUpBar: hasPullUpBar,
                hasParallettes: hasParallettes,
                hasFloorMat: hasFloorMat,
                quietApartmentOnly: quietApartmentOnly
            ),
            history: history
        )
        return (profile, now)
    }

    private func logSnack(
        _ plan: WorkoutPlan,
        at date: Date,
        completed: Bool = true,
        usedEmergencyOverride: Bool = false
    ) -> SessionLogEntry {
        SessionLogEntry(
            date: date,
            kind: .exerciseSnack,
            stageAtSession: plan.stage,
            exerciseIds: plan.stations.map(\.exerciseId),
            patternsWorked: plan.scheduledPatterns,
            durationSeconds: plan.totalDurationSeconds,
            completed: completed,
            usedEmergencyOverride: usedEmergencyOverride
        )
    }

    @Test("Empty snack history preserves Stage 1 first pick (march_shoulder_rolls_t1 / rhythmicCadence) even after an anchor")
    func emptyHistoryPreservesFirstPick() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()
        let (emptyProfile, now) = makeProfile(stage: .ignition)

        let firstSnack = engine.generateWorkoutPlan(
            kind: .exerciseSnack,
            for: emptyProfile,
            catalog: catalog,
            asOf: now,
            calendar: calendar
        )
        #expect(firstSnack.stations.count == 1)
        #expect(firstSnack.stations[0].exerciseId == "march_shoulder_rolls_t1")
        #expect(firstSnack.totalDurationSeconds == 60)
        #expect(firstSnack.stations[0].restSeconds == 0)
        let spec = try #require(catalog.exercise(withID: firstSnack.stations[0].exerciseId))
        #expect(spec.visionSpec.trackingMode == .rhythmicCadence)

        // Completing an anchor (which includes march_shoulder_rolls_t1) must not shift the first snack pick.
        var afterAnchor = emptyProfile
        afterAnchor.history.append(
            SessionLogEntry(
                date: now.addingTimeInterval(-3_600),
                kind: .anchor,
                stageAtSession: .ignition,
                exerciseIds: ["pushup_wall_t1", "squat_box_t1", "march_shoulder_rolls_t1", "wall_angels_t1", "hinge_standing_t1"],
                patternsWorked: [.push, .squat, .cardioMobility],
                durationSeconds: 300,
                completed: true
            )
        )
        let snackAfterAnchor = engine.generateWorkoutPlan(
            kind: .exerciseSnack,
            for: afterAnchor,
            catalog: catalog,
            asOf: now,
            calendar: calendar
        )
        #expect(snackAfterAnchor.stations.map(\.exerciseId) == ["march_shoulder_rolls_t1"])
    }

    @Test("Stage 1 rotates through all eligible floor and standing moves with zero back-to-back repeats")
    func stage1RotatesAllEligibleMovesWithoutBackToBackRepeats() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()

        // Floor mat enabled: all 18 eligible Tier 1 moves across all 6 patterns.
        let floorEligible = catalog.eligibleExercises(minTier: 1, maxTier: 1, equipment: .bodyweightOnly, weeksTendonPrep: 0)
        let floorCount = floorEligible.count
        #expect(floorCount == 18)

        var (floorProfile, now) = makeProfile(stage: .ignition, hasFloorMat: true)
        var floorPicks: [String] = []
        for idx in 0..<(floorCount * 2) {
            let t = now.addingTimeInterval(TimeInterval(idx * 3_600))
            let plan = engine.generateWorkoutPlan(
                kind: .exerciseSnack,
                for: floorProfile,
                catalog: catalog,
                asOf: t,
                calendar: calendar
            )
            #expect(plan.stations.count == 1)
            #expect(plan.totalDurationSeconds == 60)
            #expect(plan.stations[0].restSeconds == 0)
            let picked = plan.stations[0].exerciseId
            floorPicks.append(picked)
            floorProfile.history.append(logSnack(plan, at: t))
        }
        let firstFloorCycle = Array(floorPicks.prefix(floorCount))
        let secondFloorCycle = Array(floorPicks.suffix(floorCount))
        #expect(firstFloorCycle.first == "march_shoulder_rolls_t1")
        #expect(Set(firstFloorCycle) == Set(floorEligible.map(\.id)))
        #expect(secondFloorCycle == firstFloorCycle)
        for pair in zip(floorPicks, floorPicks.dropFirst()) {
            #expect(pair.0 != pair.1)
        }

        // Standing quiet (no floor mat): all 13 standing Tier 1 moves, zero floor-mat moves, zero back-to-back repeats.
        let standingEquip = UserEquipmentConfig(hasFloorMat: false, quietApartmentOnly: true)
        let standingEligible = catalog.eligibleExercises(minTier: 1, maxTier: 1, equipment: standingEquip, weeksTendonPrep: 0)
        let standingCount = standingEligible.count
        #expect(standingCount == 13)

        var (standingProfile, standingNow) = makeProfile(stage: .ignition, hasFloorMat: false, quietApartmentOnly: true)
        var standingPicks: [String] = []
        for idx in 0..<(standingCount * 2) {
            let t = standingNow.addingTimeInterval(TimeInterval(idx * 3_600))
            let plan = engine.generateWorkoutPlan(
                kind: .exerciseSnack,
                for: standingProfile,
                catalog: catalog,
                asOf: t,
                calendar: calendar
            )
            let picked = plan.stations[0].exerciseId
            #expect(catalog.exercise(withID: picked)?.requiresFloorMat == false)
            standingPicks.append(picked)
            standingProfile.history.append(logSnack(plan, at: t))
        }
        let firstStandingCycle = Array(standingPicks.prefix(standingCount))
        let secondStandingCycle = Array(standingPicks.suffix(standingCount))
        #expect(firstStandingCycle.first == "march_shoulder_rolls_t1")
        #expect(Set(firstStandingCycle) == Set(standingEligible.map(\.id)))
        #expect(secondStandingCycle == firstStandingCycle)
        for pair in zip(standingPicks, standingPicks.dropFirst()) {
            #expect(pair.0 != pair.1)
        }
    }

    @Test("Stages 2, 3, and 4 rotate 2-station distinct-pattern pairs with exact duration and zero final rest")
    func stages2To4RotateTwoStationDistinctPatternPairs() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()

        let configs: [(stage: ProgressionStage, days: Int, expectedDuration: Int)] = [
            (.momentum, 14, 75),
            (.resilience, 28, 90),
            (.mastery, 50, 90)
        ]

        for config in configs {
            var (profile, baseDate) = makeProfile(stage: config.stage, daysElapsed: config.days, hasFloorMat: true)
            let eligibleCount = catalog.eligibleExercises(
                minTier: 1,
                maxTier: config.stage.maxExerciseTier,
                equipment: profile.equipment,
                weeksTendonPrep: config.days / 7
            ).count
            let iterations = max(6, (eligibleCount + 1) / 2 + 2)

            var previousIds = Set<String>()
            var seenIds = Set<String>()
            for idx in 0..<iterations {
                let t = baseDate.addingTimeInterval(TimeInterval(idx * 3_600))
                let plan = engine.generateWorkoutPlan(
                    kind: .exerciseSnack,
                    for: profile,
                    catalog: catalog,
                    asOf: t,
                    calendar: calendar
                )
                #expect(plan.stations.count == 2, "\(config.stage) snack \(idx)")
                #expect(plan.totalDurationSeconds == config.expectedDuration, "\(config.stage) snack \(idx)")
                #expect(plan.stations.reduce(0) { $0 + $1.totalSeconds } == config.expectedDuration)
                #expect(plan.stations.last?.restSeconds == 0)
                #expect(plan.stations[0].pattern != plan.stations[1].pattern, "\(config.stage) snack \(idx)")
                #expect(plan.stations[0].exerciseId != plan.stations[1].exerciseId)

                let currentIds = Set(plan.stations.map(\.exerciseId))
                #expect(currentIds.isDisjoint(with: previousIds), "\(config.stage) repeated back-to-back at \(idx): \(currentIds)")
                seenIds.formUnion(currentIds)
                previousIds = currentIds
                profile.history.append(logSnack(plan, at: t))
            }

            // Running through enough snacks visits every eligible exercise for the stage.
            #expect(seenIds.count == eligibleCount, "\(config.stage) visited \(seenIds.count)/\(eligibleCount)")
        }
    }

    @Test("Switching between Floor and Standing Quiet mid-day rotates without getting stuck in a loop")
    func floorAndStandingQuietSwitchingDoesNotStall() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()
        var (profile, now) = makeProfile(stage: .ignition, hasFloorMat: false, quietApartmentOnly: true)

        let standingEligible = catalog.eligibleExercises(minTier: 1, maxTier: 1, equipment: profile.equipment, weeksTendonPrep: 0)
        let standingCount = standingEligible.count

        // Complete all standing Tier 1 snacks.
        var standingRun: [String] = []
        for idx in 0..<standingCount {
            let t = now.addingTimeInterval(TimeInterval(idx * 1_800))
            let plan = engine.generateWorkoutPlan(kind: .exerciseSnack, for: profile, catalog: catalog, asOf: t, calendar: calendar)
            let id = plan.stations[0].exerciseId
            standingRun.append(id)
            profile.history.append(logSnack(plan, at: t))
        }
        #expect(Set(standingRun) == Set(standingEligible.map(\.id)))
        #expect(!standingRun.contains("dead_bug_t1"))

        // Switch to Floor: an unseen floor-mat Tier 1 move comes up immediately.
        profile.equipment.hasFloorMat = true
        let tNext = now.addingTimeInterval(TimeInterval(standingCount * 1_800))
        let floorPlan = engine.generateWorkoutPlan(kind: .exerciseSnack, for: profile, catalog: catalog, asOf: tNext, calendar: calendar)
        let floorPick = try #require(floorPlan.stations.first?.exerciseId)
        #expect(catalog.exercise(withID: floorPick)?.requiresFloorMat == true)
        profile.history.append(logSnack(floorPlan, at: tNext))

        // Switch back to Standing Quiet: continues cleanly from the oldest standing move without stalling.
        profile.equipment.hasFloorMat = false
        var resumedStanding: [String] = []
        for offset in (standingCount + 1)..<(standingCount * 2 + 1) {
            let t = now.addingTimeInterval(TimeInterval(offset * 1_800))
            let plan = engine.generateWorkoutPlan(kind: .exerciseSnack, for: profile, catalog: catalog, asOf: t, calendar: calendar)
            let id = plan.stations[0].exerciseId
            #expect(catalog.exercise(withID: id)?.requiresFloorMat == false)
            resumedStanding.append(id)
            profile.history.append(logSnack(plan, at: t))
        }
        #expect(resumedStanding == standingRun)
    }

    @Test("Incomplete, emergency-override, and future snacks do not advance rotation")
    func incompleteOverrideAndFutureSnacksIgnored() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()
        var (profile, now) = makeProfile(stage: .ignition, hasFloorMat: true)

        let first = engine.generateWorkoutPlan(kind: .exerciseSnack, for: profile, catalog: catalog, asOf: now, calendar: calendar)
        #expect(first.stations.map(\.exerciseId) == ["march_shoulder_rolls_t1"])

        // Add an incomplete snack, an emergency-override snack, and a future completed snack.
        profile.history = [
            logSnack(first, at: now.addingTimeInterval(-1_800), completed: false),
            logSnack(first, at: now.addingTimeInterval(-900), completed: true, usedEmergencyOverride: true),
            logSnack(first, at: now.addingTimeInterval(3_600), completed: true, usedEmergencyOverride: false)
        ]

        let stillFirst = engine.generateWorkoutPlan(kind: .exerciseSnack, for: profile, catalog: catalog, asOf: now, calendar: calendar)
        #expect(stillFirst.stations.map(\.exerciseId) == ["march_shoulder_rolls_t1"])

        // Once referenceDate advances past the completed snack's timestamp, rotation advances.
        let afterFuture = engine.generateWorkoutPlan(
            kind: .exerciseSnack,
            for: profile,
            catalog: catalog,
            asOf: now.addingTimeInterval(3_600),
            calendar: calendar
        )
        #expect(afterFuture.stations.map(\.exerciseId) == ["prone_snow_angels_t1"])
    }

    @Test("Out-of-order history is ranked chronologically and minimal catalogs fall back cleanly")
    func outOfOrderHistoryAndMinimalCatalogFallbacks() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()
        var (profile, now) = makeProfile(stage: .ignition, hasFloorMat: false)

        // Insert all eligible standing Tier 1 moves out of chronological order, with wall_angels_t1 oldest.
        let standingIds = catalog.eligibleExercises(minTier: 1, maxTier: 1, equipment: profile.equipment, weeksTendonPrep: 0)
            .map(\.id)
        let otherIds = standingIds.filter { $0 != "wall_angels_t1" }
        var entries: [(String, TimeInterval)] = otherIds.enumerated().map { idx, id in
            (id, -TimeInterval((idx + 1) * 100))
        }
        entries.insert(("wall_angels_t1", -TimeInterval((otherIds.count + 5) * 100)), at: entries.count / 2)
        profile.history = entries.map { id, offset in
            SessionLogEntry(
                date: now.addingTimeInterval(offset),
                kind: .exerciseSnack,
                stageAtSession: .ignition,
                exerciseIds: [id],
                patternsWorked: [.cardioMobility],
                durationSeconds: 60,
                completed: true
            )
        }
        let next = engine.generateWorkoutPlan(kind: .exerciseSnack, for: profile, catalog: catalog, asOf: now, calendar: calendar)
        #expect(next.stations.map(\.exerciseId) == ["wall_angels_t1"])

        // Minimal 1-exercise catalog in Stage 2 (75s) falls back to repeating ranked[0] with exact timing.
        let march = try #require(catalog.exercise(withID: "march_shoulder_rolls_t1"))
        let singleCatalog = CalisthenicsCatalog(version: "test", exercises: [march])
        let (stage2Profile, stage2Now) = makeProfile(stage: .momentum, daysElapsed: 14)
        let singlePlan = engine.generateWorkoutPlan(kind: .exerciseSnack, for: stage2Profile, catalog: singleCatalog, asOf: stage2Now, calendar: calendar)
        #expect(singlePlan.stations.map(\.exerciseId) == ["march_shoulder_rolls_t1", "march_shoulder_rolls_t1"])
        #expect(singlePlan.totalDurationSeconds == 75)
        #expect(singlePlan.stations.last?.restSeconds == 0)

        // Minimal 2-exercise same-pattern catalog in Stage 2 (75s) falls back to ranked[1].
        let stepJacks = try #require(catalog.exercise(withID: "quiet_step_jacks_t2"))
        let samePatternCatalog = CalisthenicsCatalog(version: "test", exercises: [march, stepJacks])
        let samePatternPlan = engine.generateWorkoutPlan(kind: .exerciseSnack, for: stage2Profile, catalog: samePatternCatalog, asOf: stage2Now, calendar: calendar)
        #expect(samePatternPlan.stations.map(\.exerciseId) == ["march_shoulder_rolls_t1", "quiet_step_jacks_t2"])
        #expect(samePatternPlan.totalDurationSeconds == 75)
        #expect(samePatternPlan.stations.last?.restSeconds == 0)
    }
}
