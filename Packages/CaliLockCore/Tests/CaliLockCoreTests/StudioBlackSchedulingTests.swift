import Foundation
import Testing
// Deliberately not `@testable`: every API exercised here is public and used by the app.
import CaliLockCore

@Suite("Scheduling: notBefore floor, stale snooze, outside-hours clamp, circuits, pause policy")
struct StudioBlackSchedulingTests {
    static let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }()

    /// 2026-01-12 is a Monday.
    static func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 1, day: day, hour: h, minute: m, second: s))!
    }

    static let overnight = ActiveHoursSchedule(
        weekdayStartMinute: 18 * 60,
        weekdayEndMinute: 2 * 60,
        weekendStartMinute: 18 * 60,
        weekendEndMinute: 2 * 60
    )

    let policy = LockPolicyEngine(calendar: Self.cal)
    let s1 = UserProgressionProfile(currentStage: .ignition, startedAt: Self.at(9, 0, day: 5))
    let s3 = UserProgressionProfile(currentStage: .resilience, startedAt: Self.at(9, 0, day: 5))

    func ev(
        _ profile: UserProgressionProfile? = nil,
        now: Date,
        last: Date? = nil,
        snooze: Date? = nil,
        floor: Date?,
        inCall: Bool = false
    ) -> LockScheduleDecision {
        policy.evaluateSchedule(
            for: profile ?? s1,
            now: now,
            lastSessionEndedAt: last,
            snoozedUntil: snooze,
            notBefore: floor,
            isInActiveCallOrMeeting: inCall,
            calendar: Self.cal
        )
    }

    static func decision(
        _ action: LockAction = .none,
        kind: SessionKind? = .anchor,
        trigger: Date?,
        reason: LockDeferralReason? = nil
    ) -> LockScheduleDecision {
        LockScheduleDecision(
            action: action,
            sessionKind: kind,
            nextTriggerDate: trigger,
            deferralReason: reason,
            strictness: .soft,
            freeSnoozesRemainingToday: 2,
            pendingDebtMinutes: 0,
            message: ""
        )
    }

    static func anchorEntry(at date: Date, stage: ProgressionStage = .ignition, patterns: [MovementPattern] = [.push, .squat]) -> SessionLogEntry {
        SessionLogEntry(
            date: date,
            kind: .anchor,
            stageAtSession: stage,
            exerciseIds: ["x"],
            patternsWorked: patterns,
            durationSeconds: 300
        )
    }

    static func pause(at start: Date, minutes: Int = 60, trigger: Date? = nil) -> PauseLogEntry {
        PauseLogEntry(
            startedAt: start,
            requestedMinutes: minutes,
            scheduledTriggerAtStart: trigger
        )
    }

    static func roundSizes(_ plan: WorkoutPlan) -> [Int] {
        guard plan.roundCount > 0 else { return [] }
        return (1...plan.roundCount).map { round in plan.stations.filter { $0.roundIndex == round }.count }
    }

    static func profile(
        _ stage: ProgressionStage,
        daysIn: Int,
        floorMat: Bool,
        lastSplit: [MovementPattern]? = nil,
        now: Date
    ) -> UserProgressionProfile {
        var equipment = UserEquipmentConfig.bodyweightOnly
        equipment.hasFloorMat = floorMat
        equipment.quietApartmentOnly = !floorMat
        let history = lastSplit.map { [anchorEntry(at: now.addingTimeInterval(-86_400), stage: stage, patterns: $0)] } ?? []
        return UserProgressionProfile(
            currentStage: stage,
            startedAt: cal.date(byAdding: .day, value: -daysIn, to: now)!,
            equipment: equipment,
            history: history
        )
    }

    // MARK: - notBefore floor

    @Test func nilFloorKeepsTheOriginalSchedule() {
        // Pinned before the floor existed; the 6-argument overload and `notBefore: nil` both keep it.
        typealias Pin = (now: Date, last: Date?, snooze: Date?, call: Bool,
                         action: LockAction, trigger: Date?, reason: LockDeferralReason?, kind: SessionKind?)
        let pins: [Pin] = [
            (Self.at(14, 0), nil, nil, false, .engageLock, Self.at(11, 0), nil, .anchor),
            (Self.at(8, 30), nil, nil, false, .deferred, Self.at(9, 0), .outsideActiveHours, nil),
            (Self.at(10, 58), Self.at(9, 0), nil, false, .headsUp, Self.at(11, 0), nil, .anchor),
            (Self.at(10, 0), Self.at(9, 0), nil, false, .none, Self.at(11, 0), nil, .anchor),
            (Self.at(11, 5), Self.at(9, 0), Self.at(11, 15), false, .deferred, Self.at(11, 15), .snoozed, .anchor),
            (Self.at(11, 20), Self.at(9, 0), Self.at(11, 15), false, .engageLock, Self.at(11, 0), nil, .anchor),
            (Self.at(11, 0), Self.at(9, 0), nil, true, .deferred, Self.at(11, 2), .activeCallOrCamera, .anchor),
        ]
        for p in pins {
            let legacy = policy.evaluateSchedule(
                for: s1, now: p.now, lastSessionEndedAt: p.last, snoozedUntil: p.snooze,
                isInActiveCallOrMeeting: p.call, calendar: Self.cal
            )
            for d in [legacy, ev(now: p.now, last: p.last, snooze: p.snooze, floor: nil, inCall: p.call)] {
                #expect(d.action == p.action, "\(p.now)")
                #expect(d.nextTriggerDate == p.trigger, "\(p.now)")
                #expect(d.deferralReason == p.reason, "\(p.now)")
                #expect(d.sessionKind == p.kind, "\(p.now)")
            }
        }
    }

    @Test func floorDefersOverdueTriggerWithHeadsUp() {
        let floor = Self.at(16, 0)
        let idle = ev(now: Self.at(14, 0), floor: floor)
        #expect(idle.action == .none)
        #expect(idle.nextTriggerDate == floor)
        #expect(idle.sessionKind == .anchor)
        let headsUp = ev(now: Self.at(15, 58), floor: floor)
        #expect(headsUp.action == .headsUp)
        #expect(headsUp.nextTriggerDate == floor)
        #expect(ev(now: Self.at(16, 0), floor: floor).action == .engageLock)
    }

    @Test func laterScheduledTriggerWinsOverFloor() {
        let floor = Self.at(9, 0)
        let idle = ev(now: Self.at(10, 0), floor: floor)
        #expect(idle.action == .none)
        #expect(idle.nextTriggerDate == Self.at(11, 0))
        let d = ev(now: Self.at(10, 58), floor: floor)
        #expect(d.action == .headsUp)
        #expect(d.nextTriggerDate == Self.at(11, 0))
        #expect(ev(now: Self.at(11, 0), floor: floor).action == .engageLock)
    }

    @Test func activeSnoozeRemainsDeferredEvenWhenFloorIsLaterOrEqual() {
        // Active snooze with a later floor still reports `.snoozed` (so PausePolicy blocks pausing on top of it)
        // while honoring the floor as the next trigger.
        let d = ev(now: Self.at(14, 0), snooze: Self.at(14, 10), floor: Self.at(16, 0))
        #expect(d.action == .deferred)
        #expect(d.deferralReason == .snoozed)
        #expect(d.nextTriggerDate == Self.at(16, 0))
        let pauseWhileFlooredSnooze = PausePolicy.eligibility(
            for: s1, log: [], decision: d, isLocked: false, now: Self.at(14, 0), calendar: Self.cal
        )
        #expect(!pauseWhileFlooredSnooze.isAvailable)
        #expect(pauseWhileFlooredSnooze.unavailableReason == .snoozeActive)

        // Floor equal to active snooze (e.g. launch floor capped at persisted active snooze) stays `.snoozed`
        // until expiry, then engages immediately at snooze expiry.
        let equalFloor = ev(now: Self.at(14, 2), snooze: Self.at(14, 15), floor: Self.at(14, 15))
        #expect(equalFloor.action == .deferred)
        #expect(equalFloor.deferralReason == .snoozed)
        #expect(equalFloor.nextTriggerDate == Self.at(14, 15))
        #expect(
            PausePolicy.eligibility(for: s1, log: [], decision: equalFloor, isLocked: false, now: Self.at(14, 2), calendar: Self.cal)
                .unavailableReason == .snoozeActive
        )
        let equalExpired = ev(now: Self.at(14, 15), snooze: Self.at(14, 15), floor: Self.at(14, 15))
        #expect(equalExpired.action == .engageLock)
        #expect(equalExpired.nextTriggerDate == Self.at(14, 15))

        // After the snooze has expired it still cannot pull the trigger below a later floor.
        let expired = ev(now: Self.at(14, 20), snooze: Self.at(14, 10), floor: Self.at(16, 0))
        #expect(expired.action == .none)
        #expect(expired.deferralReason == nil)
        #expect(expired.nextTriggerDate == Self.at(16, 0))

        // A snooze ending after the floor is still a snooze at the snooze's own target.
        let later = ev(now: Self.at(14, 0), snooze: Self.at(16, 30), floor: Self.at(16, 0))
        #expect(later.action == .deferred)
        #expect(later.deferralReason == .snoozed)
        #expect(later.nextTriggerDate == Self.at(16, 30))
    }

    @Test func yesterdaysSnoozeNeverPullsTodaysTrigger() {
        let d = ev(now: Self.at(9, 0, day: 13), last: Self.at(20, 40), snooze: Self.at(21, 5), floor: nil)
        #expect(d.action == .none)
        #expect(d.nextTriggerDate == Self.at(11, 0, day: 13))
        // A snooze that expired earlier today still makes the snoozed lock due.
        let today = ev(now: Self.at(10, 20), last: Self.at(9, 0), snooze: Self.at(10, 15), floor: nil)
        #expect(today.action == .engageLock)
        #expect(today.nextTriggerDate == Self.at(10, 15))
    }

    // MARK: - Outside-hours clamp

    @Test func triggerPastWindowEndNeverHeadsUp() {
        let floored = ev(now: Self.at(20, 59, 30), floor: Self.at(21, 1))
        #expect(floored.action == .none)
        #expect(floored.deferralReason == nil)
        #expect(floored.nextTriggerDate == Self.at(9, 0, day: 13))
        #expect(floored.sessionKind == .anchor)

        // A natural trigger at 21:00:30 (last session 19:00:30 + 120 min) seen at 20:59.
        let natural = ev(now: Self.at(20, 59), last: Self.at(19, 0, 30), floor: nil)
        #expect(natural.action == .none)
        #expect(natural.nextTriggerDate == Self.at(9, 0, day: 13))

        // The window end itself is outside the half-open window.
        let atEnd = ev(now: Self.at(20, 58, 30), last: Self.at(19, 0), floor: nil)
        #expect(atEnd.action == .none)
        #expect(atEnd.nextTriggerDate == Self.at(9, 0, day: 13))

        // A trigger just inside the window still gets its heads-up.
        let inside = ev(now: Self.at(20, 58), last: Self.at(18, 59), floor: nil)
        #expect(inside.action == .headsUp)
        #expect(inside.nextTriggerDate == Self.at(20, 59))
    }

    @Test func activeWindowEndCoversDayAndOvernightWindows() {
        #expect(ActiveHoursSchedule.defaultSchedule.activeWindowEnd(containing: Self.at(20, 59, 30), calendar: Self.cal) == Self.at(21, 0))
        #expect(ActiveHoursSchedule.defaultSchedule.activeWindowEnd(containing: Self.at(9, 0), calendar: Self.cal) == Self.at(21, 0))
        #expect(ActiveHoursSchedule.defaultSchedule.activeWindowEnd(containing: Self.at(21, 0), calendar: Self.cal) == nil)
        // 18:00-02:00: the evening part ends tomorrow, the after-midnight part today.
        #expect(Self.overnight.activeWindowEnd(containing: Self.at(23, 0), calendar: Self.cal) == Self.at(2, 0, day: 13))
        #expect(Self.overnight.activeWindowEnd(containing: Self.at(1, 0, day: 13), calendar: Self.cal) == Self.at(2, 0, day: 13))
        #expect(Self.overnight.activeWindowEnd(containing: Self.at(12, 0), calendar: Self.cal) == nil)
    }

    @Test func activeWindowEdgesKeepWallClockOnDSTDays() {
        var warsaw = Calendar(identifier: .gregorian)
        warsaw.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        func local(_ month: Int, _ day: Int, _ h: Int, _ m: Int) -> Date {
            warsaw.date(from: DateComponents(year: 2026, month: month, day: day, hour: h, minute: m))!
        }
        let schedule = ActiveHoursSchedule.defaultSchedule
        // Fall-back (2026-10-25, a 25-hour day), spring-forward (2026-03-29, 23 hours) and an ordinary day.
        for (month, day) in [(10, 25), (3, 29), (10, 26)] {
            #expect(schedule.activeWindowEnd(containing: local(month, day, 20, 59), calendar: warsaw) == local(month, day, 21, 0))
            #expect(schedule.nextActiveWindowStart(after: local(month, day, 7, 0), calendar: warsaw) == local(month, day, 9, 0))
        }
        // The overnight evening part ends at 02:00 on the next wall-clock day, across the fall-back night.
        #expect(Self.overnight.activeWindowEnd(containing: local(10, 24, 23, 0), calendar: warsaw) == local(10, 25, 2, 0))
    }

    @Test func overdueTriggerIsNeverClamped() {
        // Last session 08:00 -> trigger 10:00, seen at 10:05.
        let d = ev(now: Self.at(10, 5), last: Self.at(8, 0), floor: nil)
        #expect(d.action == .engageLock)
        #expect(d.nextTriggerDate == Self.at(10, 0))
        // A floor already in the past changes nothing.
        let floored = ev(now: Self.at(10, 5), last: Self.at(8, 0), floor: Self.at(10, 1))
        #expect(floored.action == .engageLock)
        #expect(floored.nextTriggerDate == Self.at(10, 1))
        // In an overnight window an overdue trigger from before midnight still engages after midnight.
        var night = s1
        night.activeHours = Self.overnight
        let overdue = ev(night, now: Self.at(0, 30, day: 13), floor: nil)
        #expect(overdue.action == .engageLock)
    }

    @Test func stageThreeFloorMakesKindAnchor() {
        // Launch 11:00: without a floor the overdue 10:15 trigger is a morning warm-up lock.
        let unfloored = ev(s3, now: Self.at(11, 0), floor: nil)
        #expect(unfloored.action == .engageLock)
        #expect(unfloored.sessionKind == .morningWarmup)
        // Floor = launch + one 75-min interval = 12:15, past the 12:00 morning cutoff.
        let floor = Self.at(12, 15)
        let idle = ev(s3, now: Self.at(11, 0), floor: floor)
        #expect(idle.action == .none)
        #expect(idle.nextTriggerDate == floor)
        #expect(idle.sessionKind == .anchor)
        let headsUp = ev(s3, now: Self.at(12, 13), floor: floor)
        #expect(headsUp.action == .headsUp)
        #expect(headsUp.sessionKind == .anchor)
        let engage = ev(s3, now: Self.at(12, 15), floor: floor)
        #expect(engage.action == .engageLock)
        #expect(engage.sessionKind == .anchor)
    }

    // MARK: - Circuits: moves x rounds

    @Test func bundledStage1DayAIsOneRoundOfFiveMoves() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let plan = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: s1, catalog: catalog, asOf: Self.at(10, 30), calendar: Self.cal)
        // Push, squat and cardio/mobility fill all 5 stations purely from Split A with zero repeats.
        #expect(plan.stations.map(\.exerciseId) == ["pushup_box_t1", "squat_box_t1", "march_shoulder_rolls_t1", "pushup_wall_t1", "squat_hold_t1"])
        #expect(plan.stations.map(\.roundIndex) == [1, 1, 1, 1, 1])
        #expect(plan.moves.map(\.stationIndices) == [[0], [1], [2], [3], [4]])
        #expect(plan.moves.map(\.pattern) == [.push, .squat, .cardioMobility, .push, .squat])
        #expect(plan.moves.map(\.id) == plan.moves.map(\.exerciseId))
        #expect(plan.scheduledPatterns == [.push, .squat, .cardioMobility])
        #expect(plan.roundCount == 1)
        #expect(plan.totalDurationSeconds == 300)
        #expect(plan.stations.allSatisfy { $0.workSeconds == 30 && $0.restSeconds == 30 })

        let empty = WorkoutPlan(
            kind: .anchor, stage: .ignition, stations: [], totalDurationSeconds: 0, debtMinutesIncluded: 0,
            isDeloadAdjusted: false, isRegressionAdjusted: false, scheduledPatterns: [], framingMessage: ""
        )
        #expect(empty.roundCount == 0)
        #expect(empty.moves.isEmpty)
    }

    @Test func syntheticStage1DayAAddsMarchRollsThird() {
        let catalog = SyntheticCatalog.make()
        let plan = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: s1, catalog: catalog, asOf: Self.at(10, 30), calendar: Self.cal)
        #expect(plan.stations.map(\.exerciseId) == ["pushup_wall_t1", "box_squat_t1", "march_rolls_t1", "wall_angels_t1", "hip_hinge_t1"])
        #expect(plan.stations.map(\.roundIndex) == [1, 1, 1, 1, 1])
        #expect(plan.scheduledPatterns == [.push, .squat, .cardioMobility])
        #expect(plan.totalDurationSeconds == 300)
        #expect(ProgressionEngine.minimumCircuitMoves == 3)
    }

    @Test func bundledStage1DayBShape() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let now = Self.at(10, 30)
        let floorProfile = Self.profile(.ignition, daysIn: 3, floorMat: true, lastSplit: [.push, .squat], now: now)
        let floor = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: floorProfile, catalog: catalog, asOf: now, calendar: Self.cal)
        #expect(floor.stations.map(\.exerciseId) == ["prone_snow_angels_t1", "glute_bridge_hold_t1", "dead_bug_t1", "standing_wy_reach_t1", "good_morning_t1"])
        #expect(floor.stations.map(\.roundIndex) == [1, 1, 1, 1, 1])
        #expect(floor.moves.count == 5)
        #expect(floor.roundCount == 1)
        #expect(floor.scheduledPatterns == [.pull, .hinge, .core])

        let standingProfile = Self.profile(.ignition, daysIn: 3, floorMat: false, lastSplit: [.push, .squat], now: now)
        let standing = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: standingProfile, catalog: catalog, asOf: now, calendar: Self.cal)
        #expect(standing.stations.map(\.exerciseId) == ["standing_wy_reach_t1", "good_morning_t1", "standing_overhead_knee_raise_t1", "wall_angels_t1", "hinge_standing_t1"])
        #expect(standing.stations.map(\.roundIndex) == [1, 1, 1, 1, 1])
        #expect(standing.scheduledPatterns == [.pull, .hinge, .core])
        #expect(standing.totalDurationSeconds == 300)
    }

    @Test func bundledShapesAcrossLaterStages() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let now = Self.at(10, 30)
        for floorMat in [true, false] {
            for lastSplit in [[MovementPattern.push, .squat], [.pull, .hinge, .core]] {
                let p = Self.profile(.momentum, daysIn: 18, floorMat: floorMat, lastSplit: lastSplit, now: now)
                let plan = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: p, catalog: catalog, asOf: now, calendar: Self.cal)
                #expect(Self.roundSizes(plan) == [5, 5], "S2 mat \(floorMat) last \(lastSplit)")
                #expect(plan.moves.count == 5)
                #expect(plan.totalDurationSeconds == 600)
            }
            let dayA3 = ProgressionEngine().generateWorkoutPlan(
                kind: .anchor, for: Self.profile(.resilience, daysIn: 36, floorMat: floorMat, now: now),
                catalog: catalog, asOf: now, calendar: Self.cal
            )
            // 15 stations with richer T1–T3 pools: 8 distinct moves across 2 even rounds [8, 7].
            #expect(dayA3.moves.count == 8, "S3 mat \(floorMat)")
            #expect(Self.roundSizes(dayA3) == [8, 7])
            #expect(dayA3.totalDurationSeconds == 900)

            let dayA4 = ProgressionEngine().generateWorkoutPlan(
                kind: .anchor, for: Self.profile(.mastery, daysIn: 50, floorMat: floorMat, now: now),
                catalog: catalog, asOf: now, calendar: Self.cal
            )
            #expect(dayA4.moves.count == 8, "S4 mat \(floorMat)")
            #expect(Self.roundSizes(dayA4) == [8, 7])
            #expect(dayA4.totalDurationSeconds == 900)
        }

        // Deload week (week 5) keeps today's totals: 300/600/900/900 -> 210/420/630/630.
        for (stage, expected) in [(ProgressionStage.ignition, 210), (.momentum, 420), (.resilience, 630), (.mastery, 630)] {
            let p = Self.profile(stage, daysIn: 30, floorMat: true, now: now)
            let plan = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: p, catalog: catalog, asOf: now, calendar: Self.cal)
            #expect(plan.isDeloadAdjusted, "stage \(stage)")
            #expect(plan.totalDurationSeconds == expected, "stage \(stage)")
            let sizes = Self.roundSizes(plan)
            #expect(sizes.count == 1 || sizes.last! * 2 >= sizes.first!, "deload \(stage): \(sizes)")
            #expect(plan.stations.allSatisfy { $0.workSeconds >= stage.workIntervalSeconds / 2 }, "deload \(stage)")
            let ids = plan.stations.map(\.exerciseId)
            for i in ids.indices.dropFirst() { #expect(ids[i] != ids[i - 1], "deload stage \(stage): \(ids)") }
        }
    }

    @Test func roundsStayEvenForEveryDebtDeloadAndSplit() throws {
        // A final round is at least half the first, every station works at least half an interval, and folding
        // never changes the total (Ignition + 2 min debt was 3 + 3 + 1; Momentum week 1 was 3 + 3 + 3 + 1).
        let catalog = try CalisthenicsCatalog.loadBundled()
        let now = Self.at(10, 30)
        for stage in ProgressionStage.allCases {
            for daysIn in Array(0...6) + [18, 30, 36, 50] {
                for debt in [0, 1, 2, 4, 6, 8, 10] {
                    for lastSplit in [nil, [MovementPattern.push, .squat], [.pull, .hinge, .core]] {
                        for mat in [true, false] {
                            var p = Self.profile(stage, daysIn: daysIn, floorMat: mat, lastSplit: lastSplit, now: now)
                            p.exerciseDebtMinutes = debt
                            let plan = ProgressionEngine().generateWorkoutPlan(
                                kind: .anchor, for: p, catalog: catalog, asOf: now, calendar: Self.cal
                            )
                            let label = "\(stage) day \(daysIn) debt \(debt) split \(lastSplit ?? []) mat \(mat)"
                            let sizes = Self.roundSizes(plan)
                            #expect(sizes.count >= 1, "\(label)")
                            guard let first = sizes.first, let last = sizes.last else { continue }
                            #expect(last * 2 >= first, "\(label): \(sizes)")
                            #expect(plan.stations.allSatisfy { $0.workSeconds >= stage.workIntervalSeconds / 2 }, "\(label)")
                            let base = stage.anchorDurationMinutes * 60
                            let expected = (plan.isDeloadAdjusted ? Int((Double(base) * 0.7).rounded()) : base)
                                + plan.debtMinutesIncluded * 60
                            #expect(plan.totalDurationSeconds == expected, "\(label)")
                            #expect(plan.stations.reduce(0) { $0 + $1.totalSeconds } == expected, "\(label)")
                            let ids = plan.stations.map(\.exerciseId)
                            for i in ids.indices.dropFirst() where Set(ids).count > 1 {
                                #expect(ids[i] != ids[i - 1], "\(label): \(ids)")
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func noAdjacentRepeatsAcrossStagesSplitsAndModes() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let now = Self.at(10, 30)
        for (stage, days) in [(ProgressionStage.ignition, 3), (.momentum, 18), (.resilience, 36), (.mastery, 50)] {
            for lastSplit in [[MovementPattern.push, .squat], [.pull, .hinge, .core]] {
                for mat in [true, false] {
                    let profile = Self.profile(stage, daysIn: days, floorMat: mat, lastSplit: lastSplit, now: now)
                    let plan = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: profile, catalog: catalog, asOf: now, calendar: Self.cal)
                    let ids = plan.stations.map(\.exerciseId)
                    #expect(!ids.isEmpty)
                    #expect(plan.moves.count >= min(3, ids.count), "stage \(stage) mat \(mat)")
                    for i in ids.indices.dropFirst() { #expect(ids[i] != ids[i - 1], "stage \(stage) mat \(mat): \(ids)") }
                    #expect(Set(plan.scheduledPatterns.filter(\.isStrengthPattern)).isDisjoint(with: Set(lastSplit)))
                }
            }
        }
    }

    // MARK: - Pause policy

    @Test func pausePolicyRules() {
        let none = Self.decision(trigger: Self.at(15, 0))
        let e = PausePolicy.eligibility(for: s1, log: [], decision: none, isLocked: false, now: Self.at(12, 0), calendar: Self.cal)
        #expect(e.isAvailable)
        #expect(e.unavailableReason == nil)
        #expect(e.allowedDurationsMinutes == [60])
        #expect(e.defaultDurationMinutes == 60)
        #expect(!e.requiresResumeTimeChoice)
        #expect(e.pausesUsedToday == 0)

        let entry = Self.pause(at: Self.at(12, 0), trigger: Self.at(12, 30))
        #expect(entry.scheduledEnd == Self.at(13, 0))
        #expect(entry.effectiveEnd == Self.at(13, 0))
        #expect(entry.isActive(at: Self.at(12, 30)))
        #expect(!entry.isActive(at: Self.at(13, 0)))
        #expect(PausePolicy.activePause(in: [entry], at: Self.at(12, 30)) == entry)
        #expect(PausePolicy.schedulingFloor(for: [entry], now: Self.at(12, 30)) == Self.at(13, 2))
        #expect(PausePolicy.schedulingFloor(for: [entry], now: Self.at(13, 3)) == nil)
        #expect(PausePolicy.schedulingFloor(for: [entry], now: Self.at(9, 30, day: 13)) == nil)
        #expect(PausePolicy.schedulingFloor(for: [entry], now: Self.at(11, 59)) == nil)
        #expect(entry.deferredALock)
        #expect(!Self.pause(at: Self.at(12, 0), trigger: Self.at(15, 0)).deferredALock)
        #expect(!Self.pause(at: Self.at(12, 0), trigger: nil).deferredALock)
        #expect(PausePolicy.eligibility(for: s1, log: [entry], decision: none, isLocked: false, now: Self.at(12, 30), calendar: Self.cal).unavailableReason == .alreadyPaused)

        var done = entry
        done.endedAt = Self.at(12, 20)
        done.endReason = .resumedEarly
        #expect(done.effectiveEnd == Self.at(12, 20))
        #expect(!done.isActive(at: Self.at(12, 21)))
        #expect(PausePolicy.schedulingFloor(for: [done], now: Self.at(12, 21)) == Self.at(12, 22))
        let used = PausePolicy.eligibility(for: s1, log: [done], decision: none, isLocked: false, now: Self.at(12, 30), calendar: Self.cal)
        #expect(used.unavailableReason == .alreadyUsedToday)
        #expect(!used.isAvailable)
        #expect(used.pausesUsedToday == 1)
        #expect(PausePolicy.pausesUsed(on: Self.at(18, 0), in: [done], calendar: Self.cal) == 1)
        #expect(PausePolicy.pausesUsed(on: Self.at(9, 0, day: 13), in: [done], calendar: Self.cal) == 0)

        // Reason order: locked, alreadyPaused, outsideActiveHours, snoozeActive, headsUpActive.
        func reason(_ d: LockScheduleDecision, log: [PauseLogEntry] = [], locked: Bool = false, now: Date = Self.at(12, 0)) -> PauseUnavailableReason? {
            PausePolicy.eligibility(for: s1, log: log, decision: d, isLocked: locked, now: now, calendar: Self.cal).unavailableReason
        }
        #expect(reason(none, log: [entry], locked: true, now: Self.at(12, 30)) == .locked)
        #expect(reason(Self.decision(.deferred, trigger: Self.at(9, 0, day: 13), reason: .outsideActiveHours)) == .outsideActiveHours)
        #expect(reason(Self.decision(.deferred, trigger: Self.at(12, 15), reason: .snoozed)) == .snoozeActive)
        #expect(reason(Self.decision(.headsUp, trigger: Self.at(12, 1, 30))) == .headsUpActive)
        #expect(reason(Self.decision(.engageLock, trigger: Self.at(11, 0))) == .headsUpActive)
        #expect(reason(Self.decision(.deferred, trigger: Self.at(12, 2), reason: .activeCallOrCamera)) == .headsUpActive)
        #expect(reason(Self.decision(trigger: Self.at(12, 2, 1))) == nil)

        // Stage 3 at midday offers a resume-time choice; re-entry days use Stage 1 rules.
        #expect(PausePolicy.allowedDurationsMinutes(for: s3) == [30, 60, 120])
        // The trigger (12:15) falls inside every pause plus its heads-up, so each duration holds it.
        let soon = Self.decision(trigger: Self.at(12, 15))
        let midday = PausePolicy.eligibility(for: s3, log: [], decision: soon, isLocked: false, now: Self.at(12, 0), calendar: Self.cal)
        #expect(midday.isAvailable)
        #expect(midday.allowedDurationsMinutes == [30, 60, 120])
        #expect(midday.defaultDurationMinutes == 60)
        #expect(midday.requiresResumeTimeChoice)
        // Next reset at 15:45 seen at 15:10: a 30-minute pause (floor 15:42) would hold nothing, so it is not offered.
        let later = PausePolicy.eligibility(for: s3, log: [], decision: Self.decision(trigger: Self.at(15, 45)), isLocked: false, now: Self.at(15, 10), calendar: Self.cal)
        #expect(later.allowedDurationsMinutes == [60, 120])
        #expect(later.defaultDurationMinutes == 60)
        #expect(later.requiresResumeTimeChoice)
        // Nothing within two hours: no pause holds a lock, so only the default is offered (no chooser).
        let idle = PausePolicy.eligibility(for: s3, log: [], decision: none, isLocked: false, now: Self.at(12, 0), calendar: Self.cal)
        #expect(idle.allowedDurationsMinutes == [60])
        #expect(!idle.requiresResumeTimeChoice)
        var reentry = s3
        reentry.regressionDaysRemaining = 2
        #expect(PausePolicy.rulesStage(for: reentry) == .ignition)
        #expect(PausePolicy.allowedDurationsMinutes(for: reentry) == [60])
        let reentryEligibility = PausePolicy.eligibility(for: reentry, log: [], decision: none, isLocked: false, now: Self.at(12, 0), calendar: Self.cal)
        #expect(reentryEligibility.allowedDurationsMinutes == [60])
        #expect(!reentryEligibility.requiresResumeTimeChoice)

        // Retention.
        let old = Self.pause(at: Self.at(12, 0, day: 1).addingTimeInterval(-61 * 86_400))
        #expect(PausePolicy.pruned([old, done], now: Self.at(12, 30), calendar: Self.cal) == [done])
        #expect(PausePolicy.defaultDurationMinutes == 60)
        #expect(PausePolicy.maxPausesPerDay == 1)
        #expect(PausePolicy.retentionDays == 60)
    }

    @Test func latePauseNeverPushesDeferredLockOutOfToday() {
        // Stage 1, anchor not done, trigger 20:30 seen at 20:15: 60 min -> floor 21:17, outside hours.
        let late = PausePolicy.eligibility(for: s1, log: [], decision: Self.decision(trigger: Self.at(20, 30)), isLocked: false, now: Self.at(20, 15), calendar: Self.cal)
        #expect(!late.isAvailable)
        #expect(late.unavailableReason == .tooLateToday)
        #expect(late.allowedDurationsMinutes == [])
        #expect(late.defaultDurationMinutes == 60)
        #expect(!late.requiresResumeTimeChoice)
        #expect(!PausePolicy.durationFitsToday(minutes: 60, profile: s1, decision: Self.decision(trigger: Self.at(20, 30)), now: Self.at(20, 15), calendar: Self.cal))

        // The same from the engine's own decision (last session 18:30 -> trigger 20:30).
        let engineDecision = ev(now: Self.at(20, 15), last: Self.at(18, 30), floor: nil)
        #expect(engineDecision.nextTriggerDate == Self.at(20, 30))
        #expect(PausePolicy.eligibility(for: s1, log: [], decision: engineDecision, isLocked: false, now: Self.at(20, 15), calendar: Self.cal).unavailableReason == .tooLateToday)

        // At 19:00 with trigger 19:30: floor 20:02, end 20:07 -> fits.
        let earlier = PausePolicy.eligibility(for: s1, log: [], decision: Self.decision(trigger: Self.at(19, 30)), isLocked: false, now: Self.at(19, 0), calendar: Self.cal)
        #expect(earlier.isAvailable)
        #expect(earlier.allowedDurationsMinutes == [60])
        #expect(earlier.defaultDurationMinutes == 60)

        // Stage 3 (15-min anchor) at 20:10 with trigger 20:20: only 30 min fits (20:42-20:57).
        let s3Late = PausePolicy.eligibility(for: s3, log: [], decision: Self.decision(trigger: Self.at(20, 20)), isLocked: false, now: Self.at(20, 10), calendar: Self.cal)
        #expect(s3Late.isAvailable)
        #expect(s3Late.allowedDurationsMinutes == [30])
        #expect(s3Late.defaultDurationMinutes == 30)
        #expect(!s3Late.requiresResumeTimeChoice)

        // Next trigger tomorrow: nothing is deferred, so only the default is offered.
        let tomorrow = Self.decision(trigger: Self.at(9, 0, day: 13))
        let s1Tomorrow = PausePolicy.eligibility(for: s1, log: [], decision: tomorrow, isLocked: false, now: Self.at(20, 50), calendar: Self.cal)
        #expect(s1Tomorrow.isAvailable)
        #expect(s1Tomorrow.allowedDurationsMinutes == [60])
        let s3Tomorrow = PausePolicy.eligibility(for: s3, log: [], decision: tomorrow, isLocked: false, now: Self.at(20, 50), calendar: Self.cal)
        #expect(s3Tomorrow.allowedDurationsMinutes == [60])
        #expect(!s3Tomorrow.requiresResumeTimeChoice)
        #expect(PausePolicy.durationFitsToday(minutes: 120, profile: s1, decision: Self.decision(trigger: nil), now: Self.at(20, 50), calendar: Self.cal))

        // Overnight window (18:00-02:00): with today's anchor done, a snack deferred past midnight
        // but inside active hours is allowed (floor 00:32, end 00:33).
        var nightOwl = s1
        nightOwl.activeHours = Self.overnight
        let snackDecision = Self.decision(kind: .exerciseSnack, trigger: Self.at(23, 45))
        #expect(!PausePolicy.durationFitsToday(minutes: 60, profile: nightOwl, decision: snackDecision, now: Self.at(23, 30), calendar: Self.cal))
        nightOwl.history = [Self.anchorEntry(at: Self.at(19, 0))]
        #expect(ProgressionEngine.isQualifyingCompletion(nightOwl.history[0]))
        #expect(PausePolicy.durationFitsToday(minutes: 60, profile: nightOwl, decision: snackDecision, now: Self.at(23, 30), calendar: Self.cal))
        let owl = PausePolicy.eligibility(for: nightOwl, log: [], decision: snackDecision, isLocked: false, now: Self.at(23, 30), calendar: Self.cal)
        #expect(owl.isAvailable)
        #expect(owl.allowedDurationsMinutes == [60])
        // Still never past the end of active hours (floor 02:00 is outside the half-open window).
        #expect(!PausePolicy.durationFitsToday(minutes: 60, profile: nightOwl, decision: Self.decision(kind: .exerciseSnack, trigger: Self.at(1, 0, day: 13)), now: Self.at(0, 58, day: 13), calendar: Self.cal))
    }

    @Test func pauseFloorSurvivesMidnight() {
        let entry = Self.pause(at: Self.at(23, 40), trigger: Self.at(23, 50))
        let afterMidnight = Self.at(0, 10, day: 13)
        #expect(PausePolicy.schedulingFloor(for: [entry], now: afterMidnight) == Self.at(0, 42, day: 13))
        #expect(PausePolicy.activePause(in: [entry], at: afterMidnight) == entry)
        #expect(PausePolicy.schedulingFloor(for: [entry], now: Self.at(0, 43, day: 13)) == nil)

        // The engine honours it: an overdue overnight lock waits for the floor and gets its heads-up.
        var night = s1
        night.activeHours = Self.overnight
        let floor = PausePolicy.schedulingFloor(for: [entry], now: afterMidnight)
        let held = ev(night, now: afterMidnight, floor: floor)
        #expect(held.action == .none)
        #expect(held.nextTriggerDate == Self.at(0, 42, day: 13))
        #expect(ev(night, now: Self.at(0, 40, day: 13), floor: floor).action == .headsUp)
    }

    @Test func pauseLogEntryToleratesUnknownAndRetiredKeysAndStillCountsTowardDailyCap() throws {
        let start = Self.at(12, 0)
        var original = Self.pause(at: start, minutes: 60, trigger: Self.at(12, 30))
        original.endedAt = Self.at(12, 20)
        original.endReason = .resumedEarly

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970

        let roundTripped = try decoder.decode(PauseLogEntry.self, from: encoder.encode(original))
        #expect(roundTripped == original)

        // An unknown future endReason decodes to `nil` instead of throwing, and keys older builds wrote (including
        // a future stage) are ignored, so the entry survives and still counts toward the daily pause cap.
        var json = try #require(JSONSerialization.jsonObject(with: encoder.encode(original)) as? [String: Any])
        json["stageAtPause"] = 99
        json["rulesStage"] = 99
        json["callOrMeetingActive"] = true
        json["endReason"] = "futureReason"
        json["sessionKindAtStart"] = "futureKind"
        let decoded = try decoder.decode(PauseLogEntry.self, from: JSONSerialization.data(withJSONObject: json))

        #expect(decoded.id == original.id)
        #expect(decoded.startedAt == start)
        #expect(decoded.scheduledEnd == Self.at(13, 0))
        #expect(decoded.endedAt == Self.at(12, 20))
        #expect(decoded.scheduledTriggerAtStart == Self.at(12, 30))
        #expect(decoded.endReason == nil)

        #expect(PausePolicy.pausesUsed(on: Self.at(14, 0), in: [decoded], calendar: Self.cal) == 1)
        let eligibility = PausePolicy.eligibility(
            for: s1,
            log: [decoded],
            decision: Self.decision(trigger: Self.at(15, 0)),
            isLocked: false,
            now: Self.at(14, 0),
            calendar: Self.cal
        )
        #expect(!eligibility.isAvailable)
        #expect(eligibility.unavailableReason == .alreadyUsedToday)
        #expect(eligibility.pausesUsedToday == 1)
    }

    // MARK: - Coach copy (sentence case, spelled-out minutes)

    @Test func anchorFramingReadsAsTwoSentences() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let now = Self.at(10, 30)
        let plan = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: s1, catalog: catalog, asOf: now, calendar: Self.cal)
        #expect(plan.framingMessage == "Your five-minute Ignition reset is ready. Move the way your body wants today.")

        let stage3 = ProgressionEngine().generateWorkoutPlan(
            kind: .anchor, for: Self.profile(.resilience, daysIn: 36, floorMat: true, now: now),
            catalog: catalog, asOf: now, calendar: Self.cal
        )
        #expect(stage3.framingMessage == "Your fifteen-minute Resilience reset is ready. Move the way your body wants today.")

        // The debt gets its own second sentence, so neither line runs long.
        var withDebt = s1
        withDebt.exerciseDebtMinutes = 3
        let debtPlan = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: withDebt, catalog: catalog, asOf: now, calendar: Self.cal)
        let minutes = Int((Double(debtPlan.totalDurationSeconds) / 60).rounded())
        let words = [6: "six", 7: "seven", 8: "eight", 9: "nine"]
        let word = try #require(words[minutes], "debt plan runs \(minutes) min")
        #expect(debtPlan.framingMessage == "Your \(word)-minute Ignition reset is ready. Three of those minutes are exercise debt.")

        // Above twenty minutes the count stays in digits.
        var longDebt = Self.profile(.resilience, daysIn: 36, floorMat: true, now: now)
        longDebt.exerciseDebtMinutes = 10
        let longPlan = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: longDebt, catalog: catalog, asOf: now, calendar: Self.cal)
        let longMinutes = Int((Double(longPlan.totalDurationSeconds) / 60).rounded())
        #expect(longMinutes > 20)
        #expect(longPlan.framingMessage == "Your \(longMinutes)-minute Resilience reset is ready. Ten of those minutes are exercise debt.")
        var oneMinute = s1
        oneMinute.exerciseDebtMinutes = 1
        let oneMinutePlan = ProgressionEngine().generateWorkoutPlan(kind: .anchor, for: oneMinute, catalog: catalog, asOf: now, calendar: Self.cal)
        #expect(oneMinutePlan.framingMessage.hasSuffix(" One of those minutes is exercise debt."))
        for message in [plan.framingMessage, stage3.framingMessage, debtPlan.framingMessage, longPlan.framingMessage] {
            Self.expectCalmProse(message)
        }
    }

    @Test func regressionAndDeloadFramingReadAsTwoCalmSentences() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let now = Self.at(10, 30)
        let engine = ProgressionEngine()

        var reentry = s1
        reentry.regressionDaysRemaining = 3
        let reentryPlan = engine.generateWorkoutPlan(kind: .anchor, for: reentry, catalog: catalog, asOf: now, calendar: Self.cal)
        #expect(reentryPlan.isRegressionAdjusted)
        let reentryWord = SpokenNumbers.minuteAdjective(Int((Double(reentryPlan.totalDurationSeconds) / 60).rounded()))
        #expect(reentryPlan.framingMessage
            == "Your gentle \(reentryWord) Ignition re-entry is ready. Three re-entry days left.")

        reentry.regressionDaysRemaining = 1
        reentry.exerciseDebtMinutes = 2
        let lastDay = engine.generateWorkoutPlan(kind: .anchor, for: reentry, catalog: catalog, asOf: now, calendar: Self.cal)
        let lastDayWord = SpokenNumbers.minuteAdjective(Int((Double(lastDay.totalDurationSeconds) / 60).rounded()))
        #expect(lastDay.framingMessage == "Your gentle \(lastDayWord) Ignition re-entry is ready. "
            + "One re-entry day left; two minutes are exercise debt.")
        reentry.exerciseDebtMinutes = 1
        #expect(engine.generateWorkoutPlan(kind: .anchor, for: reentry, catalog: catalog, asOf: now, calendar: Self.cal)
            .framingMessage.hasSuffix(" One re-entry day left; one minute is exercise debt."))

        // Training week 5 is a deload week (30% less volume).
        let deload = Self.profile(.momentum, daysIn: 30, floorMat: true, now: now)
        let deloadPlan = engine.generateWorkoutPlan(kind: .anchor, for: deload, catalog: catalog, asOf: now, calendar: Self.cal)
        #expect(deloadPlan.isDeloadAdjusted)
        let deloadWord = SpokenNumbers.minuteAdjective(Int((Double(deloadPlan.totalDurationSeconds) / 60).rounded()))
        #expect(deloadWord == "seven-minute")
        #expect(deloadPlan.framingMessage
            == "Your lighter seven-minute Momentum reset is ready. Deload week: 30% less volume while your joints recover.")

        var deloadDebt = deload
        deloadDebt.exerciseDebtMinutes = 1
        let deloadDebtPlan = engine.generateWorkoutPlan(kind: .anchor, for: deloadDebt, catalog: catalog, asOf: now, calendar: Self.cal)
        #expect(deloadDebtPlan.framingMessage == "Your lighter eight-minute Momentum reset is ready. One of those minutes is exercise debt.")

        for message in [reentryPlan.framingMessage, lastDay.framingMessage, deloadPlan.framingMessage, deloadDebtPlan.framingMessage] {
            Self.expectCalmProse(message)
        }
    }

    @Test func warmUpSnackAndRecoveryFramingReadAsProse() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let now = Self.at(10, 30)
        let engine = ProgressionEngine()
        let stage3 = Self.profile(.resilience, daysIn: 36, floorMat: true, now: now)

        let warmUp = engine.generateWorkoutPlan(kind: .morningWarmup, for: stage3, catalog: catalog, asOf: now, calendar: Self.cal)
        #expect(warmUp.framingMessage == "Your five-minute morning warm-up is ready. "
            + "Loosen your joints and prime your posture before the afternoon anchor.")

        let snack = engine.generateWorkoutPlan(kind: .exerciseSnack, for: s1, catalog: catalog, asOf: now, calendar: Self.cal)
        #expect(snack.framingMessage == "Time for a quick 60-second break from sitting. "
            + "Reset your posture and get the blood moving.")
        // One snack length everywhere: the lead line, the plan and the heads-up / popover / Start now
        // (`snackDurationSeconds`) agree, because the last station has no rest that never runs.
        for (stage, days) in [(ProgressionStage.ignition, 3), (.momentum, 18), (.resilience, 36), (.mastery, 50)] {
            let plan = engine.generateWorkoutPlan(
                kind: .exerciseSnack, for: Self.profile(stage, daysIn: days, floorMat: true, now: now),
                catalog: catalog, asOf: now, calendar: Self.cal
            )
            #expect(plan.stations.last?.restSeconds == 0, "\(stage)")
            #expect(plan.totalDurationSeconds == stage.snackDurationSeconds, "\(stage)")
            #expect(plan.stations.reduce(0) { $0 + $1.workSeconds + $1.restSeconds } == stage.snackDurationSeconds)
            #expect(plan.framingMessage.hasPrefix("Time for a quick \(stage.snackDurationSeconds)-second break"), "\(stage)")
        }

        let recovery = engine.generateWorkoutPlan(kind: .activeRecovery, for: s1, catalog: catalog, asOf: now, calendar: Self.cal)
        let recoveryWord = SpokenNumbers.minuteAdjective(recovery.totalDurationSeconds / 60)
        #expect(recovery.framingMessage == "Your \(recoveryWord) Active Recovery session is ready. "
            + "Gentle, verified mobility keeps the blood flowing while your body recovers.")

        for message in [warmUp.framingMessage, snack.framingMessage, recovery.framingMessage] {
            Self.expectCalmProse(message)
        }
    }

    @Test func lockEngageMessageIsSentenceCase() {
        let decision = ev(now: Self.at(16, 0), floor: Self.at(16, 0))
        #expect(decision.action == .engageLock)
        #expect(decision.message == "Time for your five-minute Ignition anchor. Pick Floor or Standing quiet.")
    }

    @Test func headsUpMinutesReadRightAcrossTheCountdown() {
        // Two minutes from 110 s (a heads-up first seen a tick late), one from 60 s, then "under a minute".
        let rows: [(seconds: TimeInterval, minutes: Int, phrase: String)] = [
            (120, 2, "two minutes"), (110, 2, "two minutes"), (109.5, 1, "one minute"),
            (60, 1, "one minute"), (59.5, 0, "under a minute"), (1, 0, "under a minute")
        ]
        for row in rows {
            #expect(LockPolicyEngine.headsUpMinutes(remainingSeconds: row.seconds) == row.minutes, "\(row.seconds) s")
            let headsUp = ev(now: Self.at(16, 0).addingTimeInterval(-row.seconds), floor: Self.at(16, 0))
            #expect(headsUp.action == .headsUp)
            #expect(headsUp.message == "Heads-up: your five-minute Ignition anchor starts in \(row.phrase).")
        }
    }

    @Test func scheduleMessagesNameSessionsInProse() {
        // Heads-up and idle messages share the same session label.
        let headsUp = ev(now: Self.at(15, 58, 30), floor: Self.at(16, 0))
        #expect(headsUp.action == .headsUp)
        #expect(headsUp.message == "Heads-up: your five-minute Ignition anchor starts in one minute.")
        let idle = ev(now: Self.at(14, 0), floor: Self.at(16, 0))
        #expect(idle.action == .none)
        #expect(idle.message == "Next five-minute Ignition anchor scheduled.")

        // Stage 3's overdue morning trigger is the five-minute warm-up.
        let stage3 = ev(s3, now: Self.at(11, 0), floor: nil)
        #expect(stage3.sessionKind == .morningWarmup)
        #expect(stage3.message == "Time for your five-minute morning warm-up. Pick Floor or Standing quiet.")

        // Once today's anchor is done, the next lock is a snack.
        var anchored = s1
        anchored.history = [Self.anchorEntry(at: Self.at(10, 0))]
        let snack = ev(anchored, now: Self.at(16, 0), last: Self.at(10, 5), floor: Self.at(16, 0))
        #expect(snack.sessionKind == .exerciseSnack)
        #expect(snack.message.contains(" \(ProgressionStage.ignition.snackDurationSeconds)-second exercise snack"))

        for message in [headsUp.message, idle.message, stage3.message, snack.message] {
            #expect(!message.contains("-min "))
            #expect(!message.contains("mobility session"))
        }
    }

    @Test func activeRecoverySwapMessageIsCalm() {
        let (outcome, _) = policy.handleSnoozeOrOverride(
            request: .activeRecoverySwap, reasonTag: nil, for: s1, now: Self.at(10, 30), calendar: Self.cal
        )
        #expect(outcome.swappedToActiveRecovery)
        #expect(outcome.message == "Swapped to a gentle Active Recovery session. No debt added.")
    }

    @Test func snoozeAndOverrideCopyReadsAsShortSentences() {
        var messages: [String] = []
        func run(_ request: SnoozeRequestKind, _ reason: String? = nil, _ profile: UserProgressionProfile) -> UserProgressionProfile {
            let (outcome, updated) = policy.handleSnoozeOrOverride(
                request: request, reasonTag: reason, for: profile, now: Self.at(10, 30), calendar: Self.cal
            )
            messages.append(outcome.message)
            if let denial = outcome.denialReason { messages.append(denial) }
            return updated
        }
        // Stage 1: two free snoozes, then 2-minute debt borrows up to the 10-minute cap, then a denial.
        var p = s1
        for _ in 0..<8 { p = run(.freeOrDebtSnooze, nil, p) }
        #expect(p.exerciseDebtMinutes == 10)
        #expect(messages[0] == "Snoozed for fifteen minutes. One free snooze left today.")
        #expect(messages[1] == "Snoozed for fifteen minutes. No free snoozes left today.")
        #expect(messages[2] == "Snoozed for fifteen minutes. Two more minutes of exercise debt, two minutes in total.")
        #expect(messages.contains("You can’t borrow more. Your debt is at its ten-minute limit."))
        // Stage 3: no free snoozes; overrides need a reason, one a day, and stop at the cap.
        _ = run(.freeOrDebtSnooze, nil, s3)
        _ = run(.debtOnlyOverride, nil, s3)
        let overridden = run(.debtOnlyOverride, "Client call", s3)
        _ = run(.debtOnlyOverride, "Client call", overridden)
        var capped = s3
        capped.exerciseDebtMinutes = 99
        _ = run(.debtOnlyOverride, "Client call", capped)
        _ = run(.activeRecoverySwap, nil, s1)
        _ = run(.emergencyEscape, nil, s1)
        #expect(messages.contains("No free snoozes in Resilience."))
        #expect(messages.contains("Add a short reason to use a debt override."))
        #expect(messages.contains("You’ve used today’s debt override. One a day."))
        #expect(messages.contains { $0.hasPrefix("Override granted for fifteen minutes. Two more minutes of exercise debt") })
        for message in messages {
            #expect(!message.contains("(s)") && !message.contains("—") && !message.contains(";"), "\(message)")
            #expect(message.range(of: #"\d+m "#, options: .regularExpression) == nil, "\(message)")
            #expect(message.hasSuffix("."), "\(message)")
        }
    }

    /// Sentence case and no em-dash joins: the lead line splits cleanly at its first ". ".
    static func expectCalmProse(_ message: String, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(!message.contains(" — "), "\(message)", sourceLocation: sourceLocation)
        #expect(!message.contains("-min "), "\(message)", sourceLocation: sourceLocation)
        #expect(!message.contains("Exercise Debt"), "\(message)", sourceLocation: sourceLocation)
        #expect(!message.contains("Standing Quiet"), "\(message)", sourceLocation: sourceLocation)
        #expect(!message.contains("("), "\(message)", sourceLocation: sourceLocation)
        #expect(message.components(separatedBy: ". ").count == 2, "\(message)", sourceLocation: sourceLocation)
        #expect(message.hasSuffix("."), "\(message)", sourceLocation: sourceLocation)
    }

    // MARK: - Spoken numbers

    @Test func spokenNumbersSpellOutOneToTwenty() {
        #expect(SpokenNumbers.minuteAdjective(1) == "one-minute")
        #expect(SpokenNumbers.minuteAdjective(5) == "five-minute")
        #expect(SpokenNumbers.minuteAdjective(10) == "ten-minute")
        #expect(SpokenNumbers.minuteAdjective(15) == "fifteen-minute")
        #expect(SpokenNumbers.minuteAdjective(20) == "twenty-minute")
        #expect(SpokenNumbers.minuteAdjective(21) == "21-minute")
        #expect(SpokenNumbers.minuteAdjective(25) == "25-minute")
        #expect(SpokenNumbers.minuteAdjective(0) == "0-minute")
        #expect(SpokenNumbers.minuteAdjective(-3) == "-3-minute")

        #expect(SpokenNumbers.word(12) == "twelve")
        #expect(SpokenNumbers.word(0) == "0")
        #expect(SpokenNumbers.word(42) == "42")
        #expect(SpokenNumbers.minutes(1) == "one minute")
        #expect(SpokenNumbers.minutes(3) == "three minutes")
        #expect(SpokenNumbers.minutes(30) == "30 minutes")
        #expect(SpokenNumbers.sentenceStartWord(3) == "Three")
        #expect(SpokenNumbers.sentenceStartWord(25) == "25")

        // Every count from 1 to 20 is a distinct lowercase word.
        let words = (1...20).map(SpokenNumbers.word)
        #expect(Set(words).count == 20)
        #expect(words.allSatisfy { $0 == $0.lowercased() && $0.allSatisfy(\.isLetter) })
    }

    // MARK: - Public helpers

    @Test func isQualifyingCompletionIsPublic() {
        let anchor = Self.anchorEntry(at: Self.at(10, 0))
        #expect(ProgressionEngine.isQualifyingCompletion(anchor))
        let recovery = SessionLogEntry(date: Self.at(10, 0), kind: .activeRecovery, stageAtSession: .ignition, exerciseIds: ["x"], patternsWorked: [.cardioMobility], durationSeconds: 300)
        #expect(ProgressionEngine.isQualifyingCompletion(recovery))
        let snack = SessionLogEntry(date: Self.at(10, 0), kind: .exerciseSnack, stageAtSession: .ignition, exerciseIds: ["x"], patternsWorked: [.cardioMobility], durationSeconds: 60)
        #expect(!ProgressionEngine.isQualifyingCompletion(snack))
        let escape = SessionLogEntry(date: Self.at(10, 0), kind: .anchor, stageAtSession: .ignition, exerciseIds: [], patternsWorked: [], durationSeconds: 0, completed: false, usedEmergencyOverride: true)
        #expect(!ProgressionEngine.isQualifyingCompletion(escape))
        let abandoned = SessionLogEntry(date: Self.at(10, 0), kind: .anchor, stageAtSession: .ignition, exerciseIds: ["x"], patternsWorked: [.push], durationSeconds: 120, completed: false)
        #expect(!ProgressionEngine.isQualifyingCompletion(abandoned))
    }
}

/// Minimal synthetic catalog mirroring the ids used by `ProgressionEngineTests`' fixture.
private enum SyntheticCatalog {
    static func make() -> CalisthenicsCatalog {
        let repPose = VisionPoseSpec(
            cameraView: .side,
            trackingMode: .isotonicRep,
            primaryTriplet: [.shoulder, .elbow, .wrist],
            sideSelection: .higherConfidence,
            upThresholdDeg: 160,
            downThresholdDeg: 90,
            hysteresisDeg: 10,
            minRepDurationSec: 1.2,
            maxRepDurationSec: 8.0,
            formChecks: [],
            minJointConfidence: 0.55
        )
        let cadencePose = VisionPoseSpec(
            cameraView: .front,
            trackingMode: .rhythmicCadence,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .both,
            targetCadenceCyclesPerMin: 60,
            cadenceAmplitudeMinDeg: 25,
            minJointConfidence: 0.50
        )
        let watch = WatchBiometricSpec(
            expectedMET: 3.5,
            poseWeight: 0.70,
            watchWeight: 0.30,
            targetHRDeltaOverRestingBPM: 18,
            wristFlexionArtifactRisk: .low,
            expectedWristAccelBand: .lowCyclic
        )
        let coaching = CoachingGuidance(framingCue: "Stand clearly in frame.", cues: ["Move with smooth, controlled tempo."])

        func spec(_ id: String, _ pattern: MovementPattern, tier: Int, mat: Bool = false, tendonWeeks: Int = 0, recovery: Bool = false, pose: VisionPoseSpec? = nil) -> ExerciseSpec {
            ExerciseSpec(
                id: id,
                name: id,
                pattern: pattern,
                tier: tier,
                equipment: [.none],
                quietApartmentSafe: true,
                requiresFloorMat: mat,
                minWeeksTendonPrep: tendonWeeks,
                isActiveRecovery: recovery,
                visionSpec: pose ?? repPose,
                watchSpec: watch,
                coaching: coaching
            )
        }

        return CalisthenicsCatalog(version: "1.0.0-studio-black-test", exercises: [
            spec("pushup_wall_t1", .push, tier: 1),
            spec("pushup_incline_t2", .push, tier: 2, tendonWeeks: 1),
            spec("wall_angels_t1", .pull, tier: 1, recovery: true),
            spec("box_squat_t1", .squat, tier: 1),
            spec("bodyweight_squat_t2", .squat, tier: 2, tendonWeeks: 1),
            spec("hip_hinge_t1", .hinge, tier: 1, recovery: true),
            spec("dead_bug_t1", .core, tier: 1, mat: true),
            spec("march_rolls_t1", .cardioMobility, tier: 1, recovery: true, pose: cadencePose),
            spec("step_jacks_t2", .cardioMobility, tier: 2, tendonWeeks: 1, pose: cadencePose),
        ])
    }
}
