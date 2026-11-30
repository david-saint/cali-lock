import Foundation

/// Lock strictness tiers corresponding to the 4-stage progression ladder.
public enum LockStrictness: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case soft
    case firm
    case strict
    case strictWithPartnerPIN
}

/// Category of scheduled or substituted movement session.
public enum SessionKind: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case anchor
    case morningWarmup
    case exerciseSnack
    case activeRecovery
}

/// The 4-stage coupled habit and calisthenics progression ladder.
public enum ProgressionStage: Int, Codable, Sendable, Equatable, Hashable, CaseIterable, Comparable {
    case ignition = 1
    case momentum = 2
    case resilience = 3
    case mastery = 4

    public static func < (lhs: ProgressionStage, rhs: ProgressionStage) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Human-readable name for the progression stage.
    public var displayName: String {
        switch self {
        case .ignition: "Ignition"
        case .momentum: "Momentum"
        case .resilience: "Resilience"
        case .mastery: "Mastery"
        }
    }

    /// Primary daily anchor workout duration in minutes (`5`, `10`, `15`, `15`).
    public var anchorDurationMinutes: Int {
        switch self {
        case .ignition: 5
        case .momentum: 10
        case .resilience: 15
        case .mastery: 15
        }
    }

    /// Primary daily anchor workout duration in seconds.
    public var anchorDurationSeconds: TimeInterval {
        TimeInterval(anchorDurationMinutes * 60)
    }

    /// Whether this stage schedules a separate 5-minute morning warm-up wave.
    public var includesMorningWarmup: Bool {
        self == .resilience
    }

    /// Duration of the optional morning warm-up session in minutes (`5` in Stage 3, `0` otherwise).
    public var morningWarmupDurationMinutes: Int {
        includesMorningWarmup ? 5 : 0
    }

    /// Work interval duration in seconds (`30`, `35`, `40`, `45`).
    public var workIntervalSeconds: Int {
        switch self {
        case .ignition: 30
        case .momentum: 35
        case .resilience: 40
        case .mastery: 45
        }
    }

    /// Rest interval duration in seconds (`30`, `25`, `20`, `15`).
    public var restIntervalSeconds: Int {
        switch self {
        case .ignition: 30
        case .momentum: 25
        case .resilience: 20
        case .mastery: 15
        }
    }

    /// Default between-anchor sedentary-break snack interval in minutes (`120`, `90`, `75`, `60`).
    public var snackIntervalMinutes: Int {
        switch self {
        case .ignition: 120
        case .momentum: 90
        case .resilience: 75
        case .mastery: 60
        }
    }

    /// Exercise snack duration in seconds (`60`, `75`, `90`, `90`).
    public var snackDurationSeconds: Int {
        switch self {
        case .ignition: 60
        case .momentum: 75
        case .resilience: 90
        case .mastery: 90
        }
    }

    /// Free 15-minute snoozes granted per day (`2`, `1`, `0`, `0`).
    public var dailyFreeSnoozes: Int {
        switch self {
        case .ignition: 2
        case .momentum: 1
        case .resilience: 0
        case .mastery: 0
        }
    }

    /// Lock strictness mode enforced at this stage.
    public var lockStrictness: LockStrictness {
        switch self {
        case .ignition: .soft
        case .momentum: .firm
        case .resilience: .strict
        case .mastery: .strictWithPartnerPIN
        }
    }

    /// Lowest recommended exercise tier for anchor circuits at this stage (`1`, `1`, `2`, `3`).
    public var minExerciseTier: Int {
        switch self {
        case .ignition: 1
        case .momentum: 1
        case .resilience: 2
        case .mastery: 3
        }
    }

    /// Highest allowed exercise tier at this stage (`1`, `2`, `3`, `4`).
    public var maxExerciseTier: Int {
        rawValue
    }

    /// Immediate lower stage for graceful regression, or `nil` at `.ignition`.
    public var previousStage: ProgressionStage? {
        ProgressionStage(rawValue: rawValue - 1)
    }

    /// Immediate next stage for readiness promotion, or `nil` at `.mastery`.
    public var nextStage: ProgressionStage? {
        ProgressionStage(rawValue: rawValue + 1)
    }
}

/// A single timed work/rest exercise station within a `WorkoutPlan`.
public struct WorkoutStation: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: UUID
    public let exerciseId: String
    public let exerciseName: String
    public let pattern: MovementPattern
    public let tier: Int
    public let workSeconds: Int
    public let restSeconds: Int
    public let roundIndex: Int

    public init(
        id: UUID = UUID(),
        exerciseId: String,
        exerciseName: String,
        pattern: MovementPattern,
        tier: Int,
        workSeconds: Int,
        restSeconds: Int,
        roundIndex: Int = 1
    ) {
        self.id = id
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.pattern = pattern
        self.tier = tier
        self.workSeconds = workSeconds
        self.restSeconds = restSeconds
        self.roundIndex = roundIndex
    }

    /// Total duration of this station (`workSeconds + restSeconds`).
    public var totalSeconds: Int {
        workSeconds + restSeconds
    }
}

/// Complete planned session ready to execute on macOS, iOS, or Apple Watch.
public struct WorkoutPlan: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let kind: SessionKind
    public let stage: ProgressionStage
    public let stations: [WorkoutStation]
    public let totalDurationSeconds: Int
    public let debtMinutesIncluded: Int
    public let isDeloadAdjusted: Bool
    public let isRegressionAdjusted: Bool
    /// The patterns this plan trains, which start their 48 h recovery once logged. Gentle top-up moves from other
    /// patterns (an Ignition round with too few unlocked moves) aren't listed, so they don't shift the split.
    public let scheduledPatterns: [MovementPattern]
    public let framingMessage: String

    public init(
        id: UUID = UUID(),
        kind: SessionKind,
        stage: ProgressionStage,
        stations: [WorkoutStation],
        totalDurationSeconds: Int,
        debtMinutesIncluded: Int = 0,
        isDeloadAdjusted: Bool = false,
        isRegressionAdjusted: Bool = false,
        scheduledPatterns: [MovementPattern] = [],
        framingMessage: String = ""
    ) {
        self.id = id
        self.kind = kind
        self.stage = stage
        self.stations = stations
        self.totalDurationSeconds = totalDurationSeconds
        self.debtMinutesIncluded = debtMinutesIncluded
        self.isDeloadAdjusted = isDeloadAdjusted
        self.isRegressionAdjusted = isRegressionAdjusted
        self.scheduledPatterns = scheduledPatterns
        self.framingMessage = framingMessage
    }
}

/// Historical record of a completed, active-recovery, or overridden session.
public struct SessionLogEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let date: Date
    public let kind: SessionKind
    public let stageAtSession: ProgressionStage
    public let exerciseIds: [String]
    public let patternsWorked: [MovementPattern]
    public let durationSeconds: Int
    public let completed: Bool
    public let averageFormScore: Double
    /// False when no sensor measured form (every set ran on its timer); such an entry stays out of the form gate.
    /// Optional so older logs decode as nil, which counts as measured.
    public let formMeasured: Bool?
    public let averageFusedScore: Double
    public let reportedRPE: Int?
    public let snoozeCountBeforeCompletion: Int
    public let usedActiveRecoverySwap: Bool
    public let usedEmergencyOverride: Bool
    public let overrideReason: String?

    public init(
        id: UUID = UUID(),
        date: Date,
        kind: SessionKind,
        stageAtSession: ProgressionStage,
        exerciseIds: [String],
        patternsWorked: [MovementPattern],
        durationSeconds: Int,
        completed: Bool = true,
        averageFormScore: Double = 1.0,
        formMeasured: Bool? = true,
        averageFusedScore: Double = 1.0,
        reportedRPE: Int? = nil,
        snoozeCountBeforeCompletion: Int = 0,
        usedActiveRecoverySwap: Bool = false,
        usedEmergencyOverride: Bool = false,
        overrideReason: String? = nil
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.stageAtSession = stageAtSession
        self.exerciseIds = exerciseIds
        self.patternsWorked = patternsWorked
        self.durationSeconds = durationSeconds
        self.completed = completed
        self.averageFormScore = averageFormScore
        self.formMeasured = formMeasured
        self.averageFusedScore = averageFusedScore
        self.reportedRPE = reportedRPE
        self.snoozeCountBeforeCompletion = snoozeCountBeforeCompletion
        self.usedActiveRecoverySwap = usedActiveRecoverySwap
        self.usedEmergencyOverride = usedEmergencyOverride
        self.overrideReason = overrideReason
    }
}

/// Configurable daily active hours window during which locks may fire.
/// Minutes are stored as offsets from local midnight (`0..<1440`).
/// Defaults to `09:00` (`540`) through `21:00` (`1260`) on both weekdays and weekends.
public struct ActiveHoursSchedule: Codable, Sendable, Equatable, Hashable {
    public var weekdayStartMinute: Int
    public var weekdayEndMinute: Int
    public var weekendStartMinute: Int
    public var weekendEndMinute: Int
    public var enableWeekendLocks: Bool

    public static let defaultSchedule = ActiveHoursSchedule()

    public init(
        weekdayStartMinute: Int = 9 * 60,
        weekdayEndMinute: Int = 21 * 60,
        weekendStartMinute: Int = 9 * 60,
        weekendEndMinute: Int = 21 * 60,
        enableWeekendLocks: Bool = true
    ) {
        self.weekdayStartMinute = weekdayStartMinute
        self.weekdayEndMinute = weekdayEndMinute
        self.weekendStartMinute = weekendStartMinute
        self.weekendEndMinute = weekendEndMinute
        self.enableWeekendLocks = enableWeekendLocks
    }

    /// Returns `true` when `date` falls within the configured active hours window
    /// (half-open interval `[start, end)` in the provided `calendar`).
    public func isWithinActiveHours(_ date: Date, calendar: Calendar = .current) -> Bool {
        let isWeekend = calendar.isDateInWeekend(date)
        if isWeekend && !enableWeekendLocks {
            return false
        }

        let startMinute = isWeekend ? weekendStartMinute : weekdayStartMinute
        let endMinute = isWeekend ? weekendEndMinute : weekdayEndMinute
        guard startMinute != endMinute else { return false }

        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minuteOfDay = (components.hour ?? 0) * 60 + (components.minute ?? 0)

        if startMinute < endMinute {
            return minuteOfDay >= startMinute && minuteOfDay < endMinute
        } else {
            return minuteOfDay >= startMinute || minuteOfDay < endMinute
        }
    }

    /// The end of the active window that contains `date` (the day's end minute, or the next day's for the
    /// evening part of an overnight window); `nil` when `date` is outside active hours.
    public func activeWindowEnd(containing date: Date, calendar: Calendar = .current) -> Date? {
        guard isWithinActiveHours(date, calendar: calendar) else { return nil }
        let isWeekend = calendar.isDateInWeekend(date)
        let startMinute = isWeekend ? weekendStartMinute : weekdayStartMinute
        let endMinute = isWeekend ? weekendEndMinute : weekdayEndMinute
        let components = calendar.dateComponents([.hour, .minute], from: date)
        let minuteOfDay = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        let endsTomorrow = startMinute > endMinute && minuteOfDay >= startMinute
        return Self.wallClock(minute: endMinute + (endsTomorrow ? 1440 : 0), onDayOf: date, calendar: calendar)
    }

    /// The wall-clock active window `(start, end)` for `date`'s calendar day, handling overnight wraps
    /// and DST transitions via calendar components rather than raw second arithmetic.
    public func wallClockWindow(onDayOf date: Date, calendar: Calendar = .current) -> (start: Date, end: Date) {
        let isWeekend = calendar.isDateInWeekend(date)
        let startMinute = isWeekend ? weekendStartMinute : weekdayStartMinute
        let endMinute = isWeekend ? weekendEndMinute : weekdayEndMinute
        let start = Self.wallClock(minute: startMinute, onDayOf: date, calendar: calendar)
            ?? calendar.startOfDay(for: date).addingTimeInterval(TimeInterval(startMinute * 60))
        let wraps = endMinute <= startMinute
        let end = Self.wallClock(minute: endMinute + (wraps ? 1440 : 0), onDayOf: date, calendar: calendar)
            ?? start.addingTimeInterval(TimeInterval(((wraps ? 1440 : 0) + endMinute - startMinute) * 60))
        return (start, end)
    }

    /// The wall-clock time `minute` minutes past local midnight of `day`'s date (`1440` and up roll into the
    /// following days). Built from hour/minute components, not added seconds, so it stays right on DST-change days.
    static func wallClock(minute: Int, onDayOf day: Date, calendar: Calendar) -> Date? {
        let wholeDays = minute >= 0 ? minute / 1440 : 0
        let minuteOfDay = minute - wholeDays * 1440
        guard let base = calendar.date(byAdding: .day, value: wholeDays, to: calendar.startOfDay(for: day)) else { return nil }
        return calendar.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: base)
    }

    /// Computes the start of the next active hours window strictly after `date`,
    /// returning `date` itself if already inside active hours.
    public func nextActiveWindowStart(after date: Date, calendar: Calendar = .current) -> Date? {
        if isWithinActiveHours(date, calendar: calendar) {
            return date
        }

        let startOfToday = calendar.startOfDay(for: date)
        for dayOffset in 0..<8 {
            guard let candidateDay = calendar.date(byAdding: .day, value: dayOffset, to: startOfToday) else {
                continue
            }
            let isWeekend = calendar.isDateInWeekend(candidateDay)
            if isWeekend && !enableWeekendLocks {
                continue
            }
            let startMinute = isWeekend ? weekendStartMinute : weekdayStartMinute
            let endMinute = isWeekend ? weekendEndMinute : weekdayEndMinute
            guard startMinute != endMinute else { continue }

            guard let windowStart = Self.wallClock(minute: startMinute, onDayOf: candidateDay, calendar: calendar) else {
                continue
            }
            if windowStart > date {
                return windowStart
            }
        }

        return nil
    }
}

/// User's available optional equipment and apartment constraints.
public struct UserEquipmentConfig: Codable, Sendable, Equatable, Hashable {
    public var hasPullUpBar: Bool
    public var hasParallettes: Bool
    public var hasFloorMat: Bool
    public var quietApartmentOnly: Bool

    public static let bodyweightOnly = UserEquipmentConfig()

    public init(
        hasPullUpBar: Bool = false,
        hasParallettes: Bool = false,
        hasFloorMat: Bool = true,
        quietApartmentOnly: Bool = true
    ) {
        self.hasPullUpBar = hasPullUpBar
        self.hasParallettes = hasParallettes
        self.hasFloorMat = hasFloorMat
        self.quietApartmentOnly = quietApartmentOnly
    }

    /// Returns `true` if the user owns the equipment required by `flag`.
    public func supports(_ flag: EquipmentFlag) -> Bool {
        switch flag {
        case .none: true
        case .pullUpBar: hasPullUpBar
        case .parallettes: hasParallettes
        }
    }

    /// Returns `true` if the user satisfies every equipment flag in `flags`.
    public func supports(_ flags: [EquipmentFlag]) -> Bool {
        flags.allSatisfy(supports)
    }
}

/// Persistent user state tracking progression stage, schedule preferences, debt,
/// graceful regression, biometrics baseline, and session history.
public struct UserProgressionProfile: Codable, Sendable, Equatable {
    /// Default 32-character emergency recovery phrase for the macOS escape valve.
    public static let defaultEmergencyRecoveryPhrase = "CALILOCK-SAFE-RECOVERY-TOKEN-001"

    public var currentStage: ProgressionStage
    public var startedAt: Date
    public var equipment: UserEquipmentConfig
    public var activeHours: ActiveHoursSchedule
    public var restingHeartRateBPM: Double
    public var exerciseDebtMinutes: Int
    public var maxExerciseDebtMinutes: Int
    public var regressionDaysRemaining: Int
    public var stageBeforeRegression: ProgressionStage?
    public var customSnackIntervalMinutes: Int?
    public var emergencyRecoveryPhrase: String
    public var partnerPINEnabled: Bool
    public var history: [SessionLogEntry]

    public init(
        currentStage: ProgressionStage = .ignition,
        startedAt: Date = Date(),
        equipment: UserEquipmentConfig = .bodyweightOnly,
        activeHours: ActiveHoursSchedule = .defaultSchedule,
        restingHeartRateBPM: Double = 65.0,
        exerciseDebtMinutes: Int = 0,
        maxExerciseDebtMinutes: Int = 10,
        regressionDaysRemaining: Int = 0,
        stageBeforeRegression: ProgressionStage? = nil,
        customSnackIntervalMinutes: Int? = nil,
        emergencyRecoveryPhrase: String = UserProgressionProfile.defaultEmergencyRecoveryPhrase,
        partnerPINEnabled: Bool = false,
        history: [SessionLogEntry] = []
    ) {
        self.currentStage = currentStage
        self.startedAt = startedAt
        self.equipment = equipment
        self.activeHours = activeHours
        self.restingHeartRateBPM = restingHeartRateBPM
        self.exerciseDebtMinutes = exerciseDebtMinutes
        self.maxExerciseDebtMinutes = maxExerciseDebtMinutes
        self.regressionDaysRemaining = regressionDaysRemaining
        self.stageBeforeRegression = stageBeforeRegression
        self.customSnackIntervalMinutes = customSnackIntervalMinutes
        self.emergencyRecoveryPhrase = emergencyRecoveryPhrase
        self.partnerPINEnabled = partnerPINEnabled
        self.history = history
    }

    /// Whole weeks elapsed since `startedAt` as of `referenceDate` (minimum `0`).
    public func weeksSinceStart(asOf referenceDate: Date) -> Int {
        let elapsed = referenceDate.timeIntervalSince(startedAt)
        guard elapsed > 0 else { return 0 }
        return Int(elapsed / (7 * 86_400))
    }

    /// Effective between-anchor snack interval in minutes, honoring Stage 4 custom configuration
    /// clamped to `60...90` minutes.
    public var effectiveSnackIntervalMinutes: Int {
        if currentStage == .mastery, let custom = customSnackIntervalMinutes {
            return min(max(custom, 60), 90)
        }
        return currentStage.snackIntervalMinutes
    }
}

/// Output of evaluating objective readiness gates, tendon prep, deload, and regression status.
public struct ReadinessEvaluation: Codable, Sendable, Equatable {
    public let currentStage: ProgressionStage
    public let recommendedStage: ProgressionStage
    public let isReadyToAdvance: Bool
    public let shouldRegress: Bool
    public let isDeloadWeek: Bool
    public let weeksTendonPrepElapsed: Int
    public let tier4Unlocked: Bool
    public let rollingCompletionRate: Double
    public let rollingAverageFormScore: Double
    public let rollingAverageRPE: Double?
    public let rollingSnoozeRate: Double
    public let consecutiveMissedDays: Int
    public let unmetCriteria: [String]
    public let summary: String

    public init(
        currentStage: ProgressionStage,
        recommendedStage: ProgressionStage,
        isReadyToAdvance: Bool,
        shouldRegress: Bool,
        isDeloadWeek: Bool,
        weeksTendonPrepElapsed: Int,
        tier4Unlocked: Bool,
        rollingCompletionRate: Double,
        rollingAverageFormScore: Double,
        rollingAverageRPE: Double? = nil,
        rollingSnoozeRate: Double,
        consecutiveMissedDays: Int,
        unmetCriteria: [String] = [],
        summary: String
    ) {
        self.currentStage = currentStage
        self.recommendedStage = recommendedStage
        self.isReadyToAdvance = isReadyToAdvance
        self.shouldRegress = shouldRegress
        self.isDeloadWeek = isDeloadWeek
        self.weeksTendonPrepElapsed = weeksTendonPrepElapsed
        self.tier4Unlocked = tier4Unlocked
        self.rollingCompletionRate = rollingCompletionRate
        self.rollingAverageFormScore = rollingAverageFormScore
        self.rollingAverageRPE = rollingAverageRPE
        self.rollingSnoozeRate = rollingSnoozeRate
        self.consecutiveMissedDays = consecutiveMissedDays
        self.unmetCriteria = unmetCriteria
        self.summary = summary
    }
}

/// Action recommended by `LockPolicyEvaluating` for the current timestamp.
public enum LockAction: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case none
    case headsUp
    case engageLock
    case deferred
}

/// Explanation for why a scheduled lock was deferred rather than engaged.
public enum LockDeferralReason: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case outsideActiveHours
    case activeCallOrCamera
    case calendarMeeting
    case snoozed
    case cooldownActive
}

/// Scheduling decision returned by `LockPolicyEvaluating.evaluateSchedule(...)`.
public struct LockScheduleDecision: Codable, Sendable, Equatable {
    public let action: LockAction
    public let sessionKind: SessionKind?
    public let nextTriggerDate: Date?
    public let headsUpLeadSeconds: TimeInterval
    public let deferralReason: LockDeferralReason?
    public let strictness: LockStrictness
    public let freeSnoozesRemainingToday: Int
    public let pendingDebtMinutes: Int
    public let message: String

    public init(
        action: LockAction,
        sessionKind: SessionKind? = nil,
        nextTriggerDate: Date? = nil,
        headsUpLeadSeconds: TimeInterval = 120,
        deferralReason: LockDeferralReason? = nil,
        strictness: LockStrictness,
        freeSnoozesRemainingToday: Int,
        pendingDebtMinutes: Int,
        message: String
    ) {
        self.action = action
        self.sessionKind = sessionKind
        self.nextTriggerDate = nextTriggerDate
        self.headsUpLeadSeconds = headsUpLeadSeconds
        self.deferralReason = deferralReason
        self.strictness = strictness
        self.freeSnoozesRemainingToday = freeSnoozesRemainingToday
        self.pendingDebtMinutes = pendingDebtMinutes
        self.message = message
    }
}

/// Type of deferral, substitution, or override requested by the user during a lock.
public enum SnoozeRequestKind: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case freeOrDebtSnooze
    case debtOnlyOverride
    case activeRecoverySwap
    case emergencyEscape
}

/// Result of processing a snooze, debt override, active-recovery swap, or emergency escape request.
public struct SnoozeOutcome: Codable, Sendable, Equatable {
    public let granted: Bool
    public let deferralDurationMinutes: Int
    public let usedFreeSnooze: Bool
    public let addedDebtMinutes: Int
    public let newTotalDebtMinutes: Int
    public let freeSnoozesRemainingToday: Int
    public let requiresHoldSeconds: Int
    public let requiresReasonTag: Bool
    public let swappedToActiveRecovery: Bool
    public let denialReason: String?
    public let message: String

    public init(
        granted: Bool,
        deferralDurationMinutes: Int = 0,
        usedFreeSnooze: Bool = false,
        addedDebtMinutes: Int = 0,
        newTotalDebtMinutes: Int = 0,
        freeSnoozesRemainingToday: Int = 0,
        requiresHoldSeconds: Int = 0,
        requiresReasonTag: Bool = false,
        swappedToActiveRecovery: Bool = false,
        denialReason: String? = nil,
        message: String
    ) {
        self.granted = granted
        self.deferralDurationMinutes = deferralDurationMinutes
        self.usedFreeSnooze = usedFreeSnooze
        self.addedDebtMinutes = addedDebtMinutes
        self.newTotalDebtMinutes = newTotalDebtMinutes
        self.freeSnoozesRemainingToday = freeSnoozesRemainingToday
        self.requiresHoldSeconds = requiresHoldSeconds
        self.requiresReasonTag = requiresReasonTag
        self.swappedToActiveRecovery = swappedToActiveRecovery
        self.denialReason = denialReason
        self.message = message
    }
}

/// Signed cross-device proof written to CloudKit upon verified workout completion
/// to unlock macOS and iOS shields consistently.
public struct WorkoutCompletionToken: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let sessionId: UUID
    public let kind: SessionKind
    public let stage: ProgressionStage
    public let completedAt: Date
    public let validUntil: Date
    public let sourceDeviceName: String
    public let verifiedDurationSeconds: Int
    public let averageFusedScore: Double
    public let sensorMode: SensorMode
    public let signature: String

    public init(
        id: UUID = UUID(),
        sessionId: UUID,
        kind: SessionKind,
        stage: ProgressionStage,
        completedAt: Date,
        validUntil: Date,
        sourceDeviceName: String,
        verifiedDurationSeconds: Int,
        averageFusedScore: Double,
        sensorMode: SensorMode,
        signature: String
    ) {
        self.id = id
        self.sessionId = sessionId
        self.kind = kind
        self.stage = stage
        self.completedAt = completedAt
        self.validUntil = validUntil
        self.sourceDeviceName = sourceDeviceName
        self.verifiedDurationSeconds = verifiedDurationSeconds
        self.averageFusedScore = averageFusedScore
        self.sensorMode = sensorMode
        self.signature = signature
    }
}
