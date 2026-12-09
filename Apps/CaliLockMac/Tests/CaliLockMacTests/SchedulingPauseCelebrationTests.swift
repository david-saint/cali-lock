import AppKit
import CaliLockCore
@testable import CaliLockMacKit
import Foundation
import SwiftUI
import Testing

/// Studio Black coordinator behaviour: never lock on launch, every lock gets its 2-minute heads-up
/// (with bounded re-arms), Pause 1h, and the celebration before the unlock.
/// Tick-driven celebration assertions use `celebrationDuration: .seconds(3600)` so the real `Task.sleep` can
/// never end the celebration mid-test; only `celebrationTaskEndsOnItsOwn` uses a short duration.
@Suite("Launch floor, heads-up guard, Pause 1h, celebrating")
@MainActor
struct SchedulingPauseCelebrationTests {
    static let longCelebration: Duration = .seconds(3600)

    static func stageProfile(_ stage: ProgressionStage) -> UserProgressionProfile {
        UserProgressionProfile(
            currentStage: stage,
            startedAt: at(9, 0, day: 1),
            equipment: .bodyweightOnly,
            activeHours: .defaultSchedule,
            restingHeartRateBPM: 62.0
        )
    }

    // MARK: - Launch floor

    @Test func relaunchWithOverdueLockWaitsTheGraceWithHeadsUp() async throws {
        // Relaunched at 14:00 after a 9:00 launch, with the 11:00 lock already due: 10 minutes, not an interval (16:00).
        let f = try CoordinatorFixture.make(now: at(14, 0), launchedAt: nil, lastLaunchAt: at(9, 0))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.scheduleDecision.action == .none)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(14, 10))

        f.clock.now = at(14, 8)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.isLocked == false)

        f.clock.now = at(14, 10)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)
        #expect(f.kiosk.lockCallCount == 1)
    }

    @Test func firstLaunchAndLaunchWithNothingOverdueWaitOneInterval() async throws {
        // A fresh install has no schedule to be overdue: one full interval.
        let fresh = try CoordinatorFixture.make(now: at(14, 0), launchedAt: nil, savesState: false)
        defer { fresh.cleanup() }
        await fresh.coordinator.evaluateSchedulerTick()
        let interval = TimeInterval(fresh.coordinator.profile.effectiveSnackIntervalMinutes * 60)
        #expect(interval > AppSessionCoordinator.relaunchGraceSeconds)
        #expect(fresh.coordinator.scheduleDecision.nextTriggerDate == at(14, 0).addingTimeInterval(interval))

        // Session ended 13:30, so nothing is due at the 14:00 launch: launch + interval (16:00), as before.
        let onTime = try CoordinatorFixture.make(now: at(14, 0), lastSessionEndedAt: at(13, 30), launchedAt: nil)
        defer { onTime.cleanup() }
        await onTime.coordinator.evaluateSchedulerTick()
        #expect(onTime.coordinator.scheduleDecision.nextTriggerDate == at(16, 0))

        // The day's first launch with the 11:00 lock already due (last launch yesterday, or never recorded): 16:00.
        for lastLaunch in [at(20, 0, day: 4), nil] {
            let firstToday = try CoordinatorFixture.make(now: at(14, 0), launchedAt: nil, lastLaunchAt: lastLaunch)
            defer { firstToday.cleanup() }
            await firstToday.coordinator.evaluateSchedulerTick()
            #expect(firstToday.coordinator.scheduleDecision.nextTriggerDate == at(16, 0))
            #expect(firstToday.store.loadState().lastLaunchAt == at(14, 0))
        }
    }

    @Test func earlyLoginLaunchStillLocksAtScheduledTrigger() async throws {
        let f = try CoordinatorFixture.make(now: at(7, 0), launchedAt: nil)
        defer { f.cleanup() }
        f.clock.now = at(10, 58)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(11, 0))

        f.clock.now = at(11, 0)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)
    }

    @Test func staleExpiredSnoozeDoesNotLockOnLaunch() async throws {
        // Today's expired snooze at a relaunch: the (overdue, so 10-minute) launch floor wins.
        let f = try CoordinatorFixture.make(
            now: at(14, 0), snoozedUntil: at(12, 15), launchedAt: nil, lastLaunchAt: at(9, 0)
        )
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(14, 10))

        // Yesterday's late snooze never pulls today's trigger, even without a launch floor.
        let g = try CoordinatorFixture.make(now: at(9, 30), snoozedUntil: at(21, 5, day: 4))
        defer { g.cleanup() }
        await g.coordinator.evaluateSchedulerTick()
        #expect(g.coordinator.isLocked == false)
        #expect(g.coordinator.scheduleDecision.action == .none)
        #expect(g.coordinator.scheduleDecision.nextTriggerDate == at(11, 0))
    }

    @Test func schedulingFloorIsTheLatestContribution() throws {
        let profile = Self.stageProfile(.ignition)
        let launch = at(10, 0)
        #expect(AppSessionCoordinator.schedulingFloor(
            launchedAt: launch, profile: profile, pauseLog: [], headsUpGuardFloor: nil,
            now: at(10, 0), calendar: utc
        ) == at(12, 0))

        let pause = PauseLogEntry(
            startedAt: at(12, 0), requestedMinutes: 60, scheduledTriggerAtStart: at(12, 30)
        )
        #expect(AppSessionCoordinator.schedulingFloor(
            launchedAt: launch, profile: profile, pauseLog: [pause], headsUpGuardFloor: nil,
            now: at(12, 30), calendar: utc
        ) == at(13, 2))
        #expect(AppSessionCoordinator.schedulingFloor(
            launchedAt: launch, profile: profile, pauseLog: [pause], headsUpGuardFloor: at(13, 30),
            now: at(12, 30), calendar: utc
        ) == at(13, 30))
        #expect(AppSessionCoordinator.sleepGapSeconds == 600)
    }

    // MARK: - Heads-up guard

    @Test func wakeFromSleepWithOverdueTriggerGetsHeadsUpFirst() async throws {
        let f = try CoordinatorFixture.make(now: at(10, 30))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .none)

        f.clock.now = at(14, 0) // slept through 11:00
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(14, 2))
        #expect(f.audio.announcedTransitions.filter { $0.hasPrefix("Heads up") }.count == 1)

        f.clock.now = at(14, 2)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)
    }

    @Test func headsUpGuardRearmsAtMostOncePerDueLock() async throws {
        // Overdue 11:00 lock seen first at 14:00 (no launch floor in the fixture).
        let f = try CoordinatorFixture.make(now: at(14, 0))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(14, 2))
        #expect(f.coordinator.isLocked == false)

        // Throttled ticks (gap 300 s > 120 s, < sleep gap): the elapsed guard engages, no second re-arm.
        f.clock.now = at(14, 5)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)
        #expect(f.kiosk.lockCallCount == 1)
    }

    @Test func wakeDuringGuardGetsFreshHeadsUp() async throws {
        let f = try CoordinatorFixture.make(now: at(14, 0))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(14, 2))

        // A sleep-length gap: the user may never have seen that heads-up, so a fresh one runs.
        f.clock.now = at(15, 0)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(15, 2))
        #expect(f.coordinator.isLocked == false)

        f.clock.now = at(15, 2)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)
        #expect(f.kiosk.lockCallCount == 1)
    }

    @Test func snoozeExpiryGetsHeadsUpBeforeRelock() async throws {
        let f = try CoordinatorFixture.make(now: at(10, 30))
        defer { f.cleanup() }
        f.coordinator.startSession(kind: .anchor)
        let outcome = f.coordinator.requestSnooze(request: .freeOrDebtSnooze)
        #expect(outcome.granted)
        #expect(f.coordinator.snoozedUntil == at(10, 45))

        f.clock.now = at(10, 45)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(10, 47))

        f.clock.now = at(10, 47)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)
        #expect(f.kiosk.lockCallCount == 2)
    }

    /// Ticks at 1 Hz from `start` through `end` and returns the first heads-up tick and the lock tick.
    static func firstHeadsUpAndLock(_ f: CoordinatorFixture, from start: Date, through end: Date) async -> (headsUp: Date?, lock: Date?) {
        var headsUp: Date?
        var t = start
        while t <= end {
            f.clock.now = t
            await f.coordinator.evaluateSchedulerTick()
            if f.coordinator.isLocked { return (headsUp, t) }
            if headsUp == nil, f.coordinator.scheduleDecision.action == .headsUp { headsUp = t }
            t = t.addingTimeInterval(1)
        }
        return (headsUp, nil)
    }

    static func headsUpLines(_ f: CoordinatorFixture) -> [String] {
        f.audio.announcedTransitions.filter { $0.hasPrefix("Heads up") }
    }

    @Test func wakeTenSecondsBeforeTriggerGetsFullHeadsUp() async throws {
        let f = try CoordinatorFixture.make(now: at(10, 0))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(11, 0))
        // Asleep from 10:00; the lid opens at 10:59:50, ten seconds before the 11:00 trigger.
        let seen = await Self.firstHeadsUpAndLock(f, from: at(10, 59, 50), through: at(11, 5))
        #expect(seen.headsUp == at(10, 59, 50))
        #expect(seen.lock == at(11, 1, 50))
        #expect(Self.headsUpLines(f).count == 1)
        #expect(Self.headsUpLines(f).first?.hasSuffix(" starts in two minutes.") == true)
    }

    @Test func callCooldownEndingThirtySecondsBeforeTriggerGetsFullHeadsUp() async throws {
        let f = try CoordinatorFixture.make(now: at(10, 50))
        defer { f.cleanup() }
        f.callDetector.status = ActiveCallStatus(isMicrophoneActive: true, postCallCooldownSeconds: 120)
        for minute in 50...57 {
            f.clock.now = at(10, minute)
            await f.coordinator.evaluateSchedulerTick()
        }
        #expect(f.coordinator.scheduleDecision.deferralReason == .activeCallOrCamera)
        f.callDetector.status = ActiveCallStatus(lastCallEndedAt: at(10, 57, 30), postCallCooldownSeconds: 120)
        let seen = await Self.firstHeadsUpAndLock(f, from: at(10, 57, 30), through: at(11, 5))
        #expect(seen.headsUp == at(10, 59, 30))
        #expect(seen.lock == at(11, 1, 30))
        #expect(Self.headsUpLines(f).count == 1)
    }

    @Test func pauseEndingDuringSleepGetsFullHeadsUpAfterWake() async throws {
        let f = try CoordinatorFixture.make(now: at(10, 30))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pauseScheduling()) // until 11:30: floor 11:32
        // Asleep through the pause end; awake at 11:31, a minute before the pause floor.
        let seen = await Self.firstHeadsUpAndLock(f, from: at(11, 31), through: at(11, 40))
        #expect(seen.headsUp == at(11, 31))
        #expect(seen.lock == at(11, 33))
        #expect(Self.headsUpLines(f).count == 1)
    }

    @Test func steadyTicksFromFullLeadStillLockOnTime() async throws {
        let f = try CoordinatorFixture.make(now: at(10, 30))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        let seen = await Self.firstHeadsUpAndLock(f, from: at(10, 58), through: at(11, 5))
        #expect(seen.headsUp == at(10, 58))
        #expect(seen.lock == at(11, 0))
        #expect(Self.headsUpLines(f).count == 1)
    }

    @Test func snoozeExpiringInLastMinuteStillLocksToday() async throws {
        // Anchor due 20:44 (last session 18:44), snoozed to 20:59: the guard caps at 20:59:50 (ten ticks of headroom), never cancels.
        let f = try CoordinatorFixture.make(now: at(20, 44), lastSessionEndedAt: at(18, 44))
        defer { f.cleanup() }
        f.coordinator.startSession(kind: .anchor)
        #expect(f.coordinator.requestSnooze(request: .freeOrDebtSnooze).granted)
        #expect(f.coordinator.snoozedUntil == at(20, 59))
        let seen = await Self.firstHeadsUpAndLock(f, from: at(20, 58, 58), through: at(21, 1))
        #expect(seen.headsUp == at(20, 59))
        #expect(seen.lock == at(20, 59, 50))
        #expect(Self.headsUpLines(f).last?.hasSuffix(" starts in under a minute.") == true)
        #expect(f.kiosk.lockCallCount == 2)
    }

    @Test func lateGuardSurvivesSlowTicks() async throws {
        // Ticks drift past 1 s (work + sleep, App Nap): the capped guard still lands inside today's window.
        let f = try CoordinatorFixture.make(now: at(20, 44), lastSessionEndedAt: at(18, 44))
        defer { f.cleanup() }
        f.coordinator.startSession(kind: .anchor)
        #expect(f.coordinator.requestSnooze(request: .freeOrDebtSnooze).granted)
        var t = at(20, 58, 58)
        while !f.coordinator.isLocked, t < at(21, 1) {
            f.clock.now = t
            await f.coordinator.evaluateSchedulerTick()
            t = t.addingTimeInterval(1.7)
        }
        #expect(f.coordinator.isLocked)
        #expect(f.clock.now >= at(20, 59, 50))
        #expect(f.clock.now < at(21, 0))
    }

    @Test func snoozeExpiringOnFallBackEveningKeepsFullHeadsUp() async throws {
        // 2026-10-25 is Europe/Warsaw's 25-hour fall-back day: the window still ends at 21:00 local, so a
        // snooze expiring at 20:30 gets its full two-minute heads-up.
        var warsaw = Calendar(identifier: .gregorian)
        warsaw.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        warsaw.locale = Locale(identifier: "en_US")
        func local(_ h: Int, _ m: Int, _ s: Int = 0) -> Date {
            warsaw.date(from: DateComponents(year: 2026, month: 10, day: 25, hour: h, minute: m, second: s))!
        }
        let f = try CoordinatorFixture.make(now: local(20, 15), lastSessionEndedAt: local(18, 15), calendar: warsaw)
        defer { f.cleanup() }
        f.coordinator.startSession(kind: .anchor)
        #expect(f.coordinator.requestSnooze(request: .freeOrDebtSnooze).granted)
        #expect(f.coordinator.snoozedUntil == local(20, 30))
        let seen = await Self.firstHeadsUpAndLock(f, from: local(20, 29, 58), through: local(20, 40))
        #expect(seen.headsUp == local(20, 30))
        #expect(seen.lock == local(20, 32))
        #expect(Self.headsUpLines(f).count == 1)
    }

    @Test func callCooldownEndingInLastMinutesStillLocksToday() async throws {
        let f = try CoordinatorFixture.make(now: at(20, 40), lastSessionEndedAt: at(18, 44))
        defer { f.cleanup() }
        f.callDetector.status = ActiveCallStatus(isMicrophoneActive: true, postCallCooldownSeconds: 120)
        for minute in 40...56 {
            f.clock.now = at(20, minute)
            await f.coordinator.evaluateSchedulerTick()
        }
        #expect(f.coordinator.isLocked == false)
        f.callDetector.status = ActiveCallStatus(lastCallEndedAt: at(20, 56, 30), postCallCooldownSeconds: 120)
        let seen = await Self.firstHeadsUpAndLock(f, from: at(20, 58, 29), through: at(21, 1))
        #expect(seen.headsUp == at(20, 58, 30))
        #expect(seen.lock == at(20, 59, 50))
        #expect(Self.headsUpLines(f).last?.hasSuffix(" starts in a minute.") == true)
    }

    // MARK: - Pause

    @Test func pauseDefersDueLockWithFreshHeadsUpAndLogsNoSnooze() async throws {
        let f = try CoordinatorFixture.make(now: at(14, 50), lastSessionEndedAt: at(13, 30))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(15, 30))
        let historyBefore = f.coordinator.profile.history
        let freeBefore = f.coordinator.freeSnoozesRemainingToday
        let debtBefore = f.coordinator.profile.exerciseDebtMinutes
        #expect(f.coordinator.pauseEligibility.isAvailable)
        #expect(f.coordinator.pauseScheduling() == true)
        #expect(f.coordinator.pausedUntil == at(15, 50))
        #expect(f.coordinator.menuBarIconName == "pause.circle")
        #expect(f.coordinator.pauseEligibility.unavailableReason == .alreadyPaused)
        #expect(f.coordinator.pauseScheduling() == false)

        let logged = try #require(f.store.loadState().pauseLog.first)
        #expect(logged.startedAt == at(14, 50))
        #expect(logged.requestedMinutes == 60)
        #expect(logged.scheduledTriggerAtStart == at(15, 30))
        #expect(logged.endedAt == nil)

        f.clock.now = at(15, 30) // originally due
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.scheduleDecision.action == .none)

        f.clock.now = at(15, 50)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pausedUntil == nil)
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(15, 52))

        f.clock.now = at(15, 52)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)
        #expect(f.kiosk.lockCallCount == 1)
        #expect(f.coordinator.profile.history == historyBefore)
        #expect(f.coordinator.profile.exerciseDebtMinutes == debtBefore)
        #expect(f.coordinator.snoozeCountBeforeCompletion == 0)
        #expect(f.coordinator.freeSnoozesRemainingToday == freeBefore)
        let state = f.store.loadState()
        #expect(state.pauseLog.count == 1)
        #expect(state.pauseLog.first?.endReason == .expired)
        #expect(state.pauseLog.first?.endedAt == at(15, 50))
    }

    @Test func pauseNeverPullsLockEarlier() async throws {
        let f = try CoordinatorFixture.make(now: at(15, 0), lastSessionEndedAt: at(14, 40))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pauseScheduling())
        f.clock.now = at(16, 0)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .none)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(16, 40))
    }

    @Test func pauseUnavailableDuringHeadsUpWhileLockedAndOncePerDay() async throws {
        let f = try CoordinatorFixture.make(now: at(10, 58))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pauseEligibility.unavailableReason == .headsUpActive)
        #expect(f.coordinator.pauseScheduling() == false)
        f.clock.now = at(11, 0)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked)
        #expect(f.coordinator.pauseEligibility.unavailableReason == .locked)
        _ = f.coordinator.requestSnooze(request: .freeOrDebtSnooze)
        f.clock.now = at(11, 5)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pauseEligibility.unavailableReason == .snoozeActive)
        #expect(f.coordinator.pauseLog.isEmpty)

        let g = try CoordinatorFixture.make(now: at(12, 0), lastSessionEndedAt: at(11, 50))
        defer { g.cleanup() }
        await g.coordinator.evaluateSchedulerTick()
        #expect(g.coordinator.pauseScheduling())
        g.coordinator.resumeScheduling()
        #expect(g.coordinator.pausedUntil == nil)
        #expect(g.coordinator.pauseEligibility.unavailableReason == .alreadyUsedToday)
        #expect(g.coordinator.pauseEligibility.pausesUsedToday == 1)
        #expect(g.coordinator.pauseScheduling() == false)
        g.clock.now = at(10, 0, day: 6)
        await g.coordinator.evaluateSchedulerTick()
        #expect(g.coordinator.pauseEligibility.isAvailable)
    }

    @Test(arguments: [
        ActiveCallStatus(isInCalendarMeeting: true, activeMeetingTitle: "Standup"),
        ActiveCallStatus(isMicrophoneActive: true),
        ActiveCallStatus(isCameraInUseByOtherApp: true),
    ])
    func pauseIsAllowedDuringLiveCallOrMeeting(status: ActiveCallStatus) async throws {
        let f = try CoordinatorFixture.make(now: at(14, 50), lastSessionEndedAt: at(13, 30))
        defer { f.cleanup() }
        f.callDetector.status = status
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(15, 30)) // not due: pause allowed
        #expect(f.coordinator.pauseEligibility.isAvailable)
        #expect(f.coordinator.pauseScheduling() == true)
    }

    @Test func pauseUnavailableWhenOverdueLockIsHeldByCall() async throws {
        let f = try CoordinatorFixture.make(now: at(11, 0))
        defer { f.cleanup() }
        f.callDetector.status = ActiveCallStatus(isMicrophoneActive: true, postCallCooldownSeconds: 120)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.deferralReason == .activeCallOrCamera)
        #expect(f.coordinator.pauseEligibility.unavailableReason == .headsUpActive)
        #expect(f.coordinator.pauseScheduling() == false)
    }

    @Test func latePauseKeepsTodaysAnchorDue() async throws {
        // Stage 3 (75 min interval, 15 min anchor), anchor not done, 20:10 with the trigger at 20:20.
        let f = try CoordinatorFixture.make(
            profile: Self.stageProfile(.resilience),
            now: at(20, 10),
            lastSessionEndedAt: at(19, 5)
        )
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(20, 20))
        #expect(f.coordinator.scheduleDecision.sessionKind == .anchor)
        let eligibility = f.coordinator.pauseEligibility
        #expect(eligibility.isAvailable)
        #expect(eligibility.allowedDurationsMinutes == [30])
        #expect(eligibility.defaultDurationMinutes == 30)
        #expect(eligibility.requiresResumeTimeChoice == false)

        // 60 min would push the anchor out of today: falls back to the only fitting duration.
        #expect(f.coordinator.pauseScheduling(minutes: 60))
        #expect(f.coordinator.pausedUntil == at(20, 40))
        #expect(f.coordinator.pauseLog.last?.requestedMinutes == 30)

        f.clock.now = at(20, 20)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)

        f.clock.now = at(20, 40)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(20, 42))

        f.clock.now = at(20, 42)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)
        #expect(f.coordinator.activePlan?.kind == .anchor)

        // Stage 1 at 20:15 with the trigger at 20:30: no duration leaves room today.
        let g = try CoordinatorFixture.make(now: at(20, 15), lastSessionEndedAt: at(18, 30))
        defer { g.cleanup() }
        await g.coordinator.evaluateSchedulerTick()
        #expect(g.coordinator.scheduleDecision.nextTriggerDate == at(20, 30))
        #expect(g.coordinator.pauseScheduling() == false)
        #expect(g.coordinator.pauseEligibility.unavailableReason == .tooLateToday)
        #expect(g.coordinator.pausedUntil == nil)
        #expect(g.coordinator.pauseLog.isEmpty)
    }

    @Test func resumeEarlyGivesFreshHeadsUpForDueLock() async throws {
        let f = try CoordinatorFixture.make(now: at(14, 50), lastSessionEndedAt: at(13, 30))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pauseScheduling())
        f.clock.now = at(15, 35)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)
        f.coordinator.resumeScheduling()
        #expect(f.coordinator.pausedUntil == nil)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(15, 37))
        let entry = try #require(f.store.loadState().pauseLog.first)
        #expect(entry.endReason == .resumedEarly)
        #expect(entry.endedAt == at(15, 35))

        f.clock.now = at(15, 37)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)
    }

    @Test func stageThreeOffersResumeTimeChoicesAndReentryDaysUseStageOne() async throws {
        let s3 = Self.stageProfile(.resilience)
        // Next reset 12:15 (75-minute interval): every duration holds it, so all three are offered.
        let f = try CoordinatorFixture.make(profile: s3, now: at(12, 0), lastSessionEndedAt: at(11, 0))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pauseEligibility.allowedDurationsMinutes == [30, 60, 120])
        #expect(f.coordinator.pauseEligibility.requiresResumeTimeChoice)
        #expect(f.coordinator.pauseScheduling(minutes: 120))
        #expect(f.coordinator.pausedUntil == at(14, 0))

        var reentry = s3
        reentry.regressionDaysRemaining = 2
        reentry.stageBeforeRegression = .mastery
        let g = try CoordinatorFixture.make(profile: reentry, now: at(12, 0), lastSessionEndedAt: at(11, 50))
        defer { g.cleanup() }
        #expect(g.coordinator.pauseEligibility.allowedDurationsMinutes == [60])
        #expect(g.coordinator.pauseScheduling(minutes: 120))
        #expect(g.coordinator.pausedUntil == at(13, 0))
    }

    @Test func manualStartEndsPause() async throws {
        let f = try CoordinatorFixture.make(now: at(12, 0), lastSessionEndedAt: at(11, 50))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pauseScheduling())
        f.clock.now = at(12, 10)
        f.coordinator.startSession(kind: .exerciseSnack)
        #expect(f.coordinator.isLocked)
        #expect(f.coordinator.pausedUntil == nil)
        let entry = try #require(f.store.loadState().pauseLog.first)
        #expect(entry.endReason == .sessionStarted)
        #expect(entry.endedAt == at(12, 10))
        #expect(f.coordinator.currentTime == at(12, 10))
    }

    @Test func pauseSurvivesRelaunch() async throws {
        let ancient = PauseLogEntry(
            startedAt: at(12, 0, day: 5).addingTimeInterval(-70 * 86_400), requestedMinutes: 60,
            scheduledTriggerAtStart: nil
        )
        let f = try CoordinatorFixture.make(now: at(14, 0), lastSessionEndedAt: at(13, 30), pauseLog: [ancient])
        defer { f.cleanup() }
        // Restored on init: the 70-day-old entry is pruned.
        #expect(f.coordinator.pauseLog.isEmpty)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pauseScheduling())

        func relaunch(at now: Date) -> AppSessionCoordinator {
            AppSessionCoordinator(
                catalog: f.coordinator.catalog,
                settingsStore: f.store,
                kioskController: MockKioskLockController(),
                activeCallDetector: MockActiveCallDetector(),
                launchAgentInstaller: MockLaunchAgentInstaller(directory: f.tempDir),
                visionPipeline: MockVisionPosePipeline(),
                watchReceiver: MockWatchTelemetryReceiver(),
                audioCoach: MockAudioCoach(),
                ttsSecretStore: InMemorySecretStore(),
                watchPairingStore: InMemoryWatchPairingStore(),
                nowProvider: { now },
                calendar: utc,
                launchedAt: .distantPast,
                autoStartScheduler: false
            )
        }

        let during = relaunch(at: at(14, 10))
        #expect(during.pausedUntil == at(15, 0))
        #expect(during.pauseEligibility.unavailableReason == .alreadyPaused)
        #expect(during.menuBarIconName == "pause.circle")

        // Relaunch after the pause ran out while the app was not running: finalized as expired.
        let after = relaunch(at: at(15, 10))
        #expect(after.pausedUntil == nil)
        let entry = try #require(after.pauseLog.first)
        #expect(entry.endReason == .expired)
        #expect(entry.endedAt == at(15, 0))
        #expect(after.pauseEligibility.unavailableReason == .alreadyUsedToday)
    }

    @Test func deferredSessionCompletionStampedOnlyWhenPauseDeferredALock() async throws {
        // A: the pause deferred the 15:30 lock; the deferred session completes at 15:52 and is stamped.
        let f = try CoordinatorFixture.make(now: at(14, 50), lastSessionEndedAt: at(13, 30))
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pauseScheduling())
        for time in [at(15, 50), at(15, 52)] {
            f.clock.now = time
            await f.coordinator.evaluateSchedulerTick()
        }
        #expect(f.coordinator.isLocked)
        Self.finishSession(f)
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.profile.history.last?.completed == true)
        #expect(f.store.loadState().pauseLog.first?.deferredALock == true)
        #expect(f.store.loadState().pauseLog.first?.deferredSessionCompletedAt == at(15, 52))

        // A later completion the same day never overwrites the stamp.
        f.clock.now = at(16, 30)
        f.coordinator.startSession(kind: .exerciseSnack)
        Self.finishSession(f)
        #expect(f.store.loadState().pauseLog.first?.deferredSessionCompletedAt == at(15, 52))

        // B: a pause that deferred nothing (trigger 13:50 is after 13:00 + heads-up) is never stamped.
        let g = try CoordinatorFixture.make(now: at(12, 0), lastSessionEndedAt: at(11, 50))
        defer { g.cleanup() }
        g.vision.startErrorToThrow = .cameraPermissionDenied
        await g.coordinator.evaluateSchedulerTick()
        #expect(g.coordinator.pauseScheduling())
        g.clock.now = at(13, 0)
        await g.coordinator.evaluateSchedulerTick()
        g.clock.now = at(13, 10)
        g.coordinator.startSession(kind: .exerciseSnack)
        Self.finishSession(g)
        #expect(g.coordinator.profile.history.last?.completed == true)
        #expect(g.store.loadState().pauseLog.first?.deferredALock == false)
        #expect(g.store.loadState().pauseLog.first?.deferredSessionCompletedAt == nil)

        // C: yesterday's pause that deferred a lock is never stamped by today's session.
        let yesterday = PauseLogEntry(
            startedAt: at(14, 50, day: 4), requestedMinutes: 60, scheduledTriggerAtStart: at(15, 30, day: 4),
            endedAt: at(15, 50, day: 4), endReason: .expired
        )
        let h = try CoordinatorFixture.make(pauseLog: [yesterday])
        defer { h.cleanup() }
        h.vision.startErrorToThrow = .cameraPermissionDenied
        h.coordinator.startSession(kind: .exerciseSnack)
        Self.finishSession(h)
        #expect(h.coordinator.profile.history.last?.completed == true)
        #expect(h.store.loadState().pauseLog.count == 1)
        #expect(h.store.loadState().pauseLog.first?.deferredSessionCompletedAt == nil)
    }

    @Test func pausedSubtitleUsesCalendarTimeZone() async throws {
        // Fixture: UTC + en_US, 10:30.
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        #expect(f.coordinator.pauseScheduling())
        let subtitle = f.coordinator.menuBarStatusSubtitle.replacingOccurrences(of: "\u{202F}", with: " ")
        #expect(subtitle == "Paused until 11:30 AM")

        // A non-UTC calendar formats in its own zone, whatever the machine's zone.
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        tokyo.locale = Locale(identifier: "en_US")
        let tokyoNow = tokyo.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 10, minute: 15))!
        let g = try CoordinatorFixture.make(now: tokyoNow, calendar: tokyo)
        defer { g.cleanup() }
        #expect(g.coordinator.pauseScheduling())
        let tokyoSubtitle = g.coordinator.menuBarStatusSubtitle.replacingOccurrences(of: "\u{202F}", with: " ")
        #expect(tokyoSubtitle == "Paused until 11:15 AM")
    }

    // MARK: - Celebrating

    /// Completes a Stage 1 Exercise Snack (single station) with Watch-only effort.
    static func finishSnack(_ f: CoordinatorFixture) {
        let station = f.coordinator.activePlan!.stations[0]
        for second in 0...(station.workSeconds + 1) {
            guard f.coordinator.isLocked, !f.coordinator.isCelebrating else { break }
            let ts = TimeInterval(second)
            f.clock.monotonic = ts
            f.coordinator.ingestWatchSample(WatchTelemetrySample(
                timestamp: ts, heartRateBPM: 112, restingHeartRateBPM: 62, wristAccelRMS: 0.35, activeKcal: ts * 0.1))
        }
    }

    /// Completes every station of the active plan with Watch-only effort, ticking through the rests.
    static func finishSession(_ f: CoordinatorFixture) {
        var t = f.clock.monotonic
        var steps = 0
        while f.coordinator.isLocked, !f.coordinator.isCelebrating, steps < 5_000 {
            steps += 1
            if f.coordinator.stationPhase == .work {
                t += 1
                f.clock.monotonic = t
                f.coordinator.ingestWatchSample(WatchTelemetrySample(
                    timestamp: t, heartRateBPM: 112, restingHeartRateBPM: 62, wristAccelRMS: 0.35, activeKcal: t * 0.1))
            } else {
                f.coordinator.advanceWorkoutTick()
            }
        }
    }

    static func celebratingFixture(
        preferences: CaliLockAppPreferences = .default,
        duration: Duration = longCelebration
    ) throws -> CoordinatorFixture {
        let f = try CoordinatorFixture.make(preferences: preferences, celebrationDuration: duration)
        f.vision.startErrorToThrow = .cameraPermissionDenied
        f.coordinator.startSession(kind: .exerciseSnack)
        finishSnack(f)
        return f
    }

    @Test func completionHoldsUnlockForCelebrationThenUnlocks() async throws {
        let f = try Self.celebratingFixture()
        defer { f.cleanup() }
        #expect(f.coordinator.isCelebrating)
        #expect(f.coordinator.isLocked == true)
        #expect(f.coordinator.activePlan != nil)
        #expect(f.kiosk.isLocked == true)
        #expect(f.kiosk.unlockCallCount == 0)
        #expect(f.vision.stopCallCount == 1)
        // The watch link stays up through the celebration so the watch gets the proof screen.
        #expect(f.watch.stopCallCount == 0)
        #expect(f.watch.sentCues.last?.stage == .finish)
        #expect(f.coordinator.cameraSession == nil)
        #expect(f.victorySound.playedVolumes == [0.45])
        #expect(f.audio.immediateUtterances.isEmpty)
        #expect(f.coordinator.menuBarStatusSubtitle == "Session complete")
        #expect(f.store.loadState().profile.history.last?.completed == true)

        let celebration = try #require(f.coordinator.celebration)
        #expect(celebration.endsAt == celebration.startedAt.addingTimeInterval(3600))
        f.clock.now = celebration.endsAt.addingTimeInterval(-1)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isCelebrating)
        #expect(f.kiosk.unlockCallCount == 0)

        f.clock.now = celebration.endsAt
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isCelebrating == false)
        #expect(f.coordinator.isLocked == false)
        #expect(f.kiosk.isLocked == false)
        #expect(f.kiosk.unlockCallCount == 1)
        #expect(f.kiosk.lastUnlockAnimated == true)
        #expect(f.vision.stopCallCount == 1)
        #expect(f.watch.stopCallCount == 1)
        #expect(f.audio.immediateUtterances == ["Session complete. Well done."])
        #expect(f.audio.stopSpeakingCallCount == 1) // once, as the sound starts: no trailing coach line over it
        #expect(f.coordinator.statusMessage == "Session verified and logged.")
        #expect(f.victorySound.stopCount == 1) // only the lock-start stop; skip/end never cuts the sound
    }

    @Test func celebrationTaskEndsOnItsOwn() async throws {
        let f = try Self.celebratingFixture(duration: .milliseconds(50))
        defer { f.cleanup() }
        #expect(f.coordinator.isCelebrating)
        var polls = 0
        while f.coordinator.isLocked, polls < 100 {
            polls += 1
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.isCelebrating == false)
        #expect(f.kiosk.unlockCallCount == 1)
        #expect(f.kiosk.lastUnlockAnimated == true)
        #expect(f.audio.immediateUtterances == ["Session complete. Well done."])
    }

    @Test func skipAndPlainEscapeUnlockAnimatedDuringCelebration() async throws {
        let f = try Self.celebratingFixture()
        defer { f.cleanup() }
        #expect(f.coordinator.isCelebrating)
        #expect(f.coordinator.skipCelebration() == true)
        #expect(f.coordinator.isCelebrating == false)
        #expect(f.coordinator.isLocked == false)
        #expect(f.kiosk.isLocked == false)
        #expect(f.kiosk.lastUnlockAnimated == true)
        #expect(f.kiosk.unlockCallCount == 1)
        // The sound is still ringing and is the completion cue: no line over it.
        #expect(f.audio.immediateUtterances.isEmpty)
        // Outside the celebration a skip is a no-op.
        #expect(f.coordinator.skipCelebration() == false)
        #expect(f.kiosk.unlockCallCount == 1)

        let g = try Self.celebratingFixture()
        defer { g.cleanup() }
        #expect(g.coordinator.isCelebrating)
        #expect(g.kiosk.simulatePlainEscape() == true) // used, so the kiosk swallows it (no NSBeep)
        #expect(g.coordinator.isCelebrating == false)
        #expect(g.coordinator.isLocked == false)
        #expect(g.kiosk.lastUnlockAnimated == true)
        #expect(g.kiosk.unlockCallCount == 1)
        #expect(g.audio.immediateUtterances.isEmpty)

        // A plain Esc during a workout does nothing.
        let h = try CoordinatorFixture.make()
        defer { h.cleanup() }
        h.coordinator.startSession(kind: .anchor)
        #expect(h.kiosk.simulatePlainEscape() == false)
        #expect(h.coordinator.isLocked == true)
        #expect(h.kiosk.unlockCallCount == 0)
    }

    @Test func emergencyHoldAndRecoveryPhraseUnlockInstantlyDuringCelebration() async throws {
        let f = try Self.celebratingFixture()
        defer { f.cleanup() }
        #expect(f.coordinator.isCelebrating)
        let historyCount = f.coordinator.profile.history.count
        f.kiosk.simulate15SecondHoldTrigger()
        #expect(f.coordinator.isCelebrating == false)
        #expect(f.coordinator.isLocked == false)
        #expect(f.kiosk.isLocked == false)
        #expect(f.kiosk.lastUnlockAnimated == false)
        #expect(f.coordinator.profile.history.count == historyCount)
        #expect(f.store.loadState().profile.history.contains(where: \.usedEmergencyOverride) == false)
        #expect(f.coordinator.snoozedUntil == nil)
        #expect(f.vision.stopCallCount == 1)
        #expect(f.audio.immediateUtterances.isEmpty)

        let g = try Self.celebratingFixture()
        defer { g.cleanup() }
        #expect(g.coordinator.isCelebrating)
        let phraseHistoryCount = g.coordinator.profile.history.count
        #expect(g.coordinator.submitRecoveryPhrase(g.coordinator.profile.emergencyRecoveryPhrase))
        #expect(g.coordinator.isCelebrating == false)
        #expect(g.coordinator.isLocked == false)
        #expect(g.kiosk.lastUnlockAnimated == false)
        #expect(g.coordinator.profile.history.count == phraseHistoryCount)
        #expect(g.store.loadState().profile.history.contains(where: \.usedEmergencyOverride) == false)
        #expect(g.audio.immediateUtterances.isEmpty)
    }

    @Test func terminationDuringCelebrationStopsOnceAndStaysSilent() async throws {
        let f = try Self.celebratingFixture()
        defer { f.cleanup() }
        #expect(f.coordinator.isCelebrating)
        f.coordinator.shutdownForTermination()
        #expect(f.coordinator.isCelebrating == false)
        #expect(f.coordinator.isLocked == false)
        #expect(f.kiosk.isLocked == false)
        #expect(f.kiosk.lastUnlockAnimated == false)
        #expect(f.vision.stopCallCount == 1)
        #expect(f.watch.stopCallCount == 1)
        #expect(f.audio.immediateUtterances.count == 0)
    }

    @Test func snoozeUnlockIsInstant() async throws {
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        f.coordinator.startSession(kind: .anchor)
        let outcome = f.coordinator.requestSnooze(request: .freeOrDebtSnooze)
        #expect(outcome.granted)
        #expect(f.coordinator.isLocked == false)
        #expect(f.kiosk.lastUnlockAnimated == false)
        #expect(f.coordinator.lastCelebration == nil)
    }

    @Test func lastCelebrationOutlivesUnlockUntilNextSession() async throws {
        let f = try Self.celebratingFixture()
        defer { f.cleanup() }
        let live = try #require(f.coordinator.celebration)
        #expect(f.coordinator.lastCelebration == live)
        f.coordinator.skipCelebration()
        #expect(f.coordinator.celebration == nil)
        #expect(f.coordinator.lastCelebration == live)
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.activePlan == nil)

        f.clock.now = f.clock.now.addingTimeInterval(600)
        f.coordinator.startSession(kind: .exerciseSnack)
        #expect(f.coordinator.lastCelebration == nil)

        // Zero-length path (fixture default): set at completion too, with endsAt == startedAt.
        let g = try CoordinatorFixture.make()
        defer { g.cleanup() }
        g.vision.startErrorToThrow = .cameraPermissionDenied
        g.coordinator.startSession(kind: .exerciseSnack)
        Self.finishSnack(g)
        #expect(g.coordinator.isLocked == false)
        #expect(g.coordinator.celebration == nil)
        let last = try #require(g.coordinator.lastCelebration)
        #expect(last.endsAt == last.startedAt)
        #expect(g.kiosk.unlockCallCount == 1)
        #expect(g.audio.immediateUtterances == ["Session complete. Well done."])
    }

    @Test func midSessionSwapNeverReportsMoreStationsThanTotal() async throws {
        let f = try CoordinatorFixture.make(celebrationDuration: Self.longCelebration)
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied
        f.coordinator.startSession(kind: .anchor)
        let firstPlanCount = try #require(f.coordinator.activePlan).stations.count
        // Finish the first station (work + rest) with Watch-only effort.
        var t = f.clock.monotonic
        var steps = 0
        while f.coordinator.currentStationIndex == 0, f.coordinator.isLocked, steps < 2_000 {
            steps += 1
            if f.coordinator.stationPhase == .work {
                t += 1
                f.clock.monotonic = t
                f.coordinator.ingestWatchSample(WatchTelemetrySample(
                    timestamp: t, heartRateBPM: 112, restingHeartRateBPM: 62, wristAccelRMS: 0.35, activeKcal: t * 0.1))
            } else {
                f.coordinator.advanceWorkoutTick()
            }
        }
        #expect(f.coordinator.currentStationIndex == 1)
        let other: WorkoutEnvironmentMode = f.coordinator.environmentMode == .floor ? .standingQuiet : .floor
        f.coordinator.selectEnvironmentMode(other)
        let rebuiltCount = try #require(f.coordinator.activePlan).stations.count
        Self.finishSession(f)

        let celebration = try #require(f.coordinator.celebration)
        #expect(celebration.stationsCompleted == rebuiltCount + 1)
        #expect(celebration.stationsCompleted <= celebration.totalStations)
        #expect(celebration.totalStations == max(rebuiltCount, rebuiltCount + 1))
        #expect(firstPlanCount > 0)
    }

    @Test func mutedCoachSkipsVictorySting() async throws {
        var muted = CaliLockAppPreferences.default
        muted.audioCoach.isEnabled = false
        let f = try Self.celebratingFixture(preferences: muted)
        defer { f.cleanup() }
        #expect(f.coordinator.isCelebrating)
        #expect(f.victorySound.playedVolumes.isEmpty)
        // No sound played, so an early skip still says the completion line once.
        #expect(f.coordinator.skipCelebration())
        #expect(f.audio.immediateUtterances == ["Session complete. Well done."])

        var silent = CaliLockAppPreferences.default
        silent.audioCoach.volume = 0
        let g = try Self.celebratingFixture(preferences: silent)
        defer { g.cleanup() }
        #expect(g.coordinator.isCelebrating)
        #expect(g.victorySound.playedVolumes.isEmpty)
    }

    @Test func schedulerTickWhileCelebratingIsInert() async throws {
        let f = try Self.celebratingFixture()
        defer { f.cleanup() }
        #expect(f.coordinator.isCelebrating)
        let queries = f.callDetector.queryCount
        let elapsed = f.coordinator.sessionElapsedSeconds
        let decision = f.coordinator.scheduleDecision
        let sample = f.coordinator.latestWatchSample

        f.clock.now = f.clock.now.addingTimeInterval(10)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isCelebrating)
        #expect(f.coordinator.isLocked)
        #expect(f.coordinator.currentTime == f.clock.now)
        #expect(f.callDetector.queryCount == queries)
        #expect(f.coordinator.sessionElapsedSeconds == elapsed)
        #expect(f.coordinator.scheduleDecision == decision)

        // Every session control is inert during the celebration.
        f.coordinator.advanceWorkoutTick()
        #expect(f.coordinator.sessionElapsedSeconds == elapsed)
        f.coordinator.ingestWatchSample(WatchTelemetrySample(
            timestamp: 999, heartRateBPM: 150, restingHeartRateBPM: 62, wristAccelRMS: 0.5, activeKcal: 1))
        #expect(f.coordinator.latestWatchSample == sample)
        let snooze = f.coordinator.requestSnooze(request: .freeOrDebtSnooze)
        #expect(snooze.granted == false)
        #expect(snooze.message == "Session already complete.")
        #expect(f.coordinator.swapToActiveRecovery() == nil)
        let mode = f.coordinator.environmentMode
        f.coordinator.selectEnvironmentMode(mode == .floor ? .standingQuiet : .floor)
        #expect(f.coordinator.environmentMode == mode)
        f.coordinator.startSession(kind: .anchor)
        #expect(f.kiosk.lockCallCount == 1)
        #expect(f.coordinator.isCelebrating)
        #expect(f.kiosk.unlockCallCount == 0)
        #expect(f.coordinator.pauseEligibility.unavailableReason == .locked)
    }

    @Test func lockStartPreparesSting() async throws {
        let f = try CoordinatorFixture.make(now: at(10, 58))
        defer { f.cleanup() }
        #expect(f.victorySound.prepareCount == 0)
        await f.coordinator.evaluateSchedulerTick()
        f.clock.now = at(11, 0)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked)
        #expect(f.victorySound.prepareCount >= 1)
        #expect(f.victorySound.stopCount == 1)
        #expect(f.victorySound.playedVolumes.isEmpty)
    }

    // MARK: - Kiosk protocol defaults

    @Test func kioskProtocolDefaultsForwardToPlainUnlock() {
        let kiosk = MinimalKiosk()
        kiosk.unlock(animated: true)
        #expect(kiosk.unlockCount == 1)
        #expect(kiosk.onPlainEscapeKeyDown == nil)
        kiosk.onPlainEscapeKeyDown = { false }
        #expect(kiosk.onPlainEscapeKeyDown == nil)
    }

    // MARK: - Victory Sound, Activity Cleanup, Heads-Up Guard, Snooze Floor

    @Test func failedVictorySoundPlaybackFallsBackToSpokenCompletionOnEarlySkip() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calilock-victory-sound-fail-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = CaliLockSettingsStore(fileURL: tempDir.appendingPathComponent("state.json"))
        let clock = TestClock(now: at(10, 30))
        let vision = MockVisionPosePipeline()
        vision.startErrorToThrow = .cameraPermissionDenied
        let audio = MockAudioCoach()
        let failingPlayer = FailingVictorySoundPlayer()

        let coordinator = AppSessionCoordinator(
            settingsStore: store,
            kioskController: MockKioskLockController(),
            activeCallDetector: MockActiveCallDetector(),
            launchAgentInstaller: MockLaunchAgentInstaller(directory: tempDir),
            visionPipeline: vision,
            watchReceiver: MockWatchTelemetryReceiver(),
            audioCoach: audio,
            ttsSecretStore: InMemorySecretStore(),
            watchPairingStore: InMemoryWatchPairingStore(),
            nowProvider: { clock.now },
            monotonicNowProvider: { clock.monotonic },
            calendar: utc,
            launchedAt: .distantPast,
            celebrationDuration: Self.longCelebration,
            victorySoundPlayer: failingPlayer,
            autoStartScheduler: false
        )

        coordinator.startSession(kind: .exerciseSnack)
        let station = try #require(coordinator.activePlan?.stations.first)
        for second in 0...(station.workSeconds + 1) {
            guard coordinator.isLocked, !coordinator.isCelebrating else { break }
            let ts = TimeInterval(second)
            clock.monotonic = ts
            coordinator.ingestWatchSample(
                WatchTelemetrySample(
                    timestamp: ts,
                    heartRateBPM: 112,
                    restingHeartRateBPM: 62,
                    wristAccelRMS: 0.35,
                    activeKcal: ts * 0.1
                )
            )
        }

        #expect(coordinator.isCelebrating)
        #expect(failingPlayer.playAttempts == 1)
        #expect(coordinator.skipCelebration() == true)
        #expect(coordinator.isLocked == false)
        // Because play(volume:) returned false, early skip must still speak the completion fallback.
        #expect(audio.immediateUtterances == ["Session complete. Well done."])
    }

    @Test func terminationDuringCelebrationStopsVictorySoundPlayer() async throws {
        let f = try Self.celebratingFixture()
        defer { f.cleanup() }
        #expect(f.coordinator.isCelebrating)
        let stopsBefore = f.victorySound.stopCount
        f.coordinator.shutdownForTermination()
        #expect(f.coordinator.isCelebrating == false)
        #expect(f.victorySound.stopCount == stopsBefore + 1)
    }

    @Test func deinitReleasesHeldHeadsUpTickActivity() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calilock-activity-deinit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = CaliLockSettingsStore(fileURL: tempDir.appendingPathComponent("state.json"))
        let clock = TestClock(now: at(14, 0))
        let tracker = TickActivityTracker()

        var coordinator: AppSessionCoordinator? = AppSessionCoordinator(
            settingsStore: store,
            kioskController: MockKioskLockController(),
            activeCallDetector: MockActiveCallDetector(),
            launchAgentInstaller: MockLaunchAgentInstaller(directory: tempDir),
            visionPipeline: MockVisionPosePipeline(),
            watchReceiver: MockWatchTelemetryReceiver(),
            audioCoach: MockAudioCoach(),
            ttsSecretStore: InMemorySecretStore(),
            watchPairingStore: InMemoryWatchPairingStore(),
            nowProvider: { clock.now },
            monotonicNowProvider: { clock.monotonic },
            calendar: utc,
            launchedAt: .distantPast,
            autoStartScheduler: false
        )
        coordinator?.configureTickActivityHooksForTesting(
            begin: { tracker.begin() },
            end: { tracker.end($0) }
        )

        // Overdue lock tick arms heads-up and acquires the App Nap activity token.
        await coordinator?.evaluateSchedulerTick()
        #expect(coordinator?.scheduleDecision.action == .headsUp)
        #expect(tracker.beginCount == 1)
        #expect(tracker.endCount == 0)

        // Releasing the coordinator without stopScheduler() must still end the OS activity token in deinit.
        coordinator = nil
        #expect(tracker.endCount == 1)
    }

    @Test func calendarMeetingAndZeroCooldownCallEndRestoreFullHeadsUpGuard() async throws {
        // 1. Calendar meeting (no lastCallEndedAt) interrupts an active heads-up guard and ends 10 s before
        //    the old guard floor -> user must get a fresh 2-minute heads-up, not a 10 s warning.
        let f = try CoordinatorFixture.make(now: at(14, 0))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(14, 2))

        f.callDetector.status = ActiveCallStatus(isInCalendarMeeting: true, activeMeetingTitle: "Standup")
        f.clock.now = at(14, 0, 10)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .deferred)

        f.callDetector.status = .clear
        f.clock.now = at(14, 1, 50)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(14, 3, 50))

        f.clock.now = at(14, 2, 0)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)

        f.clock.now = at(14, 3, 50)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)

        // 2. Zero-cooldown mic call ending right at the old guard floor must not slam the lock immediately.
        let g = try CoordinatorFixture.make(now: at(14, 0))
        defer { g.cleanup() }
        await g.coordinator.evaluateSchedulerTick()
        #expect(g.coordinator.scheduleDecision.nextTriggerDate == at(14, 2))

        g.callDetector.status = ActiveCallStatus(isMicrophoneActive: true, postCallCooldownSeconds: 0)
        g.clock.now = at(14, 0, 10)
        await g.coordinator.evaluateSchedulerTick()
        #expect(g.coordinator.scheduleDecision.action == .deferred)

        g.callDetector.status = ActiveCallStatus(
            isMicrophoneActive: false,
            lastCallEndedAt: at(14, 2, 0),
            postCallCooldownSeconds: 0
        )
        g.clock.now = at(14, 2, 0)
        await g.coordinator.evaluateSchedulerTick()
        #expect(g.coordinator.isLocked == false)
        #expect(g.coordinator.scheduleDecision.action == .headsUp)
        #expect(g.coordinator.scheduleDecision.nextTriggerDate == at(14, 4, 0))

        g.clock.now = at(14, 4, 0)
        await g.coordinator.evaluateSchedulerTick()
        #expect(g.coordinator.isLocked == true)
    }

    @Test func relaunchDuringActiveSnoozeDoesNotBypassSnoozeExpiry() async throws {
        // Relaunched at 10:35 while a persisted snooze runs until 10:45: launch floor must cap at 10:45.
        let profile = Self.stageProfile(.ignition)
        #expect(AppSessionCoordinator.schedulingFloor(
            launchedAt: at(10, 35),
            profile: profile,
            pauseLog: [],
            headsUpGuardFloor: nil,
            snoozedUntil: at(10, 45),
            now: at(10, 35),
            calendar: utc
        ) == at(10, 45))

        let f = try CoordinatorFixture.make(
            now: at(10, 35),
            snoozedUntil: at(10, 45),
            launchedAt: at(10, 35)
        )
        defer { f.cleanup() }

        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.scheduleDecision.action == .deferred)
        #expect(f.coordinator.scheduleDecision.deferralReason == .snoozed)
        #expect(f.coordinator.pauseEligibility.unavailableReason == .snoozeActive)

        // When the snooze expires at 10:45, the lock gets its 2-minute heads-up and engages at 10:47 (not 12:35).
        f.clock.now = at(10, 45)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(10, 47))

        f.clock.now = at(10, 47)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked == true)
    }
}

@MainActor
private final class FailingVictorySoundPlayer: VictorySoundPlaying {
    private(set) var playAttempts = 0
    private(set) var stopCount = 0

    @discardableResult
    func prepare() -> Bool { false }

    @discardableResult
    func play(volume: Float) -> Bool {
        _ = volume
        playAttempts += 1
        return false
    }

    func stop() {
        stopCount += 1
    }
}

private final class TickActivityTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var _beginCount = 0
    private var _endCount = 0

    var beginCount: Int { lock.withLock { _beginCount } }
    var endCount: Int { lock.withLock { _endCount } }

    func begin() -> any NSObjectProtocol {
        lock.withLock { _beginCount += 1 }
        return NSObject()
    }

    func end(_ token: any NSObjectProtocol) {
        _ = token
        lock.withLock { _endCount += 1 }
    }
}

/// A `KioskLockControlling` conformer that relies on the protocol's default extension.
@MainActor
private final class MinimalKiosk: KioskLockControlling {
    var isLocked = false
    var escapeProgress: EmergencyEscapeProgress = .idle
    var onEscapeProgressChanged: (@MainActor @Sendable (EmergencyEscapeProgress) -> Void)?
    var onEmergencyEscapeTriggered: (@MainActor @Sendable (String) -> Void)?
    var unlockCount = 0

    func lock(contentBuilder: @escaping @MainActor (NSScreen, Bool) -> AnyView) { isLocked = true }
    func unlock() { unlockCount += 1; isLocked = false }
    func reassertKioskOptions() {}
    func submitRecoveryPhrase(_ candidate: String, expectedPhrase: String) -> Bool { false }
}
