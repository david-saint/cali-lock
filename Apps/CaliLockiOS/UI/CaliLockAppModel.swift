import CaliLockCore
import Foundation
import Observation
#if os(iOS) && canImport(UserNotifications)
import UserNotifications
#endif

/// The four tabs of the floating tab bar.
public enum AppTab: String, CaseIterable, Sendable {
    case today, ladder, ledger, settings

    public var title: String { rawValue.capitalized }
}

/// The app's single source of truth: owns the session machine, clock, preferences, audio/haptics and adapters.
@MainActor
@Observable
public final class CaliLockAppModel {
    public private(set) var machine: SessionFlowMachine
    public private(set) var now: Date
    public var tab: AppTab = .today
    /// A short line from the policy engine (snooze granted, pause active, debt cap reached…).
    public private(set) var banner: String?
    public private(set) var preferences: IOSUserPreferences
    public private(set) var isMutedForSession = false
    public private(set) var isSyncingNow = false
    public private(set) var isWatchMirroringConnected = false
    public let demo: DemoConfiguration
    public let pose: PoseSessionDriver
    public let watchMirroring: any WatchMirroringReceiving
    public let partnerPIN: PartnerPINManager
    public let screenTime: any ScreenTimeControlling
    public let audio: IOSAudioCoach
    public let haptics: IOSHaptics

    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let store: SharedLockStore
    @ObservationIgnored private var sync: UnlockSyncController?
    @ObservationIgnored private var profileSync: (any ProfileSyncing)?
    @ObservationIgnored private var lastLocalProfileEditAt: Date = .distantPast
    #if canImport(CloudKit)
    @ObservationIgnored private var cloud: CloudKitUnlockSync?
    @ObservationIgnored private var profileCloud: CloudKitProfileSync?
    #endif
    @ObservationIgnored private var clockOffset: TimeInterval = 0
    @ObservationIgnored private var clockFrozen = false
    @ObservationIgnored private let timerBox = ModelTaskBox()
    @ObservationIgnored private var lastScheduleCheck = Date.distantPast
    @ObservationIgnored private let bannerTaskBox = ModelTaskBox()
    @ObservationIgnored private var lastFaultHapticAt = Date.distantPast
    @ObservationIgnored private var lastCountdownHaptic: Int?

    public init(demo: DemoConfiguration = .current, calendar: Calendar = .current, deviceName: String = "iPhone") {
        self.demo = demo
        self.calendar = calendar
        let catalog = (try? CalisthenicsCatalog.loadBundled()) ?? CalisthenicsCatalog(version: "0", exercises: [])
        let realNow = Date()

        let resolvedStore: SharedLockStore
        let loadedPrefs: IOSUserPreferences
        var needsInitialSharedWrite = false

        if demo.isEnabled {
            resolvedStore = SharedLockStore(defaults: UserDefaults(suiteName: "calilock.demo") ?? .standard)
            loadedPrefs = resolvedStore.loadPreferencesData()
                .flatMap { try? JSONDecoder().decode(IOSUserPreferences.self, from: $0) }
                ?? .default
            let sessionScreens: Set<DemoScreen> = [.shield, .choose, .work, .rest, .finish]
            let isSessionDemo = demo.screen.map(sessionScreens.contains) ?? false
            let pinned = isSessionDemo
                ? (calendar.date(bySettingHour: 9, minute: 40, second: 0, of: realNow) ?? realNow)
                : DemoConfiguration.pinnedNow(calendar: calendar, reference: realNow)
            let seed = DemoConfiguration.seededProfile(now: pinned, calendar: calendar, includeToday: !isSessionDemo)
            self.machine = SessionFlowMachine(
                profile: seed.profile,
                catalog: catalog,
                deviceName: deviceName,
                calendar: calendar,
                lastSessionEndedAt: seed.lastSessionEndedAt,
                defaultSurface: loadedPrefs.preferStandingByDefault ? .standing : .floor
            )
            self.now = pinned
            self.clockOffset = pinned.timeIntervalSince(realNow)
            self.clockFrozen = demo.screen != nil
            self.store = resolvedStore
            self.pose = PoseSessionDriver(mode: demo.screen == nil ? .demo : .still, catalog: catalog)
            self.watchMirroring = NoOpWatchMirroringReceiver()
            self.partnerPIN = PartnerPINManager(store: InMemoryPartnerPINStore())
            self.screenTime = DemoScreenTime()
        } else {
            resolvedStore = SharedLockStore()
            self.store = resolvedStore
            loadedPrefs = resolvedStore.loadPreferencesData()
                .flatMap { try? JSONDecoder().decode(IOSUserPreferences.self, from: $0) }
                ?? .default
            let loadedProfile = resolvedStore.loadProfile()
            let initialProfile = loadedProfile ?? UserProgressionProfile(startedAt: realNow)
            let shared = resolvedStore.loadState()
            let pauseLog = resolvedStore.loadPauseLog()
            self.machine = SessionFlowMachine(
                profile: initialProfile,
                catalog: catalog,
                deviceName: deviceName,
                calendar: calendar,
                snoozedUntil: shared?.snoozedUntil,
                remoteClearedUntil: shared?.clearedUntil,
                pauseLog: pauseLog,
                defaultSurface: loadedPrefs.preferStandingByDefault ? .standing : .floor
            )
            self.now = realNow
            self.pose = PoseSessionDriver(mode: .camera, catalog: catalog)
            #if os(iOS) && canImport(HealthKit)
            self.watchMirroring = HealthKitWatchMirroringReceiver()
            #else
            self.watchMirroring = NoOpWatchMirroringReceiver()
            #endif
            #if canImport(Security)
            self.partnerPIN = PartnerPINManager(store: KeychainPartnerPINStore())
            #else
            self.partnerPIN = PartnerPINManager(store: InMemoryPartnerPINStore())
            #endif
            #if os(iOS) && canImport(FamilyControls) && canImport(DeviceActivity) && canImport(ManagedSettings)
            self.screenTime = ScreenTimeManager(calendar: calendar)
            #else
            self.screenTime = DemoScreenTime()
            #endif
            if loadedProfile == nil {
                resolvedStore.saveProfile(initialProfile)
            }
            if shared == nil {
                needsInitialSharedWrite = true
            }
        }

        self.preferences = loadedPrefs
        self.audio = IOSAudioCoach(preferences: loadedPrefs)
        self.haptics = IOSHaptics(isEnabled: loadedPrefs.hapticsEnabled)

        if needsInitialSharedWrite {
            writeSharedState()
        }

        pose.onRep = { [weak self] score in
            self?.send(.repCounted(formScore: score))
        }
        pose.onPoseFrame = { [weak self] result in
            self?.send(.poseFrame(result))
        }
        pose.onCameraStatusChange = { [weak self] status in
            let unavailable = (status == .permissionDenied || status == .unavailable)
            self?.send(.cameraAvailabilityChanged(available: !unavailable))
        }
        pose.onFormFault = { [weak self] cue in
            guard let self else { return }
            self.audio.announceFormFault(cue, now: self.now)
            if self.now.timeIntervalSince(self.lastFaultHapticAt) >= 4.0 {
                self.lastFaultHapticAt = self.now
                self.haptics.formFault()
            }
        }
        watchMirroring.onTelemetrySample = { [weak self] sample in
            Task { @MainActor [weak self] in
                self?.send(.watchSample(sample))
            }
        }
        watchMirroring.onMirroringStateChange = { [weak self] connected in
            Task { @MainActor [weak self] in
                self?.isWatchMirroringConnected = connected
            }
        }

        configureSync()
        if let screen = demo.screen { prepareDemo(screen) }
    }

    deinit {
        timerBox.cancel()
        bannerTaskBox.cancel()
    }

    // MARK: Lifecycle

    /// Starts the one-second clock and catches up on the shared state.
    public func start() {
        if !demo.isEnabled {
            adoptSharedState()
            requestNotificationAuthorizationIfNeeded()
            watchMirroring.start()
            Task { [weak self] in
                guard let self else { return }
                await self.syncProfileFromCloud()
                if let rhr = await self.watchMirroring.fetchRestingHeartRateBPM(),
                   abs(rhr - self.machine.profile.restingHeartRateBPM) >= 2 {
                    self.updateRestingHeartRate(rhr)
                }
            }
        }
        sync?.start()
        guard !timerBox.hasTask, !clockFrozen else { return }
        timerBox.replace(with: Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { break }
                self.tick()
            }
        })
    }

    public func stop() {
        timerBox.cancel()
        audio.stop()
        watchMirroring.stop()
    }

    /// Back in the foreground: pick up a lock the monitor raised, or a "Start reset" tapped on the shield.
    public func didBecomeActive() {
        guard !demo.isEnabled else { return }
        adoptSharedState()
        Task {
            await sync?.catchUp(now: Date())
            await syncProfileFromCloud()
        }
    }

    /// Forwarded from the app delegate's silent push (a token or profile record changed in iCloud).
    public func handleRemoteNotification() async {
        if !demo.isEnabled { adoptSharedState() }
        #if canImport(CloudKit)
        await cloud?.ingestRemoteNotification()
        #endif
        await sync?.catchUp(now: Date())
        await syncProfileFromCloud()
    }

    // MARK: Intents

    public func send(_ event: SessionEvent) {
        let previousState = machine.state
        let effects = machine.send(event, now: now)
        perform(effects)
        if !clockFrozen {
            handleSensoryFeedback(event: event, from: previousState, to: machine.state)
        }
    }

    public func toggleSessionMute() {
        isMutedForSession.toggle()
        audio.isMutedForSession = isMutedForSession
        if isMutedForSession {
            audio.stop()
        }
        haptics.selection()
    }

    public func requestScreenTimeAccess() async {
        await screenTime.requestAuthorization()
        requestNotificationAuthorizationIfNeeded()
        reschedule()
    }

    public func syncNow() async {
        guard !isSyncingNow else { return }
        isSyncingNow = true
        haptics.selection()
        defer { isSyncingNow = false }
        if !demo.isEnabled {
            adoptSharedState()
            await sync?.catchUp(now: Date())
            await syncProfileFromCloud()
            showBanner(isCloudKitSyncActive ? "iCloud sync checked." : "Local state refreshed.")
        } else {
            showBanner("Demo mode — local state only.")
        }
    }

    // MARK: Settings & Profile Editing

    public func updateActiveHours(_ schedule: ActiveHoursSchedule) {
        guard machine.updateActiveHours(schedule) else { return }
        persistAndPublishProfile(rescheduleNeeded: true)
        haptics.selection()
    }

    public func updateEquipment(_ mutate: (inout UserEquipmentConfig) -> Void) {
        guard machine.updateEquipment(mutate) else { return }
        persistAndPublishProfile(rescheduleNeeded: false)
        haptics.selection()
    }

    public func updateRestingHeartRate(_ bpm: Double) {
        guard machine.updateRestingHeartRate(bpm) else { return }
        persistAndPublishProfile(rescheduleNeeded: false)
        haptics.selection()
    }

    public func updateCustomSnackInterval(_ minutes: Int?) {
        guard machine.updateCustomSnackInterval(minutes) else { return }
        persistAndPublishProfile(rescheduleNeeded: true)
        haptics.selection()
    }

    // MARK: Stage 4 Mastery Partner PIN

    /// `true` when Stage 4 Mastery Partner PIN protection is enabled and configured in Keychain.
    public var isPartnerPINRequired: Bool {
        machine.profile.currentStage == .mastery
            && machine.profile.partnerPINEnabled
            && partnerPIN.isConfigured
    }

    public func configurePartnerPIN(_ pin: String) -> Result<Void, PartnerPINError> {
        do {
            try partnerPIN.setPIN(pin, now: now)
            _ = machine.setPartnerPINEnabled(true)
            persistAndPublishProfile(rescheduleNeeded: false)
            haptics.phaseChange()
            showBanner("Partner PIN active for Mastery rules.")
            return .success(())
        } catch let error as PartnerPINError {
            return .failure(error)
        } catch {
            return .failure(.storageFailure(-1))
        }
    }

    public func verifyPartnerPIN(_ candidate: String) -> Bool {
        partnerPIN.verifyPIN(candidate)
    }

    @discardableResult
    public func disablePartnerPIN(verifying candidate: String) -> Bool {
        do {
            guard try partnerPIN.clearPIN(verifying: candidate) else { return false }
            _ = machine.setPartnerPINEnabled(false)
            persistAndPublishProfile(rescheduleNeeded: false)
            haptics.selection()
            showBanner("Partner PIN removed.")
            return true
        } catch {
            return false
        }
    }

    public func updatePreferences(_ mutate: (inout IOSUserPreferences) -> Void) {
        var updated = preferences
        mutate(&updated)
        guard updated != preferences else { return }
        preferences = updated
        audio.preferences = updated
        haptics.isEnabled = updated.hapticsEnabled
        machine.defaultSurface = updated.preferStandingByDefault ? .standing : .floor
        if let data = try? JSONEncoder().encode(updated) {
            store.savePreferencesData(data)
        }
        haptics.selection()
    }

    public func logRPE(for entryId: UUID, rpe: Int) {
        guard machine.logRPE(for: entryId, rpe: rpe, now: now) else { return }
        persistAndPublishProfile(rescheduleNeeded: false)
        haptics.selection()
    }

    public func testVoiceAndHaptics() {
        haptics.phaseChange()
        audio.testCue()
        showBanner("Playing voice cue & haptic pulse.")
    }

    public func upcomingPlanPreview(kind: SessionKind? = nil) -> WorkoutPlan {
        machine.previewPlan(kind: kind, at: now)
    }

    private func requestNotificationAuthorizationIfNeeded() {
        #if os(iOS) && canImport(UserNotifications)
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .notDetermined else { return }
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        #endif
    }

    // MARK: Derived screen models

    public var todayModel: TodayModel {
        TodayModel(
            profile: machine.profile,
            decision: machine.decision(at: now, isInCall: false),
            dayNumber: machine.dayNumber(at: now),
            catalog: machine.catalog,
            now: now,
            calendar: calendar,
            activePause: machine.activePause(at: now),
            pauseEligibility: machine.pauseEligibility(at: now)
        )
    }

    public var ledgerModel: LedgerModel {
        LedgerModel(profile: machine.profile, now: now, calendar: calendar)
    }

    public var ladderModel: LadderModel {
        let evaluation = ProgressionEngine().evaluateReadiness(for: machine.profile, asOf: now, calendar: calendar)
        return LadderModel(evaluation: evaluation, profile: machine.profile, now: now, calendar: calendar)
    }

    public var freeSnoozesRemaining: Int { machine.freeSnoozesRemaining(at: now) }
    public var dayNumber: Int { machine.dayNumber(at: now) }
    public var catalog: CalisthenicsCatalog { machine.catalog }
    public var isCloudKitSyncActive: Bool {
        #if canImport(CloudKit)
        cloud != nil
        #else
        false
        #endif
    }

    // MARK: Clock

    private func tick() {
        now = Date().addingTimeInterval(clockOffset)
        switch machine.state {
        case .working, .resting:
            send(.tick)
        case .today, .headsUp:
            if now.timeIntervalSince(lastScheduleCheck) >= 15 {
                lastScheduleCheck = now
                perform(machine.evaluate(now: now))
            }
        default:
            break
        }
    }

    // MARK: Audio & Haptic Coaching

    private func handleSensoryFeedback(event: SessionEvent, from oldState: SessionFlowState, to newState: SessionFlowState) {
        switch event {
        case .select, .logRPE:
            haptics.selection()
        case .repCounted, .manualRep:
            if case let .working(session) = newState {
                haptics.repCounted()
                audio.announceRep(session.currentReps)
            }
        case .togglePause:
            haptics.selection()
            if let session = newState.activeSession {
                if session.isPaused {
                    audio.announcePaused()
                } else {
                    audio.announceResumed()
                }
            }
        case .endVoluntarySession:
            audio.stop()
            haptics.selection()
        default:
            break
        }

        // Phase / station transition cues.
        switch (oldState, newState) {
        case (_, let .working(session)):
            let enteredNewWork: Bool
            switch oldState {
            case let .working(prev): enteredNewWork = prev.stationIndex != session.stationIndex || prev.path != session.path
            default: enteredNewWork = true
            }
            if enteredNewWork {
                lastCountdownHaptic = nil
                if oldState.activeSession == nil {
                    audio.resetSession()
                    haptics.prepareForSession()
                }
                haptics.phaseChange()
                let name = ExerciseCopy.shortName(for: session.station.exerciseId, fallback: session.station.exerciseName)
                audio.announceWorkStart(
                    exerciseName: name,
                    seconds: session.station.workSeconds,
                    cue: ExerciseCopy.cue(for: session.station.pattern)
                )
            } else if !session.isPaused, event == .tick {
                let remaining = session.workRemainingSeconds(at: now)
                triggerCountdownFeedback(remaining: remaining)
            }

        case (_, let .resting(session)):
            let enteredRest: Bool
            if case .resting = oldState { enteredRest = false } else { enteredRest = true }
            if enteredRest {
                lastCountdownHaptic = nil
                haptics.phaseChange()
                let nextName = session.nextStation.map { ExerciseCopy.shortName(for: $0.exerciseId, fallback: $0.exerciseName) }
                audio.announceRestStart(seconds: session.station.restSeconds, nextExerciseName: nextName)
            } else if !session.isPaused, event == .tick {
                let remaining = max(0, session.station.restSeconds - Int(session.phaseElapsed(at: now)))
                triggerCountdownFeedback(remaining: remaining)
            }

        case (_, .finished):
            if case .finished = oldState { break }
            lastCountdownHaptic = nil
            haptics.victory()
            audio.playVictory()

        default:
            break
        }
    }

    private func triggerCountdownFeedback(remaining: Int) {
        guard (1...3).contains(remaining) else {
            if remaining > 3 { lastCountdownHaptic = nil }
            return
        }
        if lastCountdownHaptic != remaining {
            lastCountdownHaptic = remaining
            haptics.countdownTick()
            audio.announceCountdown(remainingSeconds: remaining)
        }
    }

    // MARK: Effects

    private func perform(_ effects: [SessionEffect]) {
        for effect in effects {
            switch effect {
            case .engageShield:
                screenTime.engageShield()
            case .clearShield:
                screenTime.clearShield()
            case let .publishToken(token):
                Task { await sync?.publish(token) }
            case .persistProfile:
                store.saveProfile(machine.profile)
                lastLocalProfileEditAt = now
                publishProfileSnapshot()
            case .reschedule:
                store.savePauseLog(machine.pauseLog)
                reschedule()
            case let .startCamera(exerciseId):
                pose.start(exerciseId: exerciseId)
            case .stopCamera:
                pose.stop()
            case let .message(text):
                showBanner(text)
            }
        }
        writeSharedState()
    }

    private func reschedule() {
        let builder = DeviceActivityScheduleBuilder(calendar: calendar)
        let slots = builder.slots(
            for: machine.profile,
            now: now,
            lastSessionEndedAt: machine.lastSessionEndedAt,
            snoozedUntil: machine.snoozedUntil,
            notBefore: machine.effectiveNotBefore(at: now)
        )
        var all = slots
        if let snoozedUntil = machine.snoozedUntil, !slots.contains(where: { $0.start == snoozedUntil }) {
            all.insert(builder.relockSlot(at: snoozedUntil), at: 0)
        }
        screenTime.schedule(all)
    }

    private func writeSharedState() {
        let decision = machine.decision(at: now, isInCall: false)
        let profile = machine.profile
        let kind = decision.sessionKind ?? .anchor
        let cleared = machine.effectiveNotBefore(at: now)
        store.updateState(now: now) {
            $0.stage = profile.currentStage
            $0.dayNumber = machine.dayNumber(at: now)
            $0.upcomingKind = kind
            $0.sessionMinutes = kind == .exerciseSnack
                ? max(1, profile.currentStage.snackDurationSeconds / 60)
                : profile.currentStage.anchorDurationMinutes
            $0.freeSnoozesRemaining = decision.freeSnoozesRemainingToday
            $0.debtMinutes = profile.exerciseDebtMinutes
            $0.maxDebtMinutes = profile.maxExerciseDebtMinutes
            if let cleared {
                $0.clearedUntil = max($0.clearedUntil ?? cleared, cleared)
            }
            $0.snoozedUntil = machine.snoozedUntil
            $0.lockEngagedAt = machine.lockEngagedAt
        }
    }

    private func adoptSharedState() {
        let shared = store.loadState()
        let storedProfile = store.loadProfile()
        let effects = machine.adoptSharedState(profile: storedProfile, sharedState: shared, now: now)
        if !effects.isEmpty {
            perform(effects)
        }
        if shared?.pendingStartReset == true {
            store.updateState(now: now) { $0.pendingStartReset = false }
            perform(machine.send(.startReset, now: now))
        }
    }

    private func configureSync() {
        let syncing: any UnlockTokenSyncing
        #if canImport(CloudKit)
        if demo.isEnabled || !CloudKitUnlockSync.hasCloudKitEntitlement() {
            syncing = InMemoryUnlockTokenSync()
            profileSync = nil
        } else {
            let cloud = CloudKitUnlockSync()
            self.cloud = cloud
            syncing = cloud
            let profileCloud = CloudKitProfileSync()
            self.profileCloud = profileCloud
            self.profileSync = profileCloud
            Task {
                try? await cloud.ensureSubscription()
                try? await profileCloud.ensureSubscription()
            }
        }
        #else
        syncing = InMemoryUnlockTokenSync()
        profileSync = nil
        #endif
        sync = UnlockSyncController(sync: syncing, store: store) { [weak self] until in
            self?.send(.remoteUnlock(until: until))
        }
    }

    private func persistAndPublishProfile(rescheduleNeeded: Bool) {
        store.saveProfile(machine.profile)
        lastLocalProfileEditAt = now
        if rescheduleNeeded {
            reschedule()
        }
        writeSharedState()
        publishProfileSnapshot()
    }

    private func publishProfileSnapshot() {
        guard let profileSync else { return }
        let snapshot = SyncedProfileSnapshot(
            from: machine.profile,
            deviceName: machine.deviceName,
            updatedAt: now
        )
        Task { try? await profileSync.publish(snapshot) }
    }

    public func syncProfileFromCloud() async {
        guard let profileSync, let remote = try? await profileSync.fetchLatest() else { return }
        let merged = machine.mergeRemoteProfile(remote, localUpdatedAt: lastLocalProfileEditAt, now: now)
        guard merged.changed else { return }
        store.saveProfile(machine.profile)
        if merged.adoptedRemoteSchedule {
            reschedule()
        }
        writeSharedState()
    }

    private func showBanner(_ text: String) {
        banner = text
        bannerTaskBox.replace(with: Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            self.banner = nil
        })
    }

    // MARK: Demo

    /// Drives the real machine to `screen` with plausible numbers, then freezes the clock for screenshots.
    private func prepareDemo(_ screen: DemoScreen) {
        switch screen {
        case .today:
            tab = .today
        case .ladder:
            tab = .ladder
        case .ledger:
            tab = .ledger
        case .settings:
            tab = .settings
        case .shield, .choose, .work, .rest, .finish:
            let lockAt = now
            perform(machine.send(.lockRaisedElsewhere(since: lockAt, kind: .anchor), now: lockAt))
            guard screen != .shield else { return }
            perform(machine.send(.startReset, now: lockAt))
            guard screen != .choose else { return }
            perform(machine.send(.begin, now: lockAt))
            guard case let .working(first) = machine.state else { return }
            let stationSeconds = TimeInterval(first.station.workSeconds + first.station.restSeconds)
            let stations = first.plan.stations
            let squatIndex = stations.firstIndex { $0.pattern == .squat } ?? min(1, stations.count - 1)
            let restIndex = max(0, (stations.firstIndex { $0.pattern == .hinge } ?? 2) - 1)
            switch screen {
            case .work:
                now = lockAt.addingTimeInterval(stationSeconds * TimeInterval(squatIndex) + 13)
                perform(machine.send(.tick, now: now))
                for _ in 0..<7 { perform(machine.send(.repCounted(formScore: 0.92), now: now)) }
                for bpm in [112.0, 116, 118] { perform(machine.send(.heartRate(bpm), now: now)) }
            case .rest:
                now = lockAt.addingTimeInterval(stationSeconds * TimeInterval(restIndex) + TimeInterval(first.station.workSeconds) + 8)
                perform(machine.send(.tick, now: now))
                perform(machine.send(.heartRate(121), now: now))
            default:
                var t = lockAt
                let end = lockAt.addingTimeInterval(TimeInterval(first.plan.totalDurationSeconds) + 60)
                var step = 0
                while machine.state.activeSession != nil, t < end {
                    t = t.addingTimeInterval(1)
                    step += 1
                    if case .working = machine.state, step % 3 == 0 {
                        perform(machine.send(.repCounted(formScore: step % 7 == 0 ? 0.82 : 0.92), now: t))
                    }
                    if step % 5 == 0 { perform(machine.send(.heartRate(104 + Double(step % 17)), now: t)) }
                    perform(machine.send(.tick, now: t))
                }
                now = t
            }
        }
    }
}

/// Thread-safe handle allowing `@MainActor` models to cancel stored tasks cleanly in `deinit` under Swift 6.
private final class ModelTaskBox: @unchecked Sendable {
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
