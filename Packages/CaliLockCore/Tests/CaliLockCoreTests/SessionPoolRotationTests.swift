import Foundation
import Testing
@testable import CaliLockCore

@Suite("Anchor, Morning Warm-Up, and Active Recovery LRU Rotation")
struct SessionPoolRotationTests {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func log(
        _ plan: WorkoutPlan,
        at date: Date,
        completed: Bool = true,
        usedEmergencyOverride: Bool = false
    ) -> SessionLogEntry {
        SessionLogEntry(
            date: date,
            kind: plan.kind,
            stageAtSession: plan.stage,
            exerciseIds: plan.stations.map(\.exerciseId),
            patternsWorked: plan.scheduledPatterns,
            durationSeconds: plan.totalDurationSeconds,
            completed: completed,
            usedEmergencyOverride: usedEmergencyOverride
        )
    }

    @Test("Anchor sessions rotate all 3 exercises per Tier 1 pattern while preserving 48h split recovery and empty-history order")
    func anchorRotatesAllThreeTier1MovesPerPattern() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()
        var profile = UserProgressionProfile(currentStage: .ignition, startedAt: start, equipment: .bodyweightOnly)

        var seenByPattern: [MovementPattern: Set<String>] = [:]
        var previousStrengthPatterns = Set<MovementPattern>()

        for day in 0..<6 {
            let date = calendar.date(byAdding: .day, value: day, to: start)!.addingTimeInterval(3_600)
            let plan = engine.generateWorkoutPlan(
                kind: .anchor,
                for: profile,
                catalog: catalog,
                asOf: date,
                calendar: calendar
            )

            if day == 0 {
                // Exact deterministic alphabetical order on empty history.
                #expect(plan.stations.map(\.exerciseId) == [
                    "pushup_box_t1", "squat_box_t1", "march_shoulder_rolls_t1", "pushup_wall_t1", "squat_hold_t1"
                ])
            }

            // 48h split recovery preserved across consecutive daily anchors.
            let currentStrength = Set(plan.scheduledPatterns.filter(\.isStrengthPattern))
            if day > 0 {
                #expect(currentStrength.isDisjoint(with: previousStrengthPatterns), "day \(day) violated 48h split")
            }
            previousStrengthPatterns = currentStrength

            for station in plan.stations {
                seenByPattern[station.pattern, default: []].insert(station.exerciseId)
            }
            profile.history.append(log(plan, at: date))
        }

        // Every single pattern has 3 Tier 1 moves and none is starved after 6 days (3 Split A + 3 Split B).
        for pattern in MovementPattern.allCases {
            let expectedTier1 = Set(
                catalog.eligibleExercises(pattern: pattern, minTier: 1, maxTier: 1, equipment: .bodyweightOnly, weeksTendonPrep: 0)
                    .map(\.id)
            )
            #expect(expectedTier1.count == 3, "expected 3 Tier 1 moves for \(pattern)")
            #expect(seenByPattern[pattern] == expectedTier1, "\(pattern) missed \(expectedTier1.subtracting(seenByPattern[pattern] ?? []))")
        }
    }

    @Test("Stage 2 Momentum anchors rotate all 3 Tier 2 push moves (never starving pushup_knee_t2)")
    func stage2AnchorRotatesAllThreeTier2PushMoves() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()
        let baseDate = calendar.date(byAdding: .day, value: 14, to: start)!
        var profile = UserProgressionProfile(currentStage: .momentum, startedAt: start, equipment: .bodyweightOnly)

        var seenTier2Push = Set<String>()
        for day in 0..<4 {
            let date = calendar.date(byAdding: .day, value: day, to: baseDate)!
            let plan = engine.generateWorkoutPlan(
                kind: .anchor,
                for: profile,
                catalog: catalog,
                asOf: date,
                calendar: calendar
            )
            for station in plan.stations where station.pattern == .push && station.tier == 2 {
                seenTier2Push.insert(station.exerciseId)
            }
            profile.history.append(log(plan, at: date))
        }

        #expect(seenTier2Push == ["dip_bench_t2", "pushup_incline_t2", "pushup_knee_t2"])
    }

    @Test("Morning warm-ups rotate all 3 Tier 1 exercises per warm-up pattern across consecutive sessions")
    func morningWarmupRotatesAllThreeTier1MovesPerPattern() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()
        let baseDate = calendar.date(byAdding: .day, value: 21, to: start)!
        var profile = UserProgressionProfile(currentStage: .resilience, startedAt: start, equipment: .bodyweightOnly)

        let warmupPatterns: [MovementPattern] = [.cardioMobility, .pull, .hinge, .squat]
        var seenByPattern: [MovementPattern: Set<String>] = [:]

        for day in 0..<3 {
            let date = calendar.date(byAdding: .day, value: day, to: baseDate)!
            let plan = engine.generateWorkoutPlan(
                kind: .morningWarmup,
                for: profile,
                catalog: catalog,
                asOf: date,
                calendar: calendar
            )
            for station in plan.stations where station.tier == 1 {
                seenByPattern[station.pattern, default: []].insert(station.exerciseId)
            }
            profile.history.append(log(plan, at: date))
        }

        for pattern in warmupPatterns {
            let expectedTier1 = Set(
                catalog.eligibleExercises(pattern: pattern, minTier: 1, maxTier: 1, equipment: .bodyweightOnly, weeksTendonPrep: 3)
                    .map(\.id)
            )
            #expect(expectedTier1.count == 3)
            #expect(seenByPattern[pattern] == expectedTier1, "warmup \(pattern) missed \(expectedTier1.subtracting(seenByPattern[pattern] ?? []))")
        }
    }

    @Test("Active recovery rotates through all eligible Tier 1 recovery moves without repeating early")
    func activeRecoveryRotatesAllEligibleTier1Moves() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()
        var profile = UserProgressionProfile(currentStage: .ignition, startedAt: start, equipment: .bodyweightOnly)

        let expectedTier1AR = Set(
            catalog.activeRecoveryExercises
                .filter { $0.tier == 1 && $0.isEligible(for: .bodyweightOnly, weeksTendonPrep: 0) }
                .map(\.id)
        )
        #expect(expectedTier1AR.count == 18)

        var seen = Set<String>()
        var previousSet = Set<String>()
        for session in 0..<6 {
            let date = start.addingTimeInterval(TimeInterval(session * 86_400 + 3_600))
            let plan = engine.generateWorkoutPlan(
                kind: .activeRecovery,
                for: profile,
                catalog: catalog,
                asOf: date,
                calendar: calendar
            )
            #expect(plan.stations.count == 3)
            let ids = Set(plan.stations.map(\.exerciseId))
            #expect(ids.count == 3)
            #expect(ids.isDisjoint(with: previousSet), "active recovery repeated back-to-back on session \(session)")
            previousSet = ids
            seen.formUnion(ids)
            profile.history.append(log(plan, at: date))
        }

        #expect(seen == expectedTier1AR)
    }

    @Test("Incomplete, emergency-override, and future history entries do not advance anchor or recovery LRU")
    func incompleteOverrideAndFutureEntriesIgnored() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let engine = ProgressionEngine()
        let now = start.addingTimeInterval(3_600)
        var profile = UserProgressionProfile(currentStage: .ignition, startedAt: start, equipment: .bodyweightOnly)

        let baselineAnchor = engine.generateWorkoutPlan(kind: .anchor, for: profile, catalog: catalog, asOf: now, calendar: calendar)
        let baselineRecovery = engine.generateWorkoutPlan(kind: .activeRecovery, for: profile, catalog: catalog, asOf: now, calendar: calendar)

        profile.history = [
            log(baselineAnchor, at: now.addingTimeInterval(-1_800), completed: false),
            log(baselineAnchor, at: now.addingTimeInterval(-900), completed: true, usedEmergencyOverride: true),
            log(baselineAnchor, at: now.addingTimeInterval(3_600), completed: true, usedEmergencyOverride: false),
            log(baselineRecovery, at: now.addingTimeInterval(-1_800), completed: false),
            log(baselineRecovery, at: now.addingTimeInterval(-900), completed: true, usedEmergencyOverride: true),
            log(baselineRecovery, at: now.addingTimeInterval(3_600), completed: true, usedEmergencyOverride: false)
        ]

        let anchorAtNow = engine.generateWorkoutPlan(kind: .anchor, for: profile, catalog: catalog, asOf: now, calendar: calendar)
        let recoveryAtNow = engine.generateWorkoutPlan(kind: .activeRecovery, for: profile, catalog: catalog, asOf: now, calendar: calendar)
        #expect(anchorAtNow.stations.map(\.exerciseId) == baselineAnchor.stations.map(\.exerciseId))
        #expect(recoveryAtNow.stations.map(\.exerciseId) == baselineRecovery.stations.map(\.exerciseId))
    }
}
