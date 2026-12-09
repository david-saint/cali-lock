// Shared deterministic test doubles for CaliLockMacTests.
// Extracted verbatim from AppCoordinatorTests.swift (access widened from `private` to internal)
// so UISnapshotHarness can reuse the same mocks and CoordinatorFixture.

import AppKit
import AVFoundation
import CaliLockCore
import CaliLockMacKit
import Foundation
import SwiftUI
import Testing

// MARK: - Deterministic Service Mocks

@MainActor
final class MockKioskLockController: KioskLockControlling {
    var isLocked: Bool = false
    var escapeProgress: EmergencyEscapeProgress = .idle
    var onEscapeProgressChanged: (@MainActor @Sendable (EmergencyEscapeProgress) -> Void)?
    var onEmergencyEscapeTriggered: (@MainActor @Sendable (String) -> Void)?
    var onPlainEscapeKeyDown: (@MainActor @Sendable () -> Bool)?

    var lockCallCount = 0
    var unlockCallCount = 0
    /// `animated` of the most recent unlock (`unlock()` records `false`); `nil` until the first unlock.
    var lastUnlockAnimated: Bool?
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
        unlock(animated: false)
    }

    /// Keeps `lastContentBuilder` so snapshot tests can render the frame shown during the fade-out.
    func unlock(animated: Bool) {
        unlockCallCount += 1
        lastUnlockAnimated = animated
        isLocked = false
        escapeProgress = .idle
    }

    /// A plain Esc keyDown while locked, as `KioskLockController`'s key monitor reports it; `true` when used.
    @discardableResult
    func simulatePlainEscape() -> Bool {
        guard isLocked else { return false }
        return onPlainEscapeKeyDown?() ?? false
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
            onEmergencyEscapeTriggered?(KioskLockController.recoveryPhraseEscapeReason)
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
        onEmergencyEscapeTriggered?(KioskLockController.emergencyHoldEscapeReason)
    }
}

final class MockActiveCallDetector: ActiveCallDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var _status: ActiveCallStatus = .clear
    private var _calendarGrantResult: Bool = true
    private var _calendarAccess: CalendarAccessState = .notDetermined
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

    var calendarAccess: CalendarAccessState {
        get { lock.withLock { _calendarAccess } }
        set { lock.withLock { _calendarAccess = newValue } }
    }

    var requestCount: Int { lock.withLock { _requestCount } }
    var queryCount: Int { lock.withLock { _queryCount } }

    func requestCalendarAccessIfNeeded() async -> Bool {
        lock.withLock {
            _requestCount += 1
            _calendarAccess = _calendarGrantResult ? .granted : .denied
            return _calendarGrantResult
        }
    }

    func calendarAccessState() -> CalendarAccessState {
        lock.withLock { _calendarAccess }
    }

    func currentStatus(at now: Date) async -> ActiveCallStatus {
        _ = now
        return lock.withLock {
            _queryCount += 1
            return _status
        }
    }
}

final class MockLaunchAgentInstaller: LaunchAgentInstalling, @unchecked Sendable {
    /// What `status().plistPath` reports (and Preferences shows). Fixed, so renders never carry the per-run
    /// temp directory; `plistURL` still points into the fixture's temp directory.
    static let displayPlistPath = "~/Library/LaunchAgents/com.saint.calilock.plist"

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
                plistPath: Self.displayPlistPath,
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
                plistPath: Self.displayPlistPath,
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
                plistPath: Self.displayPlistPath,
                isInstalled: false,
                isLoaded: false
            )
        }
    }
}

@MainActor
final class MockVisionPosePipeline: VisionPoseStreaming {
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

final class MockWatchTelemetryReceiver: WatchTelemetryReceiving, @unchecked Sendable {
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

    private var _sentCues: [WatchSessionCue] = []
    private var _onCommand: (@Sendable (WatchSessionCommand) -> Void)?

    var sentCues: [WatchSessionCue] { lock.withLock { _sentCues } }
    var isRunning: Bool { lock.withLock { _onSample != nil } }

    func send(cue: WatchSessionCue) {
        lock.withLock { _sentCues.append(cue) }
    }

    func setCommandHandler(_ handler: (@Sendable (WatchSessionCommand) -> Void)?) {
        lock.withLock { _onCommand = handler }
    }

    func simulateCommand(_ command: WatchSessionCommand) {
        let handler = lock.withLock { _onCommand }
        handler?(command)
    }
}

@MainActor
final class MockAudioCoach: AudioCoaching {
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

final class TestClock: @unchecked Sendable {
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
struct CoordinatorFixture {
    let tempDir: URL
    let store: CaliLockSettingsStore
    let kiosk: MockKioskLockController
    let callDetector: MockActiveCallDetector
    let launchAgent: MockLaunchAgentInstaller
    let vision: MockVisionPosePipeline
    let watch: MockWatchTelemetryReceiver
    let audio: MockAudioCoach
    let secretStore: any TTSSecretStoring
    let clock: TestClock
    let calendar: Calendar
    let victorySound: MockVictorySoundPlayer
    let coordinator: AppSessionCoordinator

    static func make(
        profile: UserProgressionProfile? = nil,
        catalog: CalisthenicsCatalog? = nil,
        preferences: CaliLockAppPreferences = .default,
        now: Date? = nil,
        lastSessionEndedAt: Date? = nil,
        snoozedUntil: Date? = nil,
        calendar: Calendar? = nil,
        ttsSecretStore: any TTSSecretStoring = InMemorySecretStore(),
        // `.distantPast` disables the launch floor so schedules ignore it; pass `nil` (launch = now)
        // or an explicit date to exercise it.
        launchedAt: Date? = .distantPast,
        // `.zero` unlocks synchronously at completion; tick-driven celebration tests use 3600 s.
        celebrationDuration: Duration = .zero,
        victorySoundPlayer: MockVictorySoundPlayer = MockVictorySoundPlayer(),
        pauseLog: [PauseLogEntry] = [],
        // A launch earlier the same day makes this one a relaunch (see the relaunch grace).
        lastLaunchAt: Date? = nil,
        unlockTokenSync: (any UnlockTokenSyncing)? = nil,
        profileSync: (any ProfileSyncing)? = nil,
        // `false` starts from no saved state (a fresh install); the profile and dates above are then unused.
        savesState: Bool = true
    ) throws -> CoordinatorFixture {
        // `calendar` defaults to the original fixed UTC Gregorian calendar (en_US, so clock strings
        // never depend on the machine); UISnapshotHarness passes a custom one so real-clock-driven
        // views (MenuBarView) render sensible values.
        let cal = calendar ?? utc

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

        if savesState {
            try store.saveState(
                CaliLockPersistedState(
                    profile: baseProfile,
                    preferences: preferences,
                    lastSessionEndedAt: lastSessionEndedAt,
                    snoozedUntil: snoozedUntil,
                    pauseLog: pauseLog,
                    lastLaunchAt: lastLaunchAt
                )
            )
        }

        let kiosk = MockKioskLockController()
        let callDetector = MockActiveCallDetector()
        let launchAgent = MockLaunchAgentInstaller(directory: tempDir)
        let vision = MockVisionPosePipeline()
        let watch = MockWatchTelemetryReceiver()
        let audio = MockAudioCoach()
        let clock = TestClock(now: resolvedNow, monotonic: 0.0)

        let coordinator = AppSessionCoordinator(
            catalog: try catalog ?? CalisthenicsCatalog.loadBundled(),
            progressionEngine: ProgressionEngine(),
            lockPolicyEngine: LockPolicyEngine(calendar: cal),
            settingsStore: store,
            kioskController: kiosk,
            activeCallDetector: callDetector,
            launchAgentInstaller: launchAgent,
            visionPipeline: vision,
            watchReceiver: watch,
            audioCoach: audio,
            ttsSecretStore: ttsSecretStore,
            watchPairingStore: InMemoryWatchPairingStore(),
            unlockTokenSync: unlockTokenSync,
            profileSync: profileSync,
            nowProvider: { clock.now },
            monotonicNowProvider: { clock.monotonic },
            calendar: cal,
            deviceName: "Test-MacBook-Pro",
            launchedAt: launchedAt,
            celebrationDuration: celebrationDuration,
            victorySoundPlayer: victorySoundPlayer,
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
            secretStore: ttsSecretStore,
            clock: clock,
            calendar: cal,
            victorySound: victorySoundPlayer,
            coordinator: coordinator
        )
    }

    func cleanup() {
        coordinator.shutdownForTermination()
        try? FileManager.default.removeItem(at: tempDir)
    }
}


final class InMemoryWatchPairingStore: WatchLANPairingProviding, @unchecked Sendable {
    private let lock = NSLock()
    private var credential: WatchLANPairingCredential?

    func loadCredential() -> WatchLANPairingCredential? { lock.withLock { credential } }
    func saveCredential(_ credential: WatchLANPairingCredential) throws { lock.withLock { self.credential = credential } }
    func clearCredential() throws { lock.withLock { credential = nil } }
}
