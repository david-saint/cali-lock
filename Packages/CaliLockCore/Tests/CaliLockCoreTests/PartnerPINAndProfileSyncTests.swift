import Foundation
import Testing
@testable import CaliLockCore

@Suite("Stage 4 Partner PIN & CloudKit Schedule/Profile Sync")
struct PartnerPINAndProfileSyncTests {
    // MARK: - Partner PIN

    @Test("Partner PIN validates 4–8 ASCII digits only")
    func pinFormatValidation() {
        #expect(PartnerPINHasher.isValidFormat("1234"))
        #expect(PartnerPINHasher.isValidFormat("00428910"))
        #expect(!PartnerPINHasher.isValidFormat("123"))
        #expect(!PartnerPINHasher.isValidFormat("123456789"))
        #expect(!PartnerPINHasher.isValidFormat("12ab"))
        #expect(!PartnerPINHasher.isValidFormat("12 34"))
        #expect(!PartnerPINHasher.isValidFormat(""))
    }

    @Test("Partner PIN hashes with random salt and never stores plaintext")
    func pinHashingAndSalting() throws {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let r1 = try PartnerPINHasher.makeRecord(for: "4829", iterations: 1_000, now: now)
        let r2 = try PartnerPINHasher.makeRecord(for: "4829", iterations: 1_000, now: now)

        #expect(r1.saltHex != r2.saltHex)
        #expect(r1.hashHex != r2.hashHex)
        #expect(!r1.hashHex.contains("4829"))
        #expect(PartnerPINHasher.verify(candidate: "4829", against: r1))
        #expect(PartnerPINHasher.verify(candidate: "4829", against: r2))
        #expect(!PartnerPINHasher.verify(candidate: "4828", against: r1))
        #expect(!PartnerPINHasher.verify(candidate: "999999", against: r1))
    }

    @Test("PartnerPINManager requires current PIN before clearing")
    func managerLifecycle() throws {
        let store = InMemoryPartnerPINStore()
        let manager = PartnerPINManager(store: store, iterations: 1_000)

        #expect(!manager.isConfigured)
        #expect(!manager.verifyPIN("1234"))

        try manager.setPIN("7391")
        #expect(manager.isConfigured)
        #expect(manager.verifyPIN("7391"))
        #expect(!manager.verifyPIN("0000"))

        #expect(try manager.clearPIN(verifying: "0000") == false)
        #expect(manager.isConfigured)

        #expect(try manager.clearPIN(verifying: "7391") == true)
        #expect(!manager.isConfigured)
        #expect(!manager.verifyPIN("7391"))
    }

    // MARK: - Profile Sync Codec & Merger

    @Test("ProfileRecordCodec round-trips SyncedProfileSnapshot and rejects bad records")
    func profileCodecRoundTrip() throws {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        var profile = UserProgressionProfile(startedAt: now.addingTimeInterval(-10 * 86_400))
        profile.activeHours = ActiveHoursSchedule(
            weekdayStartMinute: 8 * 60 + 30,
            weekdayEndMinute: 20 * 60,
            weekendStartMinute: 10 * 60,
            weekendEndMinute: 19 * 60,
            enableWeekendLocks: false
        )
        profile.equipment = UserEquipmentConfig(hasPullUpBar: true, hasParallettes: false, hasFloorMat: true)
        profile.restingHeartRateBPM = 58
        profile.currentStage = .mastery
        profile.customSnackIntervalMinutes = 75
        profile.partnerPINEnabled = true

        let snapshot = SyncedProfileSnapshot(from: profile, deviceName: "MacBook Pro", updatedAt: now)
        let fields = try ProfileRecordCodec.fields(for: snapshot)
        let decoded = try ProfileRecordCodec.snapshot(fields: fields)

        #expect(decoded == snapshot)
        #expect(throws: ProfileRecordCodecError.wrongRecordType("Other")) {
            try ProfileRecordCodec.snapshot(fromRecordType: "Other", fields: fields)
        }
        #expect(throws: ProfileRecordCodecError.missingField(ProfileRecordCodec.Field.payloadJSON)) {
            try ProfileRecordCodec.snapshot(fields: [:])
        }
    }

    @Test("ProfileSyncMerger unions history across devices, preserves earliest start, and adopts newer schedule")
    func mergerUnionsHistoryAndAdoptsNewerSchedule() {
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)
        let sharedId = UUID()
        let macOnlyId = UUID()
        let phoneOnlyId = UUID()

        let sharedNoRPE = SessionLogEntry(
            id: sharedId,
            date: t0.addingTimeInterval(-3_600),
            kind: .anchor,
            stageAtSession: .ignition,
            exerciseIds: ["squat_box_t1"],
            patternsWorked: [.squat],
            durationSeconds: 300,
            completed: true,
            averageFormScore: 0.9,
            averageFusedScore: 0.9,
            reportedRPE: nil
        )
        let sharedWithRPE = SessionLogEntry(
            id: sharedId,
            date: t0.addingTimeInterval(-3_600),
            kind: .anchor,
            stageAtSession: .ignition,
            exerciseIds: ["squat_box_t1"],
            patternsWorked: [.squat],
            durationSeconds: 300,
            completed: true,
            averageFormScore: 0.9,
            averageFusedScore: 0.9,
            reportedRPE: 6
        )
        let macEntry = SessionLogEntry(
            id: macOnlyId,
            date: t0.addingTimeInterval(-7_200),
            kind: .exerciseSnack,
            stageAtSession: .ignition,
            exerciseIds: ["march_shoulder_rolls_t1"],
            patternsWorked: [.cardioMobility],
            durationSeconds: 60,
            completed: true,
            averageFormScore: 0.85,
            averageFusedScore: 0.85
        )
        let phoneEntry = SessionLogEntry(
            id: phoneOnlyId,
            date: t0.addingTimeInterval(-1_800),
            kind: .exerciseSnack,
            stageAtSession: .ignition,
            exerciseIds: ["wall_angels_t1"],
            patternsWorked: [.pull],
            durationSeconds: 60,
            completed: true,
            averageFormScore: 0.92,
            averageFusedScore: 0.92
        )

        var localMac = UserProgressionProfile(startedAt: t0.addingTimeInterval(-14 * 86_400))
        localMac.history = [macEntry, sharedNoRPE]
        localMac.activeHours = .defaultSchedule

        var remotePhone = UserProgressionProfile(startedAt: t0.addingTimeInterval(-20 * 86_400))
        remotePhone.history = [sharedWithRPE, phoneEntry]
        remotePhone.activeHours = ActiveHoursSchedule(
            weekdayStartMinute: 10 * 60,
            weekdayEndMinute: 22 * 60,
            enableWeekendLocks: false
        )
        remotePhone.restingHeartRateBPM = 56
        remotePhone.currentStage = .momentum

        let remoteSnap = SyncedProfileSnapshot(from: remotePhone, deviceName: "iPhone", updatedAt: t0)
        let merged = ProfileSyncMerger.merge(
            local: localMac,
            localUpdatedAt: t0.addingTimeInterval(-600),
            remote: remoteSnap
        )

        #expect(merged.changed)
        #expect(merged.adoptedRemoteSchedule)
        #expect(merged.profile.startedAt == remotePhone.startedAt)
        #expect(merged.profile.activeHours == remotePhone.activeHours)
        #expect(merged.profile.restingHeartRateBPM == 56)
        #expect(merged.profile.currentStage == .momentum)
        #expect(merged.profile.history.count == 3)
        #expect(merged.profile.history.first(where: { $0.id == sharedId })?.reportedRPE == 6)
        #expect(merged.profile.history.map(\.id) == [macOnlyId, sharedId, phoneOnlyId])
    }

    @Test("ProfileSyncMerger keeps newer local schedule while still absorbing missing remote sessions")
    func mergerKeepsNewerLocalScheduleButAbsorbsHistory() {
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)
        let remoteSession = SessionLogEntry(
            date: t0.addingTimeInterval(-900),
            kind: .anchor,
            stageAtSession: .ignition,
            exerciseIds: ["squat_box_t1"],
            patternsWorked: [.squat],
            durationSeconds: 300,
            completed: true,
            averageFormScore: 0.9,
            averageFusedScore: 0.9
        )

        var local = UserProgressionProfile(startedAt: t0.addingTimeInterval(-5 * 86_400))
        local.activeHours = ActiveHoursSchedule(weekdayStartMinute: 7 * 60, weekdayEndMinute: 18 * 60)

        var remote = UserProgressionProfile(startedAt: t0.addingTimeInterval(-5 * 86_400))
        remote.history = [remoteSession]
        remote.activeHours = ActiveHoursSchedule(weekdayStartMinute: 11 * 60, weekdayEndMinute: 23 * 60)

        let remoteSnap = SyncedProfileSnapshot(
            from: remote,
            deviceName: "Mac",
            updatedAt: t0.addingTimeInterval(-300)
        )
        let merged = ProfileSyncMerger.merge(local: local, localUpdatedAt: t0, remote: remoteSnap)

        #expect(merged.changed)
        #expect(!merged.adoptedRemoteSchedule)
        #expect(merged.profile.activeHours == local.activeHours)
        #expect(merged.profile.history.count == 1)
        #expect(merged.profile.history.first?.id == remoteSession.id)
    }

    @Test("InMemoryProfileSync persists the newest snapshot across devices")
    func inMemoryProfileSyncRoundTrip() async throws {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let sync = InMemoryProfileSync()
        #expect(try await sync.fetchLatest() == nil)

        var p1 = UserProgressionProfile(startedAt: now)
        p1.activeHours.weekdayStartMinute = 8 * 60
        let snap1 = SyncedProfileSnapshot(from: p1, deviceName: "Mac", updatedAt: now)
        try await sync.publish(snap1)
        #expect(try await sync.fetchLatest() == snap1)

        // Older snapshot does not overwrite newer one.
        let older = SyncedProfileSnapshot(from: p1, deviceName: "iPhone", updatedAt: now.addingTimeInterval(-60))
        try await sync.publish(older)
        #expect(try await sync.fetchLatest() == snap1)
    }
}
