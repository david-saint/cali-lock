import CaliLockCore
@testable import CaliLockMacKit
import Foundation
import Testing

@Suite("Ignition logs only the patterns it trains")
@MainActor
struct IgnitionLoggingTests {
    @Test func gentleTopUpMovesDontStartRecovery() async throws {
        // Use a minimal 1-move-per-pattern Tier 1 catalog so Ignition's 5-station round
        // must top up with gentle cross-split moves, exercising the logging invariant.
        let fullCatalog = try CalisthenicsCatalog.loadBundled()
        let minimalIds: Set<String> = [
            "pushup_wall_t1",
            "wall_angels_t1",
            "squat_box_t1",
            "hinge_standing_t1",
            "dead_bug_t1",
            "march_shoulder_rolls_t1"
        ]
        let minimalCatalog = CalisthenicsCatalog(
            version: fullCatalog.version,
            exercises: fullCatalog.exercises.filter { minimalIds.contains($0.id) }
        )

        let f = try CoordinatorFixture.make(
            profile: SchedulingPauseCelebrationTests.stageProfile(.ignition),
            catalog: minimalCatalog
        )
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied
        f.coordinator.startSession(kind: .anchor)
        let plan = try #require(f.coordinator.activePlan)
        let ids = plan.stations.map(\.exerciseId)
        #expect(Set(ids).count == ids.count, "\(ids)")

        SchedulingPauseCelebrationTests.finishSession(f)
        let entry = try #require(f.coordinator.profile.history.last)
        #expect(entry.completed)
        #expect(entry.exerciseIds == ids)
        #expect(Set(entry.patternsWorked) == Set(plan.scheduledPatterns))
        #expect(Set(plan.stations.map(\.pattern)).isStrictSuperset(of: entry.patternsWorked))
    }
}
