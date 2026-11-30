import CaliLockCore
import CaliLockMacKit
import Foundation
import Testing

@Suite("Coordinator drives the watch's Coach + Pulse screens")
@MainActor
struct WatchSessionLinkCoordinatorTests {
    /// Stage 1 trigger is 11:00; the heads-up runs from 10:58.
    private func headsUpFixture() async throws -> CoordinatorFixture {
        let f = try CoordinatorFixture.make(now: at(10, 58))
        await f.coordinator.evaluateSchedulerTick()
        f.clock.now = at(10, 58, 30)
        await f.coordinator.evaluateSchedulerTick()
        try #require(f.coordinator.scheduleDecision.action == .headsUp)
        return f
    }

    /// Lets the receiver's hop onto the main actor run.
    private func drain() async {
        for _ in 0..<5 { await Task.yield() }
    }

    @Test("The link opens at the heads-up and the watch counts down to the lock")
    func headsUpCue() async throws {
        let f = try await headsUpFixture()
        defer { f.cleanup() }
        #expect(f.watch.startCallCount == 1)
        let cue = try #require(f.watch.sentCues.last)
        #expect(cue.stage == .headsUp)
        #expect(cue.secondsRemaining == 90)
        #expect(cue.phaseDurationSeconds == LockPolicyEngine.headsUpLeadSeconds)
        #expect(cue.sessionTitle == "Ignition")
    }

    @Test("Choosing on the watch starts the session now, in that circuit, on the same link")
    func chooseStartsSooner() async throws {
        let f = try await headsUpFixture()
        defer { f.cleanup() }
        f.watch.simulateCommand(.choose(.standingQuiet, at: 0))
        await drain()

        #expect(f.coordinator.isLocked)
        #expect(f.coordinator.environmentMode == .standingQuiet)
        #expect(f.watch.startCallCount == 1)
        let cue = try #require(f.watch.sentCues.last)
        #expect(cue.stage == .work)
        #expect(cue.stationIndex == 1)
        #expect(cue.stationCount == f.coordinator.activePlan?.stations.count)
        #expect(cue.exerciseID == f.coordinator.currentStation?.exerciseId)
    }

    @Test("Go gentle on the watch is the lock screen's recovery swap")
    func gentleSwapsToRecovery() async throws {
        let f = try await headsUpFixture()
        defer { f.cleanup() }
        f.watch.simulateCommand(.choose(.gentle, at: 0))
        await drain()
        #expect(f.coordinator.isLocked)
        #expect(f.coordinator.usedActiveRecoverySwapInCurrentSession)
        #expect(f.coordinator.activePlan?.kind == .activeRecovery)
    }

    @Test("A watch snooze during a session sends the watch home and closes the link")
    func snoozeSendsIdle() async throws {
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        f.coordinator.startSession(kind: .anchor)
        #expect(f.watch.sentCues.last?.stage == .work)

        f.watch.simulateCommand(.snooze(at: 0))
        await drain()
        #expect(f.coordinator.isLocked == false)
        #expect(f.watch.sentCues.last?.stage == .idle)
        #expect(f.watch.stopCallCount == 1)
    }

    @Test("Rest cues preview the next station; finish carries the verified score and leaves the proof up")
    func restAndFinish() async throws {
        let f = try SchedulingPauseCelebrationTests.celebratingFixture()
        defer { f.cleanup() }
        let finish = try #require(f.watch.sentCues.last)
        #expect(finish.stage == .finish)
        #expect(finish.verifiedPercent != nil)
        #expect(finish.totalReps != nil)
        #expect(finish.dayNumber == f.coordinator.programDayNumber)

        _ = f.coordinator.skipCelebration()
        #expect(f.watch.stopCallCount == 1)
        #expect(f.watch.sentCues.last?.stage == .finish) // no idle: the proof screen stays on the wrist
    }

    @Test("Builder: rest cue previews the next move; camera-off work leaves counting to the wrist")
    func builderMappings() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let squat = try #require(catalog.exercise(withID: "squat_box_t1"))
        let hinge = try #require(catalog.exercise(withID: "hinge_standing_t1"))
        let stations = [squat, hinge].enumerated().map { i, e in
            WorkoutStation(exerciseId: e.id, exerciseName: e.name, pattern: e.pattern, tier: e.tier,
                           workSeconds: 30, restSeconds: 20, roundIndex: 1)
        }
        let plan = WorkoutPlan(kind: .anchor, stage: .ignition, stations: stations, totalDurationSeconds: 300,
                               debtMinutesIncluded: 0, isDeloadAdjusted: false, isRegressionAdjusted: false,
                               scheduledPatterns: [], framingMessage: "")
        let now = Date(timeIntervalSince1970: 100)

        let rest = try #require(WatchCueBuilder.station(
            plan: plan, stage: .ignition, index: 0, phase: .rest, phaseRemainingSeconds: 12, repCount: 9,
            heldSeconds: nil, exercise: squat, nextExercise: hinge, isCameraActive: true, now: now))
        #expect(rest.stage == .rest)
        #expect(rest.nextExerciseID == hinge.id)
        #expect(rest.coachLine == hinge.coaching.framingCue)
        #expect(rest.phaseDurationSeconds == 20)
        #expect(rest.sessionTitle == "Ignition · 5 min")
        #expect(try rest.validated() == rest)

        let wristWork = try #require(WatchCueBuilder.station(
            plan: plan, stage: .ignition, index: 1, phase: .work, phaseRemainingSeconds: 30, repCount: 4,
            heldSeconds: nil, exercise: hinge, nextExercise: nil, isCameraActive: false, now: now))
        #expect(wristWork.repCount == nil)
        #expect(wristWork.isCameraActive == false)
        #expect(wristWork.nextExerciseID == nil)
        #expect(WatchCueBuilder.station(
            plan: plan, stage: .ignition, index: 5, phase: .work, phaseRemainingSeconds: 1, repCount: 0,
            heldSeconds: nil, exercise: nil, nextExercise: nil, isCameraActive: true, now: now) == nil)
    }
}

@Suite("Mac creates the watch pairing code")
@MainActor
struct WatchPairingCoordinatorTests {
    @Test("A new code is shown once, saved only as its key, and can be forgotten")
    func createAndForget() throws {
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        #expect(f.coordinator.isWatchPaired == false)

        let code = try #require(f.coordinator.createWatchPairingCode())
        #expect(f.coordinator.isWatchPaired)
        #expect(f.coordinator.displayedWatchPairingCode == code)
        #expect(try WatchLANPairingCredential(pairingCode: code.lowercased()) == WatchLANPairingCredential(pairingCode: code))

        f.coordinator.dismissWatchPairingCode()
        #expect(f.coordinator.displayedWatchPairingCode == nil)
        #expect(f.coordinator.isWatchPaired)

        f.coordinator.forgetWatchPairing()
        #expect(f.coordinator.isWatchPaired == false)
    }
}
