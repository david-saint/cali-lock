import CaliLockCore
@testable import CaliLockMacKit
import Foundation
import Testing

@Suite("Ignition logs only the patterns it trains")
@MainActor
struct IgnitionLoggingTests {
    @Test func gentleTopUpMovesDontStartRecovery() async throws {
        let f = try CoordinatorFixture.make(profile: SchedulingPauseCelebrationTests.stageProfile(.ignition))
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
