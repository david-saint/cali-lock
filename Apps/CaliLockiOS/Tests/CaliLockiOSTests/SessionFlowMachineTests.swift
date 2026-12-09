import CaliLockCore
import Foundation
import Testing
@testable import CaliLockiOSKit

@Suite("Session flow state machine")
struct SessionFlowMachineTests {
    private func machine(debt: Int = 0) -> SessionFlowMachine {
        SessionFlowMachine(profile: Fixture.profile(debt: debt), catalog: Fixture.catalog, deviceName: "iPhone", calendar: Fixture.calendar)
    }

    /// Ticks once per second until the state stops being a running session or `limit` passes.
    private func runToFinish(_ m: inout SessionFlowMachine, from start: Date, limit: TimeInterval = 3_600) -> [SessionEffect] {
        var effects: [SessionEffect] = []
        var t = start
        while m.state.activeSession != nil, t < start.addingTimeInterval(limit) {
            t = t.addingTimeInterval(1)
            if case .working = m.state, Int(t.timeIntervalSince(start)) % 4 == 0 {
                effects += m.send(.repCounted(formScore: 0.9), now: t)
            }
            effects += m.send(.tick, now: t)
        }
        return effects
    }

    @Test("Heads-up, then the lock engages the shield")
    func headsUpThenShield() {
        var m = machine()
        #expect(m.evaluate(now: Fixture.date(hour: 10)).isEmpty)
        #expect(m.state == .today)

        _ = m.evaluate(now: Fixture.date(hour: 10, minute: 59))
        guard case let .headsUp(lockAt, kind) = m.state else { Issue.record("expected heads-up, got \(m.state)"); return }
        #expect(lockAt == Fixture.date(hour: 11))
        #expect(kind == .anchor)

        let effects = m.evaluate(now: Fixture.date(hour: 11))
        #expect(effects == [.engageShield])
        guard case .shielded = m.state else { Issue.record("expected shield"); return }
        #expect(m.lockEngagedAt == Fixture.date(hour: 11))
    }

    @Test("Full loop: shield → choose → work ↔ rest → finish → today, token published and shield cleared")
    func fullLoop() throws {
        var m = machine()
        let lockAt = Fixture.date(hour: 11)
        _ = m.evaluate(now: lockAt)
        _ = m.send(.startReset, now: lockAt)
        guard case let .choosing(context) = m.state else { Issue.record("expected choose"); return }
        #expect(context.fromLock)
        #expect(context.plans.count == 2)

        _ = m.send(.select(.standing), now: lockAt)
        let beginEffects = m.send(.begin, now: lockAt)
        guard case let .working(session) = m.state else { Issue.record("expected work"); return }
        #expect(beginEffects == [.startCamera(exerciseId: session.station.exerciseId)])
        #expect(session.path == .surface(.standing))

        // Work → rest after the first work interval.
        _ = m.send(.tick, now: lockAt.addingTimeInterval(TimeInterval(session.station.workSeconds)))
        guard case .resting = m.state else { Issue.record("expected rest, got \(m.state)"); return }

        let effects = runToFinish(&m, from: lockAt.addingTimeInterval(TimeInterval(session.station.workSeconds)))
        guard case let .finished(summary) = m.state else { Issue.record("expected finish, got \(m.state)"); return }
        #expect(summary.unlockedLock)
        #expect(summary.totalReps > 0)
        #expect(summary.durationSeconds >= 5 * 60 - 1)
        #expect(LockPolicyEngine.verifyToken(summary.token))
        #expect(effects.contains(.publishToken(summary.token)))
        #expect(effects.contains(.clearShield))
        #expect(effects.contains(.stopCamera))
        #expect(effects.contains(.reschedule))
        #expect(m.remoteClearedUntil == summary.token.validUntil)
        #expect(m.profile.history.last?.completed == true)
        #expect(m.profile.history.last?.formMeasured == true)
        #expect(summary.averageFormScore != nil)

        #expect(m.send(.finishAcknowledged, now: Date()) == [.reschedule])
        #expect(m.state == .today)
        #expect(m.lockEngagedAt == nil)
    }

    @Test("Snoozes spend the free budget first, then add two minutes of debt each, then hit the cap")
    func snoozeAccounting() {
        var m = machine(debt: 6)
        var t = Fixture.date(hour: 11)

        func lockAndSnooze() -> [SessionEffect] {
            _ = m.evaluate(now: t)
            if case .today = m.state { _ = m.send(.scheduleEvaluated(m.decision(at: t, isInCall: false)), now: t) }
            let effects = m.send(.snooze, now: t)
            t = m.snoozedUntil ?? t.addingTimeInterval(900)
            return effects
        }

        #expect(m.freeSnoozesRemaining(at: t) == 2)
        #expect(lockAndSnooze().contains(.clearShield))
        #expect(m.profile.exerciseDebtMinutes == 6)
        _ = lockAndSnooze()
        #expect(m.profile.exerciseDebtMinutes == 6)
        #expect(m.freeSnoozesRemaining(at: t) == 0)

        _ = lockAndSnooze()
        #expect(m.profile.exerciseDebtMinutes == 8)
        _ = lockAndSnooze()
        #expect(m.profile.exerciseDebtMinutes == 10)

        // At the cap the snooze is denied and the shield stays up.
        _ = m.evaluate(now: t)
        let denied = m.send(.snooze, now: t)
        #expect(!denied.contains(.clearShield))
        guard case .shielded = m.state else { Issue.record("expected the shield to stay, got \(m.state)"); return }
        #expect(m.profile.exerciseDebtMinutes == 10)
    }

    @Test("The gentle path runs Active Recovery without adding debt")
    func gentlePath() {
        var m = machine(debt: 4)
        let t = Fixture.date(hour: 11)
        _ = m.evaluate(now: t)
        _ = m.send(.startReset, now: t)
        _ = m.send(.goGentle, now: t)
        guard case let .working(session) = m.state else { Issue.record("expected work"); return }
        #expect(session.path == .gentle)
        #expect(session.plan.kind == .activeRecovery)
        #expect(m.profile.exerciseDebtMinutes == 4)

        _ = runToFinish(&m, from: t)
        guard case let .finished(summary) = m.state else { Issue.record("expected finish"); return }
        #expect(summary.path == .gentle)
        #expect(m.profile.history.last?.usedActiveRecoverySwap == true)
    }

    @Test("Swapping mid-session restarts as Active Recovery; a second swap is ignored")
    func midSessionSwap() {
        var m = machine()
        let t = Fixture.date(hour: 10)
        _ = m.send(.startNow, now: t)
        _ = m.send(.begin, now: t)
        let effects = m.send(.swapToActiveRecovery, now: t.addingTimeInterval(10))
        guard case let .working(session) = m.state else { Issue.record("expected work"); return }
        #expect(session.path == .gentle)
        #expect(effects.contains(.startCamera(exerciseId: session.station.exerciseId)))
        #expect(m.send(.swapToActiveRecovery, now: t.addingTimeInterval(20)).isEmpty)
    }

    @Test("A token from the Mac clears a pending lock, prevents re-lock until validUntil, and leaves a running session alone")
    func remoteUnlock() {
        var m = machine()
        let t = Fixture.date(hour: 11)
        _ = m.evaluate(now: t)
        let until = t.addingTimeInterval(7_200)
        #expect(m.send(.remoteUnlock(until: until), now: t) == [.clearShield, .reschedule])
        #expect(m.state == .today)
        #expect(m.remoteClearedUntil == until)
        // Evaluating 15 seconds later must NOT re-engage the shield.
        #expect(m.evaluate(now: t.addingTimeInterval(15)).isEmpty)
        #expect(m.state == .today)

        // Remote unlock while already in .today still emits .clearShield and records the horizon.
        let laterUntil = t.addingTimeInterval(10_800)
        #expect(m.send(.remoteUnlock(until: laterUntil), now: t.addingTimeInterval(20)) == [.clearShield, .reschedule])
        #expect(m.remoteClearedUntil == laterUntil)

        _ = m.send(.startNow, now: t)
        _ = m.send(.begin, now: t)
        #expect(m.send(.remoteUnlock(until: laterUntil), now: t) == [.clearShield, .reschedule])
        #expect(m.state.activeSession != nil)
    }

    @Test("Voluntary Start now can cancel back to Today without snoozing or adding debt")
    func voluntaryCancel() {
        var m = machine(debt: 2)
        let t = Fixture.date(hour: 10)
        _ = m.send(.startNow, now: t)
        guard case let .choosing(context) = m.state else { Issue.record("expected choosing"); return }
        #expect(context.isVoluntary)
        #expect(m.send(.cancelChoose, now: t).isEmpty)
        #expect(m.state == .today)
        #expect(m.profile.exerciseDebtMinutes == 2)
        #expect(m.snoozedUntil == nil)
    }

    @Test("Unmeasured sessions record formMeasured = false and degraded sensorMode instead of fabricating 100%")
    func unmeasuredSessionIsHonest() {
        var m = machine()
        let start = Fixture.date(hour: 10)
        _ = m.send(.startNow, now: start)
        _ = m.send(.begin, now: start)
        var t = start
        while m.state.activeSession != nil, t < start.addingTimeInterval(3_600) {
            t = t.addingTimeInterval(1)
            _ = m.send(.tick, now: t)
        }
        guard case let .finished(summary) = m.state else { Issue.record("expected finish"); return }
        #expect(summary.averageFormScore == nil)
        #expect(summary.token.sensorMode == .degradedUnavailable)
        #expect(m.profile.history.last?.formMeasured == false)
        #expect(m.profile.history.last?.averageFormScore == 0)
    }

    @Test("Completing the 8th qualifying Ignition day promotes the profile to Momentum")
    func progressionAdvancesOnFinish() {
        let now = Fixture.date(hour: 11)
        var profile = Fixture.profile()
        profile.history = (1...7).map { offset in
            SessionLogEntry(
                date: Fixture.calendar.date(byAdding: .day, value: -offset, to: now)!,
                kind: .anchor,
                stageAtSession: .ignition,
                exerciseIds: ["squat_box_t1"],
                patternsWorked: [.squat],
                durationSeconds: 300,
                completed: true,
                averageFormScore: 0.9,
                averageFusedScore: 0.9
            )
        }
        var m = SessionFlowMachine(profile: profile, catalog: Fixture.catalog, deviceName: "iPhone", calendar: Fixture.calendar)
        _ = m.evaluate(now: now)
        _ = m.send(.startReset, now: now)
        _ = m.send(.begin, now: now)
        _ = runToFinish(&m, from: now)
        #expect(m.profile.currentStage == .momentum)
    }

    @Test("Stage 3 Resilience allows explicit debtOverride with reasonTag and lifts shield")
    func resilienceDebtOverride() {
        var profile = Fixture.profile(debt: 2)
        profile.currentStage = .resilience
        var m = SessionFlowMachine(profile: profile, catalog: Fixture.catalog, deviceName: "iPhone", calendar: Fixture.calendar)
        let t = Fixture.date(hour: 11)
        _ = m.evaluate(now: t)
        let effects = m.send(.debtOverride(reasonTag: "call"), now: t)
        #expect(effects.contains(.clearShield))
        #expect(m.state == .today)
        #expect(m.profile.exerciseDebtMinutes == 4)
        #expect(m.snoozedUntil != nil)
    }

    @Test("Finishing an anchor that carried debt pays the debt back")
    func debtPayback() {
        var m = machine(debt: 4)
        let t = Fixture.date(hour: 11)
        _ = m.evaluate(now: t)
        _ = m.send(.startReset, now: t)
        guard case let .choosing(context) = m.state, let plan = context.selectedPlan else { Issue.record("expected choose"); return }
        #expect(plan.debtMinutesIncluded > 0)
        _ = m.send(.begin, now: t)
        _ = runToFinish(&m, from: t)
        guard case let .finished(summary) = m.state else { Issue.record("expected finish"); return }
        #expect(summary.debtBefore == 4)
        #expect(summary.debtPaid == plan.debtMinutesIncluded)
    }

    @Test("Heart rate samples feed the summary; junk readings are dropped")
    func heartRate() {
        var m = machine()
        let t = Fixture.date(hour: 10)
        _ = m.send(.startNow, now: t)
        _ = m.send(.begin, now: t)
        _ = m.send(.heartRate(110), now: t)
        _ = m.send(.heartRate(.nan), now: t)
        _ = m.send(.heartRate(400), now: t)
        _ = m.send(.heartRate(114), now: t)
        #expect(m.state.activeSession?.heartRateSamples == [110, 114])
        _ = runToFinish(&m, from: t)
        guard case let .finished(summary) = m.state else { Issue.record("expected finish"); return }
        #expect(summary.averageHeartRate == 112)
        #expect(summary.token.sensorMode == .bothActive)
    }

    @Test("Day number counts the start day as day 1")
    func dayNumber() {
        #expect(machine().dayNumber(at: Fixture.date(hour: 10)) == 9)
    }

    @Test("Pause freezes elapsed time and stops camera; resume shifts phaseStartedAt cleanly")
    func pauseAndResume() {
        var m = machine()
        let start = Fixture.date(hour: 10)
        _ = m.send(.startNow, now: start)
        _ = m.send(.begin, now: start)

        let pauseAt = start.addingTimeInterval(10)
        let pauseEffects = m.send(.togglePause, now: pauseAt)
        #expect(pauseEffects == [.stopCamera])
        #expect(m.state.activeSession?.isPaused == true)

        // Ticking 60 seconds while paused must NOT advance or finish the station.
        let later = pauseAt.addingTimeInterval(60)
        #expect(m.send(.tick, now: later).isEmpty)
        #expect(m.state.activeSession?.stationIndex == 0)
        #expect(m.state.activeSession?.phaseElapsed(at: later) == 10)

        let resumeEffects = m.send(.togglePause, now: later)
        #expect(resumeEffects.count == 1)
        #expect(m.state.activeSession?.isPaused == false)
        #expect(m.state.activeSession?.phaseElapsed(at: later) == 10)
    }

    @Test("Skip rest jumps straight to next work station; voluntary sessions can skip work and end early")
    func skipRestAndVoluntaryEnd() {
        var m = machine()
        let start = Fixture.date(hour: 10)
        _ = m.send(.startNow, now: start)
        _ = m.send(.begin, now: start)
        guard case let .working(first) = m.state else { Issue.record("expected working"); return }

        // Advance into rest
        let restStart = start.addingTimeInterval(TimeInterval(first.station.workSeconds))
        _ = m.send(.tick, now: restStart)
        guard case .resting = m.state else { Issue.record("expected resting"); return }

        // Skip rest immediately moves to station 1 working
        let skipEffects = m.send(.skipPhase, now: restStart.addingTimeInterval(2))
        guard case let .working(second) = m.state else { Issue.record("expected working station 1"); return }
        #expect(second.stationIndex == 1)
        #expect(skipEffects == [.startCamera(exerciseId: second.station.exerciseId)])

        // Voluntary session can exit cleanly without penalty
        let endEffects = m.send(.endVoluntarySession, now: restStart.addingTimeInterval(5))
        #expect(endEffects == [.stopCamera])
        #expect(m.state == .today)
    }

    @Test("Locked session cannot be exited via endVoluntarySession")
    func lockedSessionCannotEndVoluntarily() {
        var m = machine()
        let lockAt = Fixture.date(hour: 11)
        _ = m.evaluate(now: lockAt)
        _ = m.send(.startReset, now: lockAt)
        _ = m.send(.begin, now: lockAt)
        #expect(m.send(.endVoluntarySession, now: lockAt.addingTimeInterval(5)).isEmpty)
        #expect(m.state.activeSession != nil)
    }

    @Test("Manual rep increments count without fabricating camera form score")
    func manualRepStaysHonest() {
        var m = machine()
        let start = Fixture.date(hour: 10)
        _ = m.send(.startNow, now: start)
        _ = m.send(.begin, now: start)
        _ = m.send(.manualRep, now: start.addingTimeInterval(2))
        _ = m.send(.manualRep, now: start.addingTimeInterval(4))
        #expect(m.state.activeSession?.currentReps == 2)
        #expect(m.state.activeSession?.formScores.isEmpty == true)
    }

    @Test("Logging RPE on Finish updates summary and persisted history entry")
    func logRPEOnFinish() {
        var m = machine()
        let start = Fixture.date(hour: 10)
        _ = m.send(.startNow, now: start)
        _ = m.send(.begin, now: start)
        _ = runToFinish(&m, from: start)
        guard case let .finished(summary) = m.state else { Issue.record("expected finish"); return }
        #expect(summary.reportedRPE == nil)

        let effects = m.send(.logRPE(7), now: start.addingTimeInterval(400))
        #expect(effects == [.persistProfile])
        guard case let .finished(updated) = m.state else { Issue.record("expected finish"); return }
        #expect(updated.reportedRPE == 7)
        #expect(m.profile.history.last?.reportedRPE == 7)
    }

    @Test("Proactive pause defers locks without spending a snooze and can be resumed early")
    func proactivePauseAndResume() {
        var m = machine()
        let now = Fixture.date(hour: 10)
        #expect(m.pauseEligibility(at: now).isAvailable)
        let effects = m.send(.startPause(minutes: 60), now: now)
        #expect(effects.contains(.reschedule))
        #expect(m.activePause(at: now.addingTimeInterval(600)) != nil)
        #expect(m.freeSnoozesRemaining(at: now) == 2)

        let resumeEffects = m.send(.resumePauseEarly, now: now.addingTimeInterval(600))
        #expect(resumeEffects.contains(.reschedule))
        #expect(m.activePause(at: now.addingTimeInterval(601)) == nil)
    }

    @Test("Preview lock opens shield and dismisses cleanly without spending snooze or debt")
    func previewLockFlow() {
        var m = machine(debt: 2)
        let now = Fixture.date(hour: 10)
        _ = m.send(.previewLock, now: now)
        #expect(m.isPreviewLock)
        #expect(!m.isLocked)
        guard case .shielded = m.state else { Issue.record("expected shielded preview"); return }
        _ = m.send(.dismissPreviewLock, now: now)
        #expect(!m.isPreviewLock)
        #expect(m.state == .today)
        #expect(m.profile.exerciseDebtMinutes == 2)
    }
}
