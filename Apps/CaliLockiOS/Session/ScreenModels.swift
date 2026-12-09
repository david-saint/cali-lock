import CaliLockCore
import Foundation

// MARK: - Today

/// One mark on the Today timeline.
public struct TimelineMark: Equatable, Sendable, Identifiable {
    public enum Style: Equatable, Sendable {
        /// A finished anchor: tall Volt bar.
        case anchorDone
        /// A finished snack: short bone bar.
        case snackDone
        /// A slot that was snoozed: hollow bone outline.
        case snoozed
        /// The next slot: hollow Volt outline.
        case next
        /// A later slot today: faint bar.
        case future
    }

    public let id: String
    public let date: Date
    public let style: Style
    /// Position across the active window, `0...1`.
    public let position: Double
    public let label: String

    public init(id: String, date: Date, style: Style, position: Double, label: String = "") {
        self.id = id
        self.date = date
        self.style = style
        self.position = position
        self.label = label
    }
}

/// A row under the Today timeline.
public struct TimelineRow: Equatable, Sendable, Identifiable {
    public enum Status: Equatable, Sendable {
        case done(formPercent: Int?)
        case snoozed
        case next
    }

    public let id: String
    public let date: Date
    public let title: String
    public let detail: String
    public let status: Status
    /// The backing log entry for completed/snoozed rows, or `nil` for the upcoming `next` slot.
    public let entry: SessionLogEntry?
    public let kind: SessionKind

    public init(
        id: String,
        date: Date,
        title: String,
        detail: String,
        status: Status,
        entry: SessionLogEntry? = nil,
        kind: SessionKind = .anchor
    ) {
        self.id = id
        self.date = date
        self.title = title
        self.detail = detail
        self.status = status
        self.entry = entry
        self.kind = kind
    }
}

/// Everything the Today screen shows, derived from the profile and the policy engine.
public struct TodayModel: Equatable, Sendable {
    public let dayNumber: Int
    public let stage: ProgressionStage
    public let minutesUntilNext: Int?
    public let nextKind: SessionKind?
    /// How far through the current interval we are, `0...1`.
    public let intervalProgress: Double
    public let windowStart: Date
    public let windowEnd: Date
    public let nowPosition: Double?
    public let marks: [TimelineMark]
    public let rows: [TimelineRow]
    public let activePause: PauseLogEntry?
    public let pauseEligibility: PauseEligibility?

    public init(
        profile: UserProgressionProfile,
        decision: LockScheduleDecision,
        dayNumber: Int,
        catalog: CalisthenicsCatalog,
        now: Date,
        calendar: Calendar,
        activePause: PauseLogEntry? = nil,
        pauseEligibility: PauseEligibility? = nil
    ) {
        self.dayNumber = dayNumber
        self.stage = profile.currentStage
        self.nextKind = decision.sessionKind
        self.activePause = activePause
        self.pauseEligibility = pauseEligibility

        let (windowStart, windowEnd) = profile.activeHours.wallClockWindow(onDayOf: now, calendar: calendar)
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        let span = max(1, windowEnd.timeIntervalSince(windowStart))
        let position: (Date) -> Double = { min(1, max(0, $0.timeIntervalSince(windowStart) / span)) }

        nowPosition = (windowStart...windowEnd).contains(now) ? position(now) : nil

        let next = decision.nextTriggerDate
        if let next, next > now {
            minutesUntilNext = Int((next.timeIntervalSince(now) / 60).rounded(.up))
        } else {
            minutesUntilNext = next == nil ? nil : 0
        }
        let interval = TimeInterval(profile.effectiveSnackIntervalMinutes * 60)
        if let next, interval > 0 {
            intervalProgress = min(1, max(0, 1 - next.timeIntervalSince(now) / interval))
        } else {
            intervalProgress = 0
        }

        let today = profile.history.filter { calendar.isDate($0.date, inSameDayAs: now) }.sorted { $0.date < $1.date }
        var marks: [TimelineMark] = []
        var rows: [TimelineRow] = []
        for entry in today {
            if entry.completed && !entry.usedEmergencyOverride {
                let isAnchor = entry.kind == .anchor || entry.kind == .activeRecovery || entry.kind == .morningWarmup
                let title = Self.title(for: entry.kind, stage: entry.stageAtSession)
                marks.append(TimelineMark(
                    id: entry.id.uuidString,
                    date: entry.date,
                    style: isAnchor ? .anchorDone : .snackDone,
                    position: position(entry.date),
                    label: title
                ))
                // Snacks stay on the timeline only; the rows keep anchors, snoozes and what is next.
                guard isAnchor else { continue }
                rows.append(TimelineRow(
                    id: entry.id.uuidString,
                    date: entry.date,
                    title: title,
                    detail: "\(Self.duration(entry.durationSeconds)) · \(Self.surface(of: entry, catalog: catalog))",
                    status: .done(formPercent: entry.formMeasured == false ? nil : Int((entry.averageFormScore * 100).rounded())),
                    entry: entry,
                    kind: entry.kind
                ))
            } else if let reason = entry.overrideReason, !entry.usedEmergencyOverride {
                let tag = reason.hasPrefix("snooze:") ? reason.split(separator: ":").dropFirst(2).joined(separator: ":") : reason
                let detail = "\(Self.duration(profile.currentStage.snackDurationSeconds)) · \(tag.isEmpty ? "snoozed" : Self.reasonPhrase(tag))"
                marks.append(TimelineMark(
                    id: entry.id.uuidString,
                    date: entry.date,
                    style: .snoozed,
                    position: position(entry.date),
                    label: "Snoozed (\(tag.isEmpty ? "15 min" : Self.reasonPhrase(tag)))"
                ))
                rows.append(TimelineRow(
                    id: entry.id.uuidString,
                    date: entry.date,
                    title: Self.title(for: .exerciseSnack, stage: entry.stageAtSession),
                    detail: detail,
                    status: .snoozed,
                    entry: entry,
                    kind: .exerciseSnack
                ))
            }
        }
        if let next, (windowStart...windowEnd).contains(next) {
            let kind = decision.sessionKind ?? .exerciseSnack
            let nextTitle = Self.title(for: kind, stage: profile.currentStage)
            marks.append(TimelineMark(
                id: "next",
                date: next,
                style: .next,
                position: position(next),
                label: "Next · \(nextTitle)"
            ))
            let seconds = kind == .anchor ? profile.currentStage.anchorDurationSeconds : TimeInterval(profile.currentStage.snackDurationSeconds)
            rows.append(TimelineRow(
                id: "next",
                date: next,
                title: nextTitle,
                detail: "\(Self.duration(Int(seconds))) · standing",
                status: .next,
                entry: nil,
                kind: kind
            ))
            var cursor = next.addingTimeInterval(interval)
            var index = 0
            while interval > 0, cursor < windowEnd, index < 12 {
                marks.append(TimelineMark(
                    id: "future-\(index)",
                    date: cursor,
                    style: .future,
                    position: position(cursor),
                    label: "Scheduled snack"
                ))
                cursor = cursor.addingTimeInterval(interval)
                index += 1
            }
        }
        self.marks = marks
        self.rows = Array(rows.suffix(3))
    }

    public static func title(for kind: SessionKind, stage: ProgressionStage) -> String {
        switch kind {
        case .anchor: "\(stage.displayName) anchor"
        case .morningWarmup: "Morning warm-up"
        case .exerciseSnack: "Posture snack"
        case .activeRecovery: "Gentle reset"
        }
    }

    static func duration(_ seconds: Int) -> String {
        seconds < 120 ? "\(seconds) s" : "\(Int((Double(seconds) / 60).rounded())) min"
    }

    static func surface(of entry: SessionLogEntry, catalog: CalisthenicsCatalog) -> String {
        if entry.usedActiveRecoverySwap { return "gentle" }
        let floor = entry.exerciseIds.contains { catalog.exercise(withID: $0)?.requiresFloorMat == true }
        return floor ? "floor" : "standing"
    }

    static func reasonPhrase(_ tag: String) -> String {
        switch tag.lowercased() {
        case "call", "meeting": "in a call"
        case "deploy": "a deploy"
        case "shield": "from the shield"
        default: tag
        }
    }
}

// MARK: - Ledger

public struct LedgerEntry: Equatable, Sendable, Identifiable {
    public let id: String
    public let date: Date
    public let title: String
    /// Positive when borrowed, negative when paid back.
    public let minutes: Int
    public let logEntry: SessionLogEntry?

    public init(id: String, date: Date, title: String, minutes: Int, logEntry: SessionLogEntry? = nil) {
        self.id = id
        self.date = date
        self.title = title
        self.minutes = minutes
        self.logEntry = logEntry
    }
}

public struct LedgerDay: Equatable, Sendable, Identifiable {
    public var id: Int { index }
    public let index: Int
    public let date: Date
    public let letter: String
    public let minutesMoved: Int
    public let isToday: Bool
    public let isFuture: Bool
    public let sessions: [SessionLogEntry]

    public init(
        index: Int,
        date: Date = Date(),
        letter: String,
        minutesMoved: Int,
        isToday: Bool,
        isFuture: Bool,
        sessions: [SessionLogEntry] = []
    ) {
        self.index = index
        self.date = date
        self.letter = letter
        self.minutesMoved = minutesMoved
        self.isToday = isToday
        self.isFuture = isFuture
        self.sessions = sessions
    }
}

/// The Ledger screen: what you owe, the week, and the entries behind it.
public struct LedgerModel: Equatable, Sendable {
    public let debtMinutes: Int
    public let maxDebtMinutes: Int
    /// Minutes added onto the very next anchor session (full carried debt, capped at `maxDebtMinutes`).
    public let nextAnchorDebtMinutes: Int
    public let week: [LedgerDay]
    public let entries: [LedgerEntry]

    public init(profile: UserProgressionProfile, now: Date, calendar: Calendar) {
        debtMinutes = max(0, profile.exerciseDebtMinutes)
        maxDebtMinutes = profile.maxExerciseDebtMinutes
        let perAnchor = LockPolicyEngine.debtPerBorrowMinutes
        nextAnchorDebtMinutes = min(debtMinutes, maxDebtMinutes)

        // The last seven days, ending today (a calendar week would be nearly empty on a Monday).
        let today = calendar.startOfDay(for: now)
        let weekStart = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let letters = ["S", "M", "T", "W", "T", "F", "S"]
        week = (0..<7).map { index in
            let day = calendar.date(byAdding: .day, value: index, to: weekStart) ?? weekStart
            let daySessions = profile.history
                .filter { $0.completed && calendar.isDate($0.date, inSameDayAs: day) }
                .sorted { $0.date < $1.date }
            let seconds = daySessions.reduce(0) { $0 + $1.durationSeconds }
            return LedgerDay(
                index: index,
                date: day,
                letter: letters[(calendar.component(.weekday, from: day) - 1) % 7],
                minutesMoved: Int((Double(seconds) / 60).rounded()),
                isToday: calendar.isDate(day, inSameDayAs: now),
                isFuture: calendar.startOfDay(for: day) > today,
                sessions: daySessions
            )
        }

        var entries: [LedgerEntry] = []
        for entry in profile.history.sorted(by: { $0.date > $1.date }) {
            if let reason = entry.overrideReason, !entry.completed {
                if reason.hasPrefix("snooze:debt") || (!reason.hasPrefix("snooze:") && !entry.usedEmergencyOverride) {
                    let tag = reason.hasPrefix("snooze:debt")
                        ? reason.split(separator: ":").dropFirst(2).joined(separator: ":")
                        : reason
                    entries.append(LedgerEntry(
                        id: entry.id.uuidString,
                        date: entry.date,
                        title: Self.borrowTitle(tag),
                        minutes: perAnchor,
                        logEntry: entry
                    ))
                }
            } else if entry.completed, entry.kind == .anchor, !entry.usedEmergencyOverride {
                let base = entry.stageAtSession.anchorDurationMinutes * 60
                let extra = (entry.durationSeconds - base) / 60
                if extra >= 1 {
                    entries.append(LedgerEntry(
                        id: entry.id.uuidString,
                        date: entry.date,
                        title: "Paid back on an anchor",
                        minutes: -extra,
                        logEntry: entry
                    ))
                }
            }
        }
        self.entries = Array(entries.prefix(6))
    }

    static func borrowTitle(_ tag: String) -> String {
        switch tag.lowercased() {
        case "": "Borrowed on a snooze"
        case "call", "meeting": "Borrowed during a call"
        case "shield": "Borrowed from the shield"
        default: "Borrowed for a \(tag.lowercased())"
        }
    }
}

// MARK: - Ladder

public struct LadderGate: Equatable, Sendable, Identifiable {
    public var id: String { title }
    public let title: String
    public let value: String
    public let isMet: Bool
    /// For count-style gates, progress towards the target `0...1`.
    public let meter: Double?
}

/// The Ladder screen: the four stages and the gate to the next one.
public struct LadderModel: Equatable, Sendable {
    public let stage: ProgressionStage
    public let nextStage: ProgressionStage?
    public let gates: [LadderGate]
    public let daysElapsed: Int
    public let tier4Unlocked: Bool

    public init(evaluation: ReadinessEvaluation, profile: UserProgressionProfile, now: Date, calendar: Calendar) {
        stage = profile.currentStage
        nextStage = profile.currentStage.nextStage
        daysElapsed = max(0, calendar.dateComponents([.day], from: profile.startedAt, to: now).day ?? 0)
        tier4Unlocked = evaluation.tier4Unlocked
        let completedDays = Int((evaluation.rollingCompletionRate * 10).rounded())
        let snooze = Int((evaluation.rollingSnoozeRate * 100).rounded())
        let rpe = evaluation.rollingAverageRPE

        switch profile.currentStage {
        case .ignition:
            let target = ProgressionEngine.stage1MinCompletedDaysInLast10
            gates = [
                LadderGate(title: "Completed days", value: "\(completedDays) of \(target)", isMet: completedDays >= target,
                           meter: min(1, Double(completedDays) / Double(target))),
                LadderGate(title: "Average effort", value: rpe.map { String(format: "RPE %.1f", $0) } ?? "No RPE logged",
                           isMet: rpe.map { $0 <= ProgressionEngine.stage1MaxAverageRPE } ?? true, meter: nil),
                LadderGate(title: "Snooze rate", value: "\(snooze) %", isMet: evaluation.rollingSnoozeRate < ProgressionEngine.stage1MaxSnoozeRateExclusive, meter: nil)
            ]
        case .momentum:
            let anchors = profile.history.filter {
                $0.date <= now && $0.completed && !$0.usedEmergencyOverride && $0.kind == .anchor && $0.durationSeconds >= 10 * 60
            }.count
            let target = ProgressionEngine.stage2MinCompletedAnchors
            let form = Int((evaluation.rollingAverageFormScore * 100).rounded())
            gates = [
                LadderGate(title: "10-min anchors", value: "\(anchors) of \(target)", isMet: anchors >= target,
                           meter: min(1, Double(anchors) / Double(target))),
                LadderGate(title: "Average form", value: "\(form) %", isMet: evaluation.rollingAverageFormScore >= ProgressionEngine.stage2MinAverageFormScore, meter: nil),
                LadderGate(title: "Debt carried", value: "\(profile.exerciseDebtMinutes) min", isMet: profile.exerciseDebtMinutes <= ProgressionEngine.stage2MaxDebtMinutes, meter: nil)
            ]
        case .resilience:
            let anchors = profile.history.filter {
                $0.date <= now && $0.completed && !$0.usedEmergencyOverride && $0.kind == .anchor && $0.durationSeconds >= 15 * 60
            }.count
            let target = ProgressionEngine.stage3MinCompletedAnchors
            let tendonTarget = ProgressionEngine.minTendonPrepDaysForTier4
            gates = [
                LadderGate(title: "15-min anchors", value: "\(anchors) of \(target)", isMet: anchors >= target,
                           meter: min(1, Double(anchors) / Double(target))),
                LadderGate(title: "Tendon prep", value: "\(min(daysElapsed, tendonTarget)) of \(tendonTarget) days",
                           isMet: evaluation.tier4Unlocked,
                           meter: min(1, Double(daysElapsed) / Double(tendonTarget)))
            ]
        case .mastery:
            gates = []
        }
    }
}
