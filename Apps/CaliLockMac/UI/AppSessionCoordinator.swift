import AppKit
import AVFoundation
import CaliLockCore
import Foundation
import Observation
import SwiftUI

// MARK: - Supporting UI State Types

/// User-selectable workout environment preference on the Lock Overlay and in Preferences.
public enum WorkoutEnvironmentMode: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case floor
    case standingQuiet

    public var displayName: String {
        switch self {
        case .floor: "Floor"
        case .standingQuiet: "Standing Quiet"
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
    public let catalog: CalisthenicsCatalog

    // MARK: - Scheduler & System Status

    public private(set) var scheduleDecision: LockScheduleDecision
    public private(set) var activeCallStatus: ActiveCallStatus = .clear
    public private(set) var readinessEvaluation: ReadinessEvaluation
    public private(set) var launchAgentStatus: LaunchAgentStatus
    public private(set) var calendarAccessGranted: Bool = false
    public private(set) var statusMessage: String?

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
    public private(set) var latestFusionSnapshot: FusionSnapshot?
    public private(set) var cameraSession: AVCaptureSession?
    public private(set) var activeCameraName: String?
    public private(set) var cameraThermalMode: CameraThermalMode = .nominal12FPS
    public private(set) var cameraErrorMessage: String?
    public private(set) var escapeProgress: EmergencyEscapeProgress = .idle
    public private(set) var lastCompletionToken: WorkoutCompletionToken?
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
    private let nowProvider: @Sendable () -> Date
    private let monotonicNowProvider: @Sendable () -> TimeInterval
    private let calendar: Calendar
    private let deviceName: String

    // MARK: - Internal Runtime State

    private var cachedTTSCredentials: [TTSProvider: TTSCredentialSnapshot] = [:]

    private var schedulerTask: Task<Void, Never>?
    private var visionStartTask: Task<Void, Never>?
    private var fusionEngine: HybridFusionEngine?
    private var lastAnnouncedHeadsUpTriggerDate: Date?
    private var lastAnnouncedRepCount: Int = 0
    private var lastAnnouncedCountdownSecond: Int?
    private var lastObservedSensorMode: SensorMode = .degradedUnavailable
    private var lastSensorTimestamp: TimeInterval?

    private var stationPoseQualitySamples: [Double] = []
    private var accumulatedFormScores: [Double] = []
    private var accumulatedFusedScores: [Double] = []
    private var completedStationExerciseIDs: [String] = []
    private var completedStationPatterns: [MovementPattern] = []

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
        nowProvider: @escaping @Sendable () -> Date = Date.init,
        monotonicNowProvider: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        calendar: Calendar = .current,
        deviceName: String = Host.current().localizedName ?? "Mac",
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
        self.nowProvider = nowProvider
        self.monotonicNowProvider = monotonicNowProvider
        self.calendar = calendar
        self.deviceName = deviceName

        self.profile = loadedState.profile
        self.preferences = loadedState.preferences
        self.lastSessionEndedAt = loadedState.lastSessionEndedAt
        self.snoozedUntil = loadedState.snoozedUntil

        let prefersStanding = !loadedState.profile.equipment.hasFloorMat
        self.preferStandingQuiet = prefersStanding
        self.environmentMode = prefersStanding ? .standingQuiet : .floor

        self.audioCoach.configuration = loadedState.preferences.audioCoach
        self.launchAgentStatus = launchAgentInstaller.status()
        self.readinessEvaluation = progressionEngine.evaluateReadiness(
            for: loadedState.profile,
            asOf: initialNow,
            calendar: calendar
        )
        self.scheduleDecision = lockPolicyEngine.evaluateSchedule(
            for: loadedState.profile,
            now: initialNow,
            lastSessionEndedAt: loadedState.lastSessionEndedAt,
            snoozedUntil: loadedState.snoozedUntil,
            isInActiveCallOrMeeting: false,
            calendar: calendar
        )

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

        if autoStartScheduler {
            startScheduler()
        }
    }

    /// Production convenience initializer wiring real macOS services (`KioskLockController`,
    /// `ActiveCallDetector`, `LaunchAgentInstaller`, `VisionPosePipeline`, `WatchLANReceiver`, `AudioCoach`).
    public convenience init() {
        let store = CaliLockSettingsStore(fileURL: CaliLockSettingsStore.defaultApplicationSupportURL())
        let initialPrefs = store.loadPreferences()
        let secretStore = KeychainSecretStore()
        self.init(
            catalog: nil,
            progressionEngine: ProgressionEngine(),
            lockPolicyEngine: LockPolicyEngine(),
            settingsStore: store,
            kioskController: KioskLockController(),
            activeCallDetector: ActiveCallDetector(),
            launchAgentInstaller: LaunchAgentInstaller(),
            visionPipeline: VisionPosePipeline(),
            watchReceiver: WatchLANReceiver(),
            audioCoach: AudioCoach(
                configuration: initialPrefs.audioCoach,
                httpTransport: URLSessionHTTPTransport(),
                secretStore: secretStore
            ),
            ttsSecretStore: secretStore,
            autoStartScheduler: true
        )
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
                    currentProgress = min(1.0, max(0.0, snapshot.elapsedValidSeconds / snapshot.targetDurationSeconds)) * 0.85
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
                return min(1.0, max(0.0, snapshot.elapsedValidSeconds / snapshot.targetDurationSeconds))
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

    public var menuBarIconName: String {
        if isLocked {
            return "lock.fill"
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

    public var menuBarCompactLabel: String {
        if isLocked {
            return Self.formatDuration(phaseRemainingSeconds)
        }
        let now = nowProvider()
        switch scheduleDecision.action {
        case .headsUp:
            if let trigger = scheduleDecision.nextTriggerDate {
                let remaining = max(1, Int(ceil(trigger.timeIntervalSince(now))))
                return Self.formatDuration(remaining)
            }
            return "Soon"
        case .deferred:
            switch scheduleDecision.deferralReason {
            case .activeCallOrCamera, .calendarMeeting:
                return "Call"
            case .snoozed:
                if let snoozedUntil {
                    let mins = max(1, Int(ceil(snoozedUntil.timeIntervalSince(now) / 60.0)))
                    return "\(mins)m"
                }
                return "Snoozed"
            case .outsideActiveHours, .cooldownActive, .none:
                return ""
            }
        case .none, .engageLock:
            return ""
        }
    }

    public var menuBarStatusSubtitle: String {
        if isLocked {
            let name = currentStation?.exerciseName ?? "Movement Reset"
            return "Locked · \(name) (\(Self.formatDuration(phaseRemainingSeconds)))"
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
    /// automatic lock engagement, and active rest/workout timers.
    public func startScheduler() {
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

    /// Stops the 1 Hz scheduler loop without unlocking an active session.
    public func stopScheduler() {
        schedulerTask?.cancel()
        schedulerTask = nil
    }

    /// Evaluates one deterministic 1-second tick of the schedule & active workout engine.
    public func evaluateSchedulerTick() async {
        let now = nowProvider()
        readinessEvaluation = progressionEngine.evaluateReadiness(
            for: profile,
            asOf: now,
            calendar: calendar
        )

        if isLocked {
            advanceWorkoutTick()
            return
        }

        let callStatus = await activeCallDetector.currentStatus(at: now)
        activeCallStatus = callStatus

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

        let decision = lockPolicyEngine.evaluateSchedule(
            for: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil,
            isInActiveCallOrMeeting: shouldDeferForCallOrMeeting,
            calendar: calendar
        )
        scheduleDecision = decision

        switch decision.action {
        case .headsUp:
            if let trigger = decision.nextTriggerDate,
               lastAnnouncedHeadsUpTriggerDate != trigger {
                lastAnnouncedHeadsUpTriggerDate = trigger
                let kindLabel = Self.sessionKindDisplayName(decision.sessionKind ?? .anchor)
                audioCoach.announceTransition("Heads up: your \(kindLabel) starts in two minutes.")
            }

        case .engageLock:
            lastAnnouncedHeadsUpTriggerDate = nil
            startSession(kind: decision.sessionKind ?? .anchor)

        case .none, .deferred:
            lastAnnouncedHeadsUpTriggerDate = nil
        }
    }

    // MARK: - Active Session Lifecycle

    /// Begins a locked workout session immediately (either scheduled or manually launched from MenuBar).
    public func startSession(kind: SessionKind) {
        guard !isLocked else { return }

        let now = nowProvider()
        let initialMode: WorkoutEnvironmentMode = (preferStandingQuiet || !profile.equipment.hasFloorMat)
            ? .standingQuiet
            : .floor
        environmentMode = initialMode

        let plan = buildPlan(kind: kind, environmentMode: initialMode, at: now)
        guard !plan.stations.isEmpty else {
            statusMessage = plan.framingMessage
            return
        }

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
        kioskController.lock { [weak self] _, isPrimary in
            guard let self else {
                return AnyView(SecondaryLockCurtainView(coordinator: nil))
            }
            if isPrimary {
                return AnyView(LockOverlayView(coordinator: self))
            } else {
                return AnyView(SecondaryLockCurtainView(coordinator: self))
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
                    self?.watchConnectionState = state
                }
            }
        )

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
    }

    /// Starts the Vision pose pipeline for the active exercise (idempotent and callable directly in tests).
    public func startVisionForCurrentStation() async {
        guard isLocked, !visionPipeline.isRunning, let exercise = currentExercise else { return }
        do {
            try await visionPipeline.start(
                spec: exercise.visionSpec,
                preferContinuityCamera: preferences.preferContinuityCamera,
                onFrame: { [weak self] frame in
                    self?.ingestVisionFrame(frame)
                }
            )
            cameraSession = visionPipeline.captureSession
            activeCameraName = visionPipeline.activeCameraName
            cameraThermalMode = visionPipeline.thermalMode
            cameraErrorMessage = nil
        } catch {
            cameraSession = nil
            cameraErrorMessage = error.localizedDescription
        }
    }

    /// Advances the active workout timer by 1 second (drives rest countdowns, 3-2-1 voice cues,
    /// and sensor staleness checks during work intervals).
    public func advanceWorkoutTick() {
        guard isLocked, let plan = activePlan, currentStation != nil else { return }

        sessionElapsedSeconds += 1

        switch stationPhase {
        case .work:
            // Evaluate staleness against monotonic clock when operating in real time
            // (guarding against synthetic test timestamps that don't match systemUptime).
            let monoNow = monotonicNowProvider()
            if let lastTS = lastSensorTimestamp,
               monoNow >= lastTS,
               (monoNow - lastTS) <= 60.0,
               let snapshot = fusionEngine?.ingest(pose: nil, watch: nil, at: monoNow) {
                applyFusionSnapshot(snapshot, poseQuality: nil)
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
        guard isLocked else { return }

        latestVisionFrame = frame
        activeCameraName = frame.activeCameraName ?? visionPipeline.activeCameraName
        cameraThermalMode = frame.thermalMode
        if cameraSession == nil {
            cameraSession = visionPipeline.captureSession
        }

        guard stationPhase == .work else { return }

        let ingestTimestamp = monotonicNowProvider()
        lastSensorTimestamp = ingestTimestamp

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

    /// Instantly toggles between Floor and Standing Quiet, rebuilding active stations cleanly.
    public func selectEnvironmentMode(_ mode: WorkoutEnvironmentMode) {
        guard environmentMode != mode else { return }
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
        guard isLocked else { return nil }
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
            handleEmergencyEscapeTriggered(reason: "recovery_phrase")
        }
        return true
    }

    /// Handles completion of either the 15-second `Ctrl+Opt+Cmd+Esc` hold or recovery phrase submission.
    public func handleEmergencyEscapeTriggered(reason: String) {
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

    // MARK: - Failsafe Termination Cleanup

    /// Hard safety backstop wired to `NSApplicationDelegate.applicationWillTerminate`
    /// guaranteeing kiosk release and clean sensor/audio teardown.
    public func shutdownForTermination() {
        stopScheduler()
        teardownActiveSession(stopSpeech: true, unlockKiosk: true)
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
        calendarAccessGranted = granted
        let now = nowProvider()
        activeCallStatus = await activeCallDetector.currentStatus(at: now)
        statusMessage = granted
            ? "Calendar access enabled — meetings will defer locks automatically."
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
        latestFusionSnapshot = nil
        stationPoseQualitySamples = []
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
        }

        guard let station = currentStation else { return }

        let remaining = max(0, station.workSeconds - Int(floor(snapshot.elapsedValidSeconds)))
        phaseRemainingSeconds = snapshot.isUnlockThresholdMet ? 0 : max(remaining, snapshot.elapsedValidSeconds >= snapshot.targetDurationSeconds ? 1 : remaining)

        if phaseRemainingSeconds <= 3,
           phaseRemainingSeconds >= 1,
           !snapshot.isUnlockThresholdMet,
           lastAnnouncedCountdownSecond != phaseRemainingSeconds {
            lastAnnouncedCountdownSecond = phaseRemainingSeconds
            audioCoach.announceCountdown(secondsRemaining: phaseRemainingSeconds)
        }

        if snapshot.isUnlockThresholdMet {
            finishCurrentStationWork(station: station, finalSnapshot: snapshot)
        }
    }

    private func finishCurrentStationWork(station: WorkoutStation, finalSnapshot: FusionSnapshot) {
        let stationFormScore: Double
        if !stationPoseQualitySamples.isEmpty {
            stationFormScore = stationPoseQualitySamples.reduce(0, +) / Double(stationPoseQualitySamples.count)
        } else {
            stationFormScore = finalSnapshot.rollingAverageScore
        }

        accumulatedFormScores.append(stationFormScore)
        accumulatedFusedScores.append(finalSnapshot.rollingAverageScore)
        completedStationExerciseIDs.append(station.exerciseId)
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
        latestFusionSnapshot = nil
        stationPoseQualitySamples = []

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
        guard isLocked, let plan = activePlan else { return }
        let now = nowProvider()

        let avgForm = accumulatedFormScores.isEmpty
            ? (latestFusionSnapshot?.rollingAverageScore ?? 1.0)
            : accumulatedFormScores.reduce(0, +) / Double(accumulatedFormScores.count)
        let avgFused = accumulatedFusedScores.isEmpty
            ? (latestFusionSnapshot?.rollingAverageScore ?? 1.0)
            : accumulatedFusedScores.reduce(0, +) / Double(accumulatedFusedScores.count)

        let rawPatterns = completedStationPatterns.isEmpty ? plan.scheduledPatterns : completedStationPatterns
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
            averageFusedScore: min(1.0, max(0.0, avgFused)),
            reportedRPE: reportedRPE,
            snoozeCountBeforeCompletion: snoozeCountBeforeCompletion,
            usedActiveRecoverySwap: usedActiveRecoverySwapInCurrentSession,
            usedEmergencyOverride: false,
            overrideReason: nil
        )

        let effectiveSensorMode: SensorMode = lastObservedSensorMode == .degradedUnavailable
            ? .poseOnly
            : lastObservedSensorMode

        let (token, recordedProfile) = lockPolicyEngine.recordCompletion(
            entry: entry,
            for: profile,
            sourceDeviceName: deviceName,
            sensorMode: effectiveSensorMode,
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

        persistState()
        audioCoach.speakImmediate("Session complete. Well done — unlocking your screen now.")
        teardownActiveSession(stopSpeech: false, unlockKiosk: true)
        statusMessage = "Session verified and logged."
        refreshScheduleSnapshot(at: now)
    }

    private func teardownActiveSession(stopSpeech: Bool, unlockKiosk: Bool) {
        visionStartTask?.cancel()
        visionStartTask = nil

        if stopSpeech {
            audioCoach.stopSpeaking()
        }
        visionPipeline.stop()
        watchReceiver.stop()
        if unlockKiosk {
            kioskController.unlock()
        }

        isLocked = false
        activePlan = nil
        currentStationIndex = 0
        stationPhase = .work
        phaseRemainingSeconds = 0
        latestVisionFrame = nil
        latestFusionSnapshot = nil
        cameraSession = nil
        escapeProgress = .idle
        fusionEngine = nil
        lastSensorTimestamp = nil
    }

    private func refreshScheduleSnapshot(at now: Date) {
        readinessEvaluation = progressionEngine.evaluateReadiness(
            for: profile,
            asOf: now,
            calendar: calendar
        )
        let deferForCall = (preferences.deferDuringActiveCalls || preferences.deferDuringCalendarMeetings)
            && activeCallStatus.shouldDeferLock(at: now)
        scheduleDecision = lockPolicyEngine.evaluateSchedule(
            for: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil,
            isInActiveCallOrMeeting: deferForCall,
            calendar: calendar
        )
    }

    private func persistState() {
        let state = CaliLockPersistedState(
            profile: profile,
            preferences: preferences,
            lastSessionEndedAt: lastSessionEndedAt,
            snoozedUntil: snoozedUntil
        )
        try? settingsStore.saveState(state)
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

    public static func formatDuration(_ seconds: Int) -> String {
        let clamped = max(0, seconds)
        let mins = clamped / 60
        let secs = clamped % 60
        return "\(mins):\(secs < 10 ? "0" : "")\(secs)"
    }

    public static func formatClockTime(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        return "\(hour < 10 ? "0" : "")\(hour):\(minute < 10 ? "0" : "")\(minute)"
    }

    public static func sessionKindDisplayName(_ kind: SessionKind) -> String {
        switch kind {
        case .anchor: "Anchor Session"
        case .morningWarmup: "Morning Warm-Up"
        case .exerciseSnack: "Exercise Snack"
        case .activeRecovery: "Active Recovery"
        }
    }
}
