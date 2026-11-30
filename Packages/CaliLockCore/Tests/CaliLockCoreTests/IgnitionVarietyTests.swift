import Foundation
import Testing
@testable import CaliLockCore

@Suite("Ignition plan variety")
struct IgnitionVarietyTests {
    private let start = Date(timeIntervalSince1970: 1_790_000_000)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func anchorPlan(
        stage: ProgressionStage = .ignition,
        debt: Int = 0,
        history: [SessionLogEntry] = [],
        at date: Date? = nil
    ) throws -> WorkoutPlan {
        let profile = UserProgressionProfile(currentStage: stage, startedAt: start, exerciseDebtMinutes: debt, history: history)
        return ProgressionEngine().generateWorkoutPlan(
            kind: .anchor, for: profile, catalog: try CalisthenicsCatalog.loadBundled(),
            asOf: date ?? start.addingTimeInterval(3600), calendar: calendar
        )
    }

    private func log(_ plan: WorkoutPlan, at date: Date) -> SessionLogEntry {
        SessionLogEntry(
            date: date, kind: .anchor, stageAtSession: .ignition, exerciseIds: plan.stations.map(\.exerciseId),
            patternsWorked: plan.scheduledPatterns, durationSeconds: plan.totalDurationSeconds
        )
    }

    @Test("Week one Ignition: five different moves, topped up with gentle ones that don't count as trained")
    func dayOneVaries() throws {
        let plan = try anchorPlan()
        let ids = plan.stations.map(\.exerciseId)
        #expect(ids == ["pushup_wall_t1", "squat_box_t1", "march_shoulder_rolls_t1", "wall_angels_t1", "hinge_standing_t1"])
        #expect(plan.stations.allSatisfy { $0.roundIndex == 1 })
        #expect(plan.totalDurationSeconds == 300)
        #expect(plan.scheduledPatterns == [.push, .squat, .cardioMobility])
    }

    @Test("The next day still alternates to the other split, and varies too")
    func splitStillAlternates() throws {
        let dayOne = try anchorPlan()
        let dayTwoDate = start.addingTimeInterval(3600 + 86_400)
        let dayTwo = try anchorPlan(history: [log(dayOne, at: start.addingTimeInterval(3600))], at: dayTwoDate)
        let ids = dayTwo.stations.map(\.exerciseId)
        #expect(Set(ids).count == ids.count, "\(ids)")
        #expect(ids.count == 5)
        #expect(Set(dayTwo.scheduledPatterns).isDisjoint(with: dayOne.scheduledPatterns), "\(dayTwo.scheduledPatterns)")
        #expect(dayTwo.scheduledPatterns.contains(.pull))
    }

    @Test("Debt past the unlocked moves lengthens the stations instead of repeating moves")
    func debtStaysVaried() throws {
        let plan = try anchorPlan(debt: 3)
        let ids = plan.stations.map(\.exerciseId)
        #expect(Set(ids).count == ids.count, "\(ids)")
        #expect(ids.count >= 5)
        #expect(plan.stations.allSatisfy { $0.roundIndex == 1 })
        #expect(plan.totalDurationSeconds == 480)
    }

    @Test("Longer stages keep their rounds")
    func momentumStillCircuits() throws {
        let plan = try anchorPlan(stage: .momentum)
        #expect(plan.stations.contains { $0.roundIndex == 2 })
    }
}
