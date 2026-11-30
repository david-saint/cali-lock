import CaliLockCore
import Foundation
import Testing
@testable import CaliLockiOSKit

@Suite("Shield state, shield actions and unlock sync")
struct ShieldAndSyncTests {
    private func token(completedAt: Date, validFor seconds: TimeInterval = 7_200, device: String = "Mac") -> WorkoutCompletionToken {
        let sessionId = UUID()
        let validUntil = completedAt.addingTimeInterval(seconds)
        return WorkoutCompletionToken(
            sessionId: sessionId, kind: .anchor, stage: .ignition, completedAt: completedAt, validUntil: validUntil,
            sourceDeviceName: device, verifiedDurationSeconds: 300, averageFusedScore: 0.9, sensorMode: .poseOnly,
            signature: LockPolicyEngine.computeTokenSignature(
                sessionId: sessionId, kind: .anchor, stage: .ignition, completedAt: completedAt, validUntil: validUntil,
                sourceDeviceName: device, verifiedDurationSeconds: 300, averageFusedScore: 0.9, sensorMode: .poseOnly
            )
        )
    }

    @Test("Shared state round-trips through the App Group store")
    func storeRoundTrip() {
        let store = SharedLockStore(defaults: Fixture.isolatedDefaults())
        #expect(store.loadState() == nil)
        let state = store.updateState(now: Fixture.date(hour: 11)) {
            $0.dayNumber = 9
            $0.freeSnoozesRemaining = 2
            $0.lockEngagedAt = Fixture.date(hour: 11)
        }
        #expect(store.loadState() == state)

        store.saveProfile(Fixture.profile(debt: 4))
        #expect(store.loadProfile()?.exerciseDebtMinutes == 4)

        let id = UUID()
        store.markApplied(id)
        store.markApplied(id)
        #expect(store.appliedTokenIds() == [id])
    }

    @Test("The monitor skips slots a token or a snooze already covers")
    func shouldEngage() {
        var state = SharedLockState()
        #expect(state.shouldEngage(at: Fixture.date(hour: 11)))
        state.clearedUntil = Fixture.date(hour: 12)
        #expect(!state.shouldEngage(at: Fixture.date(hour: 11)))
        #expect(state.shouldEngage(at: Fixture.date(hour: 12)))
        state.snoozedUntil = Fixture.date(hour: 13)
        #expect(!state.shouldEngage(at: Fixture.date(hour: 12, minute: 30)))
    }

    @Test("Shield copy names the stage, the day and the snooze budget")
    func shieldCopy() {
        var state = SharedLockState(stage: .ignition, dayNumber: 9, upcomingKind: .anchor, sessionMinutes: 5, freeSnoozesRemaining: 2)
        #expect(state.stageLine == "Ignition · 5 min")
        #expect(state.shieldTitle == "Your 5-minute reset is ready")
        #expect(state.shieldSubtitle == "Day 9. 2 free snoozes left today.")
        state.freeSnoozesRemaining = 0
        state.debtMinutes = 4
        #expect(state.shieldSubtitle == "Day 9. Snoozing now adds 2 min of debt · 4 min carried.")
    }

    @Test("Snoozing from the shield spends a free snooze and plans a 15-minute-floor re-lock")
    func shieldSnooze() throws {
        let now = Fixture.date(hour: 11)
        let state = SharedLockState(freeSnoozesRemaining: 2, lockEngagedAt: now)
        let resolution = ShieldActionResolver.snooze(profile: Fixture.profile(), state: state, now: now, calendar: Fixture.calendar)
        #expect(resolution.shouldLiftShield)
        #expect(resolution.state.snoozedUntil == now.addingTimeInterval(15 * 60))
        #expect(resolution.state.lockEngagedAt == nil)
        #expect(resolution.state.freeSnoozesRemaining == 1)
        let relock = try #require(resolution.relock)
        #expect(relock.start == now.addingTimeInterval(15 * 60))
        #expect(relock.end.timeIntervalSince(relock.start) == DeviceActivityScheduleBuilder.minimumIntervalSeconds)
    }

    @Test("At the debt cap the shield snooze is denied and nothing changes")
    func shieldSnoozeDenied() {
        let now = Fixture.date(hour: 11)
        var profile = Fixture.profile(debt: 10)
        profile.currentStage = .momentum
        for minute in [0, 20] {
            profile.history.append(SessionLogEntry(
                date: Fixture.date(hour: 9, minute: minute), kind: .anchor, stageAtSession: .momentum,
                exerciseIds: [], patternsWorked: [], durationSeconds: 0, completed: false,
                snoozeCountBeforeCompletion: 1, overrideReason: "snooze:free"
            ))
        }
        let resolution = ShieldActionResolver.snooze(profile: profile, state: SharedLockState(lockEngagedAt: now), now: now, calendar: Fixture.calendar)
        #expect(!resolution.shouldLiftShield)
        #expect(resolution.relock == nil)
        #expect(resolution.profile == profile)
        #expect(resolution.state.lockEngagedAt == now)
    }

    @Test("Start reset from the shield leaves a note for the app")
    func startReset() {
        let state = ShieldActionResolver.startReset(state: SharedLockState(), now: Fixture.date(hour: 11))
        #expect(state.pendingStartReset)
    }

    @Test("A Mac token clears the phone once; the replay and a stale token do not")
    @MainActor
    func syncController() async {
        let store = SharedLockStore(defaults: Fixture.isolatedDefaults())
        let engagedAt = Date()
        store.updateState(now: engagedAt) { $0.lockEngagedAt = engagedAt }
        var cleared: [Date] = []
        let controller = UnlockSyncController(sync: InMemoryUnlockTokenSync(), store: store) { cleared.append($0) }

        let fresh = token(completedAt: engagedAt.addingTimeInterval(60))
        #expect(controller.receive(fresh, now: engagedAt.addingTimeInterval(90)) == .clear(until: fresh.validUntil))
        #expect(cleared == [fresh.validUntil])
        #expect(store.loadState()?.clearedUntil == fresh.validUntil)
        #expect(store.loadState()?.lockEngagedAt == nil)

        #expect(controller.receive(fresh, now: engagedAt.addingTimeInterval(120)) == .ignoreAlreadyApplied)

        store.updateState(now: engagedAt) { $0.lockEngagedAt = engagedAt }
        let stale = token(completedAt: engagedAt.addingTimeInterval(-3_000))
        #expect(controller.receive(stale, now: engagedAt.addingTimeInterval(120)) == .ignoreStale)
        #expect(cleared.count == 1)
    }

    @Test("Tokens published on one device arrive through the other's live stream")
    @MainActor
    func syncAcrossDevices() async throws {
        let database = InMemoryUnlockTokenDatabase()
        let store = SharedLockStore(defaults: Fixture.isolatedDefaults())
        let (stream, continuation) = AsyncStream<Date>.makeStream()
        let phone = UnlockSyncController(sync: InMemoryUnlockTokenSync(database: database), store: store) {
            continuation.yield($0)
        }
        phone.start()
        try await Task.sleep(for: .milliseconds(50))

        let macToken = token(completedAt: Date())
        try await InMemoryUnlockTokenSync(database: database).publish(macToken)

        var iterator = stream.makeAsyncIterator()
        let until = await iterator.next()
        #expect(until == macToken.validUntil)
    }

    @Test("Sub-second snoozes floor snoozedUntil and ceil schedule components so relock never fires early")
    func subSecondSnoozeAlignment() throws {
        let fractionalNow = Fixture.date(hour: 11).addingTimeInterval(0.75)
        let state = SharedLockState(freeSnoozesRemaining: 2, lockEngagedAt: fractionalNow)
        let resolution = ShieldActionResolver.snooze(profile: Fixture.profile(), state: state, now: fractionalNow, calendar: Fixture.calendar)
        let snoozedUntil = try #require(resolution.state.snoozedUntil)
        let relock = try #require(resolution.relock)
        let scheduledDate = try #require(Fixture.calendar.date(from: relock.startComponents(calendar: Fixture.calendar)))
        #expect(scheduledDate >= snoozedUntil)
        #expect(resolution.state.shouldEngage(at: scheduledDate))
    }

    @Test("Publishing a local phone token immediately records clearedUntil in SharedLockStore")
    @MainActor
    func localPublishSetsClearedUntil() async {
        let store = SharedLockStore(defaults: Fixture.isolatedDefaults())
        let now = Fixture.date(hour: 11)
        store.updateState(now: now) { $0.lockEngagedAt = now }
        let controller = UnlockSyncController(sync: InMemoryUnlockTokenSync(), store: store) { _ in }
        let local = token(completedAt: now, validFor: 7_200, device: "iPhone")
        await controller.publish(local)
        let saved = store.loadState()
        #expect(saved?.clearedUntil == local.validUntil)
        #expect(saved?.lockEngagedAt == nil)
        #expect(saved?.shouldEngage(at: now.addingTimeInterval(300)) == false)
    }

    @Test("CaliLockAppModel constructs safely on macOS without CloudKit entitlements")
    @MainActor
    func appModelConstructsSafelyWithoutCloudKitEntitlement() {
        let model = CaliLockAppModel(demo: DemoConfiguration(isEnabled: false, screen: nil), calendar: Fixture.calendar)
        model.stop()
        #expect(model.machine.state == .today)
    }
}
