import CaliLockCore
import CaliLockMacKit
import Foundation
import Testing

@Suite("Mac cross-device unlock token sync")
@MainActor
struct UnlockSyncCoordinatorTests {
    private func signedToken(
        completedAt: Date,
        validFor seconds: TimeInterval = 7_200,
        device: String = "iPhone",
        tamperSignature: Bool = false
    ) -> WorkoutCompletionToken {
        let sessionId = UUID()
        let validUntil = completedAt.addingTimeInterval(seconds)
        let sig = LockPolicyEngine.computeTokenSignature(
            sessionId: sessionId,
            kind: .anchor,
            stage: .ignition,
            completedAt: completedAt,
            validUntil: validUntil,
            sourceDeviceName: device,
            verifiedDurationSeconds: 300,
            averageFusedScore: 0.91,
            sensorMode: .poseOnly
        )
        return WorkoutCompletionToken(
            sessionId: sessionId,
            kind: .anchor,
            stage: .ignition,
            completedAt: completedAt,
            validUntil: validUntil,
            sourceDeviceName: device,
            verifiedDurationSeconds: 300,
            averageFusedScore: 0.91,
            sensorMode: .poseOnly,
            signature: tamperSignature ? "sha256:0000" : sig
        )
    }

    private func drain() async {
        for _ in 0..<8 {
            await Task.yield()
        }
    }

    @Test("Mac publishes a signed unlock token to the shared database upon completing a workout")
    func macPublishesTokenOnCompletion() async throws {
        let database = InMemoryUnlockTokenDatabase()
        let sync = InMemoryUnlockTokenSync(database: database)
        let f = try CoordinatorFixture.make(unlockTokenSync: sync)
        defer {
            f.coordinator.stopUnlockSync()
            f.cleanup()
        }

        // Start a session with a single short station so we can complete it deterministically.
        f.coordinator.startSession(kind: .anchor)
        try #require(f.coordinator.isLocked)

        // Drive all stations through camera-off timer completion.
        let plan = try #require(f.coordinator.activePlan)
        let totalTicks = plan.stations.reduce(0) { $0 + $1.workSeconds + $1.restSeconds } + 5
        f.vision.startErrorToThrow = .noCameraAvailable
        await f.coordinator.startVisionForCurrentStation()
        for _ in 0..<totalTicks where f.coordinator.isLocked {
            f.clock.now = f.clock.now.addingTimeInterval(1)
            f.clock.monotonic += 1
            await f.coordinator.evaluateSchedulerTick()
        }

        try #require(!f.coordinator.isLocked)
        let published = try #require(f.coordinator.lastCompletionToken)
        try await Task.sleep(for: .milliseconds(30))

        let fetched = try await sync.fetchTokens(completedSince: f.clock.now.addingTimeInterval(-3_600))
        #expect(fetched.contains { $0.id == published.id })
        #expect(f.coordinator.appliedUnlockTokenIds.contains(published.id))
        // Echoing Mac's own token back is ignored as already applied.
        #expect(f.coordinator.applyRemoteUnlockToken(published) == .ignoreAlreadyApplied)
    }

    @Test("An iPhone completion token arriving over the live stream unlocks an active Mac kiosk lock")
    func remoteTokenUnlocksActiveMacLock() async throws {
        let database = InMemoryUnlockTokenDatabase()
        let macSync = InMemoryUnlockTokenSync(database: database)
        let phoneSync = InMemoryUnlockTokenSync(database: database)
        let startTime = at(11, 0)
        let f = try CoordinatorFixture.make(now: startTime, unlockTokenSync: macSync)
        defer {
            f.coordinator.stopUnlockSync()
            f.cleanup()
        }

        f.coordinator.startUnlockSyncIfNeeded()
        await drain()

        f.coordinator.startSession(kind: .anchor)
        try #require(f.coordinator.isLocked)

        f.clock.now = startTime.addingTimeInterval(90)
        let phoneToken = signedToken(completedAt: startTime.addingTimeInterval(60), validFor: 7_200, device: "iPhone")
        try await phoneSync.publish(phoneToken)
        try await Task.sleep(for: .milliseconds(50))

        #expect(!f.coordinator.isLocked)
        #expect(f.kiosk.unlockCallCount == 1)
        #expect(f.coordinator.remoteClearedUntil == phoneToken.validUntil)
        #expect(f.coordinator.lastSessionEndedAt == phoneToken.completedAt)
        #expect(f.coordinator.appliedUnlockTokenIds.contains(phoneToken.id))
        #expect(f.coordinator.statusMessage?.contains("iPhone") == true)

        // Persisted state preserves the clearance horizon and applied token IDs across relaunches.
        let persisted = f.store.loadState()
        #expect(persisted.remoteClearedUntil == phoneToken.validUntil)
        #expect(persisted.appliedUnlockTokenIds.contains(phoneToken.id))
    }

    @Test("Tampered, stale, expired, and replayed tokens never unlock the Mac")
    func rejectsInvalidRemoteTokens() async throws {
        let engagedAt = at(11, 0)
        let f = try CoordinatorFixture.make(now: engagedAt, unlockTokenSync: InMemoryUnlockTokenSync())
        defer { f.cleanup() }

        f.coordinator.startSession(kind: .anchor)
        f.clock.now = engagedAt.addingTimeInterval(120)

        let tampered = signedToken(completedAt: engagedAt.addingTimeInterval(30), tamperSignature: true)
        #expect(f.coordinator.applyRemoteUnlockToken(tampered) == .ignoreBadSignature)
        #expect(f.coordinator.isLocked)

        let stale = signedToken(completedAt: engagedAt.addingTimeInterval(-1_200), validFor: 7_200)
        #expect(f.coordinator.applyRemoteUnlockToken(stale) == .ignoreStale)
        #expect(f.coordinator.isLocked)

        let expired = signedToken(completedAt: engagedAt.addingTimeInterval(10), validFor: 30)
        #expect(f.coordinator.applyRemoteUnlockToken(expired) == .ignoreExpired)
        #expect(f.coordinator.isLocked)

        let valid = signedToken(completedAt: engagedAt.addingTimeInterval(60), validFor: 7_200)
        #expect(f.coordinator.applyRemoteUnlockToken(valid) == .clear(until: valid.validUntil))
        #expect(!f.coordinator.isLocked)

        // Replaying the same token on a later lock is rejected.
        f.coordinator.startSession(kind: .anchor)
        #expect(f.coordinator.applyRemoteUnlockToken(valid) == .ignoreAlreadyApplied)
        #expect(f.coordinator.isLocked)
    }

    @Test("Catch-up clears an active heads-up and sends the Watch home when iPhone finishes first")
    func catchUpClearsHeadsUpAndWatch() async throws {
        let database = InMemoryUnlockTokenDatabase()
        let macSync = InMemoryUnlockTokenSync(database: database)
        let phoneSync = InMemoryUnlockTokenSync(database: database)
        let headsUpTime = at(10, 58)
        let f = try CoordinatorFixture.make(now: headsUpTime, unlockTokenSync: macSync)
        defer {
            f.coordinator.stopUnlockSync()
            f.cleanup()
        }

        await f.coordinator.evaluateSchedulerTick()
        f.clock.now = headsUpTime.addingTimeInterval(30)
        await f.coordinator.evaluateSchedulerTick()
        try #require(f.coordinator.scheduleDecision.action == .headsUp)
        try #require(f.watch.startCallCount == 1)

        let phoneToken = signedToken(completedAt: f.clock.now, validFor: 7_200, device: "iPhone")
        try await phoneSync.publish(phoneToken)
        await f.coordinator.catchUpUnlockSync()

        #expect(f.coordinator.scheduleDecision.action == .none)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == phoneToken.validUntil)
        #expect(f.watch.sentCues.last?.stage == .idle)
        #expect(f.watch.stopCallCount == 1)
    }

    @Test("Legacy persisted state files without unlock-sync fields still decode cleanly")
    func legacyPersistedStateDecodesTolerantly() throws {
        let profile = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let payload: [String: Any] = [
            "profile": try JSONSerialization.jsonObject(with: JSONEncoder().encode(profile))
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let decoded = try JSONDecoder().decode(CaliLockPersistedState.self, from: data)
        #expect(decoded.profile.currentStage == .momentum)
        #expect(decoded.remoteClearedUntil == nil)
        #expect(decoded.appliedUnlockTokenIds.isEmpty)
    }

    @Test("Mac merges a newer iPhone schedule and workout history from CloudKit profile sync")
    func macMergesRemoteProfileSync() async throws {
        let profileSync = InMemoryProfileSync()
        let f = try CoordinatorFixture.make(profileSync: profileSync)
        defer {
            f.coordinator.stopUnlockSync()
            f.cleanup()
        }

        let phoneSession = SessionLogEntry(
            date: f.clock.now.addingTimeInterval(-600),
            kind: .exerciseSnack,
            stageAtSession: .ignition,
            exerciseIds: ["wall_angels_t1"],
            patternsWorked: [.pull],
            durationSeconds: 60,
            completed: true,
            averageFormScore: 0.9,
            averageFusedScore: 0.9
        )
        var phoneProfile = f.coordinator.profile
        phoneProfile.activeHours = ActiveHoursSchedule(
            weekdayStartMinute: 8 * 60,
            weekdayEndMinute: 19 * 60,
            enableWeekendLocks: false
        )
        phoneProfile.history.append(phoneSession)

        try await profileSync.publish(
            SyncedProfileSnapshot(from: phoneProfile, deviceName: "iPhone", updatedAt: f.clock.now)
        )
        await f.coordinator.catchUpUnlockSync()

        #expect(f.coordinator.profile.activeHours == phoneProfile.activeHours)
        #expect(f.coordinator.profile.history.contains(where: { $0.id == phoneSession.id }))
    }
}
