import CaliLockCore
import Foundation
import Testing
@testable import CaliLockiOSKit

@Suite("Screen models over the Day 9 demo seed")
struct ScreenModelTests {
    private let now = DemoConfiguration.pinnedNow(calendar: Fixture.calendar, reference: Fixture.date(hour: 12))

    @Test("Today: 42 minutes to the 15:40 snack, anchor / snoozed / next rows")
    func today() {
        let seed = DemoConfiguration.seededProfile(now: now, calendar: Fixture.calendar)
        let machine = SessionFlowMachine(profile: seed.profile, catalog: Fixture.catalog, deviceName: "iPhone",
                                         calendar: Fixture.calendar, lastSessionEndedAt: seed.lastSessionEndedAt)
        let model = TodayModel(profile: machine.profile, decision: machine.decision(at: now, isInCall: false),
                               dayNumber: machine.dayNumber(at: now), catalog: Fixture.catalog, now: now, calendar: Fixture.calendar)
        #expect(model.dayNumber == 9)
        #expect(model.minutesUntilNext == 42)
        #expect(model.rows.map(\.status) == [.done(formPercent: 91), .snoozed, .next])
        #expect(model.rows.first?.detail == "5 min · floor")
        #expect(model.marks.filter { $0.style == .future }.count == 2)
        // Core counts the 13:40 debt-only override against the free allowance too (see report).
        #expect(machine.freeSnoozesRemaining(at: now) == 1)
    }

    @Test("Ledger: +4 carried lands on the next anchor, borrows in Ember, the long anchor paid two back")
    func ledger() {
        let seed = DemoConfiguration.seededProfile(now: now, calendar: Fixture.calendar)
        let model = LedgerModel(profile: seed.profile, now: now, calendar: Fixture.calendar)
        #expect(model.debtMinutes == 4)
        #expect(model.nextAnchorDebtMinutes == 4)
        #expect(model.entries.map(\.minutes) == [2, -2, 2])
        #expect(model.week.count == 7)
        #expect(model.week.last?.isToday == true)
    }

    @Test("Ladder: Ignition nil RPE is met; Resilience shows 15-min anchors and 42-day tendon prep")
    func ladder() {
        let seed = DemoConfiguration.seededProfile(now: now, calendar: Fixture.calendar)
        let evaluation = ProgressionEngine().evaluateReadiness(for: seed.profile, asOf: now, calendar: Fixture.calendar)
        let model = LadderModel(evaluation: evaluation, profile: seed.profile, now: now, calendar: Fixture.calendar)
        #expect(model.nextStage == .momentum)
        #expect(model.gates.first?.value == "7 of 8")
        #expect(model.gates.first?.isMet == false)
        // Unlogged RPE does not block Stage 1 promotion.
        let rpeGate = model.gates.first { $0.title == "Average effort" }
        #expect(rpeGate?.isMet == true)

        var resilienceProfile = UserProgressionProfile(
            currentStage: .resilience,
            startedAt: Fixture.calendar.date(byAdding: .day, value: -30, to: now)!,
            activeHours: .defaultSchedule
        )
        resilienceProfile.history = [
            SessionLogEntry(
                date: now.addingTimeInterval(-3_600),
                kind: .anchor,
                stageAtSession: .resilience,
                exerciseIds: ["squat_box_t1"],
                patternsWorked: [.squat],
                durationSeconds: 15 * 60,
                completed: true,
                averageFormScore: 0.9,
                averageFusedScore: 0.9
            )
        ]
        let resEval = ProgressionEngine().evaluateReadiness(for: resilienceProfile, asOf: now, calendar: Fixture.calendar)
        let resModel = LadderModel(evaluation: resEval, profile: resilienceProfile, now: now, calendar: Fixture.calendar)
        #expect(resModel.gates.map(\.title) == ["15-min anchors", "Tendon prep"])
        #expect(resModel.gates[0].value == "1 of \(ProgressionEngine.stage3MinCompletedAnchors)")
        #expect(resModel.gates[1].value == "30 of 42 days")
        #expect(resModel.gates[1].isMet == false)
    }

    @Test("TodayModel keeps 09:00–21:00 wall-clock window on DST transition days and timeString stays 24-hour")
    func dstAnd24HourClock() throws {
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        ny.locale = Locale(identifier: "en_US")
        // 2026-11-01 is US fall-back DST day (25-hour day).
        let dstDay = try #require(ny.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 15, minute: 40)))
        let profile = UserProgressionProfile(startedAt: dstDay, activeHours: .defaultSchedule)
        let machine = SessionFlowMachine(profile: profile, catalog: Fixture.catalog, deviceName: "iPhone", calendar: ny)
        let model = TodayModel(profile: profile, decision: machine.decision(at: dstDay, isInCall: false),
                               dayNumber: 1, catalog: Fixture.catalog, now: dstDay, calendar: ny)
        #expect(ny.component(.hour, from: model.windowStart) == 9)
        #expect(ny.component(.hour, from: model.windowEnd) == 21)
        #expect(timeString(dstDay, calendar: ny) == "15:40")
        #expect(timeString(model.windowEnd, calendar: ny) == "21:00")
    }

    @Test("Launch arguments select demo screens")
    func launchArguments() {
        #expect(DemoConfiguration.parse(arguments: ["app", "-CaliDemoScreen", "Work"], isSimulator: false)
            == DemoConfiguration(isEnabled: true, screen: .work))
        #expect(DemoConfiguration.parse(arguments: ["app"], isSimulator: false).isEnabled == false)
        #expect(DemoConfiguration.parse(arguments: ["app"], isSimulator: true).isEnabled)
    }
}
