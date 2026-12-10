import AppKit
import AVFoundation
import CaliLockCore
import Foundation
import Observation
import os
import SwiftUI

// MARK: - Supporting UI State Types

/// User-selectable workout environment preference on the Lock Overlay and in Preferences.
public enum WorkoutEnvironmentMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case floor
    case standingQuiet

    public var displayName: String {
        switch self {
        case .floor: "Floor"
        case .standingQuiet: "Standing quiet"
        }
    }
}

/// Active timer phase within a single `WorkoutStation`.
public enum StationPhase: String, Codable, Sendable, Equatable, Hashable {
    case work
    case rest

    public var displayName: String {
        switch self {
        case .work: "Work"
        case .rest: "Rest"
        }
    }
}

// MARK: - AppSessionCoordinator

/// Central `@MainActor @Observable` coordinator orchestrating CaliLock's macOS schedule loop,
/// kiosk lock lifecycle, Vision + Apple Watch hybrid sensor fusion, audio coaching,
/// autonomous agency controls, preferences persistence, and safe termination teardown.
@MainActor
@Observable
public final class AppSessionCoordinator {
    // MARK: - Persisted Core & Preference State

    public private(set) var profile: UserProgressionProfile
    public private(set) var preferences: CaliLockAppPreferences
    public private(set) var lastSessionEndedAt: Date?
    public private(set) var snoozedUntil: Date?
    /// Cross-device completion token clearance horizon (iPhone completion keeps Mac clear until this time).
    public private(set) var remoteClearedUntil: Date?
    /// Recent completion token IDs already applied or published (capped at 64) to block replay.
    public private(set) var appliedUnlockTokenIds: [UUID]
    /// Proactive "Pause 1h" events (persisted in `CaliLockPersistedState.pauseLog`, pruned to 60 days).
    public private(set) var pauseLog: [PauseLogEntry]
    /// Non-nil while a proactive pause is active ("Paused until 4:10 PM").
    public private(set) var pausedUntil: Date?
    public let catalog: CalisthenicsCatalog

    // MARK: - Scheduler & System Status

    public private(set) var scheduleDecision: LockScheduleDecision
    public private(set) var activeCallStatus: ActiveCallStatus = .clear
    public private(set) var readinessEvaluation: ReadinessEvaluation
    public private(set) var launchAgentStatus: LaunchAgentStatus
    /// Calendar permission, refreshed every unlocked tick; no access must never read as "no meetings".
    public private(set) var calendarAccess: CalendarAccessState = .notDetermined
    public private(set) var statusMessage: String?
    /// 1 Hz observable heartbeat for views (set first thing in every scheduler tick and after
    /// pause / resume / session start); views read this instead of calling `Date()`.
    public private(set) var currentTime: Date
    /// When the countdown to the current `scheduleDecision.nextTriggerDate` began (the moment a new
    /// non-nil trigger was first seen); drives the menu bar's progress line.
    public private(set) var countdownStartedAt: Date?

    // MARK: - Active Session State

    public private(set) var isLocked: Bool = false
    public private(set) var activePlan: WorkoutPlan?
    public private(set) var currentStationIndex: Int = 0
    public private(set) var stationPhase: StationPhase = .work
    public private(set) var phaseRemainingSeconds: Int = 0
    public private(set) var environmentMode: WorkoutEnvironmentMode
    public private(set) var preferStandingQuiet: Bool
    public private(set) var usedActiveRecoverySwapInCurrentSession: Bool = false
    public private(set) var snoozeCountBeforeCompletion: Int = 0
    public private(set) var sessionElapsedSeconds: Int = 0

    // MARK: - Live Sensor & Escape State

    public private(set) var latestVisionFrame: VisionOverlayFrame?
    public private(set) var latestWatchSample: WatchTelemetrySample?
    public private(set) var watchConnectionState: WatchConnectionState = .disconnected
    /// A pairing key for the watch link is saved in the Keychain.
    public private(set) var isWatchPaired: Bool = false
    /// A freshly created pairing code, shown until the person dismisses it (it is never stored in clear).
    public private(set) var displayedWatchPairingCode: String?
    public private(set) var watchPairingError: String?
    public private(set) var latestFusionSnapshot: FusionSnapshot?
    public private(set) var cameraSession: AVCaptureSession?
    public private(set) var activeCameraName: String?
    public private(set) var cameraThermalMode: CameraThermalMode = .nominal12FPS
    public private(set) var cameraErrorMessage: String?
    /// User disabled the camera for the current lock session (resets on every new session and unlock).
    public private(set) var isCameraDisabledForSession: Bool = false
    public private(set) var escapeProgress: EmergencyEscapeProgress = .idle
    public private(set) var lastCompletionToken: WorkoutCompletionToken?
    /// Non-nil only during the celebration: kiosk still up, sensors stopped, unlock pending.
    public private(set) var celebration: SessionCelebration?
    /// The most recent celebration: set when it starts (on both duration paths), kept after unlock so the lock
    /// screen keeps the victory frame through the window fade-out, cleared by the next `startSession`.
    public private(set) var lastCelebration: SessionCelebration?
    /// Debounced form fault for the lock screen (`FormFaultLatch` output); reset on phase/station change.
    public private(set) var presentedFormFault: FormFault?
    /// The set that just finished (rest screen); cleared when the next work phase starts.
    public private(set) var lastCompletedSet: CompletedSetSummary?
    /// Rep count of the current work phase; `0` on station advance.
    public private(set) var currentRepCount: Int = 0
    /// Running mean of the current station's camera form samples; `nil` when there are none yet.
    public private(set) var currentFormScore: Double?
    public private(set) var recoveryPhraseError: String?
    public private(set) var snoozeFeedbackMessage: String?
    public private(set) var ttsStatusSummary: String = ""
    public private(set) var ttsCredentialFeedback: String?

    // MARK: - Injected Dependencies

    private let progressionEngine: any ProgressionManaging
    private let lockPolicyEngine: any LockPolicyEvaluating
    private let settingsStore: CaliLockSettingsStore
    private let kioskController: any KioskLockControlling
    private let activeCallDetector: any ActiveCallDetecting
    private let launchAgentInstaller: any LaunchAgentInstalling
    private let visionPipeline: any VisionPoseStreaming
    private let watchReceiver: any WatchTelemetryReceiving
    private let audioCoach: any AudioCoaching
    private let ttsSecretStore: any TTSSecretStoring
    private let watchPairingStore: any WatchLANPairingProviding
    private let unlockTokenSync: (any UnlockTokenSyncing)?
    private let profileSync: (any ProfileSyncing)?
    private let unlockClearingPolicy: UnlockClearingPolicy
    private var lastSyncedProfile: UserProgressionProfile?
    private var lastLocalProfileEditAt: Date = .distantPast
    private let nowProvider: @Sendable () -> Date
    private let monotonicNowProvider: @Sendable () -> TimeInterval
    private let calendar: Calendar
    private let deviceName: String
    private let launchedAt: Date
    /// A saved schedule already had a lock due at launch: the launch floor shrinks to `relaunchGraceSeconds`.
    private let lockWasOverdueAtLaunch: Bool
    private let celebrationDuration: Duration
    private let victorySoundPlayer: (any VictorySoundPlaying)?

    // MARK: - Internal Runtime State

    private var cachedTTSCredentials: [TTSProvider: TTSCredentialSnapshot] = [:]

    private var schedulerTask: Task<Void, Never>?
    private var visionStartTask: Task<Void, Never>?
    private var fusionEngine: HybridFusionEngine?
    private var lastAnnouncedHeadsUpTriggerDate: Date?
    private var lastAnnouncedRepCount: Int = 0
    private var lastAnnouncedCountdownSecond: Int?
    private var lastObservedSensorMode: SensorMode = .degradedUnavailable
    /// How long the last sensor sample keeps driving the set: the work tick stops ingesting after this.
    private static let sensorStalenessWindow: TimeInterval = 60
    /// `true` when the camera is either disabled for this session or unavailable due to an error.
    public var isCameraOff: Bool {
        isCameraDisabledForSession || cameraErrorMessage != nil
    }

    /// Camera off and no live Watch: nothing can count the set, so it runs on its timer. The last observed mode
    /// carries across stations (the snapshot is nil until the next sample), but only while the last sample is
    /// inside `sensorStalenessWindow`, so a Watch that went silent hands the set to the timer.
    public var cameraOffTimerRunsSet: Bool {
        guard isCameraOff else { return false }
        let isFresh = lastSensorTimestamp.map { (0...Self.sensorStalenessWindow).contains(monotonicNowProvider() - $0) } ?? false
        guard isFresh else { return true }
        if let mode = latestFusionSnapshot?.sensorMode { return mode != .watchOnly }
        return lastObservedSensorMode != .watchOnly
    }
    private var lastSensorTimestamp: TimeInterval?

    private var stationPoseQualitySamples: [Double] = []
    /// Camera form scores of completed stations that collected pose-quality samples.
    private var accumulatedFormScores: [Double] = []
    private var accumulatedFusedScores: [Double] = []
    private var completedStationExerciseIDs: [String] = []
    private var completedStationPatterns: [MovementPattern] = []

    // Watch session link: runs from the heads-up through the celebration so the watch shows the same session.
    private var isWatchLinkRunning = false
    private var lastSentWatchStage: WatchSessionCue.Stage?
    /// A circuit chosen on the watch during the heads-up, applied when the session starts.
    private var pendingWatchChoice: WatchSessionChoice?
    /// Mean fused (camera + watch) confidence of the last completed session: the watch's "Verified" score.
    private var lastVerifiedFraction: Double?

    /// `notBefore` contribution guaranteeing a 2-minute heads-up for a lock that came due unannounced.
    @ObservationIgnored private var headsUpGuardFloor: Date?
    /// First tick of the current, continuously observed heads-up.
    @ObservationIgnored private var headsUpObservedAt: Date?
    @ObservationIgnored private var lastUnlockedTickAt: Date?
    @ObservationIgnored private var celebrationTask: Task<Void, Never>?
    @ObservationIgnored private var faultLatch = FormFaultLatch()
    /// Set when the celebration stopped Vision + Watch, so the unlock teardown does not stop them a second time.
    @ObservationIgnored private var sensorsStoppedForCelebration = false
    /// Final rep counts of completed `.isotonicRep` stations in this session.
    @ObservationIgnored private var completedStationRepCounts: [Int] = []
    /// Verified work of the stations completed this session (rests excluded): the celebration's "moved".
    @ObservationIgnored private var completedStationWorkSeconds = 0
    /// The victory sound played for the current celebration; an early end then skips the spoken completion line.
    @ObservationIgnored private var celebrationSoundPlayed = false
    /// Taken while a heads-up, guard, or active lock is running so App Nap cannot stretch 1 Hz ticks.
    /// Released on unlocked idle/deferred ticks, `stopScheduler()`, and `deinit`.
    @ObservationIgnored private let headsUpActivity = TickActivityHandle()
    /// Work seconds a set ran on its timer because no sensor could count it (camera off, no live Watch).
    @ObservationIgnored private var timedWorkSeconds = 0
    /// When the current Mac kiosk lock engaged, or `nil` while unlocked (used by `UnlockClearingPolicy`).
    @ObservationIgnored private var lockEngagedAt: Date?
    @ObservationIgnored private let unlockSyncListenerTask = CancellableTaskBox()
    @ObservationIgnored private let unlockSyncCatchUpTask = CancellableTaskBox()
    @ObservationIgnored private var lastUnlockSyncCatchUpAt: Date?

    private static let sessionLogger = Logger(subsystem: "com.saint.calilock", category: "Session")

    /// While locked, fall back to polling CloudKit at this cadence in case macOS drops a silent push.
    static let lockedUnlockSyncPollSeconds: TimeInterval = 15

    /// An unlocked-tick gap at least this long counts as sleep: the next due lock gets a fresh guard.
    static let sleepGapSeconds: TimeInterval = 600
    /// A heads-up first seen with less than the full lead minus this (wake, call end, pause end) is re-armed.
    static let headsUpLateToleranceSeconds: TimeInterval = 5
    /// A guard capped at the window end leaves this many 1 Hz ticks to engage before the window closes.
    static let windowEndHeadroomSeconds: TimeInterval = 10
    /// A lock already overdue at launch waits at most this long (not a full interval), so quitting and
    /// relaunching cannot push an overdue lock out.
    static let relaunchGraceSeconds: TimeInterval = 600

    // MARK: - Initialization

    /// Protocol-based initializer enabling 100% deterministic unit testing with mock services.
    public init(
        catalog: CalisthenicsCatalog? = nil,
        progressionEngine: any ProgressionManaging = ProgressionEngine(),
        lockPolicyEngine: any LockPolicyEvaluating = LockPolicyEngine(),
        settingsStore: CaliLockSettingsStore = CaliLockSettingsStore(
            fileURL: CaliLockSettingsStore.defaultApplicationSupportURL()
        ),
        kioskController: any KioskLockControlling,
        activeCallDetector: any ActiveCallDetecting,
        launchAgentInstaller: any LaunchAgentInstalling,
        visionPipeline: any VisionPoseStreaming,
        watchReceiver: any WatchTelemetryReceiving,
        audioCoach: any AudioCoaching,
        ttsSecretStore: any TTSSecretStoring = KeychainSecretStore(),
        watchPairingStore: any WatchLANPairingProviding = KeychainWatchLANPairingStore(),
        unlockTokenSync: (any UnlockTokenSyncing)? = nil,
        profileSync: (any ProfileSyncing)? = nil,
        unlockClearingPolicy: UnlockClearingPolicy = UnlockClearingPolicy(),
        nowProvider: @escaping @Sendable () -> Date = Date.init,
        monotonicNowProvider: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        calendar: Calendar = .autoupdatingCurrent,
        deviceName: String = Host.current().localizedName ?? "Mac",
        launchedAt: Date? = nil,
        celebrationDuration: Duration = .seconds(DirectionCTheme.Motion.celebrationSeconds),
        victorySoundPlayer: (any VictorySoundPlaying)? = nil,
        autoStartScheduler: Bool = true
    ) {
        let resolvedCatalog: CalisthenicsCatalog
        if let catalog {
            resolvedCatalog = catalog
        } else {
            resolvedCatalog = (try? CalisthenicsCatalog.loadBundled())
                ?? CalisthenicsCatalog(version: "1.0.0", exercises: [])
        }

        let loadedState = settingsStore.loadState()
        let initialNow = nowProvider()

        self.catalog = resolvedCatalog
        self.progressionEngine = progressionEngine
        self.lockPolicyEngine = lockPolicyEngine
        self.settingsStore = settingsStore
        self.kioskController = kioskController
        self.activeCallDetector = activeCallDetector
        self.launchAgentInstaller = launchAgentInstaller
        self.visionPipeline = visionPipeline
        self.watchReceiver = watchReceiver
        self.audioCoach = audioCoach
        self.ttsSecretStore = ttsSecretStore
        self.watchPairingStore = watchPairingStore
        self.unlockTokenSync = unlockTokenSync
        self.profileSync = profileSync
        self.unlockClearingPolicy = unlockClearingPolicy
        self.isWatchPaired = watchPairingStore.loadCredential() != nil
        self.nowProvider = nowProvider
        self.monotonicNowProvider = monotonicNowProvider
        self.calendar = calendar
        self.deviceName = deviceName
        let resolvedLaunchedAt = launchedAt ?? initialNow
        self.launchedAt = resolvedLaunchedAt
        self.celebrationDuration = celebrationDuration
        self.victorySoundPlayer = victorySoundPlayer
        self.currentTime = initialNow

        // Restore the pause log: finalize pauses that ran out while the app was not running, prune old ones.
        let restoredPauseLog = PausePolicy.pruned(
            Self.finalizeExpiredPauses(loadedState.pauseLog, at: initialNow),
            now: initialNow,
            calendar: calendar
        )
        self.pauseLog = restoredPauseLog
        self.pausedUntil = PausePolicy.activePause(in: restoredPauseLog, at: initialNow)?.scheduledEnd

        self.profile = loadedState.profile
        self.lastSyncedProfile = loadedState.profile
        self.preferences = loadedState.preferences
        self.lastSessionEndedAt = loadedState.lastSessionEndedAt
        self.snoozedUntil = loadedState.snoozedUntil
        self.remoteClearedUntil = loadedState.remoteClearedUntil
        self.appliedUnlockTokenIds = loadedState.appliedUnlockTokenIds

        let prefersStanding = !loadedState.profile.equipment.hasFloorMat
        self.preferStandingQuiet = prefersStanding
        self.environmentMode = prefersStanding ? .standingQuiet : .floor

        self.audioCoach.configuration = loadedState.preferences.audioCoach
        self.launchAgentStatus = launchAgentInstaller.status()
        self.calendarAccess = activeCallDetector.calendarAccessState()
        self.readinessEvaluation = progressionEngine.evaluateReadiness(
            for: loadedState.profile,
            asOf: initialNow,
            calendar: calendar
        )
        // A relaunch (the app already ran earlier today) with a lock already due: without the launch floor the saved
        // schedule would lock now. The day's first launch and a fresh install keep the full interval.
        let relaunchedToday = loadedState.lastLaunchAt.map {
            $0 <= resolvedLaunchedAt && calendar.isDate($0, inSameDayAs: resolvedLaunchedAt)
        } ?? false
        let lockWasOverdueAtLaunch = relaunchedToday && Self.evaluatePolicy(
            engine: lockPolicyEngine,
            profile: loadedState.profile,
            now: resolvedLaunchedAt,
            lastSessionEndedAt: loadedState.lastSessionEndedAt,
            snoozedUntil: loadedState.snoozedUntil,
            remoteClearedUntil: loadedState.remoteClearedUntil,
            launchedAt: .distantPast,
            lockWasOverdueAtLaunch: false,
            pauseLog: restoredPauseLog,
            headsUpGuardFloor: nil,
            isInActiveCallOrMeeting: false,
            calendar: calendar
        ).action == .engageLock
        self.lockWasOverdueAtLaunch = lockWasOverdueAtLaunch
        let initialDecision = Self.evaluatePolicy(
            engine: lockPolicyEngine,
            profile: loadedState.profile,
            now: initialNow,
            lastSessionEndedAt: loadedState.lastSessionEndedAt,
            snoozedUntil: loadedState.snoozedUntil,
            remoteClearedUntil: loadedState.remoteClearedUntil,
            launchedAt: resolvedLaunchedAt,
            lockWasOverdueAtLaunch: lockWasOverdueAtLaunch,
            pauseLog: restoredPauseLog,
            headsUpGuardFloor: nil,
            isInActiveCallOrMeeting: false,
            calendar: calendar
        )
        self.scheduleDecision = initialDecision
        self.countdownStartedAt = initialDecision.nextTriggerDate == nil ? nil : initialNow

        var initialCredentials: [TTSProvider: TTSCredentialSnapshot] = [:]
        for provider in TTSProvider.allCases {
            initialCredentials[provider] = ttsSecretStore.credentialSnapshot(for: provider)
        }
        self.cachedTTSCredentials = initialCredentials
        let activeProviderHasKey = initialCredentials[loadedState.preferences.audioCoach.provider]?.hasAPIKey ?? false
        self.ttsStatusSummary = Self.computeIdleTTSStatusSummary(
            for: loadedState.preferences.audioCoach,
            hasAPIKey: activeProviderHasKey
        )

        wireKioskCallbacks()
        wireAudioCoachCallbacks()
        persistState() // records this launch for the relaunch check

        if autoStartScheduler {
            startScheduler()
        }
    }

    deinit {
        headsUpActivity.setActive(false)
        unlockSyncListenerTask.cancel()
        unlockSyncCatchUpTask.cancel()
    }

    /// Production convenience initializer wiring real macOS services (`KioskLockController`,
    /// `ActiveCallDetector`, `LaunchAgentInstaller`, `VisionPosePipeline`, `WatchLANReceiver`, `AudioCoach`,
    /// and `CloudKitUnlockSync` when signed with CloudKit entitlements).
    public convenience init() {
        let store = CaliLockSettingsStore(fileURL: CaliLockSettingsStore.defaultApplicationSupportURL())
        let initialPrefs = store.loadPreferences()
        let secretStore = KeychainSecretStore()
        let unlockSync: (any UnlockTokenSyncing)?
        let profileSync: (any ProfileSyncing)?
        #if canImport(CloudKit)
        if CloudKitUnlockSync.hasCloudKitEntitlement() {
            let cloud = CloudKitUnlockSync()
            let profileCloud = CloudKitProfileSync()
            unlockSync = cloud
            profileSync = profileCloud
            Task {
                try? await cloud.ensureSubscription()
                try? await profileCloud.ensureSubscription()
            }
        } else {
            unlockSync = nil
            profileSync = nil
        }
        #else
        unlockSync = nil
        profileSync = nil
        #endif
        self.init(
            catalog: nil,
            progressionEngine: ProgressionEngine(),
            lockPolicyEngine: LockPolicyEngine(),
            settingsStore: store,
            kioskController: KioskLockController(),
            activeCallDetector: ActiveCallDetector(),
            launchAgentInstaller: LaunchAgentInstaller(),
            visionPipeline: VisionPosePipeline(),
            watchReceiver: WatchHTTPReceiver(),
            audioCoach: AudioCoach(
                configuration: initialPrefs.audioCoach,
                httpTransport: URLSessionHTTPTransport(),
                secretStore: secretStore
            ),
            ttsSecretStore: secretStore,
            unlockTokenSync: unlockSync,
            profileSync: profileSync,
            victorySoundPlayer: VictorySoundPlayer(),
            autoStartScheduler: true
        )
        startWatchLinkStandby()
    }

    // MARK: - Computed Properties for Views

    public var currentStation: WorkoutStation? {
        guard let activePlan,
              currentStationIndex >= 0,
              currentStationIndex < activePlan.stations.count
        else {
            return nil
        }
        return activePlan.stations[currentStationIndex]
    }

    public var nextStation: WorkoutStation? {
        guard let activePlan,
              currentStationIndex + 1 < activePlan.stations.count
        else {
            return nil
        }
        return activePlan.stations[currentStationIndex + 1]
    }

    public var currentExercise: ExerciseSpec? {
        guard let station = currentStation else { return nil }
        return catalog.exercise(withID: station.exerciseId)
    }

    public var totalStationsCount: Int {
        activePlan?.stations.count ?? 0
    }

    public var overallProgressFraction: Double {
        guard let plan = activePlan, !plan.stations.isEmpty else { return 0 }
        let completedStations = Double(currentStationIndex)
        let currentProgress: Double
        if let station = currentStation {
            switch stationPhase {
            case .work:
                if let snapshot = latestFusionSnapshot, snapshot.targetDurationSeconds > 0 {
                    let elapsed = snapshot.elapsedValidSeconds + Double(timedWorkSeconds)
                    currentProgress = min(1.0, max(0.0, elapsed / snapshot.targetDurationSeconds)) * 0.85
                } else if timedWorkSeconds > 0 {
                    let total = max(1, station.workSeconds)
                    currentProgress = min(1.0, max(0.0, Double(total - phaseRemainingSeconds) / Double(total))) * 0.85
                } else {
                    currentProgress = 0
                }
            case .rest:
                let restTotal = max(1, station.restSeconds)
                let restDone = Double(restTotal - phaseRemainingSeconds) / Double(restTotal)
                currentProgress = 0.85 + 0.15 * min(1.0, max(0.0, restDone))
            }
        } else {
            currentProgress = 0
        }
        return min(1.0, max(0.0, (completedStations + currentProgress) / Double(plan.stations.count)))
    }

    public var currentRingProgressFraction: Double {
        guard let station = currentStation else { return 0 }
        switch stationPhase {
        case .work:
            if let snapshot = latestFusionSnapshot, snapshot.targetDurationSeconds > 0 {
                let elapsed = snapshot.elapsedValidSeconds + Double(timedWorkSeconds)
                return min(1.0, max(0.0, elapsed / snapshot.targetDurationSeconds))
            }
            let total = max(1, station.workSeconds)
            return min(1.0, max(0.0, Double(total - phaseRemainingSeconds) / Double(total)))
        case .rest:
            let total = max(1, station.restSeconds)
            return min(1.0, max(0.0, Double(total - phaseRemainingSeconds) / Double(total)))
        }
    }

    public var weeksTendonPrepElapsed: Int {
        readinessEvaluation.weeksTendonPrepElapsed
    }

    public var tendonPrepDaysRemaining: Int {
        let now = nowProvider()
        let elapsedDays = max(0, calendar.dateComponents([.day], from: profile.startedAt, to: now).day ?? 0)
        return max(0, ProgressionEngine.minTendonPrepDaysForTier4 - elapsedDays)
    }

    public var tendonPrepProgressFraction: Double {
        let total = Double(ProgressionEngine.minTendonPrepDaysForTier4)
        guard total > 0 else { return 1.0 }
        return min(1.0, max(0.0, (total - Double(tendonPrepDaysRemaining)) / total))
    }

    public var isTier4GearUnlocked: Bool {
        readinessEvaluation.tier4Unlocked
    }

    public var freeSnoozesRemainingToday: Int {
        scheduleDecision.freeSnoozesRemainingToday
    }

    public var isStrictSnoozeStage: Bool {
        profile.currentStage >= .resilience
    }

    /// `true` during the celebration (between circuit completion and the unlock).
    public var isCelebrating: Bool {
        celebration != nil
    }

    /// The injected calendar (time zone + locale) every view formats dates with.
    public var displayCalendar: Calendar {
        calendar
    }

    /// Day of the program, 1 on the day `profile.startedAt` falls on.
    public var programDayNumber: Int {
        Self.programDayNumber(startedAt: profile.startedAt, now: nowProvider(), calendar: calendar)
    }

    /// Calendar-day difference between the start days of `startedAt` and `now`, plus 1 (never below 1).
    public static func programDayNumber(startedAt: Date, now: Date, calendar: Calendar) -> Int {
        let startDay = calendar.startOfDay(for: startedAt)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: startDay, to: today).day ?? 0
        return max(1, days + 1)
    }

    /// Whether "Pause 1h" can be offered right now, plus the stage's duration choices.
    public var pauseEligibility: PauseEligibility {
        PausePolicy.eligibility(
            for: profile,
            log: pauseLog,
            decision: scheduleDecision,
            isLocked: isLocked,
            now: nowProvider(),
            calendar: calendar
        )
    }

    public var menuBarIconName: String {
        if isLocked {
            return "lock.fill"
        }
        if pausedUntil != nil {
            return "pause.circle"
        }
        switch scheduleDecision.action {
        case .headsUp:
            return "clock.badge.exclamationmark"
        case .deferred:
            if scheduleDecision.deferralReason == .activeCallOrCamera
                || scheduleDecision.deferralReason == .calendarMeeting {
                return "phone.badge.checkmark"
            }
            return "moon.zzz"
        case .none, .engageLock:
            return "figure.strengthtraining.traditional"
        }
    }

    public var menuBarStatusSubtitle: String {
        if isCelebrating {
            return "Session complete"
        }
        if isLocked {
            let name = currentStation?.exerciseName ?? "Movement Reset"
            return "Locked · \(name) (\(Self.formatDuration(phaseRemainingSeconds)))"
        }
        if let pausedUntil {
            return "Paused until \(Self.formatClockTime(pausedUntil, calendar: calendar))"
        }
        let now = nowProvider()
        switch scheduleDecision.action {
        case .headsUp:
            if let trigger = scheduleDecision.nextTriggerDate {
                let remaining = max(1, Int(ceil(trigger.timeIntervalSince(now))))
                return "Heads-up · \(Self.formatDuration(remaining)) until \(Self.sessionKindDisplayName(scheduleDecision.sessionKind ?? .anchor))"
            }
            return scheduleDecision.message
        case .deferred:
            if let reason = scheduleDecision.deferralReason {
                switch reason {
                case .activeCallOrCamera:
                    if let end = activeCallStatus.deferralEndDate(from: now) {
                        return "Deferred for active call (resumes ~\(Self.formatClockTime(end, calendar: calendar)))"
                    }
                    return "Deferred while microphone or camera is in use"
                case .calendarMeeting:
                    if let title = activeCallStatus.activeMeetingTitle, !title.isEmpty {
                        return "Deferred for meeting: \(title)"
                    }
                    return "Deferred for active calendar meeting"
                case .outsideActiveHours:
                    if let nextStart = scheduleDecision.nextTriggerDate {
                        return "Outside active hours · resumes \(Self.formatClockTime(nextStart, calendar: calendar))"
                    }
                    return "Outside configured active hours"
                case .snoozed:
                    if let next = scheduleDecision.nextTriggerDate {
                        return "Snoozed until \(Self.formatClockTime(next, calendar: calendar))"
                    }
                    return scheduleDecision.message
                case .cooldownActive:
                    return "Post-call cooldown active"
                }
            }
            return scheduleDecision.message
        case .none, .engageLock:
            if let next = scheduleDecision.nextTriggerDate {
                let kindLabel = Self.sessionKindDisplayName(scheduleDecision.sessionKind ?? .anchor)
                return "Next \(kindLabel) at \(Self.formatClockTime(next, calendar: calendar))"
            }
            return scheduleDecision.message
        }
    }

    // MARK: - Scheduler Lifecycle

    /// Starts the 1 Hz background scheduler loop driving call detection, heads-up warnings,
    /// automatic lock engagement, active rest/workout timers, and cross-device unlock sync.
    public func startScheduler() {
        startUnlockSyncIfNeeded()
        guard schedulerTask == nil else { return }
        schedulerTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                await self.evaluateSchedulerTick()
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    break
                }
            }
        }
    }

    /// Stops the 1 Hz scheduler loop and unlock-sync background tasks without unlocking an active session.
    public func stopScheduler() {
        schedulerTask?.cancel()
        schedulerTask = nil
        stopUnlockSync()
        holdTickActivity(false)
    }

    /// Evaluates one deterministic 1-second tick of the schedule & active workout engine.
    public func evaluateSchedulerTick() async {
        let now = nowProvider()
        currentTime = now

        // Celebration: inert except for the deadline (fallback when the celebration's Task.sleep lags).
        if let celebration {
            if now >= celebration.endsAt {
                finishCelebration()
            } else {
                publishWatchCue(at: now)
            }
            return
        }

        readinessEvaluation = progressionEngine.evaluateReadiness(
            for: profile,
            asOf: now,
            calendar: calendar
        )

        if isLocked {
            advanceWorkoutTick()
            publishWatchCue(at: now)
            scheduleUnlockSyncCatchUpIfDue(at: now)
            return
        }

        // Unlocked-tick gaps (sleep/wake, App Nap): past 2 min the heads-up may not have been seen;
        // a sleep-length gap also re-arms the heads-up guard for the next due lock.
        let gap = lastUnlockedTickAt.map { now.timeIntervalSince($0) } ?? 0
        if gap > LockPolicyEngine.headsUpLeadSeconds {
            headsUpObservedAt = nil
        }
        if gap >= Self.sleepGapSeconds {
            headsUpGuardFloor = nil
        }
        if gap >= 60 {
            scheduleUnlockSyncCatchUpIfDue(at: now, force: true)
        }
        lastUnlockedTickAt = now
        expirePauseIfNeeded(at: now)

        let callStatus = await activeCallDetector.currentStatus(at: now)
        activeCallStatus = callStatus
        calendarAccess = activeCallDetector.calendarAccessState()

        let deferForBusyCall = preferences.deferDuringActiveCalls
            && (callStatus.isMicrophoneActive || callStatus.isCameraInUseByOtherApp)
        let deferForMeeting = preferences.deferDuringCalendarMeetings
            && callStatus.isInCalendarMeeting
        let deferForCooldown: Bool = {
            guard preferences.deferDuringActiveCalls || preferences.deferDuringCalendarMeetings,
                  let endedAt = callStatus.lastCallEndedAt else {
                return false
            }
            let elapsed = now.timeIntervalSince(endedAt)
            return elapsed >= 0 && elapsed < callStatus.postCallCooldownSeconds
        }()
        let shouldDeferForCallOrMeeting = deferForBusyCall || deferForMeeting || deferForCooldown

        var decision = evaluatePolicy(at: now, isInActiveCallOrMeeting: shouldDeferForCallOrMeeting)
        // A heads-up first seen with less than the full lead (wake, call/cooldown end, pause end during sleep)
        // does not count as seen.
        let headsUpFirstSeenLate = decision.action == .headsUp && headsUpObservedAt == nil
            && (decision.nextTriggerDate.map { $0.timeIntervalSince(now) } ?? 0)
                < LockPolicyEngine.headsUpLeadSeconds - Self.headsUpLateToleranceSeconds
        if headsUpObservedAt == nil, headsUpGuardFloor == nil, decision.action == .engageLock || headsUpFirstSeenLate {
            // Every lock gets its 2-minute heads-up (launch, pause end, call end, snooze expiry, wake).
            // At most one re-arm per due lock: an engageLock with an elapsed guard engages.
            headsUpGuardFloor = cappedHeadsUpGuard(at: now)
            decision = evaluatePolicy(at: now, isInActiveCallOrMeeting: shouldDeferForCallOrMeeting)
        }
        applyScheduleDecision(decision, at: now)

        switch decision.action {
        case .headsUp:
            if headsUpObservedAt == nil {
                headsUpObservedAt = now
            }
            if let trigger = decision.nextTriggerDate,
               lastAnnouncedHeadsUpTriggerDate != trigger {
                lastAnnouncedHeadsUpTriggerDate = trigger
                let kindLabel = Self.sessionKindDisplayName(decision.sessionKind ?? .anchor)
                let when = switch LockPolicyEngine.headsUpMinutes(remainingSeconds: trigger.timeIntervalSince(now)) {
                case 0: "in under a minute"
                case 1: "in a minute"
                default: "in two minutes"
                }
                audioCoach.announceTransition("Heads up: your \(kindLabel) starts \(when).")
            }

        case .engageLock:
            lastAnnouncedHeadsUpTriggerDate = nil
            startSession(kind: decision.sessionKind ?? .anchor)

        case .none, .deferred:
            lastAnnouncedHeadsUpTriggerDate = nil
            headsUpObservedAt = nil
            headsUpGuardFloor = nil
        }

        syncWatchLinkWithSchedule(at: now)
        holdTickActivity(isLocked || decision.action == .headsUp || headsUpGuardFloor != nil)
    }

    // MARK: - Active Session Lifecycle

    /// Begins a locked workout session immediately (either scheduled or manually launched from MenuBar).
    public func startSession(kind: SessionKind) {
        guard !isLocked, celebration == nil else { return }

        let now = nowProvider()
        let watchChoice = pendingWatchChoice
        pendingWatchChoice = nil
        let initialMode: WorkoutEnvironmentMode = watchChoice.flatMap(WatchCueBuilder.environmentMode(for:))
            ?? ((preferStandingQuiet || !profile.equipment.hasFloorMat) ? .standingQuiet : .floor)
        environmentMode = initialMode

        let plan = buildPlan(kind: kind, environmentMode: initialMode, at: now)
        guard !plan.stations.isEmpty else {
            statusMessage = plan.framingMessage
            return
        }

        headsUpGuardFloor = nil
        headsUpObservedAt = nil
        lastCelebration = nil
        if pausedUntil != nil {
            endActivePause(at: now, reason: .sessionStarted)
        }
        // A new lock presents: silence any sound still ringing from the last celebration, then buffer it again.
        victorySoundPlayer?.stop()
        victorySoundPlayer?.prepare()
        celebrationSoundPlayed = false
        resetStationPresentationState()
        lastCompletedSet = nil
        completedStationRepCounts = []
        completedStationWorkSeconds = 0
        currentTime = now

        activePlan = plan
        currentStationIndex = 0
        stationPhase = .work
        phaseRemainingSeconds = plan.stations[0].workSeconds
        usedActiveRecoverySwapInCurrentSession = (kind == .activeRecovery)
        sessionElapsedSeconds = 0
        recoveryPhraseError = nil
        snoozeFeedbackMessage = nil
        statusMessage = nil
        escapeProgress = .idle
        latestVisionFrame = nil
        latestWatchSample = nil
        latestFusionSnapshot = nil
        cameraErrorMessage = nil
        isCameraDisabledForSession = false
        lastAnnouncedRepCount = 0
        lastAnnouncedCountdownSecond = nil
        lastObservedSensorMode = .degradedUnavailable
        lastSensorTimestamp = nil
        stationPoseQualitySamples = []
        accumulatedFormScores = []
        accumulatedFusedScores = []
        completedStationExerciseIDs = []
        completedStationPatterns = []

        configureFusionEngineForCurrentStation()
        wireKioskCallbacks()
        audioCoach.configuration = preferences.audioCoach

        isLocked = true
        lockEngagedAt = now
        kioskController.lock { [weak self] _, isPrimary in
            guard let self else {
                return AnyView(SecondaryDisplayLockView(coordinator: nil))
            }
            if isPrimary {
                return AnyView(LockOverlayView(coordinator: self))
            } else {
                return AnyView(SecondaryDisplayLockView(coordinator: self))
            }
        }

        startWatchLinkIfNeeded()

        visionStartTask?.cancel()
        visionStartTask = Task { [weak self] in
            await self?.startVisionForCurrentStation()
        }

        if let firstStation = plan.stations.first {
            let framing = currentExercise?.coaching.framingCue ?? ""
            let suffix = framing.isEmpty ? "" : " \(framing)"
            audioCoach.announceTransition("Starting \(firstStation.exerciseName).\(suffix)")
        }

        if preferences.audioCoach.isEnabled,
           preferences.audioCoach.provider != .onDevice,
           ttsSecretStore.hasAPIKey(for: preferences.audioCoach.provider) {
            audioCoach.prewarmSessionCues(["3", "2", "1", "1", "2", "3", "4", "5"])
        }

        // "Go gentle" on the watch is the same one-tap recovery swap as the lock screen's.
        if watchChoice == .gentle {
            swapToActiveRecovery()
        }
        publishWatchCue(at: now)
    }

    /// Starts the Vision pose pipeline for the active exercise (idempotent and callable directly in tests).
    public func startVisionForCurrentStation() async {
        // Never during the celebration or while the user has disabled the camera for this session.
        guard isLocked, celebration == nil, !isCameraDisabledForSession, !visionPipeline.isRunning, let exercise = currentExercise else { return }
        do {
            try await visionPipeline.start(
                spec: exercise.visionSpec,
                preferContinuityCamera: preferences.preferContinuityCamera,
                onFrame: { [weak self] frame in
                    self?.ingestVisionFrame(frame)
                }
            )
            guard isLocked, celebration == nil, !isCameraDisabledForSession else {
                visionPipeline.stop()
                return
            }
            cameraSession = visionPipeline.captureSession
            activeCameraName = visionPipeline.activeCameraName
            cameraThermalMode = visionPipeline.thermalMode
            cameraErrorMessage = nil
        } catch {
            guard !isCameraDisabledForSession else { return }
            cameraSession = nil
            cameraErrorMessage = error.localizedDescription
        }
    }

    /// Advances the active workout timer by 1 second (drives rest countdowns, 3-2-1 voice cues,
    /// and sensor staleness checks during work intervals).
    public func advanceWorkoutTick() {
        guard isLocked, celebration == nil, let plan = activePlan, currentStation != nil else { return }

        sessionElapsedSeconds += 1

        // Lets a presented fault fade out once frames stop reporting it.
        let monoNow = monotonicNowProvider()
        updatePresentedFormFault(faultLatch.ingest(nil, at: monoNow))

        switch stationPhase {
        case .work:
            // Evaluate staleness against monotonic clock whenever the current station has ingested sensor data,
            // including across >60 s sleep/App Nap gaps so stale snapshots transition to `.degradedUnavailable`.
            if latestFusionSnapshot != nil,
               let lastTS = lastSensorTimestamp,
               monoNow >= lastTS,
               let snapshot = fusionEngine?.ingest(pose: nil, watch: nil, at: monoNow) {
                applyFusionSnapshot(snapshot, poseQuality: nil)
            }
            // The lock never traps the user: Watch-verified seconds still count; the timer only fills the gaps.
            if stationPhase == .work, cameraOffTimerRunsSet, let station = currentStation {
                timedWorkSeconds += 1
                updateWorkRemaining(station: station, snapshot: latestFusionSnapshot)
            }

        case .rest:
            if phaseRemainingSeconds > 1 {
                phaseRemainingSeconds -= 1
                if phaseRemainingSeconds <= 3,
                   phaseRemainingSeconds >= 1,
                   lastAnnouncedCountdownSecond != phaseRemainingSeconds {
                    lastAnnouncedCountdownSecond = phaseRemainingSeconds
                    audioCoach.announceCountdown(secondsRemaining: phaseRemainingSeconds)
                }
            } else {
                phaseRemainingSeconds = 0
                if currentStationIndex + 1 < plan.stations.count {
                    advanceToNextStation()
                } else {
                    completeActiveSession()
                }
            }
        }
    }

    // MARK: - Live Telemetry Ingestion

    /// Feeds a live `VisionOverlayFrame` from `VisionPosePipeline` into `HybridFusionEngine`
    /// and drives rep count / debounced form-fault voice coaching.
    public func ingestVisionFrame(_ frame: VisionOverlayFrame) {
        guard isLocked, celebration == nil, !isCameraDisabledForSession else { return }

        latestVisionFrame = frame
        activeCameraName = frame.activeCameraName ?? visionPipeline.activeCameraName
        cameraThermalMode = frame.thermalMode
        if cameraSession == nil {
            cameraSession = visionPipeline.captureSession
        }

        guard stationPhase == .work else { return }

        let ingestTimestamp = monotonicNowProvider()
        lastSensorTimestamp = ingestTimestamp

        if currentRepCount != frame.poseResult.repCount {
            currentRepCount = frame.poseResult.repCount
        }
        updatePresentedFormFault(faultLatch.ingest(frame.activeFaults.first, at: ingestTimestamp))

        if frame.poseResult.repIncremented && frame.poseResult.repCount > lastAnnouncedRepCount {
            lastAnnouncedRepCount = frame.poseResult.repCount
            audioCoach.announceRepCount(frame.poseResult.repCount)
        }

        if let fault = frame.activeFaults.first {
            audioCoach.announceFormFault(fault, at: ingestTimestamp)
        }

        if let snapshot = fusionEngine?.ingest(
            pose: frame.poseResult,
            watch: nil,
            at: ingestTimestamp
        ) {
            let quality = frame.poseResult.isPoseVisible ? frame.poseResult.frameQualityScore : nil
            applyFusionSnapshot(snapshot, poseQuality: quality)
        }
    }

    /// Feeds a live `WatchTelemetrySample` from `WatchLANReceiver` into `HybridFusionEngine`.
    public func ingestWatchSample(_ sample: WatchTelemetrySample) {
        guard celebration == nil else { return }
        latestWatchSample = sample
        guard isLocked, stationPhase == .work else { return }

        let ingestTimestamp = monotonicNowProvider()
        lastSensorTimestamp = ingestTimestamp
        if let snapshot = fusionEngine?.ingest(
            pose: nil,
            watch: sample,
            at: ingestTimestamp
        ) {
            applyFusionSnapshot(snapshot, poseQuality: nil)
        }
    }

    // MARK: - Autonomous Agency Controls (Floor/Standing, Active Recovery, Snooze, Escape)

    /// Disables or re-enables the camera for the current lock session only.
    /// When disabled, Vision capture stops immediately and the set falls back to Apple Watch or the work timer.
    public func setCameraDisabledForSession(_ disabled: Bool) {
        guard isLocked, celebration == nil, isCameraDisabledForSession != disabled else { return }
        isCameraDisabledForSession = disabled
        Self.sessionLogger.notice("Camera disabled for session set to \(disabled, privacy: .public)")

        if disabled {
            visionStartTask?.cancel()
            visionStartTask = nil
            visionPipeline.stop()
            cameraSession = nil
            activeCameraName = nil
            latestVisionFrame = nil
            faultLatch.reset()
            updatePresentedFormFault(nil)

            if stationPhase == .work, fusionEngine != nil {
                let monoNow = monotonicNowProvider()
                let trackingMode = currentExercise?.visionSpec.trackingMode ?? .isotonicRep
                let occludedPose = PoseFrameResult(
                    timestamp: monoNow,
                    trackingMode: trackingMode,
                    phase: .occluded,
                    repCount: currentRepCount,
                    frameQualityScore: 0,
                    isPoseVisible: false,
                    averageConfidence: 0
                )
                if let snapshot = fusionEngine?.ingest(pose: occludedPose, watch: nil, at: monoNow) {
                    applyFusionSnapshot(snapshot, poseQuality: nil)
                }
            }
            publishWatchCue(at: nowProvider())
        } else {
            cameraErrorMessage = nil
            visionStartTask?.cancel()
            visionStartTask = Task { [weak self] in
                await self?.startVisionForCurrentStation()
            }
        }
    }

    /// Toggles the camera on or off for the current lock session only.
    public func toggleCameraForCurrentSession() {
        setCameraDisabledForSession(!isCameraDisabledForSession)
    }

    /// Instantly toggles between Floor and Standing quiet, rebuilding active stations cleanly.
    public func selectEnvironmentMode(_ mode: WorkoutEnvironmentMode) {
        guard environmentMode != mode, celebration == nil else { return }
        environmentMode = mode

        guard isLocked, let currentPlan = activePlan else { return }
        let now = nowProvider()
        let rebuiltPlan = buildPlan(kind: currentPlan.kind, environmentMode: mode, at: now)
        guard !rebuiltPlan.stations.isEmpty else { return }

        replaceActivePlanPreservingSession(
            rebuiltPlan,
            announcement: "Switched to \(mode.displayName). Starting \(rebuiltPlan.stations[0].exerciseName)."
        )
    }

    /// 1-tap "Sore / Low Energy? Swap to Active Recovery" preserving verified movement unlock.
    @discardableResult
    public func swapToActiveRecovery() -> SnoozeOutcome? {
        guard isLocked, celebration == nil else { return nil }
        let now = nowProvider()
        let (outcome, updatedProfile) = lockPolicyEngine.handleSnoozeOrOverride(
            request: .activeRecoverySwap,
            reasonTag: nil,
            for: profile,
            now: now,
            calendar: calendar
        )
        profile = updatedProfile
        usedActiveRecoverySwapInCurrentSession = true
        snoozeFeedbackMessage = outcome.message

        let recoveryPlan = buildPlan(kind: .activeRecovery, environmentMode: environmentMode, at: now)
        if !recoveryPlan.stations.isEmpty {
            replaceActivePlanPreservingSession(
                recoveryPlan,
                announcement: "Switched to Active Recovery. Starting \(recoveryPlan.stations[0].exerciseName)."
            )
        }
        persistState()
        return outcome
    }

    /// Processes a stage-aware free snooze, debt borrow, or strict debt-only override.
    /// Releases the kiosk cleanly and persists updated debt & snooze history when granted.
    @discardableResult
    public func requestSnooze(
        request: SnoozeRequestKind? = nil,
        reasonTag: String? = nil
    ) -> SnoozeOutcome {
        // The session is already verified and logged during the celebration; nothing to snooze.
        if celebration != nil {
            return SnoozeOutcome(granted: false, message: "Session already complete.")
        }
        let now = nowProvider()
        let resolvedRequest = request ?? (isStrictSnoozeStage ? .debtOnlyOverride : .freeOrDebtSnooze)
        let (outcome, updatedProfile) = lockPolicyEngine.handleSnoozeOrOverride(
            request: resolvedRequest,
            reasonTag: reasonTag,
            for: profile,
            now: now,
            calendar: calendar
        )

        snoozeFeedbackMessage = outcome.granted ? outcome.message : (outcome.denialReason ?? outcome.message)

        if outcome.granted {
            profile = updatedProfile
            snoozedUntil = now.addingTimeInterval(TimeInterval(outcome.deferralDurationMinutes * 60))
            snoozeCountBeforeCompletion += 1
            readinessEvaluation = progressionEngine.evaluateReadiness(
                for: profile,
                asOf: now,
                calendar: calendar
            )
            persistState()
            teardownActiveSession(stopSpeech: true, unlockKiosk: true)
            statusMessage = outcome.message
            refreshScheduleSnapshot(at: now)
        }

        return outcome
    }

    /// Validates a 32-character emergency recovery phrase, logs the emergency override, and unlocks.
    @discardableResult
    public func submitRecoveryPhrase(_ candidate: String) -> Bool {
        let expected = profile.emergencyRecoveryPhrase
        guard CaliLockSettingsStore.validateRecoveryPhrase(candidate, against: expected) else {
            recoveryPhraseError = "That does not match your 32-character recovery phrase."
            return false
        }

        recoveryPhraseError = nil
        let accepted = kioskController.submitRecoveryPhrase(candidate, expectedPhrase: expected)
        guard accepted else {
            recoveryPhraseError = "Recovery phrase could not be verified."
            return false
        }

        // Handle idempotently whether or not the KioskLockControlling implementation
        // synchronously invoked `onEmergencyEscapeTriggered`.
        if isLocked {
            handleEmergencyEscapeTriggered(reason: KioskLockController.recoveryPhraseEscapeReason)
        }
        return true
    }

    /// Handles completion of either the 15-second `Ctrl+Opt+Cmd+Esc` hold or recovery phrase submission.
    public func handleEmergencyEscapeTriggered(reason: String) {
        // During the celebration the session is already logged: unlock instantly, log no override.
        if celebration != nil {
            finishCelebration(animatedUnlock: false, endedEarly: true)
            return
        }
        guard isLocked else { return }

        let now = nowProvider()
        let (outcome, updatedProfile) = lockPolicyEngine.handleSnoozeOrOverride(
            request: .emergencyEscape,
            reasonTag: reason,
            for: profile,
            now: now,
            calendar: calendar
        )

        profile = updatedProfile
        snoozedUntil = now.addingTimeInterval(TimeInterval(outcome.deferralDurationMinutes * 60))
        readinessEvaluation = progressionEngine.evaluateReadiness(
            for: profile,
            asOf: now,
            calendar: calendar
        )
        persistState()
        teardownActiveSession(stopSpeech: true, unlockKiosk: true)
        statusMessage = outcome.message
        refreshScheduleSnapshot(at: now)
    }

    // MARK: - Watch Session Link

    /// Applies a watch action. A heads-up choice starts the session now ("choosing early just starts sooner");
    /// during a session it switches Floor / Standing quiet or swaps to Active Recovery, exactly like the lock screen.
    public func handleWatchCommand(_ command: WatchSessionCommand) {
        guard celebration == nil else { return }
        let now = nowProvider()
        switch command.action {
        case .choose:
            guard let choice = command.choice else { return }
            if isLocked {
                if let mode = WatchCueBuilder.environmentMode(for: choice) {
                    selectEnvironmentMode(mode)
                } else if !usedActiveRecoverySwapInCurrentSession {
                    swapToActiveRecovery()
                }
            } else if scheduleDecision.action == .headsUp {
                pendingWatchChoice = choice
                startSession(kind: scheduleDecision.sessionKind ?? .anchor)
            }
        case .snooze:
            guard isLocked || scheduleDecision.action == .headsUp else { return }
            requestSnooze(request: .freeOrDebtSnooze)
        }
        publishWatchCue(at: now)
    }

    private func startWatchLinkStandby() {
        watchReceiver.startStandby { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self, !self.isWatchLinkRunning else { return }
                self.watchConnectionState = state
            }
        }
    }

    private func startWatchLinkIfNeeded() {
        guard !isWatchLinkRunning else { return }
        isWatchLinkRunning = true
        lastSentWatchStage = nil
        watchReceiver.setCommandHandler { [weak self] command in
            Task { @MainActor [weak self] in
                self?.handleWatchCommand(command)
            }
        }
        watchReceiver.start(
            onSample: { [weak self] sample in
                Task { @MainActor [weak self] in
                    self?.ingestWatchSample(sample)
                }
            },
            onStateChange: { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let becameConnected = state.isConnected && !self.watchConnectionState.isConnected
                    self.watchConnectionState = state
                    // A watch that connects mid-session gets the current screen at once.
                    if becameConnected { self.publishWatchCue(at: self.nowProvider()) }
                }
            }
        )
    }

    /// Stops the link. A watch still showing a heads-up or a station is sent home first; a proof screen is left up.
    private func stopWatchLink(at now: Date) {
        guard isWatchLinkRunning else { return }
        if let stage = lastSentWatchStage, stage != .finish, stage != .idle {
            watchReceiver.send(cue: WatchCueBuilder.idle(now: now))
        }
        watchReceiver.stop()
        isWatchLinkRunning = false
        lastSentWatchStage = nil
    }

    /// Unlocked ticks: the link runs during a heads-up and stops once nothing is pending.
    private func syncWatchLinkWithSchedule(at now: Date) {
        guard !isLocked, celebration == nil else { return }
        if scheduleDecision.action == .headsUp {
            startWatchLinkIfNeeded()
            publishWatchCue(at: now)
        } else {
            stopWatchLink(at: now)
        }
    }

    /// The cue for what the Mac shows right now, or `nil` when nothing is pending.
    public func currentWatchCue(at now: Date) -> WatchSessionCue? {
        if let summary = celebration {
            return finishCue(for: summary, at: now)
        }
        if isLocked, let plan = activePlan {
            return WatchCueBuilder.station(
                plan: plan,
                stage: profile.currentStage,
                index: currentStationIndex,
                phase: stationPhase,
                phaseRemainingSeconds: phaseRemainingSeconds,
                repCount: currentRepCount,
                heldSeconds: latestFusionSnapshot?.elapsedValidSeconds,
                exercise: currentExercise,
                nextExercise: nextStation.flatMap { catalog.exercise(withID: $0.exerciseId) },
                isCameraActive: cameraSession != nil,
                now: now
            )
        }
        if scheduleDecision.action == .headsUp, let trigger = scheduleDecision.nextTriggerDate {
            return WatchCueBuilder.headsUp(
                kind: scheduleDecision.sessionKind ?? .anchor,
                stage: profile.currentStage,
                triggerAt: trigger,
                now: now,
                leadSeconds: scheduleDecision.headsUpLeadSeconds
            )
        }
        return nil
    }

    private func finishCue(for summary: SessionCelebration, at now: Date) -> WatchSessionCue {
        WatchCueBuilder.finish(
            celebration: summary,
            stage: profile.currentStage,
            verifiedFraction: lastVerifiedFraction,
            dayNumber: programDayNumber,
            now: now
        )
    }

    private func publishWatchCue(at now: Date) {
        sendWatchCue(currentWatchCue(at: now))
    }

    private func sendWatchCue(_ cue: WatchSessionCue?) {
        guard isWatchLinkRunning, let cue else { return }
        watchReceiver.send(cue: cue)
        lastSentWatchStage = cue.stage
    }

    // MARK: - Watch Pairing

    /// Creates a new pairing code, saves only the derived key, and shows the code once for typing on the watch.
    /// Replaces any earlier pairing, so a watch paired before must enter the new code.
    @discardableResult
    public func createWatchPairingCode() -> String? {
        let code = WatchPairingCode.generate()
        do {
            let credential = try WatchLANPairingCredential(pairingCode: code)
            try watchPairingStore.saveCredential(credential)
            watchReceiver.updatePairingCredential(credential)
            isWatchPaired = true
            displayedWatchPairingCode = code
            watchPairingError = nil
            return code
        } catch {
            watchPairingError = error.localizedDescription
            return nil
        }
    }

    public func dismissWatchPairingCode() {
        displayedWatchPairingCode = nil
    }

    public func forgetWatchPairing() {
        do {
            try watchPairingStore.clearCredential()
            watchReceiver.updatePairingCredential(nil)
            isWatchPaired = false
            displayedWatchPairingCode = nil
            watchPairingError = nil
        } catch {
            watchPairingError = error.localizedDescription
        }
    }

    // MARK: - Cross-Device Unlock Sync

    /// `true` when cross-device unlock token sync (CloudKit or an injected adapter) is configured.
    public var isUnlockSyncEnabled: Bool {
        unlockTokenSync != nil
    }

    /// Starts observing `unlockTokenSync.tokenUpdates()` and performs an initial catch-up fetch.
    public func startUnlockSyncIfNeeded() {
        guard let sync = unlockTokenSync, !unlockSyncListenerTask.hasTask else { return }
        unlockSyncListenerTask.replace(with: Task { [weak self] in
            let updates = await sync.tokenUpdates()
            for await token in updates {
                guard !Task.isCancelled, let self else { break }
                self.applyRemoteUnlockToken(token)
            }
        })
        scheduleUnlockSyncCatchUpIfDue(at: nowProvider(), force: true)
    }

    /// Cancels unlock-sync listener and catch-up tasks.
    public func stopUnlockSync() {
        unlockSyncListenerTask.cancel()
        unlockSyncCatchUpTask.cancel()
    }

    /// Foreground hook from `NSApplicationDelegate`: pulls any completion tokens earned while away.
    public func handleApplicationDidBecomeActive() {
        scheduleUnlockSyncCatchUpIfDue(at: nowProvider(), force: true)
    }

    /// Silent-push hook from `NSApplicationDelegate`: ingests a CloudKit notification and catches up.
    public func handleRemoteNotification() async {
        #if canImport(CloudKit)
        if let cloud = unlockTokenSync as? CloudKitUnlockSync {
            await cloud.ingestRemoteNotification(now: nowProvider())
        }
        #endif
        await catchUpUnlockSync()
    }

    /// Fetches tokens completed within the last 6 hours and applies any valid unseen ones,
    /// and reconciles the shared schedule/progression profile snapshot when CloudKit profile sync is configured.
    public func catchUpUnlockSync(at date: Date? = nil) async {
        let now = date ?? nowProvider()
        if let sync = unlockTokenSync {
            lastUnlockSyncCatchUpAt = now
            let since = now.addingTimeInterval(-6 * 3_600)
            if let tokens = try? await sync.fetchTokens(completedSince: since) {
                for token in tokens {
                    applyRemoteUnlockToken(token)
                }
            }
        }
        await catchUpProfileSync(at: now)
    }

    /// Pulls the latest shared schedule/progression snapshot and merges it without clobbering local history.
    public func catchUpProfileSync(at date: Date? = nil) async {
        guard let profileSync, let remote = try? await profileSync.fetchLatest() else { return }
        let now = date ?? nowProvider()
        let merged = ProfileSyncMerger.merge(
            local: profile,
            localUpdatedAt: lastLocalProfileEditAt,
            remote: remote
        )
        guard merged.changed else { return }
        profile = progressionEngine.applyProgressionUpdate(to: merged.profile, asOf: now, calendar: calendar)
        lastSyncedProfile = profile
        persistState(publishProfile: false)
    }

    /// Evaluates an incoming `WorkoutCompletionToken` (typically from iPhone) against `UnlockClearingPolicy`
    /// and clears an active Mac lock / advances the local schedule when valid.
    @discardableResult
    public func applyRemoteUnlockToken(_ token: WorkoutCompletionToken) -> UnlockClearDecision {
        let now = nowProvider()
        let decision = unlockClearingPolicy.decision(
            for: token,
            now: now,
            lockEngagedAt: lockEngagedAt,
            appliedTokenIds: Set(appliedUnlockTokenIds)
        )
        guard case let .clear(until) = decision else {
            return decision
        }

        recordAppliedUnlockToken(token.id)
        remoteClearedUntil = max(remoteClearedUntil ?? until, until)
        lastSessionEndedAt = max(lastSessionEndedAt ?? token.completedAt, token.completedAt)
        lastCompletionToken = token
        snoozedUntil = nil
        headsUpGuardFloor = nil
        headsUpObservedAt = nil
        lastAnnouncedHeadsUpTriggerDate = nil
        markPauseDeferredSessionCompleted(at: now)
        persistState()

        let source = token.sourceDeviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceLabel = source.isEmpty ? "another device" : source
        if isLocked, celebration == nil {
            teardownActiveSession(stopSpeech: true, unlockKiosk: true)
            audioCoach.speakImmediate("Unlocked from \(sourceLabel).")
            statusMessage = "Unlocked — workout completed on \(sourceLabel)."
        } else if !isLocked {
            statusMessage = "Reset completed on \(sourceLabel)."
        }

        refreshScheduleSnapshot(at: now)
        syncWatchLinkWithSchedule(at: now)
        holdTickActivity(isLocked || scheduleDecision.action == .headsUp || headsUpGuardFloor != nil)
        return decision
    }

    private func scheduleUnlockSyncCatchUpIfDue(at now: Date, force: Bool = false) {
        guard unlockTokenSync != nil, !unlockSyncCatchUpTask.hasTask else { return }
        if !force,
           let last = lastUnlockSyncCatchUpAt,
           now.timeIntervalSince(last) < Self.lockedUnlockSyncPollSeconds {
            return
        }
        lastUnlockSyncCatchUpAt = now
        unlockSyncCatchUpTask.replace(with: Task { [weak self] in
            defer { self?.unlockSyncCatchUpTask.clear() }
            await self?.catchUpUnlockSync()
        })
    }

    private func recordAppliedUnlockToken(_ id: UUID) {
        guard !appliedUnlockTokenIds.contains(id) else { return }
        appliedUnlockTokenIds.append(id)
        if appliedUnlockTokenIds.count > 64 {
            appliedUnlockTokenIds = Array(appliedUnlockTokenIds.suffix(64))
        }
    }

    // MARK: - Failsafe Termination Cleanup

    /// Hard safety backstop wired to `NSApplicationDelegate.applicationWillTerminate`
    /// guaranteeing kiosk release and clean sensor/audio teardown.
    public func shutdownForTermination() {
        stopScheduler()
        // Mid-celebration: end it silently (no completion line) and release instantly.
        celebrationTask?.cancel()
        celebrationTask = nil
        celebration = nil
        celebrationSoundPlayed = false
        victorySoundPlayer?.stop()
        teardownActiveSession(stopSpeech: true, unlockKiosk: true)
        watchReceiver.stopStandby()
        persistState()
    }

    // MARK: - Preferences & Configuration Updates

    public func updateActiveHours(_ schedule: ActiveHoursSchedule) {
        profile.activeHours = schedule
        persistState()
        refreshScheduleSnapshot(at: nowProvider())
    }

    public func setDeferDuringActiveCalls(_ enabled: Bool) {
        preferences.deferDuringActiveCalls = enabled
        persistState()
    }

    public func setDeferDuringCalendarMeetings(_ enabled: Bool) {
        preferences.deferDuringCalendarMeetings = enabled
        persistState()
    }

    public func requestCalendarAccess() async {
        let granted = await activeCallDetector.requestCalendarAccessIfNeeded()
        calendarAccess = granted ? .granted : activeCallDetector.calendarAccessState()
        let now = nowProvider()
        activeCallStatus = await activeCallDetector.currentStatus(at: now)
        statusMessage = granted
            ? "Calendar access enabled. Meetings will defer locks automatically."
            : "Calendar access was not granted. You can enable it in System Settings → Privacy & Security."
        refreshScheduleSnapshot(at: now)
    }

    public func updateEquipment(_ mutate: (inout UserEquipmentConfig) -> Void) {
        mutate(&profile.equipment)
        if !profile.equipment.hasFloorMat {
            environmentMode = .standingQuiet
        } else if !preferStandingQuiet {
            environmentMode = .floor
        }
        persistState()
    }

    public func setPreferStandingQuiet(_ enabled: Bool) {
        preferStandingQuiet = enabled
        if enabled {
            profile.equipment.quietApartmentOnly = true
            environmentMode = .standingQuiet
        } else if profile.equipment.hasFloorMat {
            environmentMode = .floor
        }
        persistState()
    }

    public func updateAudioCoachConfiguration(_ mutate: (inout AudioCoachConfiguration) -> Void) {
        mutate(&preferences.audioCoach)
        audioCoach.configuration = preferences.audioCoach
        let activeHasKey = hasAPIKey(for: preferences.audioCoach.provider)
        ttsStatusSummary = Self.computeIdleTTSStatusSummary(
            for: preferences.audioCoach,
            hasAPIKey: activeHasKey
        )
        persistState()
    }

    public func testAudioCoachVoice() {
        audioCoach.configuration = preferences.audioCoach
        audioCoach.speakImmediate("CaliLock audio coaching is ready. Move smoothly and breathe steadily.")
        ttsStatusSummary = audioCoach.lastPlaybackStatus
    }

    /// Refreshes cached per-provider Keychain / environment credential metadata.
    /// Call on Preferences appearance or after external Keychain edits; SwiftUI renders read the cache directly.
    public func refreshTTSCredentialStatus() {
        let previousActiveHasKey = cachedTTSCredentials[preferences.audioCoach.provider]?.hasAPIKey
        var refreshed: [TTSProvider: TTSCredentialSnapshot] = [:]
        for provider in TTSProvider.allCases {
            refreshed[provider] = ttsSecretStore.credentialSnapshot(for: provider)
        }
        cachedTTSCredentials = refreshed
        let updatedActiveHasKey = refreshed[preferences.audioCoach.provider]?.hasAPIKey ?? false
        if previousActiveHasKey != updatedActiveHasKey {
            ttsStatusSummary = Self.computeIdleTTSStatusSummary(
                for: preferences.audioCoach,
                hasAPIKey: updatedActiveHasKey
            )
        }
    }

    public func hasAPIKey(for provider: TTSProvider) -> Bool {
        cachedTTSCredentials[provider]?.hasAPIKey ?? false
    }

    public func hasStoredKeychainKey(for provider: TTSProvider) -> Bool {
        cachedTTSCredentials[provider]?.hasStoredKeychainKey ?? false
    }

    public func apiKeySourceDescription(for provider: TTSProvider) -> String {
        cachedTTSCredentials[provider]?.sourceDescription
            ?? (provider == .onDevice ? "On-device (no key needed)" : "Not set")
    }

    @discardableResult
    public func saveAPIKey(_ apiKey: String, for provider: TTSProvider) -> Bool {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return clearAPIKey(for: provider)
        }
        do {
            try ttsSecretStore.saveAPIKey(trimmed, for: provider)
            cachedTTSCredentials[provider] = ttsSecretStore.credentialSnapshot(for: provider)
            ttsCredentialFeedback = "\(provider.displayName) key saved to Keychain."
            ttsStatusSummary = Self.computeIdleTTSStatusSummary(
                for: preferences.audioCoach,
                hasAPIKey: hasAPIKey(for: preferences.audioCoach.provider)
            )
            return true
        } catch {
            ttsCredentialFeedback = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func clearAPIKey(for provider: TTSProvider) -> Bool {
        do {
            try ttsSecretStore.clearAPIKey(for: provider)
            cachedTTSCredentials[provider] = ttsSecretStore.credentialSnapshot(for: provider)
            ttsCredentialFeedback = "\(provider.displayName) Keychain key cleared."
            ttsStatusSummary = Self.computeIdleTTSStatusSummary(
                for: preferences.audioCoach,
                hasAPIKey: hasAPIKey(for: preferences.audioCoach.provider)
            )
            return true
        } catch {
            ttsCredentialFeedback = error.localizedDescription
            return false
        }
    }

    public func clearTTSCache() {
        audioCoach.clearAudioCache()
        ttsStatusSummary = "Audio cache cleared"
    }

    public func setPreferContinuityCamera(_ enabled: Bool) {
        preferences.preferContinuityCamera = enabled
        persistState()
    }

    public func setShowSkeletonOverlay(_ enabled: Bool) {
        preferences.showSkeletonOverlay = enabled
        persistState()
    }

    public func setShowLiveCameraPreview(_ enabled: Bool) {
        preferences.showLiveCameraPreview = enabled
        persistState()
    }

    public func setShowSensorDiagnostics(_ enabled: Bool) {
        preferences.showSensorDiagnostics = enabled
        persistState()
    }

    // MARK: - Proactive Pause

    /// Starts today's proactive pause and returns `true`, or returns `false` when
    /// `pauseEligibility` is unavailable. A duration outside `allowedDurationsMinutes` (or `nil`) falls
    /// back to `defaultDurationMinutes`. Defers, never cancels: a lock due during the pause fires after
    /// it with a fresh 2-minute heads-up. Never touches `profile.history`, snooze counts or free snoozes.
    @discardableResult
    public func pauseScheduling(minutes requestedMinutes: Int? = nil) -> Bool {
        let now = nowProvider()
        let eligibility = pauseEligibility
        guard eligibility.isAvailable else { return false }
        let minutes = requestedMinutes.flatMap { eligibility.allowedDurationsMinutes.contains($0) ? $0 : nil }
            ?? eligibility.defaultDurationMinutes
        let entry = PauseLogEntry(
            startedAt: now,
            requestedMinutes: minutes,
            scheduledTriggerAtStart: scheduleDecision.nextTriggerDate
        )
        pauseLog = PausePolicy.pruned(pauseLog + [entry], now: now, calendar: calendar)
        pausedUntil = entry.scheduledEnd
        lastAnnouncedHeadsUpTriggerDate = nil
        headsUpObservedAt = nil
        persistState()
        refreshScheduleSnapshot(at: now)
        currentTime = now
        return true
    }

    /// Ends the active pause early. A lock that came due during the pause gets a fresh 2-minute heads-up.
    public func resumeScheduling() {
        guard pausedUntil != nil else { return }
        let now = nowProvider()
        endActivePause(at: now, reason: .resumedEarly)
        refreshScheduleSnapshot(at: now)
        currentTime = now
    }

    /// Esc or a click during the celebration: unlock now (animated). No-op (`false`) outside the celebration.
    @discardableResult
    public func skipCelebration() -> Bool {
        guard celebration != nil else { return false }
        finishCelebration(endedEarly: true)
        return true
    }

    public func setRestingHeartRateBPM(_ bpm: Double) {
        profile.restingHeartRateBPM = min(110.0, max(40.0, bpm.rounded()))
        persistState()
    }

    public func setLaunchAtLogin(_ enabled: Bool, executablePath: String? = nil) {
        do {
            if enabled {
                let resolvedPath = executablePath
                    ?? Bundle.main.executablePath
                    ?? CommandLine.arguments.first
                    ?? "/Applications/CaliLock.app/Contents/MacOS/CaliLockMac"
                launchAgentStatus = try launchAgentInstaller.install(executablePath: resolvedPath)
                preferences.launchAtLoginEnabled = launchAgentStatus.isInstalled
                statusMessage = "LaunchAgent installed for automatic startup."
            } else {
                launchAgentStatus = try launchAgentInstaller.uninstall()
                preferences.launchAtLoginEnabled = launchAgentStatus.isInstalled
                statusMessage = "LaunchAgent removed."
            }
            persistState()
        } catch {
            launchAgentStatus = launchAgentInstaller.status()
            statusMessage = "LaunchAgent update failed: \(error.localizedDescription)"
        }
    }

    public func refreshLaunchAgentStatus() {
        launchAgentStatus = launchAgentInstaller.status()
        preferences.launchAtLoginEnabled = launchAgentStatus.isInstalled
    }

    public func regenerateRecoveryPhrase() {
        profile.emergencyRecoveryPhrase = CaliLockSettingsStore.generateRecoveryPhrase()
        recoveryPhraseError = nil
        persistState()
    }

    public func copyRecoveryPhraseToPasteboard() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(profile.emergencyRecoveryPhrase, forType: .string)
    }

    // MARK: - Internal Helpers

    private func wireKioskCallbacks() {
        kioskController.onEscapeProgressChanged = { [weak self] progress in
            self?.escapeProgress = progress
        }
        kioskController.onEmergencyEscapeTriggered = { [weak self] reason in
            self?.handleEmergencyEscapeTriggered(reason: reason)
        }
        kioskController.onPlainEscapeKeyDown = { [weak self] in
            self?.skipCelebration() ?? false
        }
    }

    private func wireAudioCoachCallbacks() {
        audioCoach.onPlaybackStatusChanged = { [weak self] status in
            self?.ttsStatusSummary = status
        }
    }

    private static func computeIdleTTSStatusSummary(
        for config: AudioCoachConfiguration,
        hasAPIKey: Bool
    ) -> String {
        guard config.isEnabled else { return "Disabled" }
        switch config.provider {
        case .onDevice:
            return "Ready · On-Device"
        case .gemini:
            let model = config.geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = model.isEmpty ? TTSCatalog.defaultGeminiModel : model
            if hasAPIKey {
                return "Ready · Gemini (\(label))"
            }
            return config.enableOnDeviceFallback
                ? "Fallback: On-Device (Gemini key not set)"
                : "Gemini key not set"
        case .openRouter:
            let model = config.openRouterModel.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = model.isEmpty ? TTSCatalog.defaultOpenRouterModel : model
            if hasAPIKey {
                return "Ready · OpenRouter (\(label))"
            }
            return config.enableOnDeviceFallback
                ? "Fallback: On-Device (OpenRouter key not set)"
                : "OpenRouter key not set"
        }
    }

    private func buildPlan(
        kind: SessionKind,
        environmentMode: WorkoutEnvironmentMode,
        at date: Date
    ) -> WorkoutPlan {
        var effectiveProfile = profile
        effectiveProfile.equipment.hasFloorMat = (environmentMode == .floor)
        if environmentMode == .standingQuiet {
            effectiveProfile.equipment.quietApartmentOnly = true
        }

        if kind == .activeRecovery {
            return lockPolicyEngine.activeRecoverySubstitution(
                for: effectiveProfile,
                catalog: catalog,
                asOf: date,
                calendar: calendar
            )
        }

        return progressionEngine.generateWorkoutPlan(
            kind: kind,
            for: effectiveProfile,
            catalog: catalog,
            asOf: date,
            calendar: calendar
        )
    }

    private func replaceActivePlanPreservingSession(_ newPlan: WorkoutPlan, announcement: String) {
        activePlan = newPlan
        currentStationIndex = 0
        stationPhase = .work
        phaseRemainingSeconds = newPlan.stations[0].workSeconds
        lastAnnouncedRepCount = 0
        lastAnnouncedCountdownSecond = nil
        latestVisionFrame = nil
        latestFusionSnapshot = nil
        stationPoseQualitySamples = []
        resetStationPresentationState()
        lastCompletedSet = nil
        configureFusionEngineForCurrentStation()

        if let exercise = currentExercise {
            visionPipeline.resetEvaluator()
            visionPipeline.updateExerciseSpec(exercise.visionSpec)
        }
        audioCoach.announceTransition(announcement)
    }

    private func configureFusionEngineForCurrentStation() {
        guard let station = currentStation,
              let exercise = currentExercise ?? catalog.exercises.first
        else {
            fusionEngine = nil
            return
        }

        fusionEngine = HybridFusionEngine(
            exercise: exercise,
            targetDurationSeconds: TimeInterval(station.workSeconds),
            unlockScoreThreshold: 0.72,
            defaultRestingHeartRateBPM: profile.restingHeartRateBPM
        )
    }

    private func applyFusionSnapshot(_ snapshot: FusionSnapshot, poseQuality: Double?) {
        latestFusionSnapshot = snapshot
        if snapshot.sensorMode != .degradedUnavailable {
            lastObservedSensorMode = snapshot.sensorMode
        }
        if let poseQuality {
            stationPoseQualitySamples.append(min(1.0, max(0.0, poseQuality)))
            let mean = stationPoseQualitySamples.reduce(0, +) / Double(stationPoseQualitySamples.count)
            if currentFormScore != mean {
                currentFormScore = mean
            }
        }

        guard let station = currentStation else { return }
        updateWorkRemaining(station: station, snapshot: snapshot)
    }

    /// Work left = the station's work minus verified seconds minus timer-run seconds; finishes the set at zero.
    private func updateWorkRemaining(station: WorkoutStation, snapshot: FusionSnapshot?) {
        let verified = Int(floor(snapshot?.elapsedValidSeconds ?? 0))
        let remaining = max(0, station.workSeconds - verified - timedWorkSeconds)
        let isDone = snapshot?.isUnlockThresholdMet == true || (timedWorkSeconds > 0 && remaining == 0)
        let sensorTargetMet = (snapshot.map { $0.elapsedValidSeconds >= $0.targetDurationSeconds }) ?? false
        phaseRemainingSeconds = isDone ? 0 : max(remaining, sensorTargetMet ? 1 : remaining)

        if phaseRemainingSeconds <= 3,
           phaseRemainingSeconds >= 1,
           !isDone,
           lastAnnouncedCountdownSecond != phaseRemainingSeconds {
            lastAnnouncedCountdownSecond = phaseRemainingSeconds
            audioCoach.announceCountdown(secondsRemaining: phaseRemainingSeconds)
        }

        if isDone {
            finishCurrentStationWork(station: station, finalSnapshot: snapshot)
        }
    }

    private func finishCurrentStationWork(station: WorkoutStation, finalSnapshot: FusionSnapshot?) {
        let cameraFormScore: Double? = stationPoseQualitySamples.isEmpty
            ? nil
            : stationPoseQualitySamples.reduce(0, +) / Double(stationPoseQualitySamples.count)

        // What the rest screen shows for the set that just finished (real sensor data only).
        let trackingMode = catalog.exercise(withID: station.exerciseId)?.visionSpec.trackingMode
            ?? latestVisionFrame?.poseResult.trackingMode
            ?? .isotonicRep
        lastCompletedSet = CompletedSetSummary(
            stationIndex: currentStationIndex,
            exerciseId: station.exerciseId,
            trackingMode: trackingMode,
            repCount: currentRepCount,
            holdSeconds: Self.wholeNumber(latestVisionFrame?.poseResult.validHoldSeconds ?? 0),
            cadenceCPM: Self.wholeNumber((latestVisionFrame?.poseResult.cadenceCyclesPerMinute ?? 0).rounded()),
            averageFormScore: cameraFormScore
        )
        if trackingMode == .isotonicRep {
            completedStationRepCounts.append(currentRepCount)
        }
        faultLatch.reset()
        updatePresentedFormFault(nil)

        // Only stations with real camera pose-quality samples contribute to form score / formMeasured.
        // Watch-only and degraded/timer-run sets stay out of the camera form gate.
        if let cameraFormScore {
            accumulatedFormScores.append(cameraFormScore)
        }
        if let finalSnapshot,
           finalSnapshot.sensorMode != .degradedUnavailable || finalSnapshot.elapsedValidSeconds > 0 {
            accumulatedFusedScores.append(finalSnapshot.rollingAverageScore)
        }
        completedStationExerciseIDs.append(station.exerciseId)
        completedStationWorkSeconds += station.workSeconds
        completedStationPatterns.append(station.pattern)
        stationPoseQualitySamples = []

        guard let plan = activePlan else { return }
        let isLastStation = (currentStationIndex + 1 >= plan.stations.count)

        if isLastStation {
            completeActiveSession()
        } else if station.restSeconds > 0 {
            stationPhase = .rest
            phaseRemainingSeconds = station.restSeconds
            lastAnnouncedCountdownSecond = nil
            let nextName = plan.stations[currentStationIndex + 1].exerciseName
            audioCoach.announceTransition("Rest \(station.restSeconds) seconds. Next up: \(nextName).")
        } else {
            advanceToNextStation()
        }
    }

    private func advanceToNextStation() {
        guard let plan = activePlan else { return }
        currentStationIndex += 1
        guard currentStationIndex < plan.stations.count else {
            completeActiveSession()
            return
        }

        let station = plan.stations[currentStationIndex]
        stationPhase = .work
        phaseRemainingSeconds = station.workSeconds
        lastAnnouncedRepCount = 0
        lastAnnouncedCountdownSecond = nil
        latestVisionFrame = nil
        latestFusionSnapshot = nil
        stationPoseQualitySamples = []
        resetStationPresentationState()
        lastCompletedSet = nil

        configureFusionEngineForCurrentStation()
        if let exercise = currentExercise {
            visionPipeline.resetEvaluator()
            visionPipeline.updateExerciseSpec(exercise.visionSpec)
            audioCoach.announceTransition("Next: \(station.exerciseName). \(exercise.coaching.framingCue)")
        } else {
            audioCoach.announceTransition("Next: \(station.exerciseName).")
        }
    }

    private func completeActiveSession(reportedRPE: Int? = nil) {
        guard isLocked, celebration == nil, let plan = activePlan else { return }
        let now = nowProvider()

        // Only camera-measured stations score form. Watch-only or timer-run sessions log 0 with
        // `formMeasured: false`, keeping them out of the progression form gate and matching SessionCelebration.
        let measuredFormScore: Double? = accumulatedFormScores.isEmpty
            ? nil
            : accumulatedFormScores.reduce(0, +) / Double(accumulatedFormScores.count)
        let avgForm = measuredFormScore ?? 0
        let avgFused = accumulatedFusedScores.isEmpty
            ? 0
            : accumulatedFusedScores.reduce(0, +) / Double(accumulatedFusedScores.count)

        // Log only the patterns the plan trains: gentle top-up moves (Ignition) don't start a recovery window.
        let rawPatterns = completedStationPatterns.isEmpty
            ? plan.scheduledPatterns
            : completedStationPatterns.filter { plan.kind != .anchor || plan.scheduledPatterns.contains($0) }
        let uniquePatterns = Self.orderedUniquePatterns(rawPatterns)
        let exerciseIDs = completedStationExerciseIDs.isEmpty
            ? plan.stations.map(\.exerciseId)
            : completedStationExerciseIDs

        let entry = SessionLogEntry(
            date: now,
            kind: plan.kind,
            stageAtSession: profile.currentStage,
            exerciseIds: exerciseIDs,
            patternsWorked: uniquePatterns,
            durationSeconds: max(plan.totalDurationSeconds, sessionElapsedSeconds),
            completed: true,
            averageFormScore: min(1.0, max(0.0, avgForm)),
            formMeasured: measuredFormScore != nil,
            averageFusedScore: min(1.0, max(0.0, avgFused)),
            reportedRPE: reportedRPE,
            snoozeCountBeforeCompletion: snoozeCountBeforeCompletion,
            usedActiveRecoverySwap: usedActiveRecoverySwapInCurrentSession,
            usedEmergencyOverride: false,
            overrideReason: nil
        )

        let (token, recordedProfile) = lockPolicyEngine.recordCompletion(
            entry: entry,
            for: profile,
            sourceDeviceName: deviceName,
            // Stays .degradedUnavailable when no sensor ever reported: the token must not claim a camera check.
            sensorMode: lastObservedSensorMode,
            now: now
        )
        let progressedProfile = progressionEngine.applyProgressionUpdate(
            to: recordedProfile,
            asOf: now,
            calendar: calendar
        )

        profile = progressedProfile
        lastCompletionToken = token
        lastSessionEndedAt = now
        snoozedUntil = nil
        snoozeCountBeforeCompletion = 0
        readinessEvaluation = progressionEngine.evaluateReadiness(
            for: profile,
            asOf: now,
            calendar: calendar
        )

        markPauseDeferredSessionCompleted(at: now)
        recordAppliedUnlockToken(token.id)
        persistState()
        if let unlockTokenSync {
            Task { try? await unlockTokenSync.publish(token) }
        }

        let durationSeconds = Self.seconds(of: celebrationDuration)
        let summary = SessionCelebration(
            startedAt: now,
            endsAt: durationSeconds > 0 ? now.addingTimeInterval(durationSeconds) : now,
            kind: plan.kind,
            stationsCompleted: completedStationExerciseIDs.count,
            // A mid-session Floor/Standing or Active Recovery swap keeps the stations already done, so the
            // total covers both plans and the celebration never reads "7 of 5".
            totalStations: max(plan.stations.count, completedStationExerciseIDs.count),
            moveCount: plan.moves.count,
            roundCount: plan.roundCount,
            movedSeconds: completedStationWorkSeconds,
            verifiedRepCount: completedStationRepCounts.reduce(0, +),
            averageFormScore: measuredFormScore,
            heartRateBPM: latestWatchSample?.heartRateBPM,
            token: token
        )
        lastCelebration = summary
        lastVerifiedFraction = accumulatedFusedScores.isEmpty ? nil : min(1.0, max(0.0, avgFused))
        sendWatchCue(finishCue(for: summary, at: now))

        // Zero-length celebration: unlock synchronously (sensors stopped once by the teardown).
        guard celebrationDuration > .zero else {
            finishCelebration()
            return
        }

        // Celebration: sensors and the camera light stop now; the overlay stays up until the deadline,
        // a skip (Esc / click) or an emergency escape.
        visionStartTask?.cancel()
        visionStartTask = nil
        visionPipeline.stop()
        // The watch link stays up until the unlock so the proof screen arrives; samples are ignored meanwhile.
        fusionEngine = nil
        cameraSession = nil
        latestVisionFrame = nil
        lastSensorTimestamp = nil
        sensorsStoppedForCelebration = true
        faultLatch.reset()
        updatePresentedFormFault(nil)

        celebration = summary
        if let volume = VictorySoundPolicy.playbackVolume(for: preferences.audioCoach), let player = victorySoundPlayer {
            audioCoach.stopSpeaking() // no trailing coach line over the sound
            celebrationSoundPlayed = player.play(volume: volume)
        }

        let duration = celebrationDuration
        celebrationTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, let self, self.celebration != nil else { return }
            self.finishCelebration()
        }
    }

    /// Ends the celebration: one completion line, then the unlock (animated unless an emergency path). An early
    /// end (skip, Esc, emergency) while the sound still rings stays silent: the sound is the completion cue. The
    /// celebration (DirectionCTheme.Motion.celebrationSeconds) outlasts the sound, so a natural end speaks at once.
    private func finishCelebration(animatedUnlock: Bool = true, endedEarly: Bool = false) {
        celebrationTask?.cancel()
        celebrationTask = nil
        celebration = nil
        let soundPlayed = celebrationSoundPlayed
        celebrationSoundPlayed = false
        if !(endedEarly && soundPlayed) {
            audioCoach.speakImmediate("Session complete. Well done.")
        }
        teardownActiveSession(stopSpeech: false, unlockKiosk: true, animatedUnlock: animatedUnlock)
        statusMessage = "Session verified and logged."
        refreshScheduleSnapshot(at: nowProvider())
    }

    /// Only `finishCelebration` animates the unlock; every other caller (snooze, debt override,
    /// emergency hold, recovery phrase, termination) keeps the instant default.
    private func teardownActiveSession(stopSpeech: Bool, unlockKiosk: Bool, animatedUnlock: Bool = false) {
        visionStartTask?.cancel()
        visionStartTask = nil

        if stopSpeech {
            audioCoach.stopSpeaking()
        }
        if sensorsStoppedForCelebration {
            // Already stopped when the celebration began; each sensor is stopped exactly once per session.
            sensorsStoppedForCelebration = false
        } else {
            visionPipeline.stop()
        }
        stopWatchLink(at: nowProvider())
        if unlockKiosk {
            kioskController.unlock(animated: animatedUnlock)
        }

        isLocked = false
        lockEngagedAt = nil
        activePlan = nil
        currentStationIndex = 0
        stationPhase = .work
        phaseRemainingSeconds = 0
        latestVisionFrame = nil
        latestFusionSnapshot = nil
        cameraSession = nil
        isCameraDisabledForSession = false
        escapeProgress = .idle
        fusionEngine = nil
        lastSensorTimestamp = nil
        faultLatch.reset()
        updatePresentedFormFault(nil)
    }

    private func refreshScheduleSnapshot(at now: Date) {
        readinessEvaluation = progressionEngine.evaluateReadiness(
            for: profile,
            asOf: now,
            calendar: calendar
        )
        let deferForCall = (preferences.deferDuringActiveCalls || preferences.deferDuringCalendarMeetings)
            && activeCallStatus.shouldDeferLock(at: now)
        applyScheduleDecision(evaluatePolicy(at: now, isInActiveCallOrMeeting: deferForCall), at: now)
    }

    /// Stores a decision; a new trigger restarts the countdown (`countdownStartedAt`), no trigger clears it. A call
    /// deferral slides its trigger every tick, so the countdown keeps the start it had when the call began.
    private func applyScheduleDecision(_ decision: LockScheduleDecision, at now: Date) {
        let previous = scheduleDecision
        scheduleDecision = decision
        guard let trigger = decision.nextTriggerDate else {
            countdownStartedAt = nil
            return
        }
        let callStillDeferring = previous.deferralReason == .activeCallOrCamera && decision.deferralReason == .activeCallOrCamera
        if countdownStartedAt == nil || (trigger != previous.nextTriggerDate && !callStillDeferring) {
            countdownStartedAt = now
        }
    }

    private func evaluatePolicy(at now: Date, isInActiveCallOrMeeting: Bool) -> LockScheduleDecision {
        Self.evaluatePolicy(
            engine: lockPolicyEngine,
            profile: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil,
            remoteClearedUntil: remoteClearedUntil,
            launchedAt: launchedAt,
            lockWasOverdueAtLaunch: lockWasOverdueAtLaunch,
            pauseLog: pauseLog,
            headsUpGuardFloor: headsUpGuardFloor,
            isInActiveCallOrMeeting: isInActiveCallOrMeeting,
            calendar: calendar
        )
    }

    /// The one schedule evaluation path (init, tick, refresh): the engine with the `notBefore` floor.
    private static func evaluatePolicy(
        engine: any LockPolicyEvaluating,
        profile: UserProgressionProfile,
        now: Date,
        lastSessionEndedAt: Date?,
        snoozedUntil: Date?,
        remoteClearedUntil: Date? = nil,
        launchedAt: Date,
        lockWasOverdueAtLaunch: Bool,
        pauseLog: [PauseLogEntry],
        headsUpGuardFloor: Date?,
        isInActiveCallOrMeeting: Bool,
        calendar: Calendar
    ) -> LockScheduleDecision {
        engine.evaluateSchedule(
            for: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil,
            notBefore: schedulingFloor(
                launchedAt: launchedAt,
                lockWasOverdueAtLaunch: lockWasOverdueAtLaunch,
                profile: profile,
                pauseLog: pauseLog,
                headsUpGuardFloor: headsUpGuardFloor,
                snoozedUntil: snoozedUntil,
                remoteClearedUntil: remoteClearedUntil,
                now: now,
                calendar: calendar
            ),
            isInActiveCallOrMeeting: isInActiveCallOrMeeting,
            calendar: calendar
        )
    }

    /// Latest of: launch + one interval (never lock on launch; capped at `relaunchGraceSeconds` when a lock was
    /// already overdue, and at an active snooze so relaunching during a snooze cannot bypass snooze expiry), the
    /// pause floor (pause end + heads-up), the heads-up guard, and any cross-device completion token clearance.
    static func schedulingFloor(
        launchedAt: Date,
        lockWasOverdueAtLaunch: Bool = false,
        profile: UserProgressionProfile,
        pauseLog: [PauseLogEntry],
        headsUpGuardFloor: Date?,
        snoozedUntil: Date? = nil,
        remoteClearedUntil: Date? = nil,
        now: Date,
        calendar: Calendar
    ) -> Date {
        let interval = TimeInterval(profile.effectiveSnackIntervalMinutes * 60)
        var floor = launchedAt.addingTimeInterval(lockWasOverdueAtLaunch ? min(interval, relaunchGraceSeconds) : interval)
        if let snoozedUntil, snoozedUntil > launchedAt {
            floor = min(floor, snoozedUntil)
        }
        if let pauseFloor = PausePolicy.schedulingFloor(for: pauseLog, now: now) {
            floor = max(floor, pauseFloor)
        }
        if let headsUpGuardFloor {
            floor = max(floor, headsUpGuardFloor)
        }
        if let remoteClearedUntil {
            floor = max(floor, remoteClearedUntil)
        }
        return floor
    }

    /// The heads-up guard: now + the full lead, capped ten seconds (several ticks) before the active window ends so a
    /// lock first seen late in the day still fires today with what lead is left (defers, never cancels).
    private func cappedHeadsUpGuard(at now: Date) -> Date {
        let full = now.addingTimeInterval(LockPolicyEngine.headsUpLeadSeconds)
        guard let end = profile.activeHours.activeWindowEnd(containing: now, calendar: calendar) else { return full }
        return min(full, max(now, end.addingTimeInterval(-Self.windowEndHeadroomSeconds)))
    }

    private func holdTickActivity(_ hold: Bool) {
        headsUpActivity.setActive(hold)
    }

    internal func configureTickActivityHooksForTesting(
        begin: @escaping @Sendable () -> any NSObjectProtocol,
        end: @escaping @Sendable (any NSObjectProtocol) -> Void
    ) {
        headsUpActivity.replaceHandlers(begin: begin, end: end)
    }

    // MARK: - Pause Log Helpers

    /// Entries whose scheduled end has passed without an explicit end become `.expired` at `scheduledEnd`.
    private static func finalizeExpiredPauses(_ log: [PauseLogEntry], at now: Date) -> [PauseLogEntry] {
        log.map { entry in
            guard entry.endedAt == nil, now >= entry.scheduledEnd else { return entry }
            var finished = entry
            finished.endedAt = entry.scheduledEnd
            finished.endReason = .expired
            return finished
        }
    }

    private func expirePauseIfNeeded(at now: Date) {
        guard let until = pausedUntil, now >= until else { return }
        pauseLog = Self.finalizeExpiredPauses(pauseLog, at: now)
        pausedUntil = nil
        persistState()
    }

    private func endActivePause(at now: Date, reason: PauseEndReason) {
        pauseLog = Self.finalizeExpiredPauses(pauseLog, at: now)
        if let index = pauseLog.lastIndex(where: { $0.isActive(at: now) }) {
            pauseLog[index].endedAt = now
            pauseLog[index].endReason = reason
        }
        pausedUntil = nil
        headsUpObservedAt = nil
        persistState()
    }

    /// Stamps only the latest pause started today (or one still running / ending today, e.g. across
    /// midnight), and only when that pause deferred a lock and has no completion yet.
    private func markPauseDeferredSessionCompleted(at now: Date) {
        guard let index = pauseLog.lastIndex(where: { entry in
            entry.startedAt <= now
                && (calendar.isDate(entry.startedAt, inSameDayAs: now)
                    || entry.isActive(at: now)
                    || calendar.isDate(entry.effectiveEnd, inSameDayAs: now))
        }) else { return }
        guard pauseLog[index].deferredALock, pauseLog[index].deferredSessionCompletedAt == nil else { return }
        pauseLog[index].deferredSessionCompletedAt = now
    }

    // MARK: - Presentation State Helpers

    /// Per-station live readouts (rep count, form score, fault); called on session start and station change.
    private func resetStationPresentationState() {
        timedWorkSeconds = 0
        if currentRepCount != 0 {
            currentRepCount = 0
        }
        if currentFormScore != nil {
            currentFormScore = nil
        }
        faultLatch.reset()
        updatePresentedFormFault(nil)
    }

    private func updatePresentedFormFault(_ fault: FormFault?) {
        if presentedFormFault != fault {
            presentedFormFault = fault
        }
    }

    private func persistState(publishProfile: Bool = true) {
        let state = CaliLockPersistedState(
            profile: profile,
            preferences: preferences,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil,
            pauseLog: pauseLog,
            lastLaunchAt: launchedAt,
            remoteClearedUntil: remoteClearedUntil,
            appliedUnlockTokenIds: appliedUnlockTokenIds
        )
        try? settingsStore.saveState(state)
        if publishProfile, let profileSync, lastSyncedProfile != profile {
            let now = nowProvider()
            lastSyncedProfile = profile
            lastLocalProfileEditAt = now
            let snapshot = SyncedProfileSnapshot(from: profile, deviceName: deviceName, updatedAt: now)
            Task { try? await profileSync.publish(snapshot) }
        }
    }

    // MARK: - Formatting Helpers

    private static func orderedUniquePatterns(_ patterns: [MovementPattern]) -> [MovementPattern] {
        var seen = Set<MovementPattern>()
        var result: [MovementPattern] = []
        for pattern in patterns where seen.insert(pattern).inserted {
            result.append(pattern)
        }
        return result
    }

    private static func seconds(of duration: Duration) -> TimeInterval {
        let components = duration.components
        return TimeInterval(components.seconds) + TimeInterval(components.attoseconds) / 1e18
    }

    /// `Int(value)` that never traps on a non-finite or out-of-range sensor value.
    private static func wholeNumber(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return Int(max(Double(Int.min / 2), min(Double(Int.max / 2), value)))
    }

    public static func formatDuration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let mins = clamped / 60
        let secs = clamped % 60
        return "\(mins):\(secs < 10 ? "0" : "")\(secs)"
    }

    /// "4:10 PM" or "16:10" per the calendar's locale, in its time zone (the one UI clock format).
    public static func formatClockTime(_ date: Date, calendar: Calendar) -> String {
        MenuBarFormat.clockString(date, calendar: calendar, locale: calendar.locale ?? .autoupdatingCurrent)
    }

    /// Sentence-case session names (Preferences history, status lines). Active Recovery is the feature's name,
    /// so it keeps its capitals.
    public static func sessionKindDisplayName(_ kind: SessionKind) -> String {
        switch kind {
        case .anchor: "Anchor session"
        case .morningWarmup: "Morning warm-up"
        case .exerciseSnack: "Exercise snack"
        case .activeRecovery: "Active Recovery"
        }
    }
}

/// Thread-safe RAII wrapper around `ProcessInfo` activity assertions so App Nap tokens are always
/// released on `deinit` cleanly under Swift 6 strict concurrency.
private final class TickActivityHandle: @unchecked Sendable {
    private let lock = NSLock()
    private var token: (any NSObjectProtocol)?
    private var beginHandler: @Sendable () -> any NSObjectProtocol
    private var endHandler: @Sendable (any NSObjectProtocol) -> Void

    init(
        begin: @escaping @Sendable () -> any NSObjectProtocol = {
            ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
                reason: "CaliLock heads-up before a lock"
            )
        },
        end: @escaping @Sendable (any NSObjectProtocol) -> Void = {
            ProcessInfo.processInfo.endActivity($0)
        }
    ) {
        self.beginHandler = begin
        self.endHandler = end
    }

    func setActive(_ hold: Bool) {
        let toEnd: ((any NSObjectProtocol), @Sendable (any NSObjectProtocol) -> Void)? = lock.withLock {
            if hold, token == nil {
                token = beginHandler()
                return nil
            } else if !hold, let existing = token {
                token = nil
                return (existing, endHandler)
            }
            return nil
        }
        if let (existing, end) = toEnd {
            end(existing)
        }
    }

    func replaceHandlers(
        begin: @escaping @Sendable () -> any NSObjectProtocol,
        end: @escaping @Sendable (any NSObjectProtocol) -> Void
    ) {
        let toEnd: ((any NSObjectProtocol), @Sendable (any NSObjectProtocol) -> Void)? = lock.withLock {
            let previous: ((any NSObjectProtocol), @Sendable (any NSObjectProtocol) -> Void)?
            if let existing = token {
                token = nil
                previous = (existing, endHandler)
            } else {
                previous = nil
            }
            beginHandler = begin
            endHandler = end
            return previous
        }
        if let (existing, end) = toEnd {
            end(existing)
        }
    }

    deinit {
        let toEnd: ((any NSObjectProtocol), @Sendable (any NSObjectProtocol) -> Void)? = lock.withLock {
            guard let existing = token else { return nil }
            token = nil
            return (existing, endHandler)
        }
        if let (existing, end) = toEnd {
            end(existing)
        }
    }
}

/// Thread-safe handle allowing `@MainActor` objects to cancel stored tasks cleanly in `deinit` under Swift 6.
private final class CancellableTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    var hasTask: Bool {
        lock.withLock { task != nil }
    }

    func replace(with newTask: Task<Void, Never>) {
        let old = lock.withLock { () -> Task<Void, Never>? in
            let previous = task
            task = newTask
            return previous
        }
        old?.cancel()
    }

    func clear() {
        lock.withLock { task = nil }
    }

    func cancel() {
        let old = lock.withLock { () -> Task<Void, Never>? in
            let previous = task
            task = nil
            return previous
        }
        old?.cancel()
    }

    deinit {
        cancel()
    }
}
