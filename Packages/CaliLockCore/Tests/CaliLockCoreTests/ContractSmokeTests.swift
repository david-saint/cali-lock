import Foundation
import Testing
@testable import CaliLockCore

@Suite("CaliLockCore Shared Contract Smoke Tests")
struct ContractSmokeTests {
    @Test("Bundled CalisthenicsCatalog loads via Bundle.module")
    func bundledCatalogLoads() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        #expect(!catalog.version.isEmpty)
        #expect(catalog.exercises.count >= 0)
    }

    @Test("Plan JSON example decodes verbatim with optional defaults and round-trips")
    func planJSONExampleRoundTrip() throws {
        let json = """
        {
          "version": "1.0.0",
          "exercises": [
            {
              "id": "pushup_incline_t2",
              "name": "Incline Desk Push-Up",
              "pattern": "push",
              "tier": 2,
              "equipment": ["none"],
              "quietApartmentSafe": true,
              "requiresFloorMat": false,
              "minWeeksTendonPrep": 1,
              "regressionId": "pushup_wall_t1",
              "progressionId": "pushup_standard_t3",
              "visionSpec": {
                "cameraView": "side",
                "trackingMode": "isotonicRep",
                "primaryTriplet": ["shoulder", "elbow", "wrist"],
                "sideSelection": "higherConfidence",
                "upThresholdDeg": 155,
                "downThresholdDeg": 95,
                "hysteresisDeg": 12,
                "minRepDurationSec": 1.2,
                "maxRepDurationSec": 8.0,
                "formChecks": [
                  {
                    "id": "plank_line",
                    "triplet": ["shoulder", "hip", "ankle"],
                    "minValidDeg": 155,
                    "maxValidDeg": 185,
                    "faultCue": "Keep hips in line — avoid sagging"
                  }
                ],
                "minJointConfidence": 0.55
              },
              "watchSpec": {
                "expectedMET": 3.8,
                "poseWeight": 0.70,
                "watchWeight": 0.30,
                "targetHRDeltaOverRestingBPM": 18,
                "wristFlexionArtifactRisk": "high",
                "expectedWristAccelBand": "low_cyclic"
              },
              "coaching": {
                "framingCue": "Stand sideways to camera with hands on sturdy desk edge",
                "cues": [
                  "Brace core and keep a straight line from heels to shoulders",
                  "Lower chest smoothly for 2 seconds until elbows pass 90 degrees"
                ]
              }
            }
          ]
        }
        """

        let catalog = try CalisthenicsCatalog.load(from: Data(json.utf8))
        #expect(catalog.version == "1.0.0")
        let exercise = try #require(catalog.exercise(withID: "pushup_incline_t2"))
        #expect(exercise.pattern == .push)
        #expect(exercise.tier == 2)
        #expect(exercise.isActiveRecovery == false)
        #expect(exercise.requiresOptionalGear == false)
        #expect(exercise.watchSpec.expectedWristAccelBand == .lowCyclic)
        #expect(exercise.watchSpec.minWristAccelRMS == nil)
        #expect(exercise.visionSpec.formChecks.count == 1)

        let reencoded = try JSONEncoder().encode(catalog)
        let decoded = try CalisthenicsCatalog.load(from: reencoded)
        #expect(decoded == catalog)
    }

    @Test("Equipment flags and BodyJointKey resolution behave as specified")
    func equipmentAndJointResolution() {
        #expect(EquipmentFlag.none.requiresOptionalGear == false)
        #expect(EquipmentFlag.pullUpBar.requiresOptionalGear == true)
        #expect(EquipmentFlag.parallettes.requiresOptionalGear == true)

        #expect(BodyJointKey.resolve(.shoulder, side: .left) == .leftShoulder)
        #expect(BodyJointKey.resolve(.shoulder, side: .right) == .rightShoulder)
        #expect(BodyJointKey.resolve(.ankle, side: .left) == .leftAnkle)
        #expect(BodyJointKey.resolve(.ankle, side: .right) == .rightAnkle)
        #expect(BodyJointKey.resolve(.nose, side: .left) == .nose)
        #expect(BodyJointKey.resolve(.neck, side: .right) == .neck)
        #expect(BodyJointKey.resolve(.root, side: .left) == .root)
    }

    @Test("ProgressionStage ladder matches the 4-stage table")
    func progressionStageProperties() {
        #expect(ProgressionStage.ignition < .momentum)
        #expect(ProgressionStage.momentum < .resilience)
        #expect(ProgressionStage.resilience < .mastery)

        #expect(ProgressionStage.allCases.map(\.anchorDurationMinutes) == [5, 10, 15, 15])
        #expect(ProgressionStage.allCases.map(\.workIntervalSeconds) == [30, 35, 40, 45])
        #expect(ProgressionStage.allCases.map(\.restIntervalSeconds) == [30, 25, 20, 15])
        #expect(ProgressionStage.allCases.map(\.snackIntervalMinutes) == [120, 90, 75, 60])
        #expect(ProgressionStage.allCases.map(\.snackDurationSeconds) == [60, 75, 90, 90])
        #expect(ProgressionStage.allCases.map(\.dailyFreeSnoozes) == [2, 1, 0, 0])
        #expect(ProgressionStage.allCases.map(\.lockStrictness) == [.soft, .firm, .strict, .strictWithPartnerPIN])
        #expect(ProgressionStage.allCases.map(\.maxExerciseTier) == [1, 2, 3, 4])
    }

    @Test("ActiveHoursSchedule evaluates default 09:00-21:00 and weekend configuration")
    func activeHoursWindowEvaluation() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))

        // 2026-01-05 is a Monday; 2026-01-10 is a Saturday.
        let mondayMorningOff = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 8, minute: 59)))
        let mondayStart = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 9, minute: 0)))
        let mondayEveningOn = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 20, minute: 59)))
        let mondayEndOff = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 21, minute: 0)))
        let saturdayMidday = try #require(calendar.date(from: DateComponents(year: 2026, month: 1, day: 10, hour: 12, minute: 0)))

        let defaultSchedule = ActiveHoursSchedule.defaultSchedule
        #expect(defaultSchedule.isWithinActiveHours(mondayMorningOff, calendar: calendar) == false)
        #expect(defaultSchedule.isWithinActiveHours(mondayStart, calendar: calendar) == true)
        #expect(defaultSchedule.isWithinActiveHours(mondayEveningOn, calendar: calendar) == true)
        #expect(defaultSchedule.isWithinActiveHours(mondayEndOff, calendar: calendar) == false)
        #expect(defaultSchedule.isWithinActiveHours(saturdayMidday, calendar: calendar) == true)

        let weekdayOnly = ActiveHoursSchedule(enableWeekendLocks: false)
        #expect(weekdayOnly.isWithinActiveHours(saturdayMidday, calendar: calendar) == false)
    }

    @Test("Telemetry and SessionState models round-trip Codable cleanly")
    func telemetryAndSessionStateCodableRoundTrip() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        let frame = PoseFrame(
            timestamp: 12.5,
            joints: [
                .leftShoulder: JointPoint(x: 0.4, y: 0.7, z: -0.1, confidence: 0.92),
                .leftElbow: JointPoint(x: 0.45, y: 0.5, confidence: 0.88),
                .leftWrist: JointPoint(x: 0.5, y: 0.35, confidence: 0.85)
            ]
        )
        #expect(try decoder.decode(PoseFrame.self, from: encoder.encode(frame)) == frame)

        let poseResult = PoseFrameResult(
            timestamp: 12.5,
            trackingMode: .isotonicRep,
            primaryAngleDeg: 92.4,
            phase: .bottom,
            repCount: 5,
            repIncremented: false,
            validHoldSeconds: 0,
            cadenceCyclesPerMinute: 0,
            activeFaults: [
                FormFault(id: "plank_line", measuredAngleDeg: 148.0, faultCue: "Keep hips in line")
            ],
            frameQualityScore: 0.86,
            isPoseVisible: true,
            averageConfidence: 0.88
        )
        #expect(try decoder.decode(PoseFrameResult.self, from: encoder.encode(poseResult)) == poseResult)

        // Verify optional isWristArtifactSuspected defaults to false when omitted in JSON.
        let minimalWatchJSON = """
        {
          "timestamp": 12.5,
          "heartRateBPM": 118.0,
          "wristAccelRMS": 0.24,
          "activeKcal": 14.2
        }
        """
        let decodedWatch = try decoder.decode(WatchTelemetrySample.self, from: Data(minimalWatchJSON.utf8))
        #expect(decodedWatch.isWristArtifactSuspected == false)
        #expect(decodedWatch.restingHeartRateBPM == nil)
        #expect(try decoder.decode(WatchTelemetrySample.self, from: encoder.encode(decodedWatch)) == decodedWatch)

        let snapshot = FusionSnapshot(
            timestamp: 12.5,
            sensorMode: .bothActive,
            effectivePoseWeight: 0.70,
            effectiveWatchWeight: 0.30,
            poseQualityScore: 0.86,
            biometricEffortScore: 0.78,
            fusedScore: 0.836,
            rollingAverageScore: 0.81,
            elapsedValidSeconds: 24.0,
            targetDurationSeconds: 30.0,
            isUnlockThresholdMet: false,
            statusBanner: nil,
            isStationaryHRSpoofSuspected: false
        )
        #expect(try decoder.decode(FusionSnapshot.self, from: encoder.encode(snapshot)) == snapshot)

        let fixedDate = Date(timeIntervalSince1970: 1_767_571_200)
        let station = WorkoutStation(
            exerciseId: "pushup_wall_t1",
            exerciseName: "Wall Push-Up",
            pattern: .push,
            tier: 1,
            workSeconds: 30,
            restSeconds: 30,
            roundIndex: 1
        )
        let plan = WorkoutPlan(
            kind: .anchor,
            stage: .ignition,
            stations: [station],
            totalDurationSeconds: 300,
            scheduledPatterns: [.push, .squat],
            framingMessage: "Your 5-min reset is ready."
        )
        #expect(try decoder.decode(WorkoutPlan.self, from: encoder.encode(plan)) == plan)

        let logEntry = SessionLogEntry(
            date: fixedDate,
            kind: .anchor,
            stageAtSession: .ignition,
            exerciseIds: ["pushup_wall_t1"],
            patternsWorked: [.push],
            durationSeconds: 300,
            completed: true,
            averageFormScore: 0.91,
            averageFusedScore: 0.85,
            reportedRPE: 6,
            snoozeCountBeforeCompletion: 0
        )

        let profile = UserProgressionProfile(
            currentStage: .ignition,
            startedAt: fixedDate,
            history: [logEntry]
        )
        #expect(profile.emergencyRecoveryPhrase.count == 32)
        #expect(try decoder.decode(UserProgressionProfile.self, from: encoder.encode(profile)) == profile)

        let readiness = ReadinessEvaluation(
            currentStage: .ignition,
            recommendedStage: .ignition,
            isReadyToAdvance: false,
            shouldRegress: false,
            isDeloadWeek: false,
            weeksTendonPrepElapsed: 1,
            tier4Unlocked: false,
            rollingCompletionRate: 0.7,
            rollingAverageFormScore: 0.88,
            rollingAverageRPE: 6.0,
            rollingSnoozeRate: 0.1,
            consecutiveMissedDays: 0,
            unmetCriteria: ["Need at least 8 of last 10 days completed"],
            summary: "Building consistency in Stage 1."
        )
        #expect(try decoder.decode(ReadinessEvaluation.self, from: encoder.encode(readiness)) == readiness)

        let scheduleDecision = LockScheduleDecision(
            action: .headsUp,
            sessionKind: .exerciseSnack,
            nextTriggerDate: fixedDate.addingTimeInterval(120),
            headsUpLeadSeconds: 120,
            deferralReason: nil,
            strictness: .soft,
            freeSnoozesRemainingToday: 2,
            pendingDebtMinutes: 0,
            message: "2-minute heads-up for your 60s posture snack."
        )
        #expect(try decoder.decode(LockScheduleDecision.self, from: encoder.encode(scheduleDecision)) == scheduleDecision)

        let snoozeOutcome = SnoozeOutcome(
            granted: true,
            deferralDurationMinutes: 15,
            usedFreeSnooze: true,
            addedDebtMinutes: 0,
            newTotalDebtMinutes: 0,
            freeSnoozesRemainingToday: 1,
            message: "Snoozed for 15 minutes (1 free snooze left today)."
        )
        #expect(try decoder.decode(SnoozeOutcome.self, from: encoder.encode(snoozeOutcome)) == snoozeOutcome)

        let token = WorkoutCompletionToken(
            sessionId: plan.id,
            kind: .anchor,
            stage: .ignition,
            completedAt: fixedDate,
            validUntil: fixedDate.addingTimeInterval(7200),
            sourceDeviceName: "MacBook Pro",
            verifiedDurationSeconds: 300,
            averageFusedScore: 0.86,
            sensorMode: .bothActive,
            signature: "sha256:placeholder"
        )
        #expect(try decoder.decode(WorkoutCompletionToken.self, from: encoder.encode(token)) == token)
    }
}
