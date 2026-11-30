import CaliLockCore
import Foundation
import Testing
@testable import CaliLockiOSKit

@Suite("DeviceActivity schedule builder")
struct DeviceActivityScheduleBuilderTests {
    private let builder = DeviceActivityScheduleBuilder(calendar: Fixture.calendar)

    @Test("Ignition plans a slot every two hours inside active hours, then resumes next morning")
    func ignitionDay() {
        let now = Fixture.date(hour: 10)
        let slots = builder.slots(for: Fixture.profile(), now: now, lastSessionEndedAt: nil, snoozedUntil: nil)
        let hours = slots.map { Fixture.calendar.dateComponents([.day, .hour, .minute], from: $0.start) }
        #expect(hours.map(\.hour) == [11, 13, 15, 17, 19, 9])
        #expect(hours.last?.day == 1)
        #expect(slots.allSatisfy { Fixture.profile().activeHours.isWithinActiveHours($0.start, calendar: Fixture.calendar) })
    }

    @Test("Every interval honours the 15-minute DeviceActivity floor, even for a 5-minute anchor")
    func fifteenMinuteFloor() {
        let slots = builder.slots(for: Fixture.profile(), now: Fixture.date(hour: 10), lastSessionEndedAt: nil, snoozedUntil: nil)
        #expect(!slots.isEmpty)
        #expect(slots.allSatisfy { $0.end.timeIntervalSince($0.start) >= DeviceActivityScheduleBuilder.minimumIntervalSeconds })
        #expect(builder.relockSlot(at: Fixture.date(hour: 12)).end.timeIntervalSince(Fixture.date(hour: 12)) == 15 * 60)
    }

    @Test("Slots never overlap, never start within a minute of now, and stay under the activity cap")
    func noOverlapAndCap() {
        var profile = Fixture.profile(stage: .mastery)
        profile.customSnackIntervalMinutes = 15
        let now = Fixture.date(hour: 9, minute: 59)
        let slots = builder.slots(for: profile, now: now, lastSessionEndedAt: nil, snoozedUntil: nil)
        #expect(slots.count <= DeviceActivityScheduleBuilder.maximumSlots)
        #expect(slots.allSatisfy { $0.start >= now.addingTimeInterval(DeviceActivityScheduleBuilder.minimumLeadSeconds) })
        for (a, b) in zip(slots, slots.dropFirst()) {
            #expect(b.start >= a.end)
        }
    }

    @Test("A snooze pushes the first slot to the snooze end")
    func snoozedFirstSlot() {
        let now = Fixture.date(hour: 11, minute: 5)
        let snoozedUntil = Fixture.date(hour: 11, minute: 20)
        let slots = builder.slots(for: Fixture.profile(), now: now, lastSessionEndedAt: nil, snoozedUntil: snoozedUntil)
        #expect(slots.first?.start == snoozedUntil)
    }

    @Test("Slot names round-trip to their start minute and carry the two-minute warning")
    func names() throws {
        let start = Fixture.date(hour: 15, minute: 40)
        let name = DeviceActivityScheduleBuilder.activityName(for: start, calendar: Fixture.calendar)
        #expect(name == "calilock.slot.202611301540")
        #expect(DeviceActivityScheduleBuilder.slotStart(fromActivityName: name, calendar: Fixture.calendar) == start)
        #expect(DeviceActivityScheduleBuilder.slotStart(fromActivityName: "calilock.slot.nope", calendar: Fixture.calendar) == nil)
        #expect(DeviceActivityScheduleBuilder.slotStart(fromActivityName: "other.202611301540", calendar: Fixture.calendar) == nil)

        let slot = try #require(builder.slots(for: Fixture.profile(), now: Fixture.date(hour: 10), lastSessionEndedAt: nil, snoozedUntil: nil).first)
        #expect(slot.warningComponents.minute == 2)
        let components = slot.startComponents(calendar: Fixture.calendar)
        #expect(components.hour == 11 && components.minute == 0 && components.day == 30)
    }
}
