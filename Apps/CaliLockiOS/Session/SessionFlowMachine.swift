import CaliLockCore
import Foundation

// MARK: - State

/// How the running session was entered.
public enum SessionPath: Equatable, Sendable {
    case surface(SessionSurface)
    /// The gentle path: an Active Recovery mobility session, no debt added.
    case gentle

    public var isGentle: Bool { self == .gentle }
}

/// The Choose screen: one plan per surface, with the one the user has selected.
public struct ChooseContext: Equatable, Sendable {
    public var kind: SessionKind
    public var plans: [SessionSurface: WorkoutPlan]
    public var selected: SessionSurface
    /// Whether this choice was forced by an engaged lock (true) or started before locking (false).
    public var fromLock: Bool
    /// `true` when entered voluntarily from Today ("Start now"), allowing a free Back/Cancel without snoozing.
    public var isVoluntary: Bool

    public init(
        kind: SessionKind,
        plans: [SessionSurface: WorkoutPlan],
        selected: SessionSurface,
        fromLock: Bool,
        isVoluntary: Bool = false
    ) {
        self.kind = kind
        self.plans = plans
        self.selected = selected
        self.fromLock = fromLock
        self.isVoluntary = isVoluntary
    }

    public var selectedPlan: WorkoutPlan? { plans[selected] }
}

/// A session in progress.
public struct ActiveSession: Equatable, Sendable {
    public var plan: WorkoutPlan
    public var path: SessionPath
    public var stationIndex: Int
    public var phaseStartedAt: Date
    public let startedAt: Date
    public var repsByStation: [Int]
    public var formScores: [Double]
    public var heartRateSamples: [Double]
    public var snoozeCount: Int
    public var fromLock: Bool

    public var station: WorkoutStation { plan.stations[stationIndex] }
    public var nextStation: WorkoutStation? {
        stationIndex + 1 < plan.stations.count ? plan.stations[stationIndex + 1] : nil
    }
    public var currentReps: Int { repsByStation[stationIndex] }
    public var latestHeartRate: Int? { heartRateSamples.last.map { Int($0.rounded()) } }
}

/// What the Finish screen shows.
public struct FinishSummary: Equatable, Sendable {
    public let token: WorkoutCompletionToken
    public let kind: SessionKind
    public let path: SessionPath
    public let durationSeconds: Int
    public let totalReps: Int
    /// Mean camera form score when form was measured, or `nil` when no pose reps/samples were measured.
    public let averageFormScore: Double?
    public let averageHeartRate: Int?
    public let debtBefore: Int
    public let debtAfter: Int
    public let dayNumber: Int
    public let unlockedLock: Bool

    public var debtPaid: Int { max(0, debtBefore - debtAfter) }
}

/// Where the phone is in the lock → reset → unlock loop.
public enum SessionFlowState: Equatable, Sendable {
    case today
    /// The two-minute heads-up before a lock.
    case headsUp(lockAt: Date, kind: SessionKind)
    /// The shield is up.
    case shielded(since: Date, kind: SessionKind)
    case choosing(ChooseContext)
    case working(ActiveSession)
    case resting(ActiveSession)
    case finished(FinishSummary)

    public var activeSession: ActiveSession? {
        switch self {
        case let .working(session), let .resting(session): session
        default: nil
        }
    }
}

// MARK: - Events & effects

public enum SessionEvent: Equatable, Sendable {
    /// A fresh `LockPolicyEngine.evaluateSchedule` result.
    case scheduleEvaluated(LockScheduleDecision)
    /// "Start now" on Today: a voluntary reset, no lock involved.
    case startNow
    /// "Start reset" on the heads-up or the shield.
    case startReset
    case select(SessionSurface)
    case begin
    /// Return to Today from a voluntary "Start now" Choose screen without snoozing or adding debt.
    case cancelChoose
    /// "Sore or low energy? Go gentle" on Choose.
    case goGentle
    /// "Sore? Swap to active recovery" during work or rest.
    case swapToActiveRecovery
    case snooze
    /// Strict-stage (Resilience / Mastery) debt-only override with an explicit reason tag.
    case debtOverride(reasonTag: String)
    /// Clock tick: advances work → rest → next station → finish.
    case tick
    case repCounted(formScore: Double)
    case heartRate(Double)
    case finishAcknowledged
    /// A verified completion token from the other device cleared the lock until `until`.
    case remoteUnlock(until: Date)
    /// The DeviceActivity monitor raised the shield while the app was not running.
    case lockRaisedElsewhere(since: Date, kind: SessionKind)
}

public enum SessionEffect: Equatable, Sendable {
    case engageShield
    case clearShield
    case publishToken(WorkoutCompletionToken)
    case persistProfile
    /// Re-plan DeviceActivity slots (after a snooze or a finished session).
    case reschedule
    case startCamera(exerciseId: String)
    case stopCamera
    case message(String)
}

// MARK: - Machine

/// The iPhone session flow as a pure state machine:
/// today → heads-up → shield → choose → work ↔ rest → finish → today, plus the gentle path and snoozes.
///
/// Snoozes, debt and the gentle swap go through `LockPolicyEngine`; plans come from `ProgressionEngine`;
/// completion goes through `LockPolicyEngine.recordCompletion`, which signs the unlock token. The machine does
/// no I/O: it returns effects for the app to perform.
public struct SessionFlowMachine: Sendable {
    public private(set) var state: SessionFlowState = .today
    public private(set) var profile: UserProgressionProfile
    public private(set) var snoozedUntil: Date?
    /// Clearance horizon from a completion token earned on either device (`notBefore` floor).
    public private(set) var remoteClearedUntil: Date?
    public private(set) var lastSessionEndedAt: Date?
    public private(set) var lockEngagedAt: Date?
    /// The most recent denial or confirmation from the policy engine.
    public private(set) var lastMessage: String?
    public private(set) var snoozesThisLock = 0

    public let catalog: CalisthenicsCatalog
    public let deviceName: String
    private let policy: LockPolicyEngine
    private let progression: ProgressionEngine
    private let calendar: Calendar

    public init(
        profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        deviceName: String,
        calendar: Calendar = .current,
        progression: ProgressionEngine = ProgressionEngine(),
        lastSessionEndedAt: Date? = nil,
        snoozedUntil: Date? = nil,
        remoteClearedUntil: Date? = nil
    ) {
        self.profile = profile
        self.lastSessionEndedAt = lastSessionEndedAt
        self.snoozedUntil = snoozedUntil
        self.remoteClearedUntil = remoteClearedUntil
        self.catalog = catalog
        self.deviceName = deviceName
        self.calendar = calendar
        self.progression = progression
        self.policy = LockPolicyEngine(progressionEngine: progression, calendar: calendar)
    }

    // MARK: Derived

    /// "Day 9": days since the profile started, counting the first day as 1.
    public func dayNumber(at now: Date) -> Int {
        let start = calendar.startOfDay(for: profile.startedAt)
        let today = calendar.startOfDay(for: now)
        return max(1, (calendar.dateComponents([.day], from: start, to: today).day ?? 0) + 1)
    }

    public func freeSnoozesRemaining(at now: Date) -> Int {
        decision(at: now, isInCall: false).freeSnoozesRemainingToday
    }

    /// The policy engine's view of what happens next.
    public func decision(at now: Date, isInCall: Bool) -> LockScheduleDecision {
        policy.evaluateSchedule(
            for: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil,
            notBefore: remoteClearedUntil,
            isInActiveCallOrMeeting: isInCall,
            calendar: calendar
        )
    }

    /// Applies any progression or missed-day regression updates due as of `now`.
    /// Returns `true` when `profile` changed and should be persisted.
    @discardableResult
    public mutating func refreshProgression(at now: Date) -> Bool {
        let updated = progression.applyProgressionUpdate(to: profile, asOf: now, calendar: calendar)
        guard updated != profile else { return false }
        profile = updated
        return true
    }

    /// Reconciles in-memory state with updates written by the Screen Time extensions (`ShieldAction` /
    /// `DeviceActivityMonitor`) so extension snoozes, debt entries, and cleared shields are never clobbered.
    @discardableResult
    public mutating func adoptSharedState(
        profile storedProfile: UserProgressionProfile?,
        sharedState: SharedLockState?,
        now: Date
    ) -> [SessionEffect] {
        var effects: [SessionEffect] = []
        if let storedProfile, storedProfile.history.count >= profile.history.count {
            profile = storedProfile
        }
        if refreshProgression(at: now) {
            effects.append(.persistProfile)
        }
        guard let sharedState else { return effects }

        if let cleared = sharedState.clearedUntil {
            remoteClearedUntil = max(remoteClearedUntil ?? cleared, cleared)
        }
        if let sharedSnooze = sharedState.snoozedUntil, sharedSnooze > now {
            snoozedUntil = max(snoozedUntil ?? sharedSnooze, sharedSnooze)
        }

        if let engagedAt = sharedState.lockEngagedAt, sharedState.shouldEngage(at: now) {
            effects += send(.lockRaisedElsewhere(since: engagedAt, kind: sharedState.upcomingKind), now: now)
        } else if sharedState.lockEngagedAt == nil {
            // Extension snoozed or a completion token cleared the lock while the app was backgrounded.
            if case .shielded = state {
                state = .today
                lockEngagedAt = nil
                snoozesThisLock = 0
            } else if case .headsUp = state, !sharedState.shouldEngage(at: now) {
                state = .today
                lockEngagedAt = nil
            }
        }
        return effects
    }

    /// Evaluates the schedule and feeds the decision through the machine.
    public mutating func evaluate(now: Date, isInCall: Bool = false) -> [SessionEffect] {
        send(.scheduleEvaluated(decision(at: now, isInCall: isInCall)), now: now)
    }

    // MARK: Transitions

    public mutating func send(_ event: SessionEvent, now: Date) -> [SessionEffect] {
        switch (state, event) {
        case let (.today, .scheduleEvaluated(decision)), let (.headsUp, .scheduleEvaluated(decision)):
            return applySchedule(decision, now: now)

        case let (.today, .lockRaisedElsewhere(since, kind)), let (.headsUp, .lockRaisedElsewhere(since, kind)):
            state = .shielded(since: since, kind: kind)
            lockEngagedAt = since
            snoozesThisLock = 0
            return []

        case (.today, .startNow):
            state = .choosing(makeChooseContext(kind: voluntaryKind(at: now), fromLock: false, isVoluntary: true, now: now))
            return []

        case let (.headsUp(_, kind), .startReset), let (.shielded(_, kind), .startReset):
            let fromLock: Bool
            if case .shielded = state { fromLock = true } else { fromLock = false }
            state = .choosing(makeChooseContext(kind: kind, fromLock: fromLock, isVoluntary: false, now: now))
            return []

        case (.choosing(let context), .cancelChoose) where context.isVoluntary:
            state = .today
            return []

        case (.choosing(var context), .select(let surface)):
            context.selected = surface
            state = .choosing(context)
            return []

        case (.choosing(let context), .begin):
            guard let plan = context.selectedPlan, !plan.stations.isEmpty else { return [] }
            return startSession(plan: plan, path: .surface(context.selected), fromLock: context.fromLock, now: now)

        case (.today, .goGentle):
            return swapToGentle(fromLock: false, snoozes: 0, now: now)

        case (.choosing(let context), .goGentle):
            return swapToGentle(fromLock: context.fromLock, snoozes: snoozesThisLock, now: now)

        case (.working(let session), .swapToActiveRecovery), (.resting(let session), .swapToActiveRecovery):
            guard !session.path.isGentle else { return [] }
            return swapToGentle(fromLock: session.fromLock, snoozes: session.snoozeCount, now: now)

        case (.headsUp, .snooze), (.shielded, .snooze):
            return snooze(request: .freeOrDebtSnooze, reasonTag: nil, now: now)

        case (.choosing(let context), .snooze) where !context.isVoluntary:
            return snooze(request: .freeOrDebtSnooze, reasonTag: nil, now: now)

        case (.headsUp, .debtOverride(let tag)), (.shielded, .debtOverride(let tag)):
            return snooze(request: .debtOnlyOverride, reasonTag: tag, now: now)

        case (.choosing(let context), .debtOverride(let tag)) where !context.isVoluntary:
            return snooze(request: .debtOnlyOverride, reasonTag: tag, now: now)

        case (.working(let session), .tick), (.resting(let session), .tick):
            return advance(session, now: now)

        case (.working(var session), .repCounted(let score)):
            session.repsByStation[session.stationIndex] += 1
            if score.isFinite { session.formScores.append(min(1, max(0, score))) }
            state = .working(session)
            return []

        case (.working(var session), .heartRate(let bpm)), (.resting(var session), .heartRate(let bpm)):
            guard bpm.isFinite, bpm > 30, bpm < 230 else { return [] }
            session.heartRateSamples.append(bpm)
            if case .working = state { state = .working(session) } else { state = .resting(session) }
            return []

        case (.finished, .finishAcknowledged):
            state = .today
            return [.reschedule]

        case let (.today, .remoteUnlock(until)),
             let (.headsUp, .remoteUnlock(until)),
             let (.shielded, .remoteUnlock(until)),
             let (.choosing, .remoteUnlock(until)),
             let (.finished, .remoteUnlock(until)):
            remoteClearedUntil = max(remoteClearedUntil ?? until, until)
            snoozedUntil = nil
            lockEngagedAt = nil
            snoozesThisLock = 0
            if case .finished = state {
                // Keep the local Finish screen visible while recording the remote clearance.
            } else {
                state = .today
            }
            return [.clearShield, .reschedule]

        case let (.working, .remoteUnlock(until)), let (.resting, .remoteUnlock(until)):
            // Keep the session running (they started it), just lift the shield and record clearance.
            remoteClearedUntil = max(remoteClearedUntil ?? until, until)
            snoozedUntil = nil
            lockEngagedAt = nil
            return [.clearShield, .reschedule]

        default:
            return []
        }
    }

    // MARK: Helpers

    private mutating func applySchedule(_ decision: LockScheduleDecision, now: Date) -> [SessionEffect] {
        switch decision.action {
        case .headsUp:
            state = .headsUp(
                lockAt: decision.nextTriggerDate ?? now.addingTimeInterval(LockPolicyEngine.headsUpLeadSeconds),
                kind: decision.sessionKind ?? .anchor
            )
            return []
        case .engageLock:
            state = .shielded(since: now, kind: decision.sessionKind ?? .anchor)
            lockEngagedAt = now
            snoozesThisLock = 0
            return [.engageShield]
        case .none, .deferred:
            if case .headsUp = state { state = .today }
            return []
        }
    }

    private func voluntaryKind(at now: Date) -> SessionKind {
        let anchoredToday = profile.history.contains {
            $0.completed && !$0.usedEmergencyOverride && ($0.kind == .anchor || $0.kind == .activeRecovery)
                && calendar.isDate($0.date, inSameDayAs: now)
        }
        return anchoredToday ? .exerciseSnack : .anchor
    }

    private func makeChooseContext(kind: SessionKind, fromLock: Bool, isVoluntary: Bool, now: Date) -> ChooseContext {
        let base = progression.generateWorkoutPlan(kind: kind, for: profile, catalog: catalog, asOf: now, calendar: calendar)
        var plans: [SessionSurface: WorkoutPlan] = [:]
        for surface in SessionSurface.allCases {
            plans[surface] = SessionPlanVariants.plan(base, for: surface, catalog: catalog)
        }
        return ChooseContext(kind: kind, plans: plans, selected: .floor, fromLock: fromLock, isVoluntary: isVoluntary)
    }

    private mutating func startSession(plan: WorkoutPlan, path: SessionPath, fromLock: Bool, now: Date) -> [SessionEffect] {
        let session = ActiveSession(
            plan: plan,
            path: path,
            stationIndex: 0,
            phaseStartedAt: now,
            startedAt: now,
            repsByStation: Array(repeating: 0, count: plan.stations.count),
            formScores: [],
            heartRateSamples: [],
            snoozeCount: snoozesThisLock,
            fromLock: fromLock
        )
        state = .working(session)
        return [.startCamera(exerciseId: session.station.exerciseId)]
    }

    private mutating func swapToGentle(fromLock: Bool, snoozes: Int, now: Date) -> [SessionEffect] {
        let (outcome, updated) = policy.handleSnoozeOrOverride(
            request: .activeRecoverySwap, reasonTag: nil, for: profile, now: now, calendar: calendar
        )
        lastMessage = outcome.message
        guard outcome.granted else { return [.message(outcome.denialReason ?? outcome.message)] }
        profile = updated
        let plan = policy.activeRecoverySubstitution(for: profile, catalog: catalog, asOf: now, calendar: calendar)
        guard !plan.stations.isEmpty else { return [.message(outcome.message)] }
        snoozesThisLock = snoozes
        var effects = startSession(plan: plan, path: .gentle, fromLock: fromLock, now: now)
        effects.append(.message(outcome.message))
        return effects
    }

    private mutating func snooze(request: SnoozeRequestKind, reasonTag: String?, now: Date) -> [SessionEffect] {
        let (outcome, updated) = policy.handleSnoozeOrOverride(
            request: request, reasonTag: reasonTag, for: profile, now: now, calendar: calendar
        )
        lastMessage = outcome.message
        guard outcome.granted else {
            return [.message(outcome.denialReason ?? outcome.message)]
        }
        profile = updated
        let rawUntil = now.addingTimeInterval(TimeInterval(outcome.deferralDurationMinutes * 60))
        snoozedUntil = Date(timeIntervalSinceReferenceDate: floor(rawUntil.timeIntervalSinceReferenceDate))
        snoozesThisLock += 1
        lockEngagedAt = nil
        state = .today
        return [.clearShield, .persistProfile, .reschedule, .message(outcome.message)]
    }

    private mutating func advance(_ session: ActiveSession, now: Date) -> [SessionEffect] {
        var session = session
        var resting: Bool
        if case .resting = state { resting = true } else { resting = false }
        var effects: [SessionEffect] = []

        // Loop so a long gap (app suspended) catches up in one tick.
        while true {
            let station = session.station
            let elapsed = now.timeIntervalSince(session.phaseStartedAt)
            if !resting {
                guard elapsed >= TimeInterval(station.workSeconds) else { break }
                let workEnd = session.phaseStartedAt.addingTimeInterval(TimeInterval(station.workSeconds))
                if station.restSeconds > 0 && session.nextStation != nil {
                    resting = true
                    session.phaseStartedAt = workEnd
                } else if session.nextStation != nil {
                    session.stationIndex += 1
                    session.phaseStartedAt = workEnd
                    effects.append(.startCamera(exerciseId: session.station.exerciseId))
                } else {
                    return effects + finish(session, now: now)
                }
            } else {
                guard elapsed >= TimeInterval(station.restSeconds) else { break }
                let restEnd = session.phaseStartedAt.addingTimeInterval(TimeInterval(station.restSeconds))
                guard session.nextStation != nil else { return effects + finish(session, now: now) }
                session.stationIndex += 1
                session.phaseStartedAt = restEnd
                resting = false
                effects.append(.startCamera(exerciseId: session.station.exerciseId))
            }
        }
        state = resting ? .resting(session) : .working(session)
        return effects
    }

    private mutating func finish(_ session: ActiveSession, now: Date) -> [SessionEffect] {
        // The flow skips the rest after the last station, so credit it: the plan's time was all spent moving.
        let skippedFinalRest = session.plan.stations.last?.restSeconds ?? 0
        let duration = max(0, Int(now.timeIntervalSince(session.startedAt).rounded()) + skippedFinalRest)
        let formMeasured = !session.formScores.isEmpty
        let measuredForm: Double? = formMeasured
            ? session.formScores.reduce(0, +) / Double(session.formScores.count)
            : nil
        let averageHR = session.heartRateSamples.isEmpty
            ? nil
            : Int((session.heartRateSamples.reduce(0, +) / Double(session.heartRateSamples.count)).rounded())
        let sensorMode: SensorMode = {
            if formMeasured {
                return session.heartRateSamples.isEmpty ? .poseOnly : .bothActive
            }
            return session.heartRateSamples.isEmpty ? .degradedUnavailable : .watchOnly
        }()
        let entry = SessionLogEntry(
            date: now,
            kind: session.plan.kind,
            stageAtSession: session.plan.stage,
            exerciseIds: session.plan.stations.map(\.exerciseId),
            patternsWorked: Self.patternsWorked(by: session.plan),
            durationSeconds: duration,
            completed: true,
            averageFormScore: measuredForm ?? 0,
            formMeasured: formMeasured,
            averageFusedScore: measuredForm ?? 0,
            snoozeCountBeforeCompletion: session.snoozeCount,
            usedActiveRecoverySwap: session.path.isGentle
        )
        let debtBefore = profile.exerciseDebtMinutes
        let (token, recorded) = policy.recordCompletion(
            entry: entry,
            for: profile,
            sourceDeviceName: deviceName,
            sensorMode: sensorMode,
            now: now
        )
        let progressed = progression.applyProgressionUpdate(to: recorded, asOf: now, calendar: calendar)
        profile = progressed
        lastSessionEndedAt = now
        remoteClearedUntil = max(remoteClearedUntil ?? token.validUntil, token.validUntil)
        snoozedUntil = nil
        let wasLocked = lockEngagedAt != nil || session.fromLock
        lockEngagedAt = nil
        snoozesThisLock = 0
        state = .finished(FinishSummary(
            token: token,
            kind: session.plan.kind,
            path: session.path,
            durationSeconds: duration,
            totalReps: session.repsByStation.reduce(0, +),
            averageFormScore: measuredForm,
            averageHeartRate: averageHR,
            debtBefore: debtBefore,
            debtAfter: progressed.exerciseDebtMinutes,
            dayNumber: dayNumber(at: now),
            unlockedLock: wasLocked
        ))
        return [.stopCamera, .publishToken(token), .clearShield, .persistProfile, .reschedule]
    }
}

extension SessionFlowMachine {
    /// The patterns a finished plan logs, which start their 48 h recovery. For an anchor that's only the patterns
    /// the engine scheduled: Ignition's gentle top-up moves (and a standing swap's march) don't shift the split.
    static func patternsWorked(by plan: WorkoutPlan) -> [MovementPattern] {
        let done = Set(plan.stations.map(\.pattern))
        let logged = plan.kind == .anchor ? done.intersection(plan.scheduledPatterns) : done
        return logged.sorted { $0.rawValue < $1.rawValue }
    }
}
