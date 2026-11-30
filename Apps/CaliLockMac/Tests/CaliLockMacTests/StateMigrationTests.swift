import CaliLockCore
import CaliLockMacKit
import Foundation
import Testing

/// State files written by older builds must load without a reset: `loadState()` turns any decode
/// failure into fresh defaults, which would silently wipe the profile and history.
@Suite("Persisted state migration")
@MainActor
struct StateMigrationTests {
    /// `state.json` exactly as an early build wrote it (2100 bytes): no `pauseLog`, no `showSensorDiagnostics`.
    static let legacyStateJSON = #"""
        {
          "lastSessionEndedAt" : 1767600300,
          "preferences" : {
            "audioCoach" : {
              "announceCountdownTransitions" : true,
              "announceRepCounts" : true,
              "enableOnDeviceFallback" : true,
              "formFaultDebounceSeconds" : 4,
              "geminiModel" : "gemini-3.8-flash-lite-tts",
              "geminiStyle" : "warm, calm, encouraging calisthenics coach",
              "geminiVoice" : "Kore",
              "isEnabled" : true,
              "openRouterModel" : "openai\/gpt-4o-mini-tts",
              "openRouterSpeed" : 1,
              "openRouterVoice" : "coral",
              "provider" : "gemini",
              "speechRate" : 0.52,
              "volume" : 0.9
            },
            "deferDuringActiveCalls" : true,
            "deferDuringCalendarMeetings" : true,
            "launchAtLoginEnabled" : false,
            "preferContinuityCamera" : false,
            "showLiveCameraPreview" : true,
            "showSkeletonOverlay" : true
          },
          "profile" : {
            "activeHours" : {
              "enableWeekendLocks" : true,
              "weekdayEndMinute" : 1260,
              "weekdayStartMinute" : 540,
              "weekendEndMinute" : 1260,
              "weekendStartMinute" : 540
            },
            "currentStage" : 1,
            "emergencyRecoveryPhrase" : "CALILOCK-SAFE-RECOVERY-TOKEN-001",
            "equipment" : {
              "hasFloorMat" : true,
              "hasParallettes" : false,
              "hasPullUpBar" : false,
              "quietApartmentOnly" : true
            },
            "exerciseDebtMinutes" : 0,
            "history" : [
              {
                "averageFormScore" : 0.86,
                "averageFusedScore" : 0.84,
                "completed" : true,
                "date" : 1767600000,
                "durationSeconds" : 300,
                "exerciseIds" : [
                  "pushup_wall_t1",
                  "squat_box_t1"
                ],
                "id" : "532318D1-064B-4E93-9A60-34427D89F003",
                "kind" : "anchor",
                "patternsWorked" : [
                  "push",
                  "squat"
                ],
                "snoozeCountBeforeCompletion" : 0,
                "stageAtSession" : 1,
                "usedActiveRecoverySwap" : false,
                "usedEmergencyOverride" : false
              }
            ],
            "maxExerciseDebtMinutes" : 10,
            "partnerPINEnabled" : false,
            "regressionDaysRemaining" : 0,
            "restingHeartRateBPM" : 62,
            "startedAt" : 1767340800
          }
        }
        """#

    static func tempStateURL() throws -> (dir: URL, file: URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("calilock-migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, dir.appendingPathComponent("state.json", isDirectory: false))
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    @Test func legacyStateWithoutNewKeysDecodesWithoutReset() throws {
        let profile = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: Date(timeIntervalSince1970: 1_767_340_800),
            exerciseDebtMinutes: 4
        )
        let modern = CaliLockPersistedState(
            profile: profile,
            preferences: CaliLockAppPreferences(showSkeletonOverlay: false),
            lastSessionEndedAt: Date(timeIntervalSince1970: 1_767_600_300)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var json = try #require(JSONSerialization.jsonObject(with: encoder.encode(modern)) as? [String: Any])
        #expect(json["pauseLog"] != nil)
        json.removeValue(forKey: "pauseLog")
        var prefs = try #require(json["preferences"] as? [String: Any])
        #expect(prefs["showSensorDiagnostics"] != nil)
        prefs.removeValue(forKey: "showSensorDiagnostics")
        json["preferences"] = prefs
        let legacy = try JSONSerialization.data(withJSONObject: json)

        let decoded = try Self.decoder().decode(CaliLockPersistedState.self, from: legacy)
        #expect(decoded.profile.currentStage == .momentum)
        #expect(decoded.profile.exerciseDebtMinutes == 4)
        #expect(decoded.lastSessionEndedAt == Date(timeIntervalSince1970: 1_767_600_300))
        #expect(decoded.pauseLog.isEmpty)
        #expect(decoded.preferences.showSensorDiagnostics == false)
        #expect(decoded.preferences.showSkeletonOverlay == false)

        // Every preferences key is optional: a sparse dictionary keeps what it has, defaults the rest.
        let sparse = Data(#"{"showLiveCameraPreview": false}"#.utf8)
        let sparsePrefs = try Self.decoder().decode(CaliLockAppPreferences.self, from: sparse)
        #expect(sparsePrefs.showLiveCameraPreview == false)
        var expected = CaliLockAppPreferences.default
        expected.showLiveCameraPreview = false
        #expect(sparsePrefs == expected)

        // Only the profile is required.
        var profileOnly = json
        for key in ["preferences", "lastSessionEndedAt", "snoozedUntil"] {
            profileOnly.removeValue(forKey: key)
        }
        let minimal = try Self.decoder().decode(
            CaliLockPersistedState.self,
            from: JSONSerialization.data(withJSONObject: profileOnly)
        )
        #expect(minimal.profile.currentStage == .momentum)
        #expect(minimal.preferences == .default)
        #expect(minimal.lastSessionEndedAt == nil)
        #expect(minimal.snoozedUntil == nil)
        #expect(minimal.pauseLog.isEmpty)

        // The store round-trips the new keys.
        let paths = try Self.tempStateURL()
        defer { try? FileManager.default.removeItem(at: paths.dir) }
        let store = CaliLockSettingsStore(fileURL: paths.file)
        let pause = PauseLogEntry(
            startedAt: Date(timeIntervalSince1970: 1_767_610_000), requestedMinutes: 60, scheduledTriggerAtStart: nil
        )
        var withPause = modern
        withPause.pauseLog = [pause]
        try store.saveState(withPause)
        #expect(store.loadState() == withPause)
    }

    @Test func legacyGoldenStateDecodes() throws {
        let data = Data(Self.legacyStateJSON.utf8)
        #expect(data.count == 2100)
        let paths = try Self.tempStateURL()
        defer { try? FileManager.default.removeItem(at: paths.dir) }
        try data.write(to: paths.file)

        let state = CaliLockSettingsStore(fileURL: paths.file).loadState()
        #expect(state.profile.startedAt == Date(timeIntervalSince1970: 1_767_340_800))
        #expect(state.profile.history.count == 1)
        #expect(state.profile.history.first?.exerciseIds == ["pushup_wall_t1", "squat_box_t1"])
        #expect(state.profile.emergencyRecoveryPhrase == "CALILOCK-SAFE-RECOVERY-TOKEN-001")
        #expect(state.lastSessionEndedAt == Date(timeIntervalSince1970: 1_767_600_300))
        #expect(state.preferences.audioCoach.provider == .gemini)
        #expect(state.preferences.showSensorDiagnostics == false)
        #expect(state.pauseLog.isEmpty)
        #expect(state != CaliLockPersistedState())
    }

    @Test func unreadablePauseEntryNeverResetsState() throws {
        // A newer build's end reason ("lockEngaged"), an older build's stage keys holding an unknown stage (99),
        // and a genuinely malformed entry.
        var json = try #require(JSONSerialization.jsonObject(with: Data(Self.legacyStateJSON.utf8)) as? [String: Any])
        var profile = try #require(json["profile"] as? [String: Any])
        profile["exerciseDebtMinutes"] = 7
        json["profile"] = profile
        let start = Date(timeIntervalSince1970: 1_767_610_000)
        let resumed = PauseLogEntry(
            startedAt: start, requestedMinutes: 60, scheduledTriggerAtStart: nil,
            endedAt: start.addingTimeInterval(600), endReason: .resumedEarly
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var unknownReason = try #require(JSONSerialization.jsonObject(with: encoder.encode(resumed)) as? [String: Any])
        unknownReason["endReason"] = "lockEngaged"
        let unknownStageID = UUID()
        var unknownStage = unknownReason
        unknownStage["id"] = unknownStageID.uuidString
        unknownStage["stageAtPause"] = 99
        unknownStage["rulesStage"] = 99
        var malformed = unknownReason
        malformed["id"] = UUID().uuidString
        malformed.removeValue(forKey: "startedAt")
        json["pauseLog"] = [unknownReason, unknownStage, malformed]

        let paths = try Self.tempStateURL()
        defer { try? FileManager.default.removeItem(at: paths.dir) }
        try JSONSerialization.data(withJSONObject: json).write(to: paths.file)
        let state = CaliLockSettingsStore(fileURL: paths.file).loadState()
        #expect(state.profile.exerciseDebtMinutes == 7)
        #expect(state.profile.history.count == 1)
        #expect(state.profile.emergencyRecoveryPhrase == "CALILOCK-SAFE-RECOVERY-TOKEN-001")
        // An unknown endReason becomes nil and the retired stage keys are ignored, so both entries survive and count
        // toward the daily cap;
        // only the genuinely malformed entry (missing required `startedAt`) is dropped by `LossyElement`.
        #expect(state.pauseLog.count == 2)
        #expect(state.pauseLog.first?.id == resumed.id)
        #expect(state.pauseLog.first?.endReason == nil)
        #expect(state.pauseLog.first?.endedAt == resumed.endedAt)
        let decodedUnknownStage = try #require(state.pauseLog.last)
        #expect(decodedUnknownStage.id == unknownStageID)
        #expect(decodedUnknownStage.endReason == nil)
        #expect(PausePolicy.pausesUsed(on: start, in: [decodedUnknownStage], calendar: utc) == 1)
        #expect(PausePolicy.pausesUsed(on: start, in: state.pauseLog, calendar: utc) == 2)
    }

    @Test func showSensorDiagnosticsPersists() throws {
        #expect(CaliLockAppPreferences.default.showSensorDiagnostics == false)
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        #expect(f.coordinator.preferences.showSensorDiagnostics == false)
        f.coordinator.setShowSensorDiagnostics(true)
        #expect(f.coordinator.preferences.showSensorDiagnostics == true)

        let reopened = CaliLockSettingsStore(fileURL: f.tempDir.appendingPathComponent("state.json", isDirectory: false))
        #expect(reopened.loadState().preferences.showSensorDiagnostics == true)
        #expect(reopened.loadState().profile == f.coordinator.profile)
    }
}
