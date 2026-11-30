import AppKit
import CaliLockCore
import Foundation

// MARK: - Menu bar models (Studio Black popover + status item)
//
// Pure, deterministic view models for `MenuBarView` and `MenuBarStatusLabel`. Every time computation uses the
// coordinator's 1 Hz `currentTime` and its injected `displayCalendar`; every clock string is formatted in
// `calendar.timeZone` with the locale the view passes in. Nothing here reads the system clock,
// the current calendar or the autoupdating locale.

/// Colour role of the hero progress line and the status-item wedge.
public enum MenuBarTone: Sendable, Equatable {
    /// Work / normal countdown.
    case volt
    /// Rest phase of a running session.
    case ember
    /// Heads-up, snooze, lock warnings.
    case coral
    /// Paused or held for a call: bone at 40 %, no glow.
    case held
    /// Outside active hours: bone at 16 %.
    case muted
}

// MARK: - Hero

/// The popover's hero block: label, big condensed value + unit, progress line and the coach sentence.
@MainActor
public struct MenuBarHeroModel: Equatable {
    public enum Mode: String, Sendable {
        case countdown, ready, headsUp, paused, snoozed, heldForCall, outsideHours, session
    }

    /// What the big value shows, so the status item never has to read the copy back.
    public enum Readout: Sendable, Equatable {
        case minutes, seconds, clock, onCall, meeting, off, done
    }

    public let mode: Mode
    public let readout: Readout
    public let label: String
    public let value: String
    public let numericValue: Double
    public let unit: String
    public let progress: Double
    public let tone: MenuBarTone
    public let sentence: String

    /// Precedence: session (incl. the celebration) → paused → heads-up → snoozed →
    /// outside active hours → held for a call → countdown → ready.
    public init(coordinator: AppSessionCoordinator, locale: Locale) {
        let now = coordinator.currentTime
        let calendar = coordinator.displayCalendar
        let profile = coordinator.profile
        let stage = profile.currentStage
        let decision = coordinator.scheduleDecision

        // 1. Session (the celebration keeps isLocked == true).
        if coordinator.isLocked {
            if coordinator.isCelebrating {
                self.init(
                    mode: .session, readout: .done, label: "Session complete", value: "Done", numericValue: 0, unit: "",
                    progress: 1, tone: .volt, sentence: "Your screen unlocks in a moment."
                )
                return
            }
            let remaining = max(0, coordinator.phaseRemainingSeconds)
            let isRest = coordinator.stationPhase == .rest
            let total = coordinator.totalStationsCount
            let sentence: String
            if let station = coordinator.currentStation, total > 0 {
                sentence = "\(station.exerciseName), station \(coordinator.currentStationIndex + 1) of \(total)."
            } else {
                sentence = "Your reset is running."
            }
            self.init(
                mode: .session,
                readout: .seconds,
                label: "Session live",
                value: AppSessionCoordinator.formatDuration(remaining),
                numericValue: Double(remaining),
                unit: isRest ? "REST" : "WORK",
                progress: MenuBarMath.clamp01(coordinator.overallProgressFraction),
                tone: isRest ? .ember : .volt,
                sentence: sentence
            )
            return
        }

        // 2. Paused.
        if let pausedUntil = coordinator.pausedUntil, pausedUntil > now {
            let parts = MenuBarFormat.clockParts(pausedUntil, calendar: calendar, locale: locale)
            self.init(
                mode: .paused,
                readout: .clock,
                label: "Paused until",
                value: parts.time,
                numericValue: MenuBarMath.minuteOfDay(pausedUntil, calendar: calendar),
                unit: parts.meridiem ?? "",
                progress: 1,
                tone: .held,
                sentence: "Then you get a fresh "
                    + "\(SpokenNumbers.minuteAdjective(Int(LockPolicyEngine.headsUpLeadSeconds) / 60)) heads-up."
            )
            return
        }

        let kind = decision.sessionKind ?? .anchor

        switch decision.action {
        // 3. Heads-up.
        case .headsUp:
            let lead = max(1, LockPolicyEngine.headsUpLeadSeconds)
            let remaining: Int
            if let trigger = decision.nextTriggerDate {
                remaining = min(Int(lead), max(0, Int(ceil(trigger.timeIntervalSince(now)))))
            } else {
                remaining = Int(lead)
            }
            self.init(
                mode: .headsUp,
                readout: .seconds,
                label: "Lock in",
                value: AppSessionCoordinator.formatDuration(remaining),
                numericValue: Double(remaining),
                unit: "",
                progress: MenuBarMath.clamp01(1 - Double(remaining) / lead),
                tone: .coral,
                // One line at every stage, so the popover keeps its idle height; "Lock in" already shows when.
                sentence: "Wrap up. Your \(MenuBarCopy.kindName(kind: kind, stage: stage)) is next."
            )
            return

        case .deferred:
            switch decision.deferralReason {
            // 4. Snoozed.
            case .snoozed:
                let back = decision.nextTriggerDate ?? coordinator.snoozedUntil
                let seconds = back.map { max(0, $0.timeIntervalSince(now)) } ?? 0
                let minutes = max(1, Int(ceil(seconds / 60)))
                let window = Double(LockPolicyEngine.snoozeDurationMinutes * 60)
                let name = MenuBarCopy.kindName(kind: kind, stage: stage)
                let sentence = back.map {
                    "Your \(name) comes back at \(MenuBarFormat.clockString($0, calendar: calendar, locale: locale))."
                } ?? "Your \(name) comes back soon."
                self.init(
                    mode: .snoozed,
                    readout: .minutes,
                    label: "Snoozed, back in",
                    value: "\(minutes)",
                    numericValue: Double(minutes),
                    unit: "MIN",
                    progress: MenuBarMath.clamp01(1 - seconds / window),
                    tone: .coral,
                    sentence: sentence
                )
                return

            // 5. Outside active hours. With weekends off, Friday night resumes on Monday: name the day.
            case .outsideActiveHours:
                if let next = decision.nextTriggerDate {
                    let parts = MenuBarFormat.clockParts(next, calendar: calendar, locale: locale)
                    let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: next)).day ?? 0
                    let day = days <= 0 ? "" : days == 1 ? "tomorrow " : "\(MenuBarFormat.weekday(next, calendar: calendar, locale: locale)) "
                    self.init(
                        mode: .outsideHours,
                        readout: .clock,
                        label: "Locks resume \(day)at",
                        value: parts.time,
                        numericValue: MenuBarMath.minuteOfDay(next, calendar: calendar),
                        unit: parts.meridiem ?? "",
                        progress: 0,
                        tone: .muted,
                        sentence: "Locks are off for now. Start a reset any time."
                    )
                } else {
                    self.init(
                        mode: .outsideHours, readout: .off, label: "Locks are off", value: "Off", numericValue: 0, unit: "",
                        progress: 0, tone: .muted, sentence: "No active hours are set. Start a reset any time."
                    )
                }
                return

            // 6. Held for a call, meeting or the post-call cooldown. While the call lasts the engine rolls the trigger
            // to now + the post-call deferral, so that date is no countdown: show only what is known (a meeting's
            // end, the cooldown's end) and what holds it otherwise ("On a call", "Meeting"). A trigger further out than
            // that is simply not due yet and falls through to the normal countdown.
            case .activeCallOrCamera, .calendarMeeting, .cooldownActive, nil:
                if let next = decision.nextTriggerDate,
                   next.timeIntervalSince(now) > LockPolicyEngine.postCallDeferralSeconds + 1 {
                    break
                }
                let status = coordinator.activeCallStatus
                let onCall = status.isMicrophoneActive || status.isCameraInUseByOtherApp
                let isMeeting = decision.deferralReason == .calendarMeeting || (!onCall && status.isInCalendarMeeting)
                let end = status.deferralEndDate(from: now)
                var label = "Your reset is waiting"
                var readout: Readout = isMeeting ? .meeting : .onCall
                var value = isMeeting ? "Meeting" : "On a call", unit = "", numericValue = 0.0
                var progress = 1.0, tone = MenuBarTone.held
                // Hang-up, then the post-call cooldown, then the lock's own heads-up: the heads-up is what comes next.
                let lead = "Your heads-up starts \(SpokenNumbers.minutes(Int(LockPolicyEngine.postCallDeferralSeconds) / 60)) after"
                var sentence = isMeeting ? "\(lead) the meeting ends." : "\(lead) you hang up."
                // Quote the meeting only while the quoted title, kept whole, fits the 288 pt column's second line.
                if let title = status.activeMeetingTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                    let quoted = "\u{201C}\(title)\u{201D} ends."
                    let line = CTLineCreateWithAttributedString(
                        NSAttributedString(string: quoted, attributes: [.font: DirectionCTheme.coachNSFont(13.5)])
                    )
                    if CTLineGetTypographicBounds(line, nil, nil, nil) <= 288 { sentence = "\(lead) \(quoted)" }
                }
                if !onCall, isMeeting, status.activeMeetingEndDate != nil, let end {
                    let parts = MenuBarFormat.clockParts(end, calendar: calendar, locale: locale)
                    label = "Held until"
                    (readout, value, unit) = (.clock, parts.time, parts.meridiem ?? "")
                    numericValue = MenuBarMath.minuteOfDay(end, calendar: calendar)
                } else if !status.isBusyNow, status.lastCallEndedAt != nil, let end {
                    let minutes = max(1, Int(ceil(end.timeIntervalSince(now) / 60)))
                    label = "Call over, back in"
                    (readout, value, unit, numericValue) = (.minutes, "\(minutes)", "MIN", Double(minutes))
                    progress = MenuBarMath.clamp01(1 - end.timeIntervalSince(now) / LockPolicyEngine.postCallDeferralSeconds)
                    tone = .coral
                    sentence = "Your \(MenuBarCopy.kindName(kind: kind, stage: stage)) is next."
                }
                self.init(
                    mode: .heldForCall, readout: readout, label: label, value: value, numericValue: numericValue, unit: unit,
                    progress: progress, tone: tone, sentence: sentence
                )
                return
            }

        case .none, .engageLock:
            break
        }

        // 7. Countdown.
        if let next = decision.nextTriggerDate {
            let seconds = next.timeIntervalSince(now)
            let minutes = max(1, Int(ceil(max(0, seconds) / 60)))
            let interval = TimeInterval(max(1, profile.effectiveSnackIntervalMinutes) * 60)
            let start = coordinator.countdownStartedAt ?? next.addingTimeInterval(-interval)
            let span = next.timeIntervalSince(start)
            let progress = span > 0 ? MenuBarMath.clamp01(now.timeIntervalSince(start) / span) : 1
            let phrase = MenuBarCopy.sessionPhrase(kind: kind, stage: stage)
            let at = MenuBarFormat.clockString(next, calendar: calendar, locale: locale)
            // Every session phrase starts with a consonant sound ("five-minute", "60-second"), so always "A".
            let sentence = "A \(phrase) at \(at)."
            if minutes <= 180 {
                self.init(
                    mode: .countdown, readout: .minutes, label: "Next reset in", value: "\(minutes)", numericValue: Double(minutes),
                    unit: "MIN", progress: progress, tone: .volt, sentence: sentence
                )
            } else {
                let parts = MenuBarFormat.clockParts(next, calendar: calendar, locale: locale)
                self.init(
                    mode: .countdown, readout: .clock, label: "Next reset at", value: parts.time,
                    numericValue: Double(minutes), unit: parts.meridiem ?? "", progress: progress, tone: .volt,
                    sentence: sentence
                )
            }
            return
        }

        // 8. Ready.
        self.init(
            mode: .ready,
            readout: .minutes,
            label: "Ready when you are",
            value: "\(stage.anchorDurationMinutes)",
            numericValue: Double(stage.anchorDurationMinutes),
            unit: "MIN",
            progress: 1,
            tone: .volt,
            sentence: "Start a \(MenuBarCopy.sessionPhrase(kind: .anchor, stage: stage)) whenever you like."
        )
    }

    private init(
        mode: Mode, readout: Readout, label: String, value: String, numericValue: Double, unit: String,
        progress: Double, tone: MenuBarTone, sentence: String
    ) {
        self.mode = mode
        self.readout = readout
        self.label = label
        self.value = value
        self.numericValue = numericValue
        self.unit = unit
        self.progress = progress
        self.tone = tone
        self.sentence = sentence
    }
}

// MARK: - Start now

/// The primary button starts the session the hero names ("A 60-second Ignition snack at 3:57 PM." → "60 S"),
/// or the anchor when nothing is scheduled ("Ready when you are"). The first tile offers the other one, so the row
/// keeps three different choices.
public struct MenuBarStartNowModel: Equatable, Sendable {
    public let kind: SessionKind
    /// "60 S", "90 S", "5 MIN".
    public let durationLabel: String
    public let help: String
    /// The first tile: the anchor when Start now starts the snack, otherwise the snack.
    public let alternateKind: SessionKind
    public let alternateTitle: String
    /// "5 min", "60 s".
    public let alternateDetail: String
    public let alternateHelp: String

    @MainActor
    public init(coordinator: AppSessionCoordinator) {
        let stage = coordinator.profile.currentStage
        let decision = coordinator.scheduleDecision
        kind = decision.nextTriggerDate == nil ? .anchor : decision.sessionKind ?? .anchor
        let seconds = MenuBarCopy.sessionSeconds(kind: kind, stage: stage)
        durationLabel = seconds < 120 ? "\(seconds) S" : "\(seconds / 60) MIN"
        help = "Start your \(MenuBarCopy.sessionPhrase(kind: kind, stage: stage)) now."
        alternateKind = kind == .exerciseSnack ? .anchor : .exerciseSnack
        alternateTitle = alternateKind == .anchor ? "Anchor" : "Snack"
        alternateDetail = alternateKind == .anchor ? "\(stage.anchorDurationMinutes) min" : "\(stage.snackDurationSeconds) s"
        alternateHelp = MenuBarCopy.startHelp(kind: alternateKind, stage: stage)
    }
}

// MARK: - Pause control

/// The popover's Pause tile.
public struct PauseControlModel: Equatable, Sendable {
    public enum Action: Equatable, Sendable { case pauseDefault, chooseDuration, resume, none }

    public let title: String
    public let detail: String
    /// What VoiceOver reads instead of `detail` when that is shorthand ("30 minutes to 2 hours").
    public private(set) var spokenDetail: String?
    public let help: String
    public let isEnabled: Bool
    public let isActive: Bool
    public let action: Action

    /// `deferralReason` tells a real heads-up from a lock that is already due and held by a call or meeting
    /// (PausePolicy reports both as `.headsUpActive`).
    public init(
        eligibility: PauseEligibility, pausedUntil: Date?, now: Date, calendar: Calendar, locale: Locale,
        deferralReason: LockDeferralReason? = nil
    ) {
        let fixedTitle = "Pause \(MenuBarFormat.shortDuration(minutes: eligibility.defaultDurationMinutes))"
        let idleTitle = eligibility.requiresResumeTimeChoice ? "Pause" : fixedTitle

        if eligibility.isAvailable {
            let allowed = eligibility.allowedDurationsMinutes
            if eligibility.requiresResumeTimeChoice, let first = allowed.min(), let last = allowed.max() {
                title = "Pause"
                detail = "\(MenuBarCopy.optionTitle(minutes: first)) \u{2013} \(MenuBarCopy.optionTitle(minutes: last))"
                spokenDetail = "\(MenuBarCopy.spokenDuration(minutes: first)) to \(MenuBarCopy.spokenDuration(minutes: last))"
                help = "Choose when locks come back, \(MenuBarCopy.spokenDuration(minutes: first)) to "
                    + "\(MenuBarCopy.spokenDuration(minutes: last)) from now. Anything due waits and gets a fresh "
                    + "2-minute heads-up. One pause a day."
                action = .chooseDuration
            } else {
                let minutes = eligibility.defaultDurationMinutes
                let until = now.addingTimeInterval(TimeInterval(minutes * 60))
                title = fixedTitle
                detail = "until \(MenuBarFormat.clockParts(until, calendar: calendar, locale: locale).time)"
                help = "Holds locks for \(MenuBarCopy.spokenDuration(minutes: minutes)). Anything due waits and gets a "
                    + "fresh 2-minute heads-up. One pause a day."
                action = .pauseDefault
            }
            isEnabled = true
            isActive = false
            return
        }

        switch eligibility.unavailableReason {
        case .alreadyPaused:
            title = "Resume"
            detail = "now"
            if let pausedUntil {
                help = "Paused until \(MenuBarFormat.clockString(pausedUntil, calendar: calendar, locale: locale)). "
                    + "Resume to turn locks back on."
            } else {
                help = "Paused. Resume to turn locks back on."
            }
            isEnabled = true
            isActive = true
            action = .resume
            return
        case .alreadyUsedToday:
            detail = "used today"
            help = "Today's pause is used. It's back tomorrow."
        case .headsUpActive where [.activeCallOrCamera, .calendarMeeting, .cooldownActive].contains(deferralReason):
            detail = "lock held"
            help = "Your reset is already waiting for your call or meeting to end."
        case .headsUpActive:
            detail = "lock soon"
            help = "Pause closes once the 2-minute heads-up starts. The lock screen's snooze rules still apply."
        case .locked:
            detail = "in session"
            help = "Pause isn't available while a session is running."
        case .snoozeActive:
            detail = "snoozed"
            help = "This lock already started, so it can't be paused."
        case .outsideActiveHours:
            detail = "off hours"
            help = "Locks are already off outside your active hours."
        case .tooLateToday:
            detail = "too late"
            help = "A pause now would push your next reset past the end of today's active hours."
        case nil:
            detail = "unavailable"
            help = "Pause isn't available right now."
        }
        title = idleTitle
        isEnabled = false
        isActive = false
        action = .none
    }
}

/// One choice in the Stage 3+ resume-time chooser.
public struct PauseDurationOption: Equatable, Sendable, Identifiable {
    public let minutes: Int
    public let title: String
    public let until: String
    public let isDefault: Bool
    public var id: Int { minutes }

    public init(minutes: Int, title: String, until: String, isDefault: Bool) {
        self.minutes = minutes
        self.title = title
        self.until = until
        self.isDefault = isDefault
    }

    /// Only the eligibility's (already "fits today"-filtered) durations; the default duration is marked.
    public static func options(eligibility: PauseEligibility, now: Date, calendar: Calendar, locale: Locale) -> [PauseDurationOption] {
        eligibility.allowedDurationsMinutes.map { minutes in
            let until = now.addingTimeInterval(TimeInterval(minutes * 60))
            return PauseDurationOption(
                minutes: minutes,
                title: MenuBarCopy.optionTitle(minutes: minutes),
                until: MenuBarFormat.clockParts(until, calendar: calendar, locale: locale).time,
                isDefault: minutes == eligibility.defaultDurationMinutes
            )
        }
    }
}

// MARK: - This week strip

public struct WeekStripDay: Equatable, Sendable, Identifiable {
    /// How the strip draws the day.
    public enum State: String, Equatable, Sendable {
        /// A qualifying completion was logged that day (today included).
        case done
        /// A counted day before today with no qualifying completion.
        case missed
        /// Today, counted and not done yet.
        case today
        /// A counted day after today.
        case upcoming
        /// Not counted and not done: before the program started, or a weekend day while weekend locks are off.
        case off
    }

    public let date: Date
    public let letter: String
    public let state: State
    /// Kept apart from `state` so "today, already done" (`.done` + `isToday`) is representable.
    public let isToday: Bool
    public var id: Date { date }

    public var isDone: Bool { state == .done }
    /// Part of the week's goal (`done`, `missed`, `today` or `upcoming`).
    public var isCounted: Bool { state != .off }

    public init(date: Date, letter: String, state: State, isToday: Bool) {
        self.date = date
        self.letter = letter
        self.state = state
        self.isToday = isToday
    }
}

/// The calendar week that contains `now`, starting on `calendar.firstWeekday` (Sunday-first for en_US, Monday-first
/// where the locale says so), seven days in order. Done = a qualifying completion (anchor / Active Recovery,
/// completed, no emergency override; `ProgressionEngine.isQualifyingCompletion`) logged on that day no later than
/// `now`. Days before the program started and weekend days while weekend locks are off are `.off` (not counted)
/// unless done. The goal (`countedDays`) is every counted day of the week: done + missed + today + upcoming.
public struct WeekStripModel: Equatable, Sendable {
    public let days: [WeekStripDay]
    public let doneCount: Int
    public let countedDays: Int
    public var summary: String { "\(doneCount) of \(countedDays)" }

    /// One spoken label for the whole strip, e.g. "This week: 3 of 7 days done. Today not done yet."
    public var accessibilityLabel: String {
        let unit = countedDays == 1 ? "day" : "days"
        let week = "This week: \(doneCount) of \(countedDays) \(unit) done."
        guard let today = days.first(where: \.isToday) else { return week }
        switch today.state {
        case .done: return week + " Today done."
        case .today: return week + " Today not done yet."
        case .off: return week + " Today is off."
        case .missed, .upcoming: return week
        }
    }

    public init(days: [WeekStripDay]) {
        self.days = days
        self.doneCount = days.filter(\.isDone).count
        self.countedDays = days.filter(\.isCounted).count
    }

    public static func make(
        history: [SessionLogEntry],
        startedAt: Date,
        activeHours: ActiveHoursSchedule,
        now: Date,
        calendar: Calendar
    ) -> WeekStripModel {
        let today = calendar.startOfDay(for: now)
        let programStart = calendar.startOfDay(for: startedAt)
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let qualifying = history.filter { $0.date <= now && ProgressionEngine.isQualifyingCompletion($0) }

        // Step back from today to the calendar's first weekday (0...6 days).
        let daysIntoWeek = (calendar.component(.weekday, from: today) - calendar.firstWeekday + 7) % 7
        guard let weekStart = calendar.date(byAdding: .day, value: -daysIntoWeek, to: today) else {
            return WeekStripModel(days: [])
        }

        let days: [WeekStripDay] = (0..<7).compactMap { index in
            guard let day = calendar.date(byAdding: .day, value: index, to: weekStart) else { return nil }
            let dayStart = calendar.startOfDay(for: day)
            let isToday = calendar.isDate(dayStart, inSameDayAs: today)
            let isDone = qualifying.contains { calendar.isDate($0.date, inSameDayAs: dayStart) }
            let offWeekend = calendar.isDateInWeekend(dayStart) && !activeHours.enableWeekendLocks
            let isCounted = dayStart >= programStart && !offWeekend

            let state: WeekStripDay.State
            if isDone {
                state = .done
            } else if !isCounted {
                state = .off
            } else if isToday {
                state = .today
            } else if dayStart < today {
                state = .missed
            } else {
                state = .upcoming
            }

            let weekday = calendar.component(.weekday, from: dayStart)
            let letter = symbols.indices.contains(weekday - 1) ? symbols[weekday - 1] : ""
            return WeekStripDay(date: dayStart, letter: letter, state: state, isToday: isToday)
        }
        return WeekStripModel(days: days)
    }
}

// MARK: - Tendon prep

/// Six week segments for the 6-week tendon gate: fills `clamp(f × 6 − i, 0, 1)`; label 1-based.
public struct TendonPrepProgressModel: Equatable, Sendable {
    public let segmentFills: [Double]
    public let label: String
    public let isComplete: Bool

    public init(
        progressFraction: Double,
        weeksElapsed: Int,
        isUnlocked: Bool,
        totalWeeks: Int = ProgressionEngine.minTendonPrepWeeksForTier4
    ) {
        let total = max(1, totalWeeks)
        let fraction = isUnlocked ? 1 : MenuBarMath.clamp01(progressFraction)
        segmentFills = (0..<total).map { MenuBarMath.clamp01(fraction * Double(total) - Double($0)) }
        label = isUnlocked ? "Complete" : "Week \(min(total, max(0, weeksElapsed) + 1)) of \(total)"
        isComplete = isUnlocked
    }
}

// MARK: - Formatting

/// Formats with `Date.FormatStyle` and `Calendar`'s day-period symbols, never a `DateFormatter` instance: the
/// popover and the status item re-format every second.
public enum MenuBarFormat {
    /// Clock time split into the digits and an optional meridiem, formatted in `calendar.timeZone`.
    /// 12-hour locales → ("4:10", "PM"); 24-hour locales → ("16:10", nil). U+202F is normalised to a space.
    public static func clockParts(_ date: Date, calendar: Calendar, locale: Locale) -> (time: String, meridiem: String?) {
        let zoned = localized(calendar, locale)
        let style = Date.FormatStyle(locale: locale, calendar: zoned, timeZone: calendar.timeZone)
        let uses12Hour = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: locale)?.contains("a") ?? false
        guard uses12Hour else {
            return (normalize(date.formatted(style.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))), nil)
        }
        let time = date.formatted(style.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits))
        let hour = zoned.component(.hour, from: date)
        return (normalize(time), normalize(hour < 12 ? zoned.amSymbol : zoned.pmSymbol))
    }

    /// "Monday", in `calendar.timeZone` and `locale`.
    public static func weekday(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(locale: locale, calendar: localized(calendar, locale), timeZone: calendar.timeZone).weekday(.wide))
    }

    private static func localized(_ calendar: Calendar, _ locale: Locale) -> Calendar {
        var zoned = calendar
        zoned.locale = locale
        return zoned
    }

    /// "five-minute" (spelled out) for anchors, warm-ups and Active Recovery; "60-second" for snacks.
    public static func durationAdjective(seconds: Int, kind: SessionKind) -> String {
        let clamped = max(0, seconds)
        if kind == .exerciseSnack || clamped % 60 != 0 || clamped == 0 {
            return "\(clamped)-second"
        }
        return SpokenNumbers.minuteAdjective(clamped / 60)
    }

    /// 30 → "30m", 60 → "1h", 120 → "2h", 90 → "1h 30m".
    public static func shortDuration(minutes: Int) -> String {
        let m = max(0, minutes)
        if m < 60 { return "\(m)m" }
        return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m"
    }

    /// "4:10 PM" (12-hour) or "16:10" (24-hour), in `calendar.timeZone`: the one clock format for every UI string.
    public static func clockString(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        let parts = clockParts(date, calendar: calendar, locale: locale)
        guard let meridiem = parts.meridiem, !meridiem.isEmpty else { return parts.time }
        return "\(parts.time) \(meridiem)"
    }

    private static func normalize(_ string: String) -> String {
        string.replacingOccurrences(of: "\u{202F}", with: " ")
    }
}

// MARK: - Status item

/// The menu bar status item: ring + wedge glyph, a short title and the VoiceOver label.
public struct MenuBarStatusItemModel: Equatable, Sendable {
    public let title: String
    public let progress: Double
    public let tone: MenuBarTone
    public let accessibilityLabel: String

    /// The always-visible label's model. While a session runs (locked, including the celebration) it reads
    /// only `isLocked` and `isCelebrating`, never the hero's progress (`overallProgressFraction`, which follows
    /// `latestFusionSnapshot`) or the phase clock, so the status item does not re-evaluate at sensor or vision
    /// rate; the `.session` tone ignores progress anyway. Otherwise it maps the hero.
    @MainActor
    public init(coordinator: AppSessionCoordinator, locale: Locale) {
        if coordinator.isLocked || coordinator.isCelebrating {
            self = .session(isCelebrating: coordinator.isCelebrating)
            return
        }
        self.init(hero: MenuBarHeroModel(coordinator: coordinator, locale: locale))
    }

    /// The running-session item: no title, a full coral ring.
    public static func session(isCelebrating: Bool) -> MenuBarStatusItemModel {
        MenuBarStatusItemModel(
            title: "",
            progress: 1,
            tone: .coral,
            accessibilityLabel: isCelebrating ? "CaliLock, session complete" : "CaliLock, session live"
        )
    }

    private init(title: String, progress: Double, tone: MenuBarTone, accessibilityLabel: String) {
        self.title = title
        self.progress = progress
        self.tone = tone
        self.accessibilityLabel = accessibilityLabel
    }

    @MainActor
    public init(hero: MenuBarHeroModel) {
        let minutes = Int(hero.numericValue.rounded())
        switch hero.mode {
        case .countdown:
            let isMinutes = hero.readout == .minutes
            title = isMinutes && minutes <= 30 ? "\(minutes)m" : ""
            progress = hero.progress
            tone = .volt
            accessibilityLabel = isMinutes
                ? "CaliLock, next reset in \(MenuBarCopy.minutesPhrase(minutes))"
                : "CaliLock, next reset at \(MenuBarCopy.spokenClock(hero))"
        case .headsUp:
            title = hero.value
            progress = hero.progress
            tone = .coral
            accessibilityLabel = "CaliLock, lock in \(MenuBarCopy.secondsPhrase(Int(hero.numericValue.rounded())))"
        case .paused:
            title = "Paused"
            progress = 1
            tone = .held
            accessibilityLabel = "CaliLock, paused until \(MenuBarCopy.spokenClock(hero))"
        case .snoozed:
            title = "\(minutes)m"
            progress = hero.progress
            tone = .coral
            accessibilityLabel = "CaliLock, snoozed, back in \(MenuBarCopy.minutesPhrase(minutes))"
        case .heldForCall where hero.readout == .minutes:
            title = "\(minutes)m"
            progress = hero.progress
            tone = .coral
            accessibilityLabel = "CaliLock, call over, back in \(MenuBarCopy.minutesPhrase(minutes))"
        case .heldForCall:
            title = hero.readout == .onCall ? "Call" : "Meeting"
            progress = 1
            tone = .held
            accessibilityLabel = switch hero.readout {
            case .clock: "CaliLock, held until \(MenuBarCopy.spokenClock(hero))"
            case .onCall: "CaliLock, reset waiting, on a call"
            default: "CaliLock, reset waiting, in a meeting"
            }
        case .outsideHours:
            title = ""
            progress = 0
            tone = .muted
            accessibilityLabel = hero.readout == .off
                ? "CaliLock, locks are off"
                : "CaliLock, \(hero.label.lowercased()) \(MenuBarCopy.spokenClock(hero))"
        case .ready:
            title = ""
            progress = 1
            tone = .volt
            accessibilityLabel = "CaliLock, ready when you are"
        case .session:
            self = .session(isCelebrating: hero.readout == .done)
        }
    }
}

// MARK: - Helpers

enum MenuBarMath {
    static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }

    static func minuteOfDay(_ date: Date, calendar: Calendar) -> Double {
        let parts = calendar.dateComponents(in: calendar.timeZone, from: date)
        return Double((parts.hour ?? 0) * 60 + (parts.minute ?? 0))
    }
}

enum MenuBarCopy {
    static func sessionSeconds(kind: SessionKind, stage: ProgressionStage) -> Int {
        switch kind {
        case .anchor: stage.anchorDurationMinutes * 60
        case .exerciseSnack: stage.snackDurationSeconds
        case .morningWarmup: max(5, stage.morningWarmupDurationMinutes) * 60
        case .activeRecovery: ProgressionEngine.activeRecoveryDurationSeconds
        }
    }

    /// "Ignition anchor", "Ignition snack", "morning warm-up", "Active Recovery".
    static func kindName(kind: SessionKind, stage: ProgressionStage) -> String {
        switch kind {
        case .anchor: "\(stage.displayName) anchor"
        case .exerciseSnack: "\(stage.displayName) snack"
        case .morningWarmup: "morning warm-up"
        case .activeRecovery: "Active Recovery"
        }
    }

    /// "five-minute Ignition anchor", "60-second Ignition snack", "three-minute Active Recovery".
    static func sessionPhrase(kind: SessionKind, stage: ProgressionStage) -> String {
        let adjective = MenuBarFormat.durationAdjective(seconds: sessionSeconds(kind: kind, stage: stage), kind: kind)
        return "\(adjective) \(kindName(kind: kind, stage: stage))"
    }

    /// "Start a five-minute Ignition anchor.", "Start a three-minute Active Recovery."
    static func startHelp(kind: SessionKind, stage: ProgressionStage) -> String {
        "Start a \(sessionPhrase(kind: kind, stage: stage))."
    }

    /// 60 → "an hour", 30 → "30 minutes", 120 → "2 hours".
    static func spokenDuration(minutes: Int) -> String {
        if minutes == 60 { return "an hour" }
        if minutes > 60, minutes % 60 == 0 { return "\(minutes / 60) hours" }
        return minutesPhrase(minutes)
    }

    /// Chooser titles: "30 min", "1 h", "2 h".
    static func optionTitle(minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
    }

    static func minutesPhrase(_ minutes: Int) -> String {
        minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    /// 90 → "1 minute 30 seconds", 60 → "1 minute", 0 → "0 seconds".
    static func secondsPhrase(_ seconds: Int) -> String {
        let (m, s) = (seconds / 60, seconds % 60)
        let secondPart = s == 1 ? "1 second" : "\(s) seconds"
        if m == 0 { return secondPart }
        return s == 0 ? minutesPhrase(m) : "\(minutesPhrase(m)) \(secondPart)"
    }

    @MainActor
    static func spokenClock(_ hero: MenuBarHeroModel) -> String {
        hero.unit.isEmpty ? hero.value : "\(hero.value) \(hero.unit)"
    }
}
