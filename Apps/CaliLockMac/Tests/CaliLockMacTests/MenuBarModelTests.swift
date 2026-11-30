import AppKit
import CaliLockCore
@testable import CaliLockMacKit
import Foundation
import Observation
import Testing

/// Studio Black menu bar models: hero precedence and copy, the Pause tile mapping, the
/// resume-time chooser, locale-aware clocks, the calendar-week "This week" strip, tendon segments and the status item.
/// Fixture clock: Monday 2026-01-05 10:30 UTC; en_US is passed explicitly. Expected times come from
/// `scheduleDecision.nextTriggerDate`, never hard-coded against floors.
@Suite("Menu bar models")
@MainActor
struct MenuBarModelTests {
    nonisolated static let enUS = Locale(identifier: "en_US")
    nonisolated static let enGB = Locale(identifier: "en_GB")

    nonisolated static func norm(_ s: String) -> String {
        s.replacingOccurrences(of: "\u{202F}", with: " ")
    }

    static func clock(_ date: Date, locale: Locale = enUS) -> String {
        MenuBarFormat.clockString(date, calendar: utc, locale: locale)
    }

    static func hero(_ f: CoordinatorFixture, locale: Locale = enUS) -> MenuBarHeroModel {
        MenuBarHeroModel(coordinator: f.coordinator, locale: locale)
    }

    static func stageProfile(_ stage: ProgressionStage, history: [SessionLogEntry] = []) -> UserProgressionProfile {
        UserProgressionProfile(
            currentStage: stage,
            startedAt: at(9, 0, day: 1),
            equipment: .bodyweightOnly,
            activeHours: .defaultSchedule,
            restingHeartRateBPM: 62.0,
            history: history
        )
    }

    /// Streams Watch-only effort until the current work phase ends (or the session completes).
    static func finishWork(_ f: CoordinatorFixture) {
        var t = f.clock.monotonic
        var steps = 0
        let station = f.coordinator.currentStationIndex
        while f.coordinator.isLocked, !f.coordinator.isCelebrating, f.coordinator.stationPhase == .work,
              f.coordinator.currentStationIndex == station, steps < 600 {
            steps += 1
            t += 1
            f.clock.monotonic = t
            f.coordinator.ingestWatchSample(WatchTelemetrySample(
                timestamp: t, heartRateBPM: 112, restingHeartRateBPM: 62, wristAccelRMS: 0.35, activeKcal: t * 0.1))
        }
    }

    // MARK: - Hero

    @Test func heroCountdown() async throws {
        let f = try CoordinatorFixture.make(lastSessionEndedAt: at(10, 30).addingTimeInterval(-73 * 60))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        let decision = f.coordinator.scheduleDecision
        #expect(decision.action == LockAction.none)
        #expect(decision.sessionKind == .anchor)
        let next = try #require(decision.nextTriggerDate)

        let hero = Self.hero(f)
        #expect(hero.mode == .countdown)
        #expect(hero.label == "Next reset in")
        #expect(hero.value == "47")
        #expect(hero.numericValue == 47)
        #expect(hero.unit == "MIN")
        #expect(hero.tone == .volt)
        #expect(Self.norm(hero.sentence) == "A five-minute Ignition anchor at \(Self.clock(next)).")
        #expect(hero.progress >= 0 && hero.progress <= 1)

        // Progress runs from countdownStartedAt to the trigger.
        let start = try #require(f.coordinator.countdownStartedAt)
        f.clock.now = at(10, 40)
        await f.coordinator.evaluateSchedulerTick()
        let later = Self.hero(f)
        #expect(later.value == "37")
        let expected = at(10, 40).timeIntervalSince(start) / next.timeIntervalSince(start)
        #expect(abs(later.progress - expected) < 1e-9)
    }

    @Test func heroHeadsUp() async throws {
        let f = try CoordinatorFixture.make(
            now: at(10, 29, 24), lastSessionEndedAt: at(10, 30).addingTimeInterval(-(120 * 60 - 84))
        )
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick() // heads-up seen at its full 2-minute lead
        f.clock.now = at(10, 30)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)

        let hero = Self.hero(f)
        #expect(hero.mode == .headsUp)
        #expect(hero.label == "Lock in")
        #expect(hero.value == "1:24")
        #expect(hero.numericValue == 84)
        #expect(hero.tone == .coral)
        #expect(abs(hero.progress - 0.3) < 1e-9)
        // One line whatever the stage and kind; "Lock in" already shows when.
        #expect(f.coordinator.scheduleDecision.sessionKind == .anchor)
        #expect(hero.sentence == "Wrap up. Your Ignition anchor is next.")
    }

    @Test func heroPaused() async throws {
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        #expect(f.coordinator.pauseScheduling())
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.pausedUntil == at(11, 30))

        let hero = Self.hero(f)
        #expect(hero.mode == .paused)
        #expect(hero.label == "Paused until")
        #expect(hero.value == "11:30")
        #expect(hero.unit == "AM")
        #expect(hero.tone == .held)
        #expect(hero.progress == 1)
        #expect(hero.sentence == "Then you get a fresh two-minute heads-up.")

        let british = Self.hero(f, locale: Self.enGB)
        #expect(british.value == "11:30")
        #expect(british.unit == "")
    }

    @Test func heroSnoozed() async throws {
        let f = try CoordinatorFixture.make(now: at(10, 30))
        defer { f.cleanup() }
        f.coordinator.startSession(kind: .anchor)
        let outcome = f.coordinator.requestSnooze(request: .freeOrDebtSnooze)
        #expect(outcome.granted)
        #expect(f.coordinator.snoozedUntil == at(10, 45))

        f.clock.now = at(10, 33)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.deferralReason == .snoozed)
        let back = try #require(f.coordinator.scheduleDecision.nextTriggerDate)

        let hero = Self.hero(f)
        #expect(hero.mode == .snoozed)
        #expect(hero.label == "Snoozed, back in")
        #expect(hero.value == "12")
        #expect(hero.unit == "MIN")
        #expect(hero.tone == .coral)
        #expect(abs(hero.progress - 0.2) < 1e-9)
        #expect(Self.norm(hero.sentence).hasPrefix("Your "))
        #expect(Self.norm(hero.sentence).hasSuffix(" comes back at \(Self.clock(back))."))

        let item = MenuBarStatusItemModel(hero: hero)
        #expect(item.title == "12m")
        #expect(item.tone == .coral)
    }

    @Test func heroOutsideHours() async throws {
        let f = try CoordinatorFixture.make(now: at(22, 0))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.deferralReason == .outsideActiveHours)
        let resume = try #require(f.coordinator.scheduleDecision.nextTriggerDate)
        #expect(Self.clock(resume) == "9:00 AM")

        let hero = Self.hero(f)
        #expect(hero.mode == .outsideHours)
        #expect(hero.label == "Locks resume tomorrow at")
        #expect(hero.value == "9:00")
        #expect(hero.unit == "AM")
        #expect(hero.tone == .muted)
        #expect(hero.progress == 0)
        #expect(hero.sentence == "Locks are off for now. Start a reset any time.")
        #expect(Self.norm(MenuBarStatusItemModel(hero: hero).accessibilityLabel) == "CaliLock, locks resume tomorrow at 9:00 AM")

        // Early morning resumes today.
        f.clock.now = at(7, 0, day: 6)
        await f.coordinator.evaluateSchedulerTick()
        #expect(Self.hero(f).label == "Locks resume at")
    }

    @Test func heroOutsideHoursNamesWeekday() async throws {
        // Friday 21:30 with weekend locks off: locks resume Monday, not tomorrow.
        var profile = Self.stageProfile(.ignition)
        profile.activeHours.enableWeekendLocks = false
        let f = try CoordinatorFixture.make(profile: profile, now: at(21, 30, day: 9))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == at(9, 0, day: 12))

        let hero = Self.hero(f)
        #expect(hero.label == "Locks resume Monday at")
        #expect(hero.value == "9:00")
        #expect(hero.unit == "AM")
    }

    @Test func heroHeldForCall() async throws {
        let f = try CoordinatorFixture.make(lastSessionEndedAt: at(10, 30).addingTimeInterval(-125 * 60))
        defer { f.cleanup() }
        f.callDetector.status = ActiveCallStatus(
            isMicrophoneActive: true,
            isInCalendarMeeting: true,
            activeMeetingTitle: "Design review"
        )
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .deferred)
        #expect(f.coordinator.isLocked == false)

        // The engine rolls an overdue trigger to now + 2 min for as long as the call lasts: no number to show.
        let hero = Self.hero(f)
        #expect(hero.mode == .heldForCall)
        #expect(hero.label == "Your reset is waiting")
        #expect(hero.value == "On a call")
        #expect(hero.unit == "")
        #expect(hero.tone == .held)
        #expect(hero.progress == 1)
        #expect(hero.sentence == "Your heads-up starts two minutes after \u{201C}Design review\u{201D} ends.")
        let item = MenuBarStatusItemModel(hero: hero)
        #expect(item.title == "Call")
        #expect(item.accessibilityLabel == "CaliLock, reset waiting, on a call")
        f.clock.now = at(11, 0)
        await f.coordinator.evaluateSchedulerTick()
        #expect(Self.hero(f) == hero)

        // A busy calendar event without a live call reads as a meeting.
        f.callDetector.status = ActiveCallStatus(isInCalendarMeeting: true, activeMeetingTitle: "Standup")
        f.clock.now = at(11, 1)
        await f.coordinator.evaluateSchedulerTick()
        let meeting = Self.hero(f)
        #expect(meeting.mode == .heldForCall)
        #expect(meeting.label == "Your reset is waiting")
        #expect(meeting.value == "Meeting")
        #expect(meeting.sentence == "Your heads-up starts two minutes after \u{201C}Standup\u{201D} ends.")
        #expect(MenuBarStatusItemModel(hero: meeting).title == "Meeting")
        #expect(MenuBarStatusItemModel(hero: meeting).accessibilityLabel == "CaliLock, reset waiting, in a meeting")

        // The quoted title and "ends." keep to the 288 pt column's second line; a longer title falls back.
        f.callDetector.status = ActiveCallStatus(isInCalendarMeeting: true, activeMeetingTitle: "Customer call \u{2013} Acme renewal")
        await f.coordinator.evaluateSchedulerTick()
        #expect(Self.hero(f).sentence == "Your heads-up starts two minutes after \u{201C}Customer call \u{2013} Acme renewal\u{201D} ends.")
        f.callDetector.status = ActiveCallStatus(
            isInCalendarMeeting: true, activeMeetingTitle: "Customer call \u{2013} Acme renewal and pricing review"
        )
        await f.coordinator.evaluateSchedulerTick()
        #expect(Self.hero(f).sentence == "Your heads-up starts two minutes after the meeting ends.")

        // A meeting with a known end: held until it ends plus the two-minute cooldown.
        f.callDetector.status = ActiveCallStatus(isInCalendarMeeting: true, activeMeetingEndDate: at(11, 15))
        await f.coordinator.evaluateSchedulerTick()
        let until = Self.hero(f)
        #expect(until.label == "Held until")
        #expect(until.value == "11:17")
        #expect(until.unit == "AM")
        #expect(Self.norm(MenuBarStatusItemModel(hero: until).accessibilityLabel) == "CaliLock, held until 11:17 AM")
        #expect(MenuBarStatusItemModel(hero: until).title == "Meeting")

        // The call just ended: a real countdown to the end of the cooldown.
        f.callDetector.status = ActiveCallStatus(lastCallEndedAt: at(11, 0, 30))
        await f.coordinator.evaluateSchedulerTick()
        let cooldown = Self.hero(f)
        #expect(cooldown.mode == .heldForCall)
        #expect(cooldown.label == "Call over, back in")
        #expect(cooldown.value == "2")
        #expect(cooldown.unit == "MIN")
        #expect(cooldown.sentence == "Your Ignition anchor is next.")
        #expect(cooldown.tone == .coral)
        #expect(abs(cooldown.progress - 0.25) < 1e-9) // 30 s of the 2-minute cooldown gone
        let cooldownItem = MenuBarStatusItemModel(hero: cooldown)
        #expect(cooldownItem.title == "2m")
        #expect(cooldownItem.tone == .coral)
        #expect(cooldownItem.progress == cooldown.progress)
        #expect(cooldownItem.accessibilityLabel == "CaliLock, call over, back in 2 minutes")
    }

    /// The held sentence names the post-call cooldown, after which the lock gets its own heads-up: hang-up, two
    /// minutes, heads-up, two minutes, lock. Its number is the engine's constant.
    @Test func heroHeldSentenceTimesTheHeadsUp() async throws {
        let hangUp = at(11, 0)
        let f = try CoordinatorFixture.make(now: hangUp)
        defer { f.cleanup() }
        f.callDetector.status = ActiveCallStatus(isMicrophoneActive: true)
        await f.coordinator.evaluateSchedulerTick()
        let held = Self.hero(f)
        #expect(held.mode == .heldForCall)
        let lead = "Your heads-up starts \(SpokenNumbers.minutes(Int(LockPolicyEngine.postCallDeferralSeconds) / 60)) after"
        #expect(held.sentence == "\(lead) you hang up.")
        #expect(lead == "Your heads-up starts two minutes after")

        f.callDetector.status = ActiveCallStatus(lastCallEndedAt: hangUp)
        f.clock.now = hangUp.addingTimeInterval(LockPolicyEngine.postCallDeferralSeconds + 1)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.isLocked == false)
        f.clock.now = hangUp.addingTimeInterval(LockPolicyEngine.postCallDeferralSeconds + LockPolicyEngine.headsUpLeadSeconds + 1)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked)
    }

    @Test func heroCallBeforeTheLockIsDueCountsDown() async throws {
        // Mic on, but the next reset is 40 minutes out: the engine defers it, yet nothing is held yet.
        let f = try CoordinatorFixture.make(lastSessionEndedAt: at(10, 30).addingTimeInterval(-80 * 60))
        defer { f.cleanup() }
        f.callDetector.status = ActiveCallStatus(isMicrophoneActive: true)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.deferralReason == .activeCallOrCamera)

        let hero = Self.hero(f)
        #expect(hero.mode == .countdown)
        #expect(hero.value == "40")
        #expect(hero.unit == "MIN")
    }

    @Test func heroSession() async throws {
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied
        f.coordinator.startSession(kind: .anchor)
        #expect(f.coordinator.isLocked)
        let station = try #require(f.coordinator.currentStation)

        let work = Self.hero(f)
        #expect(work.mode == .session)
        #expect(work.label == "Session live")
        #expect(work.unit == "WORK")
        #expect(work.tone == .volt)
        #expect(work.value == AppSessionCoordinator.formatDuration(f.coordinator.phaseRemainingSeconds))
        #expect(work.sentence == "\(station.exerciseName), station 1 of \(f.coordinator.totalStationsCount).")
        let item = MenuBarStatusItemModel(hero: work)
        #expect(item.tone == .coral)
        #expect(item.progress == 1)
        #expect(item.title == "")

        Self.finishWork(f)
        #expect(f.coordinator.stationPhase == .rest)
        let rest = Self.hero(f)
        #expect(rest.mode == .session)
        #expect(rest.unit == "REST")
        #expect(rest.tone == .ember)
        #expect(rest.progress > 0 && rest.progress <= 1)
    }

    @Test func heroCelebrating() async throws {
        let f = try CoordinatorFixture.make(celebrationDuration: .seconds(3600))
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied
        f.coordinator.startSession(kind: .exerciseSnack)
        Self.finishWork(f)
        try #require(f.coordinator.isCelebrating && f.coordinator.isLocked)

        let hero = Self.hero(f)
        #expect(hero.mode == .session)
        #expect(hero.label == "Session complete")
        #expect(hero.value == "Done")
        #expect(hero.tone == .volt)
        #expect(hero.progress == 1)
        #expect(hero.sentence == "Your screen unlocks in a moment.")
        let item = MenuBarStatusItemModel(hero: hero)
        #expect(item.title == "")
        #expect(item.accessibilityLabel == "CaliLock, session complete")
    }

    // MARK: - Start now

    /// Start now starts what the hero names, with that session's duration.
    @Test func startNowFollowsTheHero() async throws {
        // Anchor next (nothing done today).
        let anchor = try CoordinatorFixture.make(lastSessionEndedAt: at(10, 30).addingTimeInterval(-73 * 60))
        defer { anchor.cleanup() }
        await anchor.coordinator.evaluateSchedulerTick()
        let anchorNow = MenuBarStartNowModel(coordinator: anchor.coordinator)
        #expect(Self.norm(Self.hero(anchor).sentence).hasPrefix("A five-minute Ignition anchor at "))
        #expect(anchorNow.kind == .anchor)
        #expect(anchorNow.durationLabel == "5 MIN")
        #expect(anchorNow.help == "Start your five-minute Ignition anchor now.")
        #expect(anchorNow.alternateKind == .exerciseSnack)
        #expect(anchorNow.alternateTitle == "Snack")
        #expect(anchorNow.alternateDetail == "60 s")
        #expect(anchorNow.alternateHelp == "Start a 60-second Ignition snack.")

        // Snack next (today's anchor is done).
        let snack = try SnapshotScenario.fridayFixture(hour: 15, minute: 10, lastSessionEndedAt: SnapshotScenario.friday(13, 57))
        defer { snack.cleanup() }
        await snack.coordinator.evaluateSchedulerTick()
        let snackNow = MenuBarStartNowModel(coordinator: snack.coordinator)
        #expect(Self.norm(Self.hero(snack).sentence).hasPrefix("A 60-second Ignition snack at "))
        #expect(snackNow.kind == .exerciseSnack)
        #expect(snackNow.durationLabel == "60 S")
        #expect(snackNow.help == "Start your 60-second Ignition snack now.")
        #expect(snackNow.alternateKind == .anchor)
        #expect(snackNow.alternateTitle == "Anchor")
        #expect(snackNow.alternateDetail == "5 min")
        #expect(snackNow.alternateHelp == "Start a five-minute Ignition anchor.")

        // Stage 3 snack.
        let resilience = try SnapshotScenario.fridayFixture(
            hour: 15, minute: 5,
            lastSessionEndedAt: SnapshotScenario.friday(14, 30),
            profile: SnapshotScenario.fridayProfile(stage: .resilience)
        )
        defer { resilience.cleanup() }
        await resilience.coordinator.evaluateSchedulerTick()
        let stage3Now = MenuBarStartNowModel(coordinator: resilience.coordinator)
        #expect(Self.norm(Self.hero(resilience).sentence).hasPrefix("A 90-second Resilience snack at "))
        #expect(stage3Now.kind == .exerciseSnack)
        #expect(stage3Now.durationLabel == "90 S")
    }

    // MARK: - Pause control

    static func decision(
        _ action: LockAction,
        trigger: Date?,
        reason: LockDeferralReason? = nil,
        kind: SessionKind = .anchor
    ) -> LockScheduleDecision {
        LockScheduleDecision(
            action: action, sessionKind: kind, nextTriggerDate: trigger, deferralReason: reason,
            strictness: .soft, freeSnoozesRemainingToday: 2, pendingDebtMinutes: 0, message: "test"
        )
    }

    static func eligibility(
        stage: ProgressionStage = .ignition,
        log: [PauseLogEntry] = [],
        decision: LockScheduleDecision,
        isLocked: Bool = false,
        now: Date
    ) -> PauseEligibility {
        PausePolicy.eligibility(
            for: stageProfile(stage), log: log, decision: decision, isLocked: isLocked, now: now, calendar: utc
        )
    }

    static func usedEntry(at start: Date, endedAt: Date? = nil) -> PauseLogEntry {
        PauseLogEntry(
            startedAt: start, requestedMinutes: 60, scheduledTriggerAtStart: nil,
            endedAt: endedAt, endReason: endedAt == nil ? nil : .resumedEarly
        )
    }

    @Test func pauseControlMapping() throws {
        let noon = at(12, 0)
        // Due within 32 minutes, so every Stage 3 duration (30 min + 2 min heads-up and up) defers it.
        let calm = Self.decision(.none, trigger: at(12, 20))

        func model(_ e: PauseEligibility, pausedUntil: Date? = nil, now: Date = noon) -> PauseControlModel {
            PauseControlModel(eligibility: e, pausedUntil: pausedUntil, now: now, calendar: utc, locale: Self.enUS)
        }

        // Available, single duration (Stage 1).
        let one = Self.eligibility(decision: calm, now: noon)
        #expect(one.isAvailable && !one.requiresResumeTimeChoice)
        let pauseOne = model(one)
        #expect(pauseOne.title == "Pause 1h")
        #expect(pauseOne.detail == "until 1:00")
        #expect(pauseOne.spokenDetail == nil)
        #expect(pauseOne.action == .pauseDefault)
        #expect(pauseOne.isEnabled && !pauseOne.isActive)
        #expect(pauseOne.help == "Holds locks for an hour. Anything due waits and gets a fresh 2-minute heads-up. One pause a day.")

        // Available with a resume-time choice (Stage 3).
        let choice = Self.eligibility(stage: .resilience, decision: calm, now: noon)
        #expect(choice.isAvailable && choice.requiresResumeTimeChoice)
        let pauseChoice = model(choice)
        #expect(pauseChoice.title == "Pause")
        #expect(pauseChoice.detail == "30 min \u{2013} 2 h")
        #expect(pauseChoice.spokenDetail == "30 minutes to 2 hours")
        #expect(pauseChoice.action == .chooseDuration)
        #expect(pauseChoice.isEnabled)

        // Already paused → Resume.
        let active = Self.usedEntry(at: at(11, 50))
        let paused = Self.eligibility(log: [active], decision: calm, now: noon)
        #expect(paused.unavailableReason == .alreadyPaused)
        let resume = model(paused, pausedUntil: at(12, 50))
        #expect(resume.title == "Resume")
        #expect(resume.detail == "now")
        #expect(resume.action == .resume)
        #expect(resume.isEnabled && resume.isActive)
        #expect(Self.norm(resume.help) == "Paused until 12:50 PM. Resume to turn locks back on.")

        // Every unavailable reason, with and without a stage-3 choice.
        let usedLog = [Self.usedEntry(at: at(9, 30), endedAt: at(9, 45))]
        struct Row { let reason: PauseUnavailableReason; let detail: String; let help: String; let make: (ProgressionStage) -> PauseEligibility }
        let rows: [Row] = [
            Row(reason: .alreadyUsedToday, detail: "used today", help: "Today's pause is used. It's back tomorrow.") {
                Self.eligibility(stage: $0, log: usedLog, decision: calm, now: noon)
            },
            Row(reason: .headsUpActive, detail: "lock soon",
                help: "Pause closes once the 2-minute heads-up starts. The lock screen's snooze rules still apply.") {
                Self.eligibility(stage: $0, decision: Self.decision(.headsUp, trigger: noon.addingTimeInterval(90)), now: noon)
            },
            Row(reason: .locked, detail: "in session", help: "Pause isn't available while a session is running.") {
                Self.eligibility(stage: $0, decision: calm, isLocked: true, now: noon)
            },
            Row(reason: .snoozeActive, detail: "snoozed", help: "This lock already started, so it can't be paused.") {
                Self.eligibility(stage: $0, decision: Self.decision(.deferred, trigger: at(12, 10), reason: .snoozed), now: noon)
            },
            Row(reason: .outsideActiveHours, detail: "off hours", help: "Locks are already off outside your active hours.") {
                Self.eligibility(
                    stage: $0,
                    decision: Self.decision(.deferred, trigger: at(9, 0, day: 6), reason: .outsideActiveHours),
                    now: at(22, 0)
                )
            },
            Row(reason: .tooLateToday, detail: "too late",
                help: "A pause now would push your next reset past the end of today's active hours.") {
                Self.eligibility(stage: $0, decision: Self.decision(.none, trigger: at(20, 30)), now: at(20, 15))
            }
        ]
        for row in rows {
            for stage in [ProgressionStage.ignition, .resilience] {
                let e = row.make(stage)
                #expect(e.unavailableReason == row.reason, "\(row.reason) at \(stage)")
                let m = model(e)
                #expect(m.detail == row.detail, "\(row.reason) at \(stage)")
                #expect(m.help == row.help, "\(row.reason) at \(stage)")
                #expect(!m.isEnabled && !m.isActive && m.action == .none, "\(row.reason) at \(stage)")
                #expect(m.title == (e.requiresResumeTimeChoice ? "Pause" : "Pause \(MenuBarFormat.shortDuration(minutes: e.defaultDurationMinutes))"))
            }
        }
        // An overdue lock held by a call also reads .headsUpActive in PausePolicy; the tile says so, not "lock soon".
        let held = Self.eligibility(
            decision: Self.decision(.deferred, trigger: noon.addingTimeInterval(120), reason: .activeCallOrCamera), now: noon)
        #expect(held.unavailableReason == .headsUpActive)
        let heldModel = PauseControlModel(
            eligibility: held, pausedUntil: nil, now: noon, calendar: utc, locale: Self.enUS,
            deferralReason: .activeCallOrCamera
        )
        #expect(heldModel.detail == "lock held")
        #expect(heldModel.help == "Your reset is already waiting for your call or meeting to end.")
        #expect(!heldModel.isEnabled && heldModel.action == .none)

        // .tooLateToday leaves no duration, so never a choice; a used day keeps the stage-3 choice title.
        #expect(model(rows[5].make(.resilience)).title == "Pause 1h")
        #expect(model(rows[0].make(.resilience)).title == "Pause")

        // Late Stage 3: only 30 minutes still fits today → named single duration, no chooser.
        let late = Self.eligibility(stage: .resilience, decision: Self.decision(.none, trigger: at(20, 20)), now: at(20, 10))
        #expect(late.allowedDurationsMinutes == [30])
        #expect(late.defaultDurationMinutes == 30)
        #expect(!late.requiresResumeTimeChoice)
        let lateModel = model(late, now: at(20, 10))
        #expect(lateModel.title == "Pause 30m")
        #expect(lateModel.detail == "until 8:40")
        #expect(lateModel.action == .pauseDefault)
        #expect(lateModel.help.hasPrefix("Holds locks for 30 minutes."))
    }

    @Test func pauseDurationOptions() {
        let now = at(10, 30)
        // Due within 32 minutes, so every duration defers it (a pause that ends before the lock defers nothing).
        let all = Self.eligibility(stage: .resilience, decision: Self.decision(.none, trigger: at(10, 50)), now: now)
        #expect(all.allowedDurationsMinutes == [30, 60, 120])
        let options = PauseDurationOption.options(eligibility: all, now: now, calendar: utc, locale: Self.enUS)
        #expect(options.map(\.minutes) == [30, 60, 120])
        #expect(options.map(\.title) == ["30 min", "1 h", "2 h"])
        #expect(options.map(\.until) == ["11:00", "11:30", "12:30"])
        #expect(options.map(\.isDefault) == [false, true, false])

        let lateNow = at(20, 10)
        let late = Self.eligibility(stage: .resilience, decision: Self.decision(.none, trigger: at(20, 20)), now: lateNow)
        let lateOptions = PauseDurationOption.options(eligibility: late, now: lateNow, calendar: utc, locale: Self.enUS)
        #expect(lateOptions.count == 1)
        #expect(lateOptions.first?.minutes == 30)
        #expect(lateOptions.first?.isDefault == true)
        #expect(lateOptions.first?.until == "8:40")

        let british = PauseDurationOption.options(eligibility: late, now: lateNow, calendar: utc, locale: Self.enGB)
        #expect(british.first?.until == "20:40")
    }

    // MARK: - Formatting

    @Test func clockPartsLocale() {
        let afternoon = at(16, 10)
        let us = MenuBarFormat.clockParts(afternoon, calendar: utc, locale: Self.enUS)
        #expect(us.time == "4:10")
        #expect(us.meridiem == "PM")

        let morning = MenuBarFormat.clockParts(at(9, 5), calendar: utc, locale: Self.enUS)
        #expect(morning.time == "9:05")
        #expect(morning.meridiem == "AM")

        let gb = MenuBarFormat.clockParts(afternoon, calendar: utc, locale: Self.enGB)
        #expect(gb.time == "16:10")
        #expect(gb.meridiem == nil)

        // A non-UTC calendar formats in its own zone (16:10 in New York = 21:10 UTC), whatever the machine's zone.
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let ny = MenuBarFormat.clockParts(at(21, 10), calendar: newYork, locale: Self.enUS)
        #expect(ny.time == "4:10")
        #expect(ny.meridiem == "PM")
        #expect(!ny.time.contains("\u{202F}"))
    }

    @Test func formatHelpers() {
        #expect(MenuBarFormat.shortDuration(minutes: 30) == "30m")
        #expect(MenuBarFormat.shortDuration(minutes: 60) == "1h")
        #expect(MenuBarFormat.shortDuration(minutes: 120) == "2h")
        #expect(MenuBarFormat.durationAdjective(seconds: 300, kind: .anchor) == "five-minute")
        #expect(MenuBarFormat.durationAdjective(seconds: 900, kind: .anchor) == "fifteen-minute")
        #expect(MenuBarFormat.durationAdjective(seconds: 300, kind: .morningWarmup) == "five-minute")
        #expect(MenuBarFormat.durationAdjective(seconds: 180, kind: .activeRecovery) == "three-minute")
        #expect(MenuBarFormat.durationAdjective(seconds: 60, kind: .exerciseSnack) == "60-second")
        #expect(MenuBarFormat.durationAdjective(seconds: 90, kind: .exerciseSnack) == "90-second")
    }

    /// The copy always writes "a five-minute …": no stage may get a phrase that needs "an" (eight, 11, 18, 80…).
    @Test func everySessionPhraseTakesTheArticleA() {
        for stage in ProgressionStage.allCases {
            for kind in SessionKind.allCases {
                let phrase = MenuBarCopy.sessionPhrase(kind: kind, stage: stage)
                #expect(!["8", "11-", "18-", "a", "e", "i", "o", "u"].contains { phrase.hasPrefix($0) }, "\(phrase)")
            }
        }
    }

    // MARK: - This week (calendar week)

    /// A session on `day` January 2026 at `hour`:00 UTC (Sun 4, Mon 5 … Sat 10, Sun 11).
    static func entry(
        day: Int,
        hour: Int = 9,
        kind: SessionKind = .anchor,
        completed: Bool = true,
        override: Bool = false
    ) -> SessionLogEntry {
        SessionLogEntry(
            date: at(hour, 0, day: day), kind: kind, stageAtSession: .ignition, exerciseIds: ["pushup_wall_t1"],
            patternsWorked: [.push], durationSeconds: 300, completed: completed,
            usedEmergencyOverride: override, overrideReason: override ? KioskLockController.emergencyHoldEscapeReason : nil
        )
    }

    /// The fixture calendar (UTC, en_US) with Monday as the first weekday.
    nonisolated static let mondayFirst: Calendar = {
        var c = utc
        c.firstWeekday = 2
        return c
    }()

    /// A program start well before every fixture week.
    nonisolated static let longAgo = at(9, 0, day: 1).addingTimeInterval(-30 * 86_400)

    static func days(_ range: ClosedRange<Int>, calendar: Calendar = utc) -> [Date] {
        range.map { calendar.startOfDay(for: at(12, 0, day: $0)) }
    }

    static func week(
        _ history: [SessionLogEntry],
        startedAt: Date = longAgo,
        activeHours: ActiveHoursSchedule = .defaultSchedule,
        now: Date = at(10, 30, day: 8),
        calendar: Calendar = utc
    ) -> WeekStripModel {
        WeekStripModel.make(history: history, startedAt: startedAt, activeHours: activeHours, now: now, calendar: calendar)
    }

    /// Thu 8 Jan at 10:30: Sun 4 anchor, Mon 5 emergency override (not qualifying), Tue 6 Active Recovery, Wed 7
    /// snack only (not qualifying), Thu 8 anchor at 09:00, plus a Fri 9 anchor that is still in the future.
    static var thursdayHistory: [SessionLogEntry] {
        [
            entry(day: 4),
            entry(day: 5, completed: false, override: true),
            entry(day: 6, kind: .activeRecovery),
            entry(day: 7, kind: .exerciseSnack),
            entry(day: 8),
            entry(day: 9)
        ]
    }

    @Test func weekStripCalendarWeekSundayFirst() {
        #expect(utc.firstWeekday == 1)
        let model = Self.week(Self.thursdayHistory)
        #expect(model.days.count == 7)
        #expect(model.days.map(\.date) == Self.days(4...10))
        #expect(model.days.map(\.letter) == ["S", "M", "T", "W", "T", "F", "S"])
        #expect(model.days.map(\.state) == [.done, .missed, .done, .missed, .done, .upcoming, .upcoming])
        #expect(model.days.map(\.isToday) == [false, false, false, false, true, false, false])
        #expect(model.doneCount == 3)
        #expect(model.countedDays == 7)
        #expect(model.summary == "3 of 7")
        #expect(model.accessibilityLabel == "This week: 3 of 7 days done. Today done.")
    }

    @Test func weekStripCalendarWeekMondayFirst() {
        let model = Self.week(Self.thursdayHistory, calendar: Self.mondayFirst)
        #expect(model.days.map(\.date) == Self.days(5...11))
        #expect(model.days.map(\.letter) == ["M", "T", "W", "T", "F", "S", "S"])
        // Sunday 4 belongs to the previous Monday-first week.
        #expect(model.days.map(\.state) == [.missed, .done, .missed, .done, .upcoming, .upcoming, .upcoming])
        #expect(model.days.map(\.isToday) == [false, false, false, true, false, false, false])
        #expect(model.summary == "2 of 7")

        // A Sunday closes a Monday-first week and opens a Sunday-first one.
        let sunday = at(10, 30, day: 11)
        let closing = Self.week([], now: sunday, calendar: Self.mondayFirst)
        #expect(closing.days.map(\.date) == Self.days(5...11))
        #expect(closing.days.map(\.state) == [.missed, .missed, .missed, .missed, .missed, .missed, .today])
        #expect(closing.days.last?.isToday == true)
        let opening = Self.week([], now: sunday)
        #expect(opening.days.map(\.date) == Self.days(11...17))
        #expect(opening.days.map(\.state) == [.today, .upcoming, .upcoming, .upcoming, .upcoming, .upcoming, .upcoming])
        #expect(opening.days.first?.isToday == true)
        #expect(opening.summary == "0 of 7")
    }

    @Test func weekStripProgramStartMidWeek() {
        let tuesday = at(15, 0, day: 6)
        let fresh = Self.week([], startedAt: tuesday)
        #expect(fresh.days.map(\.state) == [.off, .off, .missed, .missed, .today, .upcoming, .upcoming])
        #expect(fresh.summary == "0 of 5")
        #expect(fresh.accessibilityLabel == "This week: 0 of 5 days done. Today not done yet.")

        // A done day before the start still counts.
        let early = Self.week([Self.entry(day: 5)], startedAt: tuesday)
        #expect(early.days.map(\.state) == [.off, .done, .missed, .missed, .today, .upcoming, .upcoming])
        #expect(early.summary == "1 of 6")

        // Starting today: the days before are off.
        let firstDay = Self.week([], startedAt: at(9, 0, day: 8))
        #expect(firstDay.days.map(\.state) == [.off, .off, .off, .off, .today, .upcoming, .upcoming])
        #expect(firstDay.summary == "0 of 3")
    }

    @Test func weekStripWeekendLocksOff() {
        var hours = ActiveHoursSchedule.defaultSchedule
        hours.enableWeekendLocks = false

        // Sun 4 and Sat 10 are the weekend days of the Sunday-first week.
        let off = Self.week([], activeHours: hours)
        #expect(off.days.map(\.state) == [.off, .missed, .missed, .missed, .today, .upcoming, .off])
        #expect(off.summary == "0 of 5")

        // A weekend session still counts as done.
        let sunday = Self.week([Self.entry(day: 4)], activeHours: hours)
        #expect(sunday.days.map(\.state) == [.done, .missed, .missed, .missed, .today, .upcoming, .off])
        #expect(sunday.summary == "1 of 6")

        // Today on an off weekend day: not part of the goal, still flagged as today.
        let saturday = Self.week([Self.entry(day: 5)], activeHours: hours, now: at(10, 0, day: 10))
        #expect(saturday.days.map(\.state) == [.off, .done, .missed, .missed, .missed, .missed, .off])
        #expect(saturday.days.last?.isToday == true)
        #expect(saturday.summary == "1 of 5")
        #expect(saturday.accessibilityLabel == "This week: 1 of 5 days done. Today is off.")
    }

    @Test func weekStripTodayDoneVersusNotDone() {
        // A qualifying session later today (after `now`) is not done yet.
        let later = Self.week([Self.entry(day: 8, hour: 15)])
        #expect(later.days[4].state == .today && later.days[4].isToday)
        #expect(later.doneCount == 0)
        #expect(later.summary == "0 of 7")
        #expect(later.accessibilityLabel == "This week: 0 of 7 days done. Today not done yet.")

        // A snack or an emergency override is not a qualifying completion.
        let notQualifying = Self.week([
            Self.entry(day: 8, kind: .exerciseSnack),
            Self.entry(day: 8, completed: false, override: true)
        ])
        #expect(notQualifying.days[4].state == .today)

        // Done today: `.done`, still the one day flagged as today.
        let done = Self.week([Self.entry(day: 8)])
        #expect(done.days[4].state == .done && done.days[4].isToday)
        #expect(done.days.filter(\.isToday).count == 1)
        #expect(done.summary == "1 of 7")
        #expect(done.accessibilityLabel == "This week: 1 of 7 days done. Today done.")

        let recovery = Self.week([Self.entry(day: 8, kind: .activeRecovery)])
        #expect(recovery.days[4].state == .done)

        let single = WeekStripModel(days: [WeekStripDay(date: at(0, 0, day: 8), letter: "T", state: .today, isToday: true)])
        #expect(single.accessibilityLabel == "This week: 0 of 1 day done. Today not done yet.")
    }

    @Test func weekStripHarnessFridayWeek() {
        // The snapshot harness week: program started Thu 1 Jan 08:00, anchors Mon-Fri, Friday 15:10.
        let history = (5...9).map { Self.entry(day: $0, hour: 10) }
        let friday = at(15, 10, day: 9)
        let start = at(8, 0, day: 1)

        let weekendOn = Self.week(history, startedAt: start, now: friday)
        #expect(weekendOn.days.map(\.state) == [.missed, .done, .done, .done, .done, .done, .upcoming])
        #expect(weekendOn.doneCount == 5)
        #expect(weekendOn.summary == "5 of 7")

        var hours = ActiveHoursSchedule.defaultSchedule
        hours.enableWeekendLocks = false
        let weekendOff = Self.week(history, startedAt: start, activeHours: hours, now: friday)
        #expect(weekendOff.days.map(\.state) == [.off, .done, .done, .done, .done, .done, .off])
        #expect(weekendOff.summary == "5 of 5")

        let mondayFirst = Self.week(history, startedAt: start, now: friday, calendar: Self.mondayFirst)
        #expect(mondayFirst.days.map(\.state) == [.done, .done, .done, .done, .done, .upcoming, .upcoming])
        #expect(mondayFirst.summary == "5 of 7")
        #expect(mondayFirst.accessibilityLabel == "This week: 5 of 7 days done. Today done.")
    }

    // MARK: - Tendon prep

    @Test func tendonPrepModel() {
        let week3 = TendonPrepProgressModel(progressFraction: 16.8 / 42, weeksElapsed: 2, isUnlocked: false)
        let expected = [1.0, 1.0, 0.4, 0, 0, 0]
        #expect(week3.segmentFills.count == 6)
        for (fill, want) in zip(week3.segmentFills, expected) {
            #expect(abs(fill - want) < 1e-9)
        }
        #expect(week3.label == "Week 3 of 6")
        #expect(!week3.isComplete)

        let unlocked = TendonPrepProgressModel(progressFraction: 1, weeksElapsed: 6, isUnlocked: true)
        #expect(unlocked.label == "Complete")
        #expect(unlocked.isComplete)
        #expect(unlocked.segmentFills == [1, 1, 1, 1, 1, 1])

        let first = TendonPrepProgressModel(progressFraction: 0, weeksElapsed: 0, isUnlocked: false)
        #expect(first.label == "Week 1 of 6")
        #expect(first.segmentFills == [0, 0, 0, 0, 0, 0])

        let capped = TendonPrepProgressModel(progressFraction: 0.99, weeksElapsed: 7, isUnlocked: false)
        #expect(capped.label == "Week 6 of 6")
    }

    // MARK: - Status item

    @Test func statusItemModel() async throws {
        for (ago, title) in [(73, ""), (89, ""), (90, "30m"), (96, "24m")] {
            let f = try CoordinatorFixture.make(lastSessionEndedAt: at(10, 30).addingTimeInterval(TimeInterval(-ago * 60)))
            defer { f.cleanup() }
            await f.coordinator.evaluateSchedulerTick()
            let hero = Self.hero(f)
            #expect(hero.mode == .countdown)
            let item = MenuBarStatusItemModel(hero: hero)
            #expect(item.title == title, "\(ago) minutes ago")
            #expect(item.tone == .volt)
            #expect(item.accessibilityLabel == "CaliLock, next reset in \(120 - ago) minutes")
        }

        let headsUp = try CoordinatorFixture.make(
            now: at(10, 29, 24), lastSessionEndedAt: at(10, 30).addingTimeInterval(-(120 * 60 - 84))
        )
        defer { headsUp.cleanup() }
        await headsUp.coordinator.evaluateSchedulerTick() // heads-up seen at its full 2-minute lead
        headsUp.clock.now = at(10, 30)
        await headsUp.coordinator.evaluateSchedulerTick()
        let headsUpItem = MenuBarStatusItemModel(hero: Self.hero(headsUp))
        #expect(headsUpItem.title == "1:24")
        #expect(headsUpItem.tone == .coral)
        #expect(abs(headsUpItem.progress - 0.3) < 1e-9)
        #expect(headsUpItem.accessibilityLabel == "CaliLock, lock in 1 minute 24 seconds")

        let paused = try CoordinatorFixture.make()
        defer { paused.cleanup() }
        #expect(paused.coordinator.pauseScheduling())
        let pausedItem = MenuBarStatusItemModel(hero: Self.hero(paused))
        #expect(pausedItem.title == "Paused")
        #expect(pausedItem.tone == .held)
        #expect(Self.norm(pausedItem.accessibilityLabel) == "CaliLock, paused until 11:30 AM")

        let night = try CoordinatorFixture.make(now: at(22, 0))
        defer { night.cleanup() }
        await night.coordinator.evaluateSchedulerTick()
        let nightItem = MenuBarStatusItemModel(hero: Self.hero(night))
        #expect(nightItem.title == "")
        #expect(nightItem.tone == .muted)
    }

    /// Records whether an Observation-tracked read was invalidated.
    final class ChangeFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var fired: Bool { lock.withLock { value } }
        func fire() { lock.withLock { value = true } }
    }

    @Test func statusItemDuringSessionIgnoresSensorRate() async throws {
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied

        // Idle: the coordinator init maps the hero exactly.
        await f.coordinator.evaluateSchedulerTick()
        #expect(MenuBarStatusItemModel(coordinator: f.coordinator, locale: Self.enUS)
            == MenuBarStatusItemModel(hero: Self.hero(f)))

        f.coordinator.startSession(kind: .anchor)
        try #require(f.coordinator.isLocked && f.coordinator.stationPhase == .work)

        let itemFlag = ChangeFlag()
        let item = withObservationTracking {
            MenuBarStatusItemModel(coordinator: f.coordinator, locale: Self.enUS)
        } onChange: {
            itemFlag.fire()
        }
        #expect(item == .session(isCelebrating: false))
        #expect(item == MenuBarStatusItemModel(hero: Self.hero(f)))
        #expect(item.title == "")
        #expect(item.progress == 1)
        #expect(item.tone == .coral)
        #expect(item.accessibilityLabel == "CaliLock, session live")

        // The hero (popover) does follow the sensor-rate progress; the status item must not.
        let heroFlag = ChangeFlag()
        _ = withObservationTracking {
            Self.hero(f)
        } onChange: {
            heroFlag.fire()
        }

        let before = f.coordinator.latestFusionSnapshot
        var t = f.clock.monotonic
        for _ in 0..<3 {
            t += 1
            f.clock.monotonic = t
            f.coordinator.ingestWatchSample(WatchTelemetrySample(
                timestamp: t, heartRateBPM: 112, restingHeartRateBPM: 62, wristAccelRMS: 0.35, activeKcal: t * 0.1))
        }
        try #require(f.coordinator.isLocked && f.coordinator.stationPhase == .work)
        #expect(f.coordinator.latestFusionSnapshot != before)
        #expect(heroFlag.fired)
        #expect(!itemFlag.fired)
    }

    @Test func statusItemDuringCelebration() async throws {
        let f = try CoordinatorFixture.make(celebrationDuration: .seconds(3600))
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied
        f.coordinator.startSession(kind: .exerciseSnack)
        Self.finishWork(f)
        try #require(f.coordinator.isCelebrating && f.coordinator.isLocked)

        let item = MenuBarStatusItemModel(coordinator: f.coordinator, locale: Self.enUS)
        #expect(item == .session(isCelebrating: true))
        #expect(item == MenuBarStatusItemModel(hero: Self.hero(f)))
        #expect(item.accessibilityLabel == "CaliLock, session complete")
    }

    @Test func statusGlyphDrawsAtSixteenPoints() {
        let glyph = MenuBarStatusGlyph.image(progress: 0.4, tone: .volt)
        #expect(glyph.size == NSSize(width: 16, height: 16))
        #expect(glyph.isTemplate == false)
        // Cached per quantised step and tone.
        #expect(MenuBarStatusGlyph.image(progress: 0.4 + 1.0 / 100, tone: .volt) === glyph)
        #expect(MenuBarStatusGlyph.image(progress: 0.4, tone: .coral) !== glyph)
    }

    // MARK: Preferences

    @Test func tendonGateLineNamesTheGearYouHave() {
        func line(_ bar: Bool, _ bars: Bool) -> String {
            EquipmentPreferencesTab.tendonGateLine(UserEquipmentConfig(hasPullUpBar: bar, hasParallettes: bars), on: "Fri, Feb 13")
        }
        #expect(line(false, false) == "Pull-up bar and parallette moves open on Fri, Feb 13.")
        #expect(line(true, false) == "Negative and strict pull-ups join your circuits on Fri, Feb 13.")
        #expect(line(false, true) == "Parallette dips and L-sit holds join your circuits on Fri, Feb 13.")
        #expect(line(true, true) == "Pull-up bar and parallette moves join your circuits on Fri, Feb 13.")
    }

    @Test func modelTitleFallsBackToTheCatalogLabel() {
        #expect(SensorsAndAudioPreferencesTab.modelTitle(TTSPresetOption(id: "vendor/new-tts", label: "New TTS")) == "New TTS")
        #expect(SensorsAndAudioPreferencesTab.modelTitle(TTSPresetOption(id: "vendor/new-tts", label: "New TTS", detail: "beta"))
            == "New TTS (beta)")
        #expect(SensorsAndAudioPreferencesTab.modelTitle(TTSPresetOption(id: "gemini-3.8-flash-tts", label: "x")) == "Gemini 3.8 Flash")
    }

    @Test func historyRowSaysWhenNoFormWasChecked() {
        func row(_ measured: Bool?) -> String {
            let entry = SessionLogEntry(
                date: at(9, 0), kind: .anchor, stageAtSession: .ignition, exerciseIds: [], patternsWorked: [],
                durationSeconds: 300, averageFormScore: 0, formMeasured: measured
            )
            return SessionHistoryRow(entry: entry, calendar: utc).completedText
        }
        #expect(row(false) == "5 min \u{00B7} no form check")
        #expect(row(true) == "5 min \u{00B7} 0% form")
        #expect(row(nil) == "5 min \u{00B7} 0% form") // older logs count as measured
    }

    @Test func watchStatusTooltipIsTheBareNameOrMessage() {
        #expect(WatchConnectionState.connected(peerName: "Saint's Watch").statusLabel == "Saint's Watch")
        #expect(WatchConnectionState.failed("Bluetooth is off.").statusLabel == "Bluetooth is off.")
    }
}
