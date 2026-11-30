import CaliLockCore
import Foundation

/// One lock slot handed to `DeviceActivityCenter`: the monitor extension raises the shield when the interval
/// starts, so the lock lands on time even when the app has been force-quit.
public struct PlannedLockSlot: Equatable, Hashable, Sendable {
    /// `DeviceActivityName` raw value, e.g. `calilock.slot.202611301540`.
    public let activityName: String
    public let start: Date
    /// At least ``DeviceActivityScheduleBuilder/minimumIntervalSeconds`` after `start`.
    public let end: Date
    public let kind: SessionKind?
    /// Heads-up lead (`intervalWillStartWarning`).
    public let warningSeconds: Int

    /// Calendar-pinned components for `DeviceActivitySchedule.intervalStart`.
    public func startComponents(calendar: Calendar) -> DateComponents {
        DeviceActivityScheduleBuilder.components(for: start, calendar: calendar)
    }

    /// Calendar-pinned components for `DeviceActivitySchedule.intervalEnd`.
    public func endComponents(calendar: Calendar) -> DateComponents {
        DeviceActivityScheduleBuilder.components(for: end, calendar: calendar)
    }

    /// `DeviceActivitySchedule.warningTime`.
    public var warningComponents: DateComponents {
        DateComponents(minute: warningSeconds / 60, second: warningSeconds % 60)
    }
}

/// Turns `LockPolicyEngine`'s next trigger into a day of `DeviceActivity` slots.
///
/// DeviceActivity refuses intervals shorter than 15 minutes (`MonitoringError.intervalTooShort`) and caps the
/// number of monitored activities, so every slot is stretched to the 15-minute floor and the plan is capped.
/// The interval end does not lift the shield: only a completion token or a snooze does. The slot length is
/// just the window in which the monitor may raise it.
public struct DeviceActivityScheduleBuilder: Sendable {
    public static let minimumIntervalSeconds: TimeInterval = 15 * 60
    /// DeviceActivity throws `.excessiveActivities` past about 20 monitored names; stay under it.
    public static let maximumSlots = 16
    public static let namePrefix = "calilock.slot."
    public static let snoozeRelockName = "calilock.relock"
    /// Slots that would start sooner than this are left to the running app, which engages directly.
    public static let minimumLeadSeconds: TimeInterval = 60

    private let policy: LockPolicyEngine
    private let calendar: Calendar

    public init(policy: LockPolicyEngine = LockPolicyEngine(), calendar: Calendar = .current) {
        self.policy = policy
        self.calendar = calendar
    }

    /// The lock slots for the next `horizonHours`, oldest first.
    public func slots(
        for profile: UserProgressionProfile,
        now: Date,
        lastSessionEndedAt: Date?,
        snoozedUntil: Date?,
        notBefore: Date? = nil,
        horizonHours: Int = 24
    ) -> [PlannedLockSlot] {
        let decision = policy.evaluateSchedule(
            for: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil,
            notBefore: notBefore,
            isInActiveCallOrMeeting: false,
            calendar: calendar
        )
        guard let firstTrigger = decision.nextTriggerDate else { return [] }

        let horizon = now.addingTimeInterval(TimeInterval(max(1, horizonHours)) * 3_600)
        let interval = TimeInterval(max(15, profile.effectiveSnackIntervalMinutes) * 60)
        let sessionSeconds = TimeInterval(profile.currentStage.anchorDurationMinutes * 60)
        let length = max(Self.minimumIntervalSeconds, sessionSeconds)
        let warning = Int(LockPolicyEngine.headsUpLeadSeconds)

        var slots: [PlannedLockSlot] = []
        var cursor: Date? = firstTrigger
        var kind: SessionKind? = decision.sessionKind
        var lastStart: Date?

        while let candidate = cursor, slots.count < Self.maximumSlots, candidate < horizon {
            guard let start = alignedStart(candidate, profile: profile) else { break }
            guard start < horizon else { break }
            // Never overlap the previous slot's window.
            if let lastStart, start < lastStart.addingTimeInterval(length) {
                cursor = lastStart.addingTimeInterval(length)
                continue
            }
            if start >= now.addingTimeInterval(Self.minimumLeadSeconds) {
                slots.append(PlannedLockSlot(
                    activityName: Self.activityName(for: start, calendar: calendar),
                    start: start,
                    end: start.addingTimeInterval(length),
                    kind: kind,
                    warningSeconds: warning
                ))
                lastStart = start
            }
            kind = .exerciseSnack
            cursor = start.addingTimeInterval(interval)
        }
        return slots
    }

    /// A single re-lock slot after a snooze, honouring the 15-minute floor.
    public func relockSlot(at date: Date) -> PlannedLockSlot {
        PlannedLockSlot(
            activityName: Self.snoozeRelockName,
            start: date,
            end: date.addingTimeInterval(Self.minimumIntervalSeconds),
            kind: nil,
            warningSeconds: Int(LockPolicyEngine.headsUpLeadSeconds)
        )
    }

    /// Name for a slot starting at `date`, minute precision in `calendar`'s time zone.
    public static func activityName(for date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let stamp = String(
            format: "%04d%02d%02d%02d%02d",
            c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0
        )
        return namePrefix + stamp
    }

    /// Recovers the start time from a slot name, or `nil` for names this builder did not make.
    public static func slotStart(fromActivityName name: String, calendar: Calendar) -> Date? {
        guard name.hasPrefix(namePrefix) else { return nil }
        let stamp = name.dropFirst(namePrefix.count)
        guard stamp.count == 12, stamp.allSatisfy(\.isNumber) else { return nil }
        func part(_ offset: Int, _ length: Int) -> Int? {
            let start = stamp.index(stamp.startIndex, offsetBy: offset)
            return Int(stamp[start..<stamp.index(start, offsetBy: length)])
        }
        var components = DateComponents()
        components.year = part(0, 4)
        components.month = part(4, 2)
        components.day = part(6, 2)
        components.hour = part(8, 2)
        components.minute = part(10, 2)
        return calendar.date(from: components)
    }

    static func components(for date: Date, calendar: Calendar) -> DateComponents {
        // Round up fractional sub-seconds so DeviceActivity never wakes before a sub-second snoozedUntil.
        let ceiled = Date(timeIntervalSinceReferenceDate: ceil(date.timeIntervalSinceReferenceDate))
        var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: ceiled)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        return components
    }

    /// Moves a trigger outside active hours to the next window start and drops sub-minute noise.
    private func alignedStart(_ date: Date, profile: UserProgressionProfile) -> Date? {
        let start: Date?
        if profile.activeHours.isWithinActiveHours(date, calendar: calendar) {
            start = date
        } else {
            start = profile.activeHours.nextActiveWindowStart(after: date, calendar: calendar)
        }
        guard let start else { return nil }
        let seconds = calendar.component(.second, from: start)
        return seconds == 0 ? start : start.addingTimeInterval(TimeInterval(60 - seconds))
    }
}
