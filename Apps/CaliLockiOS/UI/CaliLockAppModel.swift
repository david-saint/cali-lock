import CaliLockCore
import Foundation
import Observation

/// The four tabs of the floating tab bar.
public enum AppTab: String, CaseIterable, Sendable {
    case today, ladder, ledger, settings

    public var title: String { rawValue.capitalized }
}

/// The app's single source of truth: owns the session machine, the clock and every adapter, and performs the
/// machine's effects.
@MainActor
@Observable
public final class CaliLockAppModel {
    public private(set) var machine: SessionFlowMachine
    public private(set) var now: Date
    public var tab: AppTab = .today
    /// A short line from the policy engine (snooze granted, debt cap reached…).
    public private(set) var banner: String?
    public let demo: DemoConfiguration
    public let pose: PoseSessionDriver
    public let screenTime: any ScreenTimeControlling

    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let store: SharedLockStore
    @ObservationIgnored private var sync: UnlockSyncController?
    #if canImport(CloudKit)
    @ObservationIgnored private var cloud: CloudKitUnlockSync?
    #endif
    @ObservationIgnored private var clockOffset: TimeInterval = 0
    @ObservationIgnored private var clockFrozen = false
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var lastScheduleCheck = Date.distantPast
    @ObservationIgnored private var bannerTask: Task<Void, Never>?

    public init(demo: DemoConfiguration = .current, calendar: Calendar = .current, deviceName: String = "iPhone") {
        self.demo = demo
        self.calendar = calendar
        let catalog = (try? CalisthenicsCatalog.loadBundled()) ?? CalisthenicsCatalog(version: "0", exercises: [])
        let realNow = Date()

        if demo.isEnabled {
            let sessionScreens: Set<DemoScreen> = [.shield, .choose, .work, .rest, .finish]
            let isSessionDemo = demo.screen.map(sessionScreens.contains) ?? false
            let pinned = isSessionDemo
                ? (calendar.date(bySettingHour: 9, minute: 40, second: 0, of: realNow) ?? realNow)
                : DemoConfiguration.pinnedNow(calendar: calendar, reference: realNow)
            let seed = DemoConfiguration.seededProfile(now: pinned, calendar: calendar, includeToday: !isSessionDemo)
            self.machine = SessionFlowMachine(
                profile: seed.profile, catalog: catalog, deviceName: deviceName, calendar: calendar,
                lastSessionEndedAt: seed.lastSessionEndedAt
            )
            self.now = pinned
            self.clockOffset = pinned.timeIntervalSince(realNow)
            self.clockFrozen = demo.screen != nil
            self.store = SharedLockStore(defaults: UserDefaults(suiteName: "calilock.demo") ?? .standard)
            self.pose = PoseSessionDriver(mode: demo.screen == nil ? .demo : .still, catalog: catalog)
            self.screenTime = DemoScreenTime()
        } else {
            let store = SharedLockStore()
            self.store = store
            self.machine = SessionFlowMachine(
                profile: store.loadProfile() ?? UserProgressionProfile(startedAt: realNow),
                catalog: catalog, deviceName: deviceName, calendar: calendar
            )
            self.now = realNow
            self.pose = PoseSessionDriver(mode: .camera, catalog: catalog)
            #if os(iOS) && canImport(FamilyControls) && canImport(DeviceActivity) && canImport(ManagedSettings)
            self.screenTime = ScreenTimeManager(calendar: calendar)
            #else
            self.screenTime = DemoScreenTime()
            #endif
        }

        pose.onRep = { [weak self] score in self?.send(.repCounted(formScore: score)) }
        configureSync()
        if let screen = demo.screen { prepareDemo(screen) }
    }

    // MARK: Lifecycle

    /// Starts the one-second clock and catches up on the shared state.
    public func start() {
        if !demo.isEnabled { adoptSharedState() }
        sync?.start()
        guard timer == nil, !clockFrozen else { return }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self?.tick()
            }
        }
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }

    /// Back in the foreground: pick up a lock the monitor raised, or a "Start reset" tapped on the shield.
    public func didBecomeActive() {
        guard !demo.isEnabled else { return }
        adoptSharedState()
        Task { await sync?.catchUp(now: Date()) }
    }

    /// Forwarded from the app delegate's silent push (a token record changed in iCloud).
    public func handleRemoteNotification() async {
        #if canImport(CloudKit)
        await cloud?.ingestRemoteNotification()
        #endif
        await sync?.catchUp(now: Date())
    }

    // MARK: Intents

    public func send(_ event: SessionEvent) {
        let effects = machine.send(event, now: now)
        perform(effects)
    }

    public func requestScreenTimeAccess() async {
        await screenTime.requestAuthorization()
        reschedule()
    }

    // MARK: Derived screen models

    public var todayModel: TodayModel {
        TodayModel(
            profile: machine.profile,
            decision: machine.decision(at: now, isInCall: false),
            dayNumber: machine.dayNumber(at: now),
            catalog: machine.catalog,
            now: now,
            calendar: calendar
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
            case .reschedule:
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
            for: machine.profile, now: now, lastSessionEndedAt: machine.lastSessionEndedAt, snoozedUntil: machine.snoozedUntil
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
            $0.snoozedUntil = machine.snoozedUntil
            $0.lockEngagedAt = machine.lockEngagedAt
        }
    }

    private func adoptSharedState() {
        guard let state = store.loadState() else { return }
        if let engagedAt = state.lockEngagedAt, state.shouldEngage(at: now) {
            perform(machine.send(.lockRaisedElsewhere(since: engagedAt, kind: state.upcomingKind), now: now))
        }
        if state.pendingStartReset {
            store.updateState(now: now) { $0.pendingStartReset = false }
            perform(machine.send(.startReset, now: now))
        }
    }

    private func configureSync() {
        let syncing: any UnlockTokenSyncing
        #if canImport(CloudKit)
        if demo.isEnabled {
            syncing = InMemoryUnlockTokenSync()
        } else {
            let cloud = CloudKitUnlockSync()
            self.cloud = cloud
            syncing = cloud
            Task { try? await cloud.ensureSubscription() }
        }
        #else
        syncing = InMemoryUnlockTokenSync()
        #endif
        sync = UnlockSyncController(sync: syncing, store: store) { [weak self] until in
            self?.send(.remoteUnlock(until: until))
        }
    }

    private func showBanner(_ text: String) {
        banner = text
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.banner = nil
        }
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
                // The first squat station, 13 s in: 7 reps, 0:17 left, a live heart rate.
                now = lockAt.addingTimeInterval(stationSeconds * TimeInterval(squatIndex) + 13)
                perform(machine.send(.tick, now: now))
                for _ in 0..<7 { perform(machine.send(.repCounted(formScore: 0.92), now: now)) }
                for bpm in [112.0, 116, 118] { perform(machine.send(.heartRate(bpm), now: now)) }
            case .rest:
                // Resting before the first hinge, 0:22 to go.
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
