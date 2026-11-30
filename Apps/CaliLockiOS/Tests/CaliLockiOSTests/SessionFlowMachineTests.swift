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
        #expect(m.profile.history.last?.completed == true)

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

    @Test("A token from the Mac clears a pending lock but leaves a running session alone")
    func remoteUnlock() {
        var m = machine()
        let t = Fixture.date(hour: 11)
        _ = m.evaluate(now: t)
        #expect(m.send(.remoteUnlock(until: t.addingTimeInterval(7_200)), now: t) == [.clearShield, .reschedule])
        #expect(m.state == .today)

        _ = m.send(.startNow, now: t)
        _ = m.send(.begin, now: t)
        #expect(m.send(.remoteUnlock(until: t.addingTimeInterval(7_200)), now: t) == [.clearShield])
        #expect(m.state.activeSession != nil)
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
}
