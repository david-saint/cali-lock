import AppKit
import AVFoundation
import CaliLockCore
import CaliLockMacKit
import Foundation
import SwiftUI
import Testing

// MARK: - Deterministic Service Mocks

@MainActor
private final class MockKioskLockController: KioskLockControlling {
    var isLocked: Bool = false
    var escapeProgress: EmergencyEscapeProgress = .idle
    var onEscapeProgressChanged: (@MainActor @Sendable (EmergencyEscapeProgress) -> Void)?
    var onEmergencyEscapeTriggered: (@MainActor @Sendable (String) -> Void)?

    var lockCallCount = 0
    var unlockCallCount = 0
    var reassertCallCount = 0
    var lastSubmittedPhrase: String?
    var firesCallbackOnPhraseSubmit = true
    var lastContentBuilder: (@MainActor (NSScreen, Bool) -> AnyView)?

    func lock(contentBuilder: @escaping @MainActor (NSScreen, Bool) -> AnyView) {
        lockCallCount += 1
        lastContentBuilder = contentBuilder
        isLocked = true
    }

    func unlock() {
        unlockCallCount += 1
        isLocked = false
        escapeProgress = .idle
    }

    func reassertKioskOptions() {
        reassertCallCount += 1
    }

    @discardableResult
    func submitRecoveryPhrase(_ candidate: String, expectedPhrase: String) -> Bool {
        lastSubmittedPhrase = candidate
        guard CaliLockSettingsStore.validateRecoveryPhrase(candidate, against: expectedPhrase) else {
            return false
        }
        unlock()
        if firesCallbackOnPhraseSubmit {
            onEmergencyEscapeTriggered?("recovery_phrase")
        }
        return true
    }

    func simulate15SecondHoldTrigger() {
        let mid = EmergencyEscapeProgress(isHolding: true, elapsedSeconds: 7.5, requiredSeconds: 15.0, triggered: false)
        escapeProgress = mid
        onEscapeProgressChanged?(mid)

        let complete = EmergencyEscapeProgress(isHolding: false, elapsedSeconds: 15.0, requiredSeconds: 15.0, triggered: true)
        escapeProgress = complete
        onEscapeProgressChanged?(complete)
        unlock()
        onEmergencyEscapeTriggered?("hotkey_15s_hold")
    }
}

private final class MockActiveCallDetector: ActiveCallDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var _status: ActiveCallStatus = .clear
    private var _calendarGrantResult: Bool = true
    private var _requestCount: Int = 0
    private var _queryCount: Int = 0

    var status: ActiveCallStatus {
        get { lock.withLock { _status } }
        set { lock.withLock { _status = newValue } }
    }

    var calendarGrantResult: Bool {
        get { lock.withLock { _calendarGrantResult } }
        set { lock.withLock { _calendarGrantResult = newValue } }
    }

    var requestCount: Int { lock.withLock { _requestCount } }
    var queryCount: Int { lock.withLock { _queryCount } }

    func requestCalendarAccessIfNeeded() async -> Bool {
        lock.withLock {
            _requestCount += 1
            return _calendarGrantResult
        }
    }

    func currentStatus(at now: Date) async -> ActiveCallStatus {
        _ = now
        return lock.withLock {
            _queryCount += 1
            return _status
        }
    }
}

private final class MockLaunchAgentInstaller: LaunchAgentInstalling, @unchecked Sendable {
    let label = "com.saint.calilock.test"
    let plistURL: URL

    private let lock = NSLock()
    private var _isInstalled = false
    private var _executablePath: String?
    private var _installCount = 0
    private var _uninstallCount = 0

    var installCount: Int { lock.withLock { _installCount } }
    var uninstallCount: Int { lock.withLock { _uninstallCount } }

    init(directory: URL) {
        self.plistURL = directory.appendingPathComponent("com.saint.calilock.test.plist")
    }

    func status() -> LaunchAgentStatus {
        lock.withLock {
            LaunchAgentStatus(
                label: label,
                plistPath: plistURL.path,
                isInstalled: _isInstalled,
                isLoaded: _isInstalled,
                executablePath: _executablePath
            )
        }
    }

    func renderPlistData(executablePath: String) throws -> Data {
        Data(executablePath.utf8)
    }

    func install(executablePath: String, bootstrapWithLaunchctl: Bool) throws -> LaunchAgentStatus {
        _ = bootstrapWithLaunchctl
        return lock.withLock {
            _installCount += 1
            _isInstalled = true
            _executablePath = executablePath
            return LaunchAgentStatus(
                label: label,
                plistPath: plistURL.path,
                isInstalled: true,
                isLoaded: true,
                executablePath: executablePath
            )
        }
    }

    func uninstall(bootoutWithLaunchctl: Bool) throws -> LaunchAgentStatus {
        _ = bootoutWithLaunchctl
        return lock.withLock {
            _uninstallCount += 1
            _isInstalled = false
            _executablePath = nil
            return LaunchAgentStatus(
                label: label,
                plistPath: plistURL.path,
                isInstalled: false,
                isLoaded: false
            )
        }
    }
}

@MainActor
private final class MockVisionPosePipeline: VisionPoseStreaming {
    var isRunning: Bool = false
    var thermalMode: CameraThermalMode = .nominal12FPS
    var activeCameraName: String? = "Mock FaceTime HD Camera"
    var captureSession: AVCaptureSession? = nil

    var startCallCount = 0
    var stopCallCount = 0
    var updateSpecCallCount = 0
    var resetEvaluatorCallCount = 0
    var lastSpec: VisionPoseSpec?
    var lastPreferContinuity: Bool?
    var startErrorToThrow: VisionPipelineError?
    var onFrameHandler: (@MainActor @Sendable (VisionOverlayFrame) -> Void)?

    func start(
        spec: VisionPoseSpec,
        preferContinuityCamera: Bool,
        onFrame: @escaping @MainActor @Sendable (VisionOverlayFrame) -> Void
    ) async throws {
        startCallCount += 1
        lastSpec = spec
        lastPreferContinuity = preferContinuityCamera
        if let startErrorToThrow {
            isRunning = false
            throw startErrorToThrow
        }
        onFrameHandler = onFrame
        isRunning = true
    }

    func updateExerciseSpec(_ spec: VisionPoseSpec) {
        updateSpecCallCount += 1
        lastSpec = spec
    }

    func resetEvaluator() {
        resetEvaluatorCallCount += 1
    }

    func stop() {
        stopCallCount += 1
        isRunning = false
        onFrameHandler = nil
    }
}

private final class MockWatchTelemetryReceiver: WatchTelemetryReceiving, @unchecked Sendable {
    static let bonjourServiceType = "_calilock._tcp"

    private let lock = NSLock()
    private var _startCallCount = 0
    private var _stopCallCount = 0
    private var _onSample: (@Sendable (WatchTelemetrySample) -> Void)?
    private var _onStateChange: (@Sendable (WatchConnectionState) -> Void)?

    var startCallCount: Int { lock.withLock { _startCallCount } }
    var stopCallCount: Int { lock.withLock { _stopCallCount } }

    func start(
        onSample: @escaping @Sendable (WatchTelemetrySample) -> Void,
        onStateChange: @escaping @Sendable (WatchConnectionState) -> Void
    ) {
        lock.withLock {
            _startCallCount += 1
            _onSample = onSample
            _onStateChange = onStateChange
        }
        onStateChange(.searching)
    }

    func stop() {
        lock.withLock {
            _stopCallCount += 1
            _onSample = nil
            _onStateChange = nil
        }
    }

    func simulateConnected(peerName: String) {
        let handler = lock.withLock { _onStateChange }
        handler?(.connected(peerName: peerName))
    }

    func simulateSample(_ sample: WatchTelemetrySample) {
        let handler = lock.withLock { _onSample }
        handler?(sample)
    }
}

@MainActor
private final class MockAudioCoach: AudioCoaching {
    var configuration: AudioCoachConfiguration = .default
    var announcedReps: [Int] = []
    var announcedFaults: [FormFault] = []
    var announcedCountdowns: [Int] = []
    var announcedTransitions: [String] = []
    var immediateUtterances: [String] = []
    var stopSpeakingCallCount = 0

    func announceRepCount(_ count: Int) {
        announcedReps.append(count)
    }

    func announceFormFault(_ fault: FormFault, at timestamp: TimeInterval) {
        _ = timestamp
        announcedFaults.append(fault)
    }

    func announceCountdown(secondsRemaining: Int) {
        announcedCountdowns.append(secondsRemaining)
    }

    func announceTransition(_ message: String) {
        announcedTransitions.append(message)
    }

    func speakImmediate(_ utterance: String) {
        immediateUtterances.append(utterance)
    }

    func stopSpeaking() {
        stopSpeakingCallCount += 1
    }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var _now: Date
    private var _monotonic: TimeInterval

    init(now: Date, monotonic: TimeInterval = 100.0) {
        self._now = now
        self._monotonic = monotonic
    }

    var now: Date {
        get { lock.withLock { _now } }
        set { lock.withLock { _now = newValue } }
    }

    var monotonic: TimeInterval {
        get { lock.withLock { _monotonic } }
        set { lock.withLock { _monotonic = newValue } }
    }
}

// MARK: - Test Harness Builder

@MainActor
private struct CoordinatorFixture {
    let tempDir: URL
    let store: CaliLockSettingsStore
    let kiosk: MockKioskLockController
    let callDetector: MockActiveCallDetector
    let launchAgent: MockLaunchAgentInstaller
    let vision: MockVisionPosePipeline
    let watch: MockWatchTelemetryReceiver
    let audio: MockAudioCoach
    let clock: TestClock
    let calendar: Calendar
    let coordinator: AppSessionCoordinator

    static func make(
        profile: UserProgressionProfile? = nil,
        preferences: CaliLockAppPreferences = .default,
        now: Date? = nil,
        lastSessionEndedAt: Date? = nil,
        snoozedUntil: Date? = nil
    ) throws -> CoordinatorFixture {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!

        // Monday, Jan 5, 2026 at 10:30:00 UTC (inside default 09:00-21:00 active window).
        let defaultNow = cal.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 10, minute: 30, second: 0))!
        let resolvedNow = now ?? defaultNow

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calilock-ui-tests-\(UUID().uuidString)", isDirectory: true)
        let storeURL = tempDir.appendingPathComponent("state.json", isDirectory: false)
        let store = CaliLockSettingsStore(fileURL: storeURL)

        let baseProfile = profile ?? UserProgressionProfile(
            currentStage: .ignition,
            startedAt: cal.date(byAdding: .day, value: -3, to: resolvedNow)!,
            equipment: .bodyweightOnly,
            activeHours: .defaultSchedule,
            restingHeartRateBPM: 62.0
        )

        try store.saveState(
            CaliLockPersistedState(
                profile: baseProfile,
                preferences: preferences,
                lastSessionEndedAt: lastSessionEndedAt,
                snoozedUntil: snoozedUntil
            )
        )

        let kiosk = MockKioskLockController()
        let callDetector = MockActiveCallDetector()
        let launchAgent = MockLaunchAgentInstaller(directory: tempDir)
        let vision = MockVisionPosePipeline()
        let watch = MockWatchTelemetryReceiver()
        let audio = MockAudioCoach()
        let clock = TestClock(now: resolvedNow, monotonic: 0.0)

        let coordinator = AppSessionCoordinator(
            catalog: try CalisthenicsCatalog.loadBundled(),
            progressionEngine: ProgressionEngine(),
            lockPolicyEngine: LockPolicyEngine(calendar: cal),
            settingsStore: store,
            kioskController: kiosk,
            activeCallDetector: callDetector,
            launchAgentInstaller: launchAgent,
            visionPipeline: vision,
            watchReceiver: watch,
            audioCoach: audio,
            nowProvider: { clock.now },
            monotonicNowProvider: { clock.monotonic },
            calendar: cal,
            deviceName: "Test-MacBook-Pro",
            autoStartScheduler: false
        )

        return CoordinatorFixture(
            tempDir: tempDir,
            store: store,
            kiosk: kiosk,
            callDetector: callDetector,
            launchAgent: launchAgent,
            vision: vision,
            watch: watch,
            audio: audio,
            clock: clock,
            calendar: cal,
            coordinator: coordinator
        )
    }

    func cleanup() {
        coordinator.shutdownForTermination()
        try? FileManager.default.removeItem(at: tempDir)
    }
}

// MARK: - AppSessionCoordinator Test Suite

@Suite("AppSessionCoordinator Deterministic Lifecycle Tests")
@MainActor
struct AppCoordinatorTests {
    @Test("Manual anchor launch engages kiosk, starts sensors, and announces first exercise")
    func manualLockEngagement() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)

        fixture.coordinator.startSession(kind: .anchor)
        await fixture.coordinator.startVisionForCurrentStation()

        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.isLocked == true)
        #expect(fixture.kiosk.lockCallCount == 1)
        #expect(fixture.watch.startCallCount == 1)
        #expect(fixture.vision.isRunning == true)
        #expect(fixture.vision.startCallCount >= 1)
        #expect(fixture.coordinator.activePlan?.kind == .anchor)
        #expect(fixture.coordinator.currentStation != nil)
        #expect(fixture.audio.announcedTransitions.count == 1)
    }

    @Test("Scheduled heads-up fires voice warning once, then engages lock at trigger time")
    func scheduledHeadsUpAndLockEngagement() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        // Stage 1: active window starts 09:00, 120m interval -> trigger at 11:00.
        let headsUpTime = cal.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 10, minute: 58, second: 30))!
        let fixture = try CoordinatorFixture.make(now: headsUpTime)
        defer { fixture.cleanup() }

        // First heads-up tick: 90s before trigger -> headsUp + single voice cue, not locked.
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .headsUp)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.lockCallCount == 0)
        #expect(fixture.audio.announcedTransitions.count == 1)

        // Second heads-up tick 1s later: must NOT spam another heads-up announcement.
        fixture.clock.now = headsUpTime.addingTimeInterval(1)
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .headsUp)
        #expect(fixture.audio.announcedTransitions.count == 1)

        // Advance to exact trigger timestamp 11:00:00 -> engages lock automatically.
        fixture.clock.now = cal.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 11, minute: 0, second: 0))!
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.isLocked == true)
        #expect(fixture.kiosk.lockCallCount == 1)
    }

    @Test("Active call and 2-minute post-call cooldown block scheduled lock engagement")
    func activeCallDeferralBlocksLockEngagement() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let triggerTime = cal.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 11, minute: 0, second: 0))!
        let fixture = try CoordinatorFixture.make(now: triggerTime)
        defer { fixture.cleanup() }

        // Active microphone call at exact trigger time -> must defer and stay unlocked.
        fixture.callDetector.status = ActiveCallStatus(
            isMicrophoneActive: true,
            postCallCooldownSeconds: 120
        )
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .deferred)
        #expect(fixture.coordinator.scheduleDecision.deferralReason == .activeCallOrCamera)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.lockCallCount == 0)

        // Call ended 60s ago -> still inside 2-minute post-call cooldown.
        fixture.callDetector.status = ActiveCallStatus(
            isMicrophoneActive: false,
            lastCallEndedAt: triggerTime,
            postCallCooldownSeconds: 120
        )
        fixture.clock.now = triggerTime.addingTimeInterval(60)
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .deferred)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.lockCallCount == 0)

        // 121s after call ended -> cooldown expired, lock now engages cleanly.
        fixture.clock.now = triggerTime.addingTimeInterval(121)
        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.lockCallCount == 1)
    }

    @Test("Outside active hours defers scheduled lock without locking kiosk")
    func outsideActiveHoursDefersLock() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let lateNight = cal.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 22, minute: 15, second: 0))!
        let fixture = try CoordinatorFixture.make(now: lateNight)
        defer { fixture.cleanup() }

        await fixture.coordinator.evaluateSchedulerTick()
        #expect(fixture.coordinator.scheduleDecision.action == .deferred)
        #expect(fixture.coordinator.scheduleDecision.deferralReason == .outsideActiveHours)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.lockCallCount == 0)
    }

    @Test("1-tap Active Recovery swap rebuilds stations to gentle mobility while keeping kiosk locked")
    func activeRecoverySwap() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .anchor)
        #expect(fixture.coordinator.activePlan?.kind == .anchor)

        let outcome = fixture.coordinator.swapToActiveRecovery()
        #expect(outcome?.granted == true)
        #expect(outcome?.swappedToActiveRecovery == true)
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.isLocked == true)
        #expect(fixture.coordinator.activePlan?.kind == .activeRecovery)
        #expect(fixture.coordinator.usedActiveRecoverySwapInCurrentSession == true)
        #expect(fixture.coordinator.profile.exerciseDebtMinutes == 0)
        #expect(fixture.vision.resetEvaluatorCallCount >= 1)
        #expect(fixture.vision.updateSpecCallCount >= 1)
    }

    @Test("Floor vs Standing Quiet toggle immediately rebuilds stations without floor-mat exercises")
    func floorVsStandingQuietRebuild() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 10, minute: 30, second: 0))!

        // Recent Push+Squat anchor forces Split B (Pull, Hinge, Core -> includes Dead Bug / Glute Bridge on Floor).
        let recentSplitA = SessionLogEntry(
            date: now.addingTimeInterval(-12 * 3600),
            kind: .anchor,
            stageAtSession: .momentum,
            exerciseIds: ["pushup_incline_t2", "squat_bodyweight_t2"],
            patternsWorked: [.push, .squat],
            durationSeconds: 600,
            completed: true
        )
        let profile = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: cal.date(byAdding: .day, value: -20, to: now)!,
            equipment: UserEquipmentConfig(hasFloorMat: true, quietApartmentOnly: true),
            history: [recentSplitA]
        )

        let fixture = try CoordinatorFixture.make(profile: profile, now: now)
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .anchor)
        #expect(fixture.coordinator.environmentMode == .floor)
        let floorStations = try #require(fixture.coordinator.activePlan?.stations)
        let hasFloorExercise = floorStations.contains { station in
            fixture.coordinator.catalog.exercise(withID: station.exerciseId)?.requiresFloorMat == true
        }
        #expect(hasFloorExercise == true)

        // Toggle to Standing Quiet -> every rebuilt station must be floor-mat-free & apartment-quiet.
        fixture.coordinator.selectEnvironmentMode(.standingQuiet)
        #expect(fixture.coordinator.environmentMode == .standingQuiet)
        let standingStations = try #require(fixture.coordinator.activePlan?.stations)
        #expect(!standingStations.isEmpty)
        for station in standingStations {
            let spec = try #require(fixture.coordinator.catalog.exercise(withID: station.exerciseId))
            #expect(spec.requiresFloorMat == false)
            #expect(spec.quietApartmentSafe == true)
        }
        #expect(fixture.vision.updateSpecCallCount >= 1)
    }

    @Test("Free snooze and Exercise Debt borrow release kiosk and persist debt")
    func freeSnoozeAndDebtBorrowPersist() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 10, minute: 30, second: 0))!

        // Stage 2 (Momentum): 1 free snooze/day, 2nd snooze borrows +2m Exercise Debt.
        let profile = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: cal.date(byAdding: .day, value: -18, to: now)!
        )
        let fixture = try CoordinatorFixture.make(profile: profile, now: now)
        defer { fixture.cleanup() }

        // 1st snooze consumes the 1 free daily allowance.
        fixture.coordinator.startSession(kind: .anchor)
        let firstOutcome = fixture.coordinator.requestSnooze(request: .freeOrDebtSnooze)
        #expect(firstOutcome.granted == true)
        #expect(firstOutcome.usedFreeSnooze == true)
        #expect(firstOutcome.addedDebtMinutes == 0)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.coordinator.snoozedUntil == now.addingTimeInterval(15 * 60))

        // 2nd snooze after snooze expires borrows +2m Exercise Debt and persists it to disk.
        fixture.clock.now = now.addingTimeInterval(16 * 60)
        fixture.coordinator.startSession(kind: .anchor)
        let secondOutcome = fixture.coordinator.requestSnooze(request: .freeOrDebtSnooze)
        #expect(secondOutcome.granted == true)
        #expect(secondOutcome.usedFreeSnooze == false)
        #expect(secondOutcome.addedDebtMinutes == 2)
        #expect(secondOutcome.newTotalDebtMinutes == 2)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)

        let persisted = fixture.store.loadState()
        #expect(persisted.profile.exerciseDebtMinutes == 2)
        #expect(persisted.snoozedUntil == fixture.clock.now.addingTimeInterval(15 * 60))
    }

    @Test("Stage 3 strict debt-only override enforces non-empty reason tag before unlocking")
    func stage3StrictOverrideRequiresReasonTag() async throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 13, minute: 0, second: 0))!
        let profile = UserProgressionProfile(
            currentStage: .resilience,
            startedAt: cal.date(byAdding: .day, value: -35, to: now)!
        )
        let fixture = try CoordinatorFixture.make(profile: profile, now: now)
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .anchor)

        // Blank reason is rejected and keeps kiosk locked.
        let denied = fixture.coordinator.requestSnooze(request: .debtOnlyOverride, reasonTag: "   ")
        #expect(denied.granted == false)
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.isLocked == true)

        // Valid reason grants 15m deferral with +2m debt and releases lock.
        let granted = fixture.coordinator.requestSnooze(request: .debtOnlyOverride, reasonTag: "Urgent deploy")
        #expect(granted.granted == true)
        #expect(granted.addedDebtMinutes == 2)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.store.loadProfile().exerciseDebtMinutes == 2)
    }

    @Test("15-second Ctrl+Opt+Cmd+Esc hold logs emergency override and unlocks kiosk")
    func emergencyEscape15SecondHold() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .anchor)
        #expect(fixture.coordinator.isLocked == true)

        fixture.kiosk.simulate15SecondHoldTrigger()

        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.vision.stopCallCount >= 1)
        #expect(fixture.watch.stopCallCount >= 1)
        #expect(fixture.audio.stopSpeakingCallCount >= 1)

        let persistedProfile = fixture.store.loadProfile()
        let overrideEntries = persistedProfile.history.filter(\.usedEmergencyOverride)
        #expect(overrideEntries.count == 1)
        #expect(overrideEntries.first?.completed == false)
        #expect(overrideEntries.first?.overrideReason == "hotkey_15s_hold")
    }

    @Test("32-character recovery phrase rejects invalid input and logs single override on valid match")
    func recoveryPhraseValidationAndUnlock() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        let validPhrase = fixture.coordinator.profile.emergencyRecoveryPhrase
        #expect(validPhrase.count == 32)

        fixture.coordinator.startSession(kind: .anchor)

        // Invalid phrase stays locked and sets error message.
        let rejected = fixture.coordinator.submitRecoveryPhrase("CL-WRONG-PHRASE")
        #expect(rejected == false)
        #expect(fixture.coordinator.recoveryPhraseError != nil)
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.kiosk.isLocked == true)

        // Exact 32-char phrase unlocks cleanly and logs exactly ONE emergency override (no double-log).
        let accepted = fixture.coordinator.submitRecoveryPhrase(validPhrase)
        #expect(accepted == true)
        #expect(fixture.coordinator.recoveryPhraseError == nil)
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)

        let persistedProfile = fixture.store.loadProfile()
        let overrideEntries = persistedProfile.history.filter(\.usedEmergencyOverride)
        #expect(overrideEntries.count == 1)
        #expect(overrideEntries.first?.overrideReason == "recovery_phrase")
    }

    @Test("Verified sensor completion unlocks kiosk, speaks completion cue, and persists SessionLogEntry")
    func verifiedWorkoutCompletionUnlocksAndPersists() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        // Stage 1 Exercise Snack: single station (45s work, 15s rest) -> completing work completes the session.
        fixture.coordinator.startSession(kind: .exerciseSnack)
        let plan = try #require(fixture.coordinator.activePlan)
        let station = try #require(plan.stations.first)
        #expect(plan.stations.count == 1)
        #expect(fixture.coordinator.isLocked == true)

        let sampleFault = FormFault(id: "posture", measuredAngleDeg: 140, faultCue: "Keep chest tall")

        // Stream verified 1 Hz Vision + Watch telemetry across full station work duration.
        for second in 0...(station.workSeconds + 1) {
            guard fixture.coordinator.isLocked else { break }
            let ts = TimeInterval(second)
            fixture.clock.monotonic = ts

            let repIncremented = (second > 0 && second % 5 == 0)
            let repCount = second / 5
            let faults = (second == 6) ? [sampleFault] : []

            let poseFrame = PoseFrame(
                timestamp: ts,
                joints: [
                    .leftShoulder: JointPoint(x: 0.45, y: 0.72),
                    .leftElbow: JointPoint(x: 0.50, y: 0.52),
                    .leftWrist: JointPoint(x: 0.54, y: 0.35)
                ]
            )
            let poseResult = PoseFrameResult(
                timestamp: ts,
                trackingMode: .isotonicRep,
                primaryAngleDeg: 110,
                phase: .descending,
                repCount: repCount,
                repIncremented: repIncremented,
                validHoldSeconds: ts,
                cadenceCyclesPerMinute: 48,
                activeFaults: faults,
                frameQualityScore: 0.94,
                isPoseVisible: true,
                averageConfidence: 0.92
            )
            let overlay = VisionOverlayFrame(
                poseFrame: poseFrame,
                poseResult: poseResult,
                primaryTripletPoints: [
                    JointPoint(x: 0.45, y: 0.72),
                    JointPoint(x: 0.50, y: 0.52),
                    JointPoint(x: 0.54, y: 0.35)
                ],
                primaryAngleDeg: 110,
                activeFaults: faults,
                currentFPS: 12.0,
                thermalMode: .nominal12FPS,
                activeCameraName: "Mock FaceTime HD Camera"
            )
            fixture.coordinator.ingestVisionFrame(overlay)

            if fixture.coordinator.isLocked {
                let watchSample = WatchTelemetrySample(
                    timestamp: ts,
                    heartRateBPM: 108,
                    restingHeartRateBPM: 62,
                    wristAccelRMS: 0.32,
                    activeKcal: Double(second) * 0.1
                )
                fixture.coordinator.ingestWatchSample(watchSample)
            }
        }

        // Kiosk released, sensors stopped, completion cue spoken without interruption.
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.kiosk.unlockCallCount == 1)
        #expect(fixture.vision.stopCallCount == 1)
        #expect(fixture.watch.stopCallCount == 1)
        #expect(fixture.audio.announcedReps.isEmpty == false)
        #expect(fixture.audio.announcedFaults.count == 1)
        #expect(fixture.audio.announcedCountdowns.contains(3))
        #expect(fixture.audio.announcedCountdowns.contains(1))
        #expect(fixture.audio.immediateUtterances.count == 1)
        #expect(fixture.audio.stopSpeakingCallCount == 0)

        // Signed completion token verified.
        let token = try #require(fixture.coordinator.lastCompletionToken)
        #expect(LockPolicyEngine.verifyToken(token) == true)
        #expect(token.kind == .exerciseSnack)

        // Persisted SessionLogEntry verified on disk.
        let persistedState = fixture.store.loadState()
        #expect(persistedState.lastSessionEndedAt == fixture.clock.now)
        let entry = try #require(persistedState.profile.history.last)
        #expect(entry.completed == true)
        #expect(entry.kind == .exerciseSnack)
        #expect(entry.usedEmergencyOverride == false)
        #expect(entry.averageFusedScore >= 0.72)
        #expect(entry.durationSeconds >= plan.totalDurationSeconds)
    }

    @Test("Multi-station rest timer announces 3-2-1 countdown and advances stations; termination unlocks safely")
    func restCountdownTransitionAndTerminationBackstop() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        // Stage 1 Anchor has multiple stations (30s work / 30s rest).
        fixture.coordinator.startSession(kind: .anchor)
        let plan = try #require(fixture.coordinator.activePlan)
        #expect(plan.stations.count >= 2)
        let firstWorkSeconds = plan.stations[0].workSeconds
        let firstRestSeconds = plan.stations[0].restSeconds

        // Complete station 0 work via verified pose frames.
        for second in 0...(firstWorkSeconds + 1) {
            guard fixture.coordinator.stationPhase == .work && fixture.coordinator.currentStationIndex == 0 else { break }
            let ts = TimeInterval(second)
            fixture.clock.monotonic = ts
            let frame = VisionOverlayFrame(
                poseFrame: PoseFrame(timestamp: ts, joints: [:]),
                poseResult: PoseFrameResult(
                    timestamp: ts,
                    trackingMode: .isotonicRep,
                    primaryAngleDeg: 100,
                    phase: .bottom,
                    frameQualityScore: 0.95,
                    isPoseVisible: true
                )
            )
            fixture.coordinator.ingestVisionFrame(frame)
        }

        #expect(fixture.coordinator.stationPhase == .rest)
        #expect(fixture.coordinator.currentStationIndex == 0)
        #expect(fixture.coordinator.phaseRemainingSeconds == firstRestSeconds)

        // Advance through rest seconds -> should announce 3, 2, 1 and move to station index 1.
        fixture.audio.announcedCountdowns = []
        for _ in 0..<firstRestSeconds {
            fixture.coordinator.advanceWorkoutTick()
        }

        #expect(fixture.audio.announcedCountdowns == [3, 2, 1])
        #expect(fixture.coordinator.currentStationIndex == 1)
        #expect(fixture.coordinator.stationPhase == .work)
        #expect(fixture.vision.resetEvaluatorCallCount >= 1)
        #expect(fixture.vision.updateSpecCallCount >= 1)

        // Hard termination safety backstop releases kiosk and stops all hardware services.
        fixture.coordinator.shutdownForTermination()
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.kiosk.unlockCallCount >= 1)
        #expect(fixture.vision.stopCallCount >= 1)
        #expect(fixture.watch.stopCallCount >= 1)
        #expect(fixture.audio.stopSpeakingCallCount >= 1)
    }

    @Test("Preferences updates, LaunchAgent toggle, and phrase regeneration persist atomically")
    func preferencesAndLaunchAgentPersist() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.coordinator.updateActiveHours(
            ActiveHoursSchedule(
                weekdayStartMinute: 8 * 60,
                weekdayEndMinute: 20 * 60,
                weekendStartMinute: 10 * 60,
                weekendEndMinute: 18 * 60,
                enableWeekendLocks: false
            )
        )
        fixture.coordinator.updateEquipment { config in
            config.hasPullUpBar = true
            config.hasParallettes = true
        }
        fixture.coordinator.updateAudioCoachConfiguration { config in
            config.speechRate = 0.48
            config.announceRepCounts = false
        }
        fixture.coordinator.setRestingHeartRateBPM(58)
        fixture.coordinator.setPreferContinuityCamera(true)
        fixture.coordinator.setShowSkeletonOverlay(false)
        fixture.coordinator.setLaunchAtLogin(true, executablePath: "/Applications/CaliLock.app/Contents/MacOS/CaliLockMac")

        let originalPhrase = fixture.coordinator.profile.emergencyRecoveryPhrase
        fixture.coordinator.regenerateRecoveryPhrase()
        let newPhrase = fixture.coordinator.profile.emergencyRecoveryPhrase

        #expect(newPhrase.count == 32)
        #expect(newPhrase != originalPhrase)
        #expect(fixture.audio.configuration.speechRate == 0.48)
        #expect(fixture.audio.configuration.announceRepCounts == false)
        #expect(fixture.launchAgent.installCount == 1)
        #expect(fixture.coordinator.launchAgentStatus.isInstalled == true)

        await fixture.coordinator.requestCalendarAccess()
        #expect(fixture.callDetector.requestCount == 1)
        #expect(fixture.coordinator.calendarAccessGranted == true)

        let reloaded = fixture.store.loadState()
        #expect(reloaded.profile.activeHours.weekdayStartMinute == 8 * 60)
        #expect(reloaded.profile.activeHours.enableWeekendLocks == false)
        #expect(reloaded.profile.equipment.hasPullUpBar == true)
        #expect(reloaded.profile.equipment.hasParallettes == true)
        #expect(reloaded.profile.restingHeartRateBPM == 58)
        #expect(reloaded.profile.emergencyRecoveryPhrase == newPhrase)
        #expect(reloaded.preferences.preferContinuityCamera == true)
        #expect(reloaded.preferences.showSkeletonOverlay == false)
        #expect(reloaded.preferences.launchAtLoginEnabled == true)
        #expect(reloaded.preferences.audioCoach.speechRate == 0.48)

        fixture.coordinator.setLaunchAtLogin(false)
        #expect(fixture.launchAgent.uninstallCount == 1)
        #expect(fixture.coordinator.launchAgentStatus.isInstalled == false)
    }

    @Test("Camera denial degrades gracefully to Apple Watch-only verification and unlocks on valid biometric effort")
    func cameraUnavailableWatchOnlyFallbackCompletes() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.vision.startErrorToThrow = .cameraPermissionDenied
        fixture.coordinator.startSession(kind: .exerciseSnack)
        await fixture.coordinator.startVisionForCurrentStation()

        let plan = try #require(fixture.coordinator.activePlan)
        let station = try #require(plan.stations.first)
        #expect(fixture.coordinator.isLocked == true)
        #expect(fixture.coordinator.cameraErrorMessage != nil)
        #expect(fixture.vision.isRunning == false)

        // Stream live Watch telemetry with elevated HR + wrist motion (Watch-only mode).
        for second in 0...(station.workSeconds + 1) {
            guard fixture.coordinator.isLocked else { break }
            let ts = TimeInterval(second)
            fixture.clock.monotonic = ts
            fixture.coordinator.ingestWatchSample(
                WatchTelemetrySample(
                    timestamp: ts,
                    heartRateBPM: 112,
                    restingHeartRateBPM: 62,
                    wristAccelRMS: 0.35,
                    activeKcal: Double(second) * 0.12
                )
            )
        }

        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        let token = try #require(fixture.coordinator.lastCompletionToken)
        #expect(token.sensorMode == .watchOnly)
        #expect(LockPolicyEngine.verifyToken(token) == true)
    }

    @Test("Cross-device clock domains normalize onto monotonic host clock and stay bothActive until unlock")
    func crossDeviceClockDomainsNormalizeAndUnlock() async throws {
        let fixture = try CoordinatorFixture.make()
        defer { fixture.cleanup() }

        fixture.coordinator.startSession(kind: .exerciseSnack)
        let plan = try #require(fixture.coordinator.activePlan)
        let station = try #require(plan.stations.first)
        #expect(fixture.coordinator.isLocked == true)

        var observedBothActiveCount = 0
        var maxElapsedValidSeconds: TimeInterval = 0

        // Vision emits CMSampleBuffer PTS (~14,500s) while Watch emits Unix epoch (~1.7676e9s),
        // and the coordinator normalizes both onto host monotonic time (clock.monotonic).
        for second in 0...(station.workSeconds + 1) {
            guard fixture.coordinator.isLocked else { break }
            let monoTS = TimeInterval(second)
            let visionPTS = 14_500.0 + monoTS
            let watchUnixEpoch = 1_767_600_000.0 + monoTS

            fixture.clock.monotonic = monoTS

            let poseFrame = PoseFrame(
                timestamp: visionPTS,
                joints: [
                    .leftShoulder: JointPoint(x: 0.45, y: 0.72),
                    .leftElbow: JointPoint(x: 0.50, y: 0.52),
                    .leftWrist: JointPoint(x: 0.54, y: 0.35)
                ]
            )
            let poseResult = PoseFrameResult(
                timestamp: visionPTS,
                trackingMode: .isotonicRep,
                primaryAngleDeg: 105,
                phase: .bottom,
                frameQualityScore: 0.92,
                isPoseVisible: true,
                averageConfidence: 0.9
            )
            let overlay = VisionOverlayFrame(
                poseFrame: poseFrame,
                poseResult: poseResult,
                primaryTripletPoints: [
                    JointPoint(x: 0.45, y: 0.72),
                    JointPoint(x: 0.50, y: 0.52),
                    JointPoint(x: 0.54, y: 0.35)
                ],
                primaryAngleDeg: 105,
                activeFaults: second == 4
                    ? [FormFault(id: "alignment", measuredAngleDeg: 145, faultCue: "Keep posture tall")]
                    : [],
                currentFPS: 12.0,
                thermalMode: .nominal12FPS,
                activeCameraName: "Mock FaceTime HD Camera"
            )
            fixture.coordinator.ingestVisionFrame(overlay)

            if fixture.coordinator.isLocked {
                fixture.coordinator.ingestWatchSample(
                    WatchTelemetrySample(
                        timestamp: watchUnixEpoch,
                        heartRateBPM: 110,
                        restingHeartRateBPM: 62,
                        wristAccelRMS: 0.34,
                        activeKcal: monoTS * 0.12
                    )
                )
            }

            if let snapshot = fixture.coordinator.latestFusionSnapshot {
                if snapshot.sensorMode == .bothActive {
                    observedBothActiveCount += 1
                }
                maxElapsedValidSeconds = max(maxElapsedValidSeconds, snapshot.elapsedValidSeconds)
            }
        }

        #expect(observedBothActiveCount >= station.workSeconds - 1)
        #expect(maxElapsedValidSeconds >= TimeInterval(station.workSeconds - 1))
        #expect(fixture.coordinator.isLocked == false)
        #expect(fixture.kiosk.isLocked == false)
        #expect(fixture.audio.announcedFaults.count == 1)

        let token = try #require(fixture.coordinator.lastCompletionToken)
        #expect(token.sensorMode == .bothActive)
        #expect(LockPolicyEngine.verifyToken(token) == true)
    }
}
