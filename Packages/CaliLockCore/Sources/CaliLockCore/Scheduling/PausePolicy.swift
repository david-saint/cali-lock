import Foundation

/// Why a proactive pause ended.
public enum PauseEndReason: String, Codable, Sendable, Equatable, Hashable {
    /// Ran to its scheduled end.
    case expired
    /// The user tapped Resume.
    case resumedEarly
    /// The user started a session manually while paused.
    case sessionStarted
}

/// A proactive "Pause 1h" event. Deliberately NOT a `SessionLogEntry`: it never touches
/// `snoozeCountBeforeCompletion`, the free-snooze allowance, or the rolling snooze rate.
public struct PauseLogEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let startedAt: Date
    public let requestedMinutes: Int
    public let scheduledEnd: Date
    /// The scheduled trigger the user saw when pausing (`LockScheduleDecision.nextTriggerDate`).
    public let scheduledTriggerAtStart: Date?
    public var endedAt: Date?
    public var endReason: PauseEndReason?
    /// First completed session after `startedAt` on the same calendar day.
    public var deferredSessionCompletedAt: Date?

    public init(
        id: UUID = UUID(),
        startedAt: Date,
        requestedMinutes: Int,
        scheduledTriggerAtStart: Date?,
        endedAt: Date? = nil,
        endReason: PauseEndReason? = nil,
        deferredSessionCompletedAt: Date? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.requestedMinutes = requestedMinutes
        self.scheduledEnd = startedAt.addingTimeInterval(TimeInterval(requestedMinutes * 60))
        self.scheduledTriggerAtStart = scheduledTriggerAtStart
        self.endedAt = endedAt
        self.endReason = endReason
        self.deferredSessionCompletedAt = deferredSessionCompletedAt
    }

    /// Tolerant decoding: an end reason this build does not know (from a newer build) becomes `nil`, so the entry
    /// survives and still counts toward "one pause per day". Keys this build no longer stores (`stageAtPause`,
    /// `rulesStage`, `callOrMeetingActive`, `sessionKindAtStart`) are ignored. Encoding stays synthesized.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        requestedMinutes = try c.decode(Int.self, forKey: .requestedMinutes)
        scheduledEnd = try c.decode(Date.self, forKey: .scheduledEnd)
        scheduledTriggerAtStart = try c.decodeIfPresent(Date.self, forKey: .scheduledTriggerAtStart)
        endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
        endReason = (try? c.decodeIfPresent(PauseEndReason.self, forKey: .endReason)) ?? nil
        deferredSessionCompletedAt = try c.decodeIfPresent(Date.self, forKey: .deferredSessionCompletedAt)
    }

    /// When the pause actually ended (or will end).
    public var effectiveEnd: Date { endedAt ?? scheduledEnd }

    public func isActive(at now: Date) -> Bool {
        endedAt == nil && now >= startedAt && now < scheduledEnd
    }

    /// `true` when the trigger shown at pause time fell before the pause's floor, i.e. the pause deferred a lock.
    public var deferredALock: Bool {
        guard let trigger = scheduledTriggerAtStart else { return false }
        return trigger < effectiveEnd.addingTimeInterval(LockPolicyEngine.headsUpLeadSeconds)
    }
}

public enum PauseUnavailableReason: String, Codable, Sendable, Equatable, Hashable {
    case locked
    case headsUpActive
    case alreadyPaused
    case alreadyUsedToday
    case outsideActiveHours
    /// A reactive snooze is running; pausing would stretch it.
    case snoozeActive
    /// No offered duration leaves room for the deferred lock today (the anchor must stay due today).
    case tooLateToday
}

public struct PauseEligibility: Sendable, Equatable {
    public let isAvailable: Bool
    public let unavailableReason: PauseUnavailableReason?
    /// The stage's durations (`[60]` in Stages 1–2 and on re-entry days; `[30, 60, 120]` in Stage 3+) that fit
    /// today (`PausePolicy.durationFitsToday`) and hold the next lock; when none would hold it, just the default
    /// (else the first that fits). May be empty.
    public let allowedDurationsMinutes: [Int]
    /// `60` when allowed, else the longest allowed duration, else `60`.
    public let defaultDurationMinutes: Int
    /// `true` when more than one duration is allowed (Stage 3+ asks for a resume time).
    public let requiresResumeTimeChoice: Bool
    public let pausesUsedToday: Int
}

/// Pure rules for the proactive "Pause 1h" control. All state lives with the caller.
public enum PausePolicy {
    public static let defaultDurationMinutes = 60
    public static let strictStageDurationOptionsMinutes = [30, 60, 120]
    public static let maxPausesPerDay = 1
    /// Pause log entries older than this are pruned on append.
    public static let retentionDays = 60

    /// Graceful Regression re-entry days use Stage 1 pause rules.
    public static func rulesStage(for profile: UserProgressionProfile) -> ProgressionStage {
        profile.regressionDaysRemaining > 0 ? .ignition : profile.currentStage
    }

    public static func allowedDurationsMinutes(for profile: UserProgressionProfile) -> [Int] {
        rulesStage(for: profile) >= .resilience ? strictStageDurationOptionsMinutes : [defaultDurationMinutes]
    }

    public static func pausesUsed(on day: Date, in log: [PauseLogEntry], calendar: Calendar) -> Int {
        log.filter { calendar.isDate($0.startedAt, inSameDayAs: day) }.count
    }

    public static func activePause(in log: [PauseLogEntry], at now: Date) -> PauseLogEntry? {
        log.last { $0.isActive(at: now) }
    }

    public static func eligibility(
        for profile: UserProgressionProfile,
        log: [PauseLogEntry],
        decision: LockScheduleDecision,
        isLocked: Bool,
        now: Date,
        calendar: Calendar
    ) -> PauseEligibility {
        let used = pausesUsed(on: now, in: log, calendar: calendar)
        let fitting = allowedDurationsMinutes(for: profile).filter {
            durationFitsToday(minutes: $0, profile: profile, decision: decision, now: now, calendar: calendar)
        }
        // Only offer pauses that hold the next lock (a 30-minute pause ending before the heads-up defers nothing
        // but uses the day's pause). When none would, offer the single default, as in Stages 1–2.
        let deferring = fitting.filter { minutes in
            decision.nextTriggerDate.map {
                $0 < now.addingTimeInterval(TimeInterval(minutes * 60) + LockPolicyEngine.headsUpLeadSeconds)
            } ?? false
        }
        let allowed = !deferring.isEmpty ? deferring
            : fitting.contains(defaultDurationMinutes) ? [defaultDurationMinutes] : Array(fitting.prefix(1))
        let reason: PauseUnavailableReason?
        if isLocked {
            reason = .locked
        } else if activePause(in: log, at: now) != nil {
            reason = .alreadyPaused
        } else if decision.deferralReason == .outsideActiveHours {
            reason = .outsideActiveHours
        } else if decision.deferralReason == .snoozed {
            reason = .snoozeActive
        } else if decision.action == .headsUp || decision.action == .engageLock
                    || (decision.nextTriggerDate.map { $0 <= now.addingTimeInterval(LockPolicyEngine.headsUpLeadSeconds) } ?? false) {
            // Heads-up running, lock due, or an overdue lock held off only by a call/meeting deferral.
            reason = .headsUpActive
        } else if used >= maxPausesPerDay {
            reason = .alreadyUsedToday
        } else if allowed.isEmpty {
            reason = .tooLateToday
        } else {
            reason = nil
        }
        return PauseEligibility(
            isAvailable: reason == nil,
            unavailableReason: reason,
            allowedDurationsMinutes: allowed,
            defaultDurationMinutes: allowed.contains(defaultDurationMinutes)
                ? defaultDurationMinutes
                : (allowed.max() ?? defaultDurationMinutes),
            requiresResumeTimeChoice: allowed.count > 1,
            pausesUsedToday: used
        )
    }

    /// `true` when a pause of `minutes` leaves room for the lock it would defer: the deferred session
    /// `[pause end + heads-up, + session length]` lies inside active hours and, while today's anchor is
    /// not done, ends on today's calendar day. A pause that defers nothing always fits (`eligibility` then
    /// offers only the default).
    public static func durationFitsToday(
        minutes: Int,
        profile: UserProgressionProfile,
        decision: LockScheduleDecision,
        now: Date,
        calendar: Calendar
    ) -> Bool {
        let floor = now.addingTimeInterval(TimeInterval(minutes * 60) + LockPolicyEngine.headsUpLeadSeconds)
        guard let trigger = decision.nextTriggerDate, trigger < floor else { return true }
        let stage = profile.currentStage
        let seconds = decision.sessionKind == .exerciseSnack
            ? stage.snackDurationSeconds
            : stage.anchorDurationMinutes * 60
        let end = floor.addingTimeInterval(TimeInterval(seconds))
        guard profile.activeHours.isWithinActiveHours(floor, calendar: calendar),
              profile.activeHours.isWithinActiveHours(end, calendar: calendar) else {
            return false
        }
        let anchorDoneToday = profile.history.contains {
            calendar.isDate($0.date, inSameDayAs: now) && $0.date <= now
                && ProgressionEngine.isQualifyingCompletion($0)
        }
        return anchorDoneToday || calendar.isDate(end, inSameDayAs: now)
    }

    /// `notBefore` contribution of the pause log: the latest effective end plus a fresh 2-minute heads-up,
    /// over pauses that started by `now` and whose floor is still ahead, whatever day they started.
    public static func schedulingFloor(for log: [PauseLogEntry], now: Date) -> Date? {
        let lead = LockPolicyEngine.headsUpLeadSeconds
        return log.filter { $0.startedAt <= now && $0.effectiveEnd.addingTimeInterval(lead) > now }
            .map { $0.effectiveEnd.addingTimeInterval(lead) }
            .max()
    }

    public static func pruned(_ log: [PauseLogEntry], now: Date, calendar: Calendar) -> [PauseLogEntry] {
        guard let cutoff = calendar.date(byAdding: .day, value: -retentionDays, to: calendar.startOfDay(for: now)) else {
            return log
        }
        return log.filter { $0.startedAt >= cutoff }
    }
}
