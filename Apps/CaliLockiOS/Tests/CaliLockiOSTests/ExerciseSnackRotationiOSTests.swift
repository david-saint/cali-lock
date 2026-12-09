import CaliLockCore
import Foundation
import Testing
@testable import CaliLockiOSKit

@Suite("iOS Exercise snack rotation across Standing and Floor surfaces")
struct ExerciseSnackRotationiOSTests {
    private func finishActiveSession(_ m: inout SessionFlowMachine, from start: Date) {
        var t = start
        while m.state.activeSession != nil, t < start.addingTimeInterval(600) {
            t = t.addingTimeInterval(1)
            _ = m.send(.tick, now: t)
        }
    }

    private func anchoredProfile(stage: ProgressionStage = .ignition, daysIn: Int = 14) -> (UserProgressionProfile, Date) {
        let now = Fixture.date(hour: 12)
        let startedAt = Fixture.calendar.date(byAdding: .day, value: -daysIn, to: now)!
        var profile = UserProgressionProfile(
            currentStage: stage,
            startedAt: startedAt,
            equipment: UserEquipmentConfig(hasFloorMat: true, quietApartmentOnly: true)
        )
        // Log today's morning anchor so voluntary `startNow` schedules `.exerciseSnack`.
        profile.history.append(
            SessionLogEntry(
                date: Fixture.date(hour: 9),
                kind: .anchor,
                stageAtSession: stage,
                exerciseIds: ["pushup_wall_t1"],
                patternsWorked: [.push],
                durationSeconds: stage.anchorDurationMinutes * 60,
                completed: true
            )
        )
        return (profile, now)
    }

    @Test("Default iOS profile (hasFloorMat=true) choosing Standing every break rotates all eligible standing moves without getting stuck")
    func standingSnacksNeverStallOnUnseenFloorMove() throws {
        let (profile, baseNow) = anchoredProfile(stage: .ignition)
        #expect(profile.equipment.hasFloorMat == true)

        let standingEquip = UserEquipmentConfig(hasFloorMat: false, quietApartmentOnly: true)
        let standingEligible = Fixture.catalog.eligibleExercises(minTier: 1, maxTier: 1, equipment: standingEquip, weeksTendonPrep: 0)
        let cycleLen = standingEligible.count
        #expect(cycleLen == 13)

        var machine = SessionFlowMachine(
            profile: profile,
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar,
            defaultSurface: .standing
        )

        var pickedIds: [String] = []
        for idx in 0..<(cycleLen * 2) {
            let t = baseNow.addingTimeInterval(TimeInterval(idx * 600))
            let preview = machine.previewPlan(kind: .exerciseSnack, surface: .standing, at: t)

            _ = machine.send(.startNow, now: t)
            guard case let .choosing(context) = machine.state else {
                Issue.record("expected .choosing on snack \(idx), got \(machine.state)")
                return
            }
            #expect(context.kind == .exerciseSnack)
            let standingPlan = try #require(context.plans[.standing])
            #expect(standingPlan.stations.map(\.exerciseId) == preview.stations.map(\.exerciseId))

            _ = machine.send(.select(.standing), now: t)
            _ = machine.send(.begin, now: t)
            guard case let .working(session) = machine.state else {
                Issue.record("expected .working on snack \(idx)")
                return
            }
            let exerciseId = session.station.exerciseId
            #expect(Fixture.catalog.exercise(withID: exerciseId)?.requiresFloorMat == false)
            pickedIds.append(exerciseId)

            finishActiveSession(&machine, from: t)
            _ = machine.send(.finishAcknowledged, now: t.addingTimeInterval(120))
        }

        let firstCycle = Array(pickedIds.prefix(cycleLen))
        let secondCycle = Array(pickedIds.suffix(cycleLen))
        #expect(firstCycle.first == "march_shoulder_rolls_t1")
        #expect(Set(firstCycle) == Set(standingEligible.map(\.id)))
        #expect(secondCycle == firstCycle)
        for pair in zip(pickedIds, pickedIds.dropFirst()) {
            #expect(pair.0 != pair.1)
        }
    }

    @Test("Switching between Standing and Floor surfaces offers unseen floor moves on Floor while Standing keeps rotating")
    func switchingBetweenStandingAndFloorSurfaces() throws {
        let (profile, baseNow) = anchoredProfile(stage: .ignition)
        let standingEquip = UserEquipmentConfig(hasFloorMat: false, quietApartmentOnly: true)
        let standingCount = Fixture.catalog.eligibleExercises(minTier: 1, maxTier: 1, equipment: standingEquip, weeksTendonPrep: 0).count
        let floorOnlyCount = Fixture.catalog.eligibleExercises(minTier: 1, maxTier: 1, equipment: .bodyweightOnly, weeksTendonPrep: 0)
            .filter(\.requiresFloorMat).count

        var machine = SessionFlowMachine(
            profile: profile,
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar,
            defaultSurface: .floor
        )

        // Complete all standing Tier 1 snacks.
        for idx in 0..<standingCount {
            let t = baseNow.addingTimeInterval(TimeInterval(idx * 1_200))
            _ = machine.send(.startNow, now: t)
            _ = machine.send(.select(.standing), now: t)
            _ = machine.send(.begin, now: t)
            finishActiveSession(&machine, from: t)
            _ = machine.send(.finishAcknowledged, now: t.addingTimeInterval(120))
        }

        // Next break: Floor offers an unseen floor-mat move while Standing wraps cleanly to march_shoulder_rolls_t1.
        let tFloor = baseNow.addingTimeInterval(TimeInterval(standingCount * 1_200))
        let floorPreviewId = try #require(machine.previewPlan(kind: .exerciseSnack, surface: .floor, at: tFloor).stations.first?.exerciseId)
        #expect(Fixture.catalog.exercise(withID: floorPreviewId)?.requiresFloorMat == true)
        #expect(machine.previewPlan(kind: .exerciseSnack, surface: .standing, at: tFloor).stations.map(\.exerciseId) == ["march_shoulder_rolls_t1"])

        // Complete all unseen floor-mat moves, after which Floor wraps cleanly to march_shoulder_rolls_t1.
        for offset in 0..<floorOnlyCount {
            let t = baseNow.addingTimeInterval(TimeInterval((standingCount + offset) * 1_200))
            _ = machine.send(.startNow, now: t)
            guard case let .choosing(context) = machine.state else {
                Issue.record("expected .choosing")
                return
            }
            let floorId = try #require(context.plans[.floor]?.stations.first?.exerciseId)
            #expect(Fixture.catalog.exercise(withID: floorId)?.requiresFloorMat == true)
            #expect(context.plans[.standing]?.stations.map(\.exerciseId) == ["march_shoulder_rolls_t1"])

            _ = machine.send(.select(.floor), now: t)
            _ = machine.send(.begin, now: t)
            finishActiveSession(&machine, from: t)
            _ = machine.send(.finishAcknowledged, now: t.addingTimeInterval(120))
        }

        let tWrap = baseNow.addingTimeInterval(TimeInterval((standingCount + floorOnlyCount) * 1_200))
        #expect(machine.previewPlan(kind: .exerciseSnack, surface: .floor, at: tWrap).stations.map(\.exerciseId) == ["march_shoulder_rolls_t1"])
    }

    @Test("Stage 2 iOS Standing snacks rotate distinct-pattern pairs with zero floor-mat moves and zero loops")
    func stage2StandingSnacksRotatePairs() throws {
        let (profile, baseNow) = anchoredProfile(stage: .momentum, daysIn: 14)
        let standingEquip = UserEquipmentConfig(hasFloorMat: false, quietApartmentOnly: true)
        let stage2Standing = Fixture.catalog.eligibleExercises(minTier: 1, maxTier: 2, equipment: standingEquip, weeksTendonPrep: 2)
        let iterations = (stage2Standing.count + 1) / 2 + 2

        var machine = SessionFlowMachine(
            profile: profile,
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar,
            defaultSurface: .standing
        )

        var previousPair = Set<String>()
        var allSeen = Set<String>()
        for idx in 0..<iterations {
            let t = baseNow.addingTimeInterval(TimeInterval(idx * 1_200))
            _ = machine.send(.startNow, now: t)
            guard case let .choosing(context) = machine.state else {
                Issue.record("expected .choosing on snack \(idx)")
                return
            }
            let plan = try #require(context.plans[.standing])
            #expect(plan.stations.count == 2)
            #expect(plan.totalDurationSeconds == 75)
            #expect(plan.stations[0].pattern != plan.stations[1].pattern)
            for station in plan.stations {
                #expect(Fixture.catalog.exercise(withID: station.exerciseId)?.requiresFloorMat == false)
            }
            let pairIds = Set(plan.stations.map(\.exerciseId))
            #expect(pairIds.isDisjoint(with: previousPair), "repeated back-to-back at \(idx): \(pairIds)")
            previousPair = pairIds
            allSeen.formUnion(pairIds)

            _ = machine.send(.select(.standing), now: t)
            _ = machine.send(.begin, now: t)
            finishActiveSession(&machine, from: t)
            _ = machine.send(.finishAcknowledged, now: t.addingTimeInterval(120))
        }

        // All Stage-2 standing moves are visited.
        #expect(allSeen == Set(stage2Standing.map(\.id)))
    }
}
