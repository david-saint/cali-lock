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

    @Test("Ledger: +4 carried, borrows in Ember, the long anchor paid two back")
    func ledger() {
        let seed = DemoConfiguration.seededProfile(now: now, calendar: Fixture.calendar)
        let model = LedgerModel(profile: seed.profile, now: now, calendar: Fixture.calendar)
        #expect(model.debtMinutes == 4)
        #expect(model.anchorsToClear == 2)
        #expect(model.entries.map(\.minutes) == [2, -2, 2])
        #expect(model.week.count == 7)
        #expect(model.week.last?.isToday == true)
    }

    @Test("Ladder: Ignition gate shows completed days against the target of eight")
    func ladder() {
        let seed = DemoConfiguration.seededProfile(now: now, calendar: Fixture.calendar)
        let evaluation = ProgressionEngine().evaluateReadiness(for: seed.profile, asOf: now, calendar: Fixture.calendar)
        let model = LadderModel(evaluation: evaluation, profile: seed.profile, now: now, calendar: Fixture.calendar)
        #expect(model.nextStage == .momentum)
        #expect(model.gates.first?.value == "7 of 8")
        #expect(model.gates.first?.isMet == false)
    }

    @Test("Launch arguments select demo screens")
    func launchArguments() {
        #expect(DemoConfiguration.parse(arguments: ["app", "-CaliDemoScreen", "Work"], isSimulator: false)
            == DemoConfiguration(isEnabled: true, screen: .work))
        #expect(DemoConfiguration.parse(arguments: ["app"], isSimulator: false).isEnabled == false)
        #expect(DemoConfiguration.parse(arguments: ["app"], isSimulator: true).isEnabled)
    }
}
