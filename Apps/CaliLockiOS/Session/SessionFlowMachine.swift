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
    public var isVoluntary: Bool = false
    public var isPaused: Bool = false
    public var pausedAt: Date? = nil
    /// Latest live `HybridFusionEngine` snapshot for the active work station, if camera or Watch telemetry is streaming.
    public var latestFusion: FusionSnapshot? = nil
    /// Sampled fused effort scores (`S` in `0...1`) recorded while sensors were active.
    public var fusedScores: [Double] = []
    /// Distinct non-degraded sensor modes observed during the session.
    public var observedSensorModes: Set<SensorMode> = []
    /// `true` once the current work station has received at least one live pose or Watch sample.
    public var hasSensorInputThisStation: Bool = false
    /// Fallback work seconds credited when hardware camera is unavailable and Watch telemetry drops out.
    public var degradedFallbackWorkSeconds: Int = 0
    /// `true` while the station is actively counting down on hardware-unavailable fallback ticks.
    public var isUsingDegradedTimerFallback: Bool = false

    public var station: WorkoutStation { plan.stations[stationIndex] }
    public var nextStation: WorkoutStation? {
        stationIndex + 1 < plan.stations.count ? plan.stations[stationIndex + 1] : nil
    }
    public var currentReps: Int { repsByStation[stationIndex] }
    public var latestHeartRate: Int? { heartRateSamples.last.map { Int($0.rounded()) } }

    /// Elapsed seconds in the current phase, frozen at `pausedAt` while paused.
    public func phaseElapsed(at now: Date) -> TimeInterval {
        let reference = isPaused ? (pausedAt ?? now) : now
        return max(0, reference.timeIntervalSince(phaseStartedAt))
    }

    /// `true` when this work station is actively gated by `HybridFusionEngine` (locked session with live sensor input).
    public var isSensorGated: Bool {
        !isVoluntary && hasSensorInputThisStation && latestFusion != nil
    }

    /// Credited work seconds for the progress strip: verified sensor seconds (plus hardware-unavailable fallback)
    /// when sensor-gated, or wall-clock `phaseElapsed(at:)` otherwise.
    public func workElapsedSeconds(at now: Date) -> TimeInterval {
        if isSensorGated, let fusion = latestFusion {
            return fusion.elapsedValidSeconds + TimeInterval(degradedFallbackWorkSeconds)
        }
        return phaseElapsed(at: now)
    }

    /// Remaining work seconds in the current station, aligned with the actual completion gate.
    public func workRemainingSeconds(at now: Date) -> Int {
        if isSensorGated, let fusion = latestFusion {
            let credited = Int(floor(fusion.elapsedValidSeconds)) + degradedFallbackWorkSeconds
            return max(0, station.workSeconds - credited)
        }
        return max(0, station.workSeconds - Int(phaseElapsed(at: now)))
    }

    /// `true` when the station's valid-time target is met but rolling effort score is still below the 72% threshold.
    public var isHoldingForEffortThreshold: Bool {
        guard isSensorGated, let fusion = latestFusion else { return false }
        return fusion.sensorMode != .degradedUnavailable
            && !fusion.isUnlockThresholdMet
            && fusion.elapsedValidSeconds >= fusion.targetDurationSeconds
    }

    /// `true` when verified time accumulation is paused waiting for camera visibility or active Watch motion.
    public var isTimerPausedForSensorVerification: Bool {
        guard isSensorGated, let fusion = latestFusion, !isUsingDegradedTimerFallback else { return false }
        return fusion.sensorMode == .degradedUnavailable
            || (fusion.sensorMode == .watchOnly && fusion.isStationaryHRSpoofSuspected)
    }
}

/// What the Finish screen shows.
public struct FinishSummary: Equatable, Sendable {
    public let entryId: UUID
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
    public var reportedRPE: Int?
    public let stations: [WorkoutStation]
    public let repsByStation: [Int]

    public init(
        entryId: UUID = UUID(),
        token: WorkoutCompletionToken,
        kind: SessionKind,
        path: SessionPath,
        durationSeconds: Int,
        totalReps: Int,
        averageFormScore: Double?,
        averageHeartRate: Int?,
        debtBefore: Int,
        debtAfter: Int,
        dayNumber: Int,
        unlockedLock: Bool,
        reportedRPE: Int? = nil,
        stations: [WorkoutStation] = [],
        repsByStation: [Int] = []
    ) {
        self.entryId = entryId
        self.token = token
        self.kind = kind
        self.path = path
        self.durationSeconds = durationSeconds
        self.totalReps = totalReps
        self.averageFormScore = averageFormScore
        self.averageHeartRate = averageHeartRate
        self.debtBefore = debtBefore
        self.debtAfter = debtAfter
        self.dayNumber = dayNumber
        self.unlockedLock = unlockedLock
        self.reportedRPE = reportedRPE
        self.stations = stations
        self.repsByStation = repsByStation
    }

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
    /// Start a voluntary anchor specifically to pay back carried exercise debt.
    case startDebtPayback
    /// "Start reset" on the heads-up or the shield.
    case startReset
    case select(SessionSurface)
    case begin
    /// Return to Today from a voluntary "Start now" Choose screen without snoozing or adding debt.
    case cancelChoose
    /// "Sore or low energy? Go gentle" on Choose or Today.
    case goGentle
    /// "Sore? Swap to active recovery" during work or rest.
    case swapToActiveRecovery
    /// Pause or resume the running work/rest timer.
    case togglePause
    /// Skip remaining rest (always allowed) or skip a voluntary work station.
    case skipPhase
    /// Exit a voluntary session early without penalty or debt.
    case endVoluntarySession
    /// Manual rep tap when the camera is off or occluded.
    case manualRep
    /// Log session RPE (1...10) on Finish.
    case logRPE(Int)
    /// Proactive pause from Today (never counts as a snooze).
    case startPause(minutes: Int)
    /// Resume an active proactive pause early.
    case resumePauseEarly
    /// Interactive preview of the shield/lock screen from Settings.
    case previewLock
    /// Dismiss a preview lock without snoozing or adding debt.
    case dismissPreviewLock
    case snooze
    /// Strict-stage (Resilience / Mastery) debt-only override with an explicit reason tag.
    case debtOverride(reasonTag: String)
    /// Clock tick: advances work → rest → next station → finish.
    case tick
    case repCounted(formScore: Double)
    case heartRate(Double)
    /// Live Vision pose evaluation result feeding `HybridFusionEngine`.
    case poseFrame(PoseFrameResult)
    /// Live Apple Watch telemetry packet (from HealthKit Workout Mirroring) feeding `HybridFusionEngine`.
    case watchSample(WatchTelemetrySample)
    /// Updated camera hardware/permission availability from `PoseSessionDriver`.
    case cameraAvailabilityChanged(available: Bool)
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
    /// Re-plan DeviceActivity slots (after a snooze, pause, settings change, or finished session).
    case reschedule
    case startCamera(exerciseId: String)
    case stopCamera
    case message(String)
}

// MARK: - Machine

/// The iPhone session flow as a pure state machine:
/// today → heads-up → shield → choose → work ↔ rest → finish → today, plus the gentle path, pauses and snoozes.
public struct SessionFlowMachine: Sendable {
    public private(set) var state: SessionFlowState = .today
    public private(set) var profile: UserProgressionProfile
    public private(set) var pauseLog: [PauseLogEntry]
    public private(set) var snoozedUntil: Date?
    /// Clearance horizon from a completion token earned on either device (`notBefore` floor).
    public private(set) var remoteClearedUntil: Date?
    public private(set) var lastSessionEndedAt: Date?
    public private(set) var lockEngagedAt: Date?
    /// True only when the user opened the Shield via Settings' "Test lock screen".
    public private(set) var isPreviewLock = false
    /// Default surface pre-selected when opening Choose.
    public var defaultSurface: SessionSurface = .floor
    /// The most recent denial or confirmation from the policy engine.
    public private(set) var lastMessage: String?
    public private(set) var snoozesThisLock = 0
    /// `true` when the iOS camera is denied or unavailable, allowing degraded fallback if Watch also drops out.
    public private(set) var isCameraUnavailable = false

    public let catalog: CalisthenicsCatalog
    public let deviceName: String
    private let policy: LockPolicyEngine
    private let progression: ProgressionEngine
    private let calendar: Calendar
    private var fusionEngine: HybridFusionEngine?

    public init(
        profile: UserProgressionProfile,
        catalog: CalisthenicsCatalog,
        deviceName: String,
        calendar: Calendar = .current,
        progression: ProgressionEngine = ProgressionEngine(),
        lastSessionEndedAt: Date? = nil,
        snoozedUntil: Date? = nil,
        remoteClearedUntil: Date? = nil,
        pauseLog: [PauseLogEntry] = [],
        defaultSurface: SessionSurface = .floor
    ) {
        self.profile = profile
        self.pauseLog = pauseLog
        self.defaultSurface = defaultSurface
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

    /// Whether a real (non-preview) lock is currently engaged.
    public var isLocked: Bool {
        switch state {
        case .shielded: return !isPreviewLock
        case let .choosing(context): return context.fromLock
        case let .working(session), let .resting(session): return session.fromLock
        default: return false
        }
    }

    /// "Day 9": days since the profile started, counting the first day as 1.
    public func dayNumber(at now: Date) -> Int {
        let start = calendar.startOfDay(for: profile.startedAt)
        let today = calendar.startOfDay(for: now)
        return max(1, (calendar.dateComponents([.day], from: start, to: today).day ?? 0) + 1)
    }

    public func freeSnoozesRemaining(at now: Date) -> Int {
        decision(at: now, isInCall: false).freeSnoozesRemainingToday
    }

    /// Combined clearance floor from cross-device unlock tokens and proactive pauses.
    public func effectiveNotBefore(at now: Date) -> Date? {
        let pauseFloor = PausePolicy.schedulingFloor(for: pauseLog, now: now)
        switch (remoteClearedUntil, pauseFloor) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    /// The policy engine's view of what happens next.
    public func decision(at now: Date, isInCall: Bool) -> LockScheduleDecision {
        policy.evaluateSchedule(
            for: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil,
            notBefore: effectiveNotBefore(at: now),
            isInActiveCallOrMeeting: isInCall,
            calendar: calendar
        )
    }

    public func activePause(at now: Date) -> PauseLogEntry? {
        PausePolicy.activePause(in: pauseLog, at: now)
    }

    public func pauseEligibility(at now: Date) -> PauseEligibility {
        PausePolicy.eligibility(
            for: profile,
            log: pauseLog,
            decision: decision(at: now, isInCall: false),
            isLocked: isLocked,
            now: now,
            calendar: calendar
        )
    }

    /// Preview of the next workout plan (for Today's upcoming row detail sheet).
    public func previewPlan(kind: SessionKind? = nil, surface: SessionSurface? = nil, at now: Date) -> WorkoutPlan {
        let targetKind = kind ?? voluntaryKind(at: now)
        return plan(kind: targetKind, surface: surface ?? defaultSurface, at: now)
    }

    // MARK: Profile mutations

    @discardableResult
    public mutating func updateActiveHours(_ schedule: ActiveHoursSchedule) -> Bool {
        guard !isLocked, profile.activeHours != schedule else { return false }
        profile.activeHours = schedule
        return true
    }

    @discardableResult
    public mutating func updateEquipment(_ mutate: (inout UserEquipmentConfig) -> Void) -> Bool {
        var updated = profile.equipment
        mutate(&updated)
        guard updated != profile.equipment else { return false }
        profile.equipment = updated
        return true
    }

    @discardableResult
    public mutating func updateRestingHeartRate(_ bpm: Double) -> Bool {
        let clamped = min(max(bpm.rounded(), 40), 110)
        guard profile.restingHeartRateBPM != clamped else { return false }
        profile.restingHeartRateBPM = clamped
        return true
    }

    @discardableResult
    public mutating func updateCustomSnackInterval(_ minutes: Int?) -> Bool {
        let clamped = minutes.map { min(max($0, 60), 90) }
        guard profile.customSnackIntervalMinutes != clamped else { return false }
        profile.customSnackIntervalMinutes = clamped
        return true
    }

    /// Logs or updates RPE (1...10) on any completed entry in history (Finish screen or Today detail sheet).
    @discardableResult
    public mutating func logRPE(for entryId: UUID, rpe: Int, now: Date) -> Bool {
        let clamped = min(max(rpe, 1), 10)
        guard let idx = profile.history.firstIndex(where: { $0.id == entryId }) else { return false }
        let old = profile.history[idx]
        guard old.reportedRPE != clamped else { return false }
        profile.history[idx] = SessionLogEntry(
            id: old.id,
            date: old.date,
            kind: old.kind,
            stageAtSession: old.stageAtSession,
            exerciseIds: old.exerciseIds,
            patternsWorked: old.patternsWorked,
            durationSeconds: old.durationSeconds,
            completed: old.completed,
            averageFormScore: old.averageFormScore,
            formMeasured: old.formMeasured,
            averageFusedScore: old.averageFusedScore,
            reportedRPE: clamped,
            snoozeCountBeforeCompletion: old.snoozeCountBeforeCompletion,
            usedActiveRecoverySwap: old.usedActiveRecoverySwap,
            usedEmergencyOverride: old.usedEmergencyOverride,
            overrideReason: old.overrideReason
        )
        _ = refreshProgression(at: now)
        if case var .finished(summary) = state, summary.entryId == entryId {
            summary.reportedRPE = clamped
            state = .finished(summary)
        }
        return true
    }

    /// Applies any progression or missed-day regression updates due as of `now`.
    /// Returns `true` when `profile` changed and should be persisted.
    @discardableResult
    public mutating func setPartnerPINEnabled(_ enabled: Bool) -> Bool {
        guard profile.partnerPINEnabled != enabled else { return false }
        profile.partnerPINEnabled = enabled
        return true
    }

    /// Merges a CloudKit `SyncedProfileSnapshot` from another device into `profile` without clobbering
    /// local workout history. Returns the merge result so the app can persist and reschedule if needed.
    @discardableResult
    public mutating func mergeRemoteProfile(
        _ remote: SyncedProfileSnapshot,
        localUpdatedAt: Date,
        now: Date
    ) -> ProfileMergeResult {
        let merged = ProfileSyncMerger.merge(local: profile, localUpdatedAt: localUpdatedAt, remote: remote)
        guard merged.changed else { return merged }
        profile = merged.profile
        _ = refreshProgression(at: now)
        return ProfileMergeResult(
            profile: profile,
            changed: true,
            adoptedRemoteSchedule: merged.adoptedRemoteSchedule
        )
    }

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
            isPreviewLock = false
            effects += send(.lockRaisedElsewhere(since: engagedAt, kind: sharedState.upcomingKind), now: now)
        } else if sharedState.lockEngagedAt == nil, !isPreviewLock {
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
            isPreviewLock = false
            state = .shielded(since: since, kind: kind)
            lockEngagedAt = since
            snoozesThisLock = 0
            return []

        case (.today, .previewLock):
            isPreviewLock = true
            state = .shielded(since: now, kind: voluntaryKind(at: now))
            return []

        case (.shielded, .dismissPreviewLock) where isPreviewLock:
            isPreviewLock = false
            state = .today
            return []

        case (.today, .startNow):
            endActivePause(reason: .sessionStarted, now: now)
            state = .choosing(makeChooseContext(kind: voluntaryKind(at: now), fromLock: false, isVoluntary: true, now: now))
            return []

        case (.today, .startDebtPayback):
            endActivePause(reason: .sessionStarted, now: now)
            state = .choosing(makeChooseContext(kind: .anchor, fromLock: false, isVoluntary: true, now: now))
            return []

        case let (.headsUp(_, kind), .startReset), let (.shielded(_, kind), .startReset):
            let wasPreview = isPreviewLock
            isPreviewLock = false
            let fromLock: Bool
            if case .shielded = state { fromLock = !wasPreview } else { fromLock = false }
            state = .choosing(makeChooseContext(kind: kind, fromLock: fromLock, isVoluntary: wasPreview, now: now))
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
            return startSession(
                plan: plan,
                path: .surface(context.selected),
                fromLock: context.fromLock,
                isVoluntary: context.isVoluntary,
                now: now
            )

        case (.today, .goGentle):
            endActivePause(reason: .sessionStarted, now: now)
            return swapToGentle(fromLock: false, isVoluntary: true, snoozes: 0, now: now)

        case (.choosing(let context), .goGentle):
            return swapToGentle(fromLock: context.fromLock, isVoluntary: context.isVoluntary, snoozes: snoozesThisLock, now: now)

        case (.working(let session), .swapToActiveRecovery), (.resting(let session), .swapToActiveRecovery):
            guard !session.path.isGentle else { return [] }
            return swapToGentle(fromLock: session.fromLock, isVoluntary: session.isVoluntary, snoozes: session.snoozeCount, now: now)

        case (.working(var session), .togglePause):
            if session.isPaused {
                let pausedFor = max(0, now.timeIntervalSince(session.pausedAt ?? now))
                session.phaseStartedAt = session.phaseStartedAt.addingTimeInterval(pausedFor)
                session.isPaused = false
                session.pausedAt = nil
                state = .working(session)
                return [.startCamera(exerciseId: session.station.exerciseId)]
            } else {
                session.isPaused = true
                session.pausedAt = now
                state = .working(session)
                return [.stopCamera]
            }

        case (.resting(var session), .togglePause):
            if session.isPaused {
                let pausedFor = max(0, now.timeIntervalSince(session.pausedAt ?? now))
                session.phaseStartedAt = session.phaseStartedAt.addingTimeInterval(pausedFor)
                session.isPaused = false
                session.pausedAt = nil
                state = .resting(session)
            } else {
                session.isPaused = true
                session.pausedAt = now
                state = .resting(session)
            }
            return []

        case (.resting(var session), .skipPhase):
            session.isPaused = false
            session.pausedAt = nil
            guard session.nextStation != nil else { return finish(session, now: now) }
            session.stationIndex += 1
            session.phaseStartedAt = now
            session.latestFusion = nil
            session.hasSensorInputThisStation = false
            session.degradedFallbackWorkSeconds = 0
            session.isUsingDegradedTimerFallback = false
            resetFusionEngine(for: session.station)
            state = .working(session)
            return [.startCamera(exerciseId: session.station.exerciseId)]

        case (.working(var session), .skipPhase) where session.isVoluntary:
            session.isPaused = false
            session.pausedAt = nil
            if session.nextStation != nil {
                session.stationIndex += 1
                session.phaseStartedAt = now
                session.latestFusion = nil
                session.hasSensorInputThisStation = false
                session.degradedFallbackWorkSeconds = 0
                session.isUsingDegradedTimerFallback = false
                resetFusionEngine(for: session.station)
                state = .working(session)
                return [.startCamera(exerciseId: session.station.exerciseId)]
            }
            return finish(session, now: now)

        case (.working(let session), .endVoluntarySession) where !session.fromLock,
             (.resting(let session), .endVoluntarySession) where !session.fromLock:
            fusionEngine = nil
            state = .today
            return [.stopCamera]

        case (.working(var session), .manualRep) where !session.isPaused:
            session.repsByStation[session.stationIndex] += 1
            state = .working(session)
            return []

        case let (.finished(summary), .logRPE(rpe)):
            guard logRPE(for: summary.entryId, rpe: rpe, now: now) else { return [] }
            return [.persistProfile]

        case let (.today, .startPause(minutes)):
            return startPause(minutes: minutes, now: now)

        case (.today, .resumePauseEarly):
            guard endActivePause(reason: .resumedEarly, now: now) else { return [] }
            return [.reschedule, .message("Schedule resumed.")]

        case (.headsUp, .snooze), (.shielded, .snooze):
            if isPreviewLock {
                isPreviewLock = false
                state = .today
                return [.message("Preview dismissed — no snooze spent.")]
            }
            return snooze(request: .freeOrDebtSnooze, reasonTag: nil, now: now)

        case (.choosing(let context), .snooze) where !context.isVoluntary:
            return snooze(request: .freeOrDebtSnooze, reasonTag: nil, now: now)

        case (.headsUp, .debtOverride(let tag)), (.shielded, .debtOverride(let tag)):
            if isPreviewLock {
                isPreviewLock = false
                state = .today
                return [.message("Preview dismissed — no debt added.")]
            }
            return snooze(request: .debtOnlyOverride, reasonTag: tag, now: now)

        case (.choosing(let context), .debtOverride(let tag)) where !context.isVoluntary:
            return snooze(request: .debtOnlyOverride, reasonTag: tag, now: now)

        case (.working(let session), .tick), (.resting(let session), .tick):
            guard !session.isPaused else { return [] }
            return advance(session, now: now)

        case (.working(var session), .repCounted(let score)) where !session.isPaused:
            session.repsByStation[session.stationIndex] += 1
            if score.isFinite { session.formScores.append(min(1, max(0, score))) }
            state = .working(session)
            return []

        case (.working(var session), .heartRate(let bpm)), (.resting(var session), .heartRate(let bpm)):
            guard bpm.isFinite, bpm > 30, bpm < 230 else { return [] }
            session.heartRateSamples.append(bpm)
            if case .working = state { state = .working(session) } else { state = .resting(session) }
            return []

        case (.working(var session), .poseFrame(let result)) where !session.isPaused:
            if fusionEngine == nil {
                resetFusionEngine(for: session.station)
            }
            if let snapshot = fusionEngine?.ingest(pose: result, watch: nil, at: now.timeIntervalSinceReferenceDate) {
                return applyFusion(snapshot, to: &session, now: now)
            }
            state = .working(session)
            return []

        case (.working(var session), .watchSample(let sample)):
            if sample.heartRateBPM.isFinite, sample.heartRateBPM > 30, sample.heartRateBPM < 230 {
                session.heartRateSamples.append(sample.heartRateBPM)
            }
            guard !session.isPaused else {
                state = .working(session)
                return []
            }
            if fusionEngine == nil {
                resetFusionEngine(for: session.station)
            }
            if let snapshot = fusionEngine?.ingest(pose: nil, watch: sample, at: now.timeIntervalSinceReferenceDate) {
                return applyFusion(snapshot, to: &session, now: now)
            }
            state = .working(session)
            return []

        case (.resting(var session), .watchSample(let sample)):
            if sample.heartRateBPM.isFinite, sample.heartRateBPM > 30, sample.heartRateBPM < 230 {
                session.heartRateSamples.append(sample.heartRateBPM)
            }
            state = .resting(session)
            return []

        case (.finished, .finishAcknowledged):
            state = .today
            return [.reschedule]

        case let (.today, .remoteUnlock(until)),
             let (.headsUp, .remoteUnlock(until)),
             let (.shielded, .remoteUnlock(until)),
             let (.choosing, .remoteUnlock(until)),
             let (.finished, .remoteUnlock(until)):
            isPreviewLock = false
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
            remoteClearedUntil = max(remoteClearedUntil ?? until, until)
            snoozedUntil = nil
            lockEngagedAt = nil
            return [.clearShield, .reschedule]

        case let (_, .cameraAvailabilityChanged(available)):
            isCameraUnavailable = !available
            return []

        default:
            return []
        }
    }

    // MARK: Helpers

    private mutating func startPause(minutes: Int, now: Date) -> [SessionEffect] {
        let currentDecision = decision(at: now, isInCall: false)
        let eligibility = PausePolicy.eligibility(
            for: profile,
            log: pauseLog,
            decision: currentDecision,
            isLocked: isLocked,
            now: now,
            calendar: calendar
        )
        guard eligibility.isAvailable else {
            let reasonText: String
            switch eligibility.unavailableReason {
            case .alreadyUsedToday: reasonText = "You already used today's pause."
            case .alreadyPaused: reasonText = "Schedule is already paused."
            case .outsideActiveHours: reasonText = "Outside active hours — no locks right now."
            case .snoozeActive: reasonText = "A snooze is already active."
            case .headsUpActive, .locked: reasonText = "Too close to the lock — start or snooze instead."
            case .tooLateToday: reasonText = "Not enough active hours left today to pause."
            case nil: reasonText = "Pause isn't available right now."
            }
            lastMessage = reasonText
            return [.message(reasonText)]
        }
        let chosen = eligibility.allowedDurationsMinutes.contains(minutes) ? minutes : eligibility.defaultDurationMinutes
        let entry = PauseLogEntry(
            startedAt: now,
            requestedMinutes: chosen,
            scheduledTriggerAtStart: currentDecision.nextTriggerDate
        )
        pauseLog = PausePolicy.pruned(pauseLog + [entry], now: now, calendar: calendar)
        let untilText = Self.shortTime(entry.scheduledEnd, calendar: calendar)
        let msg = "Locks paused until \(untilText)."
        lastMessage = msg
        return [.reschedule, .message(msg)]
    }

    @discardableResult
    private mutating func endActivePause(reason: PauseEndReason, now: Date) -> Bool {
        guard let idx = pauseLog.lastIndex(where: { $0.isActive(at: now) }) else { return false }
        pauseLog[idx].endedAt = now
        pauseLog[idx].endReason = reason
        return true
    }

    private static func shortTime(_ date: Date, calendar: Calendar) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }

    private mutating func applySchedule(_ decision: LockScheduleDecision, now: Date) -> [SessionEffect] {
        switch decision.action {
        case .headsUp:
            state = .headsUp(
                lockAt: decision.nextTriggerDate ?? now.addingTimeInterval(LockPolicyEngine.headsUpLeadSeconds),
                kind: decision.sessionKind ?? .anchor
            )
            return []
        case .engageLock:
            isPreviewLock = false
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
        var plans: [SessionSurface: WorkoutPlan] = [:]
        if kind == .exerciseSnack {
            for surface in SessionSurface.allCases {
                plans[surface] = snackPlan(for: surface, at: now)
            }
        } else {
            let base = progression.generateWorkoutPlan(kind: kind, for: profile, catalog: catalog, asOf: now, calendar: calendar)
            for surface in SessionSurface.allCases {
                plans[surface] = SessionPlanVariants.plan(base, for: surface, catalog: catalog)
            }
        }
        return ChooseContext(kind: kind, plans: plans, selected: defaultSurface, fromLock: fromLock, isVoluntary: isVoluntary)
    }

    private func plan(kind: SessionKind, surface: SessionSurface, at now: Date) -> WorkoutPlan {
        if kind == .exerciseSnack {
            return snackPlan(for: surface, at: now)
        }
        let base = progression.generateWorkoutPlan(kind: kind, for: profile, catalog: catalog, asOf: now, calendar: calendar)
        return SessionPlanVariants.plan(base, for: surface, catalog: catalog)
    }

    private func snackPlan(for surface: SessionSurface, at now: Date) -> WorkoutPlan {
        var effectiveProfile = profile
        if surface == .standing {
            effectiveProfile.equipment.hasFloorMat = false
            effectiveProfile.equipment.quietApartmentOnly = true
        }
        return progression.generateWorkoutPlan(
            kind: .exerciseSnack,
            for: effectiveProfile,
            catalog: catalog,
            asOf: now,
            calendar: calendar
        )
    }

    private mutating func startSession(
        plan: WorkoutPlan,
        path: SessionPath,
        fromLock: Bool,
        isVoluntary: Bool,
        now: Date
    ) -> [SessionEffect] {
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
            fromLock: fromLock,
            isVoluntary: isVoluntary
        )
        resetFusionEngine(for: session.station)
        state = .working(session)
        return [.startCamera(exerciseId: session.station.exerciseId)]
    }

    private mutating func swapToGentle(
        fromLock: Bool,
        isVoluntary: Bool,
        snoozes: Int,
        now: Date
    ) -> [SessionEffect] {
        let (outcome, updated) = policy.handleSnoozeOrOverride(
            request: .activeRecoverySwap, reasonTag: nil, for: profile, now: now, calendar: calendar
        )
        lastMessage = outcome.message
        guard outcome.granted else { return [.message(outcome.denialReason ?? outcome.message)] }
        profile = updated
        let plan = policy.activeRecoverySubstitution(for: profile, catalog: catalog, asOf: now, calendar: calendar)
        guard !plan.stations.isEmpty else { return [.message(outcome.message)] }
        snoozesThisLock = snoozes
        var effects = startSession(plan: plan, path: .gentle, fromLock: fromLock, isVoluntary: isVoluntary, now: now)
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

    private mutating func resetFusionEngine(for station: WorkoutStation) {
        if let exercise = catalog.exercise(withID: station.exerciseId) {
            fusionEngine = HybridFusionEngine(
                exercise: exercise,
                targetDurationSeconds: TimeInterval(station.workSeconds),
                unlockScoreThreshold: 0.72,
                defaultRestingHeartRateBPM: profile.restingHeartRateBPM
            )
        } else {
            fusionEngine = nil
        }
    }

    private mutating func applyFusion(
        _ snapshot: FusionSnapshot,
        to session: inout ActiveSession,
        now: Date
    ) -> [SessionEffect] {
        session.latestFusion = snapshot
        session.hasSensorInputThisStation = true
        if snapshot.sensorMode != .degradedUnavailable {
            session.isUsingDegradedTimerFallback = false
            session.fusedScores.append(snapshot.fusedScore)
            session.observedSensorModes.insert(snapshot.sensorMode)
        }
        if snapshot.isUnlockThresholdMet {
            return completeWorkStation(&session, endedAt: now, now: now)
        }
        state = .working(session)
        return []
    }

    private mutating func completeWorkStation(
        _ session: inout ActiveSession,
        endedAt: Date,
        now: Date
    ) -> [SessionEffect] {
        let station = session.station
        session.latestFusion = nil
        session.hasSensorInputThisStation = false
        session.degradedFallbackWorkSeconds = 0
        session.isUsingDegradedTimerFallback = false
        if station.restSeconds > 0 && session.nextStation != nil {
            fusionEngine = nil
            session.phaseStartedAt = endedAt
            state = .resting(session)
            return []
        } else if session.nextStation != nil {
            session.stationIndex += 1
            session.phaseStartedAt = endedAt
            resetFusionEngine(for: session.station)
            state = .working(session)
            return [.startCamera(exerciseId: session.station.exerciseId)]
        } else {
            return finish(session, now: now)
        }
    }

    private mutating func advance(_ session: ActiveSession, now: Date) -> [SessionEffect] {
        var session = session
        var resting: Bool
        if case .resting = state { resting = true } else { resting = false }
        var effects: [SessionEffect] = []

        while true {
            let station = session.station
            let elapsed = now.timeIntervalSince(session.phaseStartedAt)
            if !resting {
                if session.hasSensorInputThisStation,
                   let snapshot = fusionEngine?.ingest(pose: nil, watch: nil, at: now.timeIntervalSinceReferenceDate) {
                    session.latestFusion = snapshot
                    if snapshot.sensorMode != .degradedUnavailable {
                        session.observedSensorModes.insert(snapshot.sensorMode)
                    }
                    let fallbackSatisfied: Bool
                    if !session.isVoluntary && isCameraUnavailable && snapshot.sensorMode == .degradedUnavailable {
                        session.isUsingDegradedTimerFallback = true
                        session.degradedFallbackWorkSeconds += 1
                        let credited = Int(floor(snapshot.elapsedValidSeconds)) + session.degradedFallbackWorkSeconds
                        fallbackSatisfied = credited >= station.workSeconds
                    } else {
                        session.isUsingDegradedTimerFallback = false
                        fallbackSatisfied = false
                    }
                    if snapshot.isUnlockThresholdMet || fallbackSatisfied {
                        if station.restSeconds > 0 && session.nextStation != nil {
                            resting = true
                            fusionEngine = nil
                            session.latestFusion = nil
                            session.hasSensorInputThisStation = false
                            session.degradedFallbackWorkSeconds = 0
                            session.isUsingDegradedTimerFallback = false
                            session.phaseStartedAt = now
                            continue
                        } else if session.nextStation != nil {
                            session.stationIndex += 1
                            session.phaseStartedAt = now
                            session.latestFusion = nil
                            session.hasSensorInputThisStation = false
                            session.degradedFallbackWorkSeconds = 0
                            session.isUsingDegradedTimerFallback = false
                            resetFusionEngine(for: session.station)
                            effects.append(.startCamera(exerciseId: session.station.exerciseId))
                            continue
                        } else {
                            return effects + finish(session, now: now)
                        }
                    }
                    if !session.isVoluntary {
                        // Locked sessions with active sensors hold until HybridFusionEngine reaches
                        // targetDurationSeconds at rolling average S >= 0.72 (unless camera hardware
                        // is unavailable and Watch dropped out, which ticks degradedFallbackWorkSeconds above).
                        break
                    }
                }
                guard elapsed >= TimeInterval(station.workSeconds) else { break }
                let workEnd = session.phaseStartedAt.addingTimeInterval(TimeInterval(station.workSeconds))
                session.latestFusion = nil
                session.hasSensorInputThisStation = false
                session.degradedFallbackWorkSeconds = 0
                session.isUsingDegradedTimerFallback = false
                if station.restSeconds > 0 && session.nextStation != nil {
                    resting = true
                    fusionEngine = nil
                    session.phaseStartedAt = workEnd
                } else if session.nextStation != nil {
                    session.stationIndex += 1
                    session.phaseStartedAt = workEnd
                    resetFusionEngine(for: session.station)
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
                session.latestFusion = nil
                session.hasSensorInputThisStation = false
                session.degradedFallbackWorkSeconds = 0
                session.isUsingDegradedTimerFallback = false
                resetFusionEngine(for: session.station)
                resting = false
                effects.append(.startCamera(exerciseId: session.station.exerciseId))
            }
        }
        state = resting ? .resting(session) : .working(session)
        return effects
    }

    private mutating func finish(_ session: ActiveSession, now: Date) -> [SessionEffect] {
        fusionEngine = nil
        let skippedFinalRest = session.plan.stations.last?.restSeconds ?? 0
        let duration = max(0, Int(now.timeIntervalSince(session.startedAt).rounded()) + skippedFinalRest)
        let formMeasured = !session.formScores.isEmpty
        let measuredForm: Double? = formMeasured
            ? session.formScores.reduce(0, +) / Double(session.formScores.count)
            : nil
        let measuredFused: Double = session.fusedScores.isEmpty
            ? (measuredForm ?? 0)
            : session.fusedScores.reduce(0, +) / Double(session.fusedScores.count)
        let averageHR = session.heartRateSamples.isEmpty
            ? nil
            : Int((session.heartRateSamples.reduce(0, +) / Double(session.heartRateSamples.count)).rounded())
        let sensorMode: SensorMode = {
            if !session.observedSensorModes.isEmpty {
                if session.observedSensorModes.contains(.bothActive)
                    || (session.observedSensorModes.contains(.poseOnly) && session.observedSensorModes.contains(.watchOnly)) {
                    return .bothActive
                }
                if session.observedSensorModes.contains(.poseOnly) { return .poseOnly }
                if session.observedSensorModes.contains(.watchOnly) { return .watchOnly }
            }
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
            averageFusedScore: measuredFused,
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
            entryId: entry.id,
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
            unlockedLock: wasLocked,
            reportedRPE: nil,
            stations: session.plan.stations,
            repsByStation: session.repsByStation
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
