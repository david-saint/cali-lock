import Foundation
import Testing
@testable import CaliLockCore

@Suite("HybridFusionEngine Adaptive Sensor Fusion Tests")
struct HybridFusionEngineTests {

    // MARK: - Synthetic Exercise Fixtures Matching Plan Anchor Weights

    private static var forearmPlank: ExerciseSpec {
        ExerciseSpec(
            id: "plank_forearm_t3",
            name: "Forearm Plank",
            pattern: .core,
            tier: 3,
            equipment: [.none],
            quietApartmentSafe: true,
            requiresFloorMat: true,
            minWeeksTendonPrep: 2,
            visionSpec: VisionPoseSpec(
                cameraView: .side,
                trackingMode: .isometricHold,
                primaryTriplet: [.shoulder, .hip, .ankle],
                sideSelection: .higherConfidence,
                holdMinValidDeg: 165,
                holdMaxValidDeg: 185,
                minJointConfidence: 0.55
            ),
            watchSpec: WatchBiometricSpec(
                expectedMET: 3.5,
                poseWeight: 0.85,
                watchWeight: 0.15,
                targetHRDeltaOverRestingBPM: 12,
                wristFlexionArtifactRisk: .high,
                expectedWristAccelBand: .minimal
            ),
            coaching: CoachingGuidance(framingCue: "Side view", cues: ["Keep a straight line"])
        )
    }

    private static var bodyweightSquat: ExerciseSpec {
        ExerciseSpec(
            id: "squat_bodyweight_t2",
            name: "Full Bodyweight Squat",
            pattern: .squat,
            tier: 2,
            equipment: [.none],
            quietApartmentSafe: true,
            requiresFloorMat: false,
            minWeeksTendonPrep: 1,
            visionSpec: VisionPoseSpec(
                cameraView: .side,
                trackingMode: .isotonicRep,
                primaryTriplet: [.hip, .knee, .ankle],
                sideSelection: .higherConfidence,
                upThresholdDeg: 160,
                downThresholdDeg: 95,
                hysteresisDeg: 12,
                minRepDurationSec: 1.2,
                maxRepDurationSec: 8.0,
                minJointConfidence: 0.55
            ),
            watchSpec: WatchBiometricSpec(
                expectedMET: 5.0,
                poseWeight: 0.65,
                watchWeight: 0.35,
                targetHRDeltaOverRestingBPM: 22,
                wristFlexionArtifactRisk: .low,
                expectedWristAccelBand: .moderateCyclic
            ),
            coaching: CoachingGuidance(framingCue: "Side view", cues: ["Sit back and drive up"])
        )
    }

    private static var mountainClimbers: ExerciseSpec {
        ExerciseSpec(
            id: "cardio_mountain_climbers_t4",
            name: "Quiet Mountain Climbers",
            pattern: .cardioMobility,
            tier: 4,
            equipment: [.none],
            quietApartmentSafe: true,
            requiresFloorMat: true,
            minWeeksTendonPrep: 4,
            visionSpec: VisionPoseSpec(
                cameraView: .side,
                trackingMode: .rhythmicCadence,
                primaryTriplet: [.hip, .knee, .ankle],
                sideSelection: .higherConfidence,
                targetCadenceCyclesPerMin: 75,
                cadenceAmplitudeMinDeg: 25,
                minJointConfidence: 0.55
            ),
            watchSpec: WatchBiometricSpec(
                expectedMET: 7.5,
                poseWeight: 0.45,
                watchWeight: 0.55,
                targetHRDeltaOverRestingBPM: 32,
                wristFlexionArtifactRisk: .medium,
                expectedWristAccelBand: .highCyclic
            ),
            coaching: CoachingGuidance(framingCue: "Side view on mat", cues: ["Drive knees smoothly"])
        )
    }

    private static var pullUp: ExerciseSpec {
        ExerciseSpec(
            id: "pull_pullup_t4",
            name: "Pull-Up",
            pattern: .pull,
            tier: 4,
            equipment: [.pullUpBar],
            quietApartmentSafe: true,
            requiresFloorMat: false,
            minWeeksTendonPrep: 6,
            visionSpec: VisionPoseSpec(
                cameraView: .frontOrSide,
                trackingMode: .isotonicRep,
                primaryTriplet: [.shoulder, .elbow, .wrist],
                sideSelection: .higherConfidence,
                upThresholdDeg: 160,
                downThresholdDeg: 80,
                hysteresisDeg: 12,
                minRepDurationSec: 1.2,
                maxRepDurationSec: 8.0,
                minJointConfidence: 0.55
            ),
            watchSpec: WatchBiometricSpec(
                expectedMET: 8.0,
                poseWeight: 0.30,
                watchWeight: 0.70,
                targetHRDeltaOverRestingBPM: 28,
                wristFlexionArtifactRisk: .high,
                expectedWristAccelBand: .moderateCyclic
            ),
            coaching: CoachingGuidance(framingCue: "Face pull-up bar", cues: ["Pull chest toward bar"])
        )
    }

    private static func makePose(
        t: TimeInterval,
        quality: Double,
        mode: TrackingMode = .isotonicRep,
        visible: Bool = true
    ) -> PoseFrameResult {
        PoseFrameResult(
            timestamp: t,
            trackingMode: mode,
            primaryAngleDeg: visible ? 120.0 : nil,
            phase: visible ? .bottom : .occluded,
            frameQualityScore: visible ? quality : 0.0,
            isPoseVisible: visible,
            averageConfidence: visible ? 0.90 : 0.0
        )
    }

    // MARK: - 1. Calibrated Per-Exercise Weighting Tests

    @Test("Calibrated per-exercise weights apply accurately across Plank, Squat, Mountain Climbers, and Pull-Up")
    func calibratedPerExerciseWeights() {
        let cases: [(ExerciseSpec, Double, Double)] = [
            (Self.forearmPlank, 0.85, 0.15),
            (Self.bodyweightSquat, 0.65, 0.35),
            (Self.mountainClimbers, 0.45, 0.55),
            (Self.pullUp, 0.30, 0.70)
        ]

        for (exercise, expectedPoseW, expectedWatchW) in cases {
            var engine = HybridFusionEngine(exercise: exercise, targetDurationSeconds: 30.0)
            let pose = Self.makePose(t: 0.0, quality: 0.90, mode: exercise.visionSpec.trackingMode)
            let watch = WatchTelemetrySample(
                timestamp: 0.0,
                heartRateBPM: 65.0 + exercise.watchSpec.targetHRDeltaOverRestingBPM,
                restingHeartRateBPM: 65.0,
                wristAccelRMS: exercise.watchSpec.effectiveMinWristAccelRMS * 2.0,
                activeKcal: 2.0
            )

            let snap = engine.ingest(pose: pose, watch: watch, at: 0.0)
            #expect(snap.sensorMode == .bothActive)
            #expect(snap.statusBanner == nil)
            #expect(abs(snap.effectivePoseWeight - expectedPoseW) < 1e-9)
            #expect(abs(snap.effectiveWatchWeight - expectedWatchW) < 1e-9)
            #expect(abs(snap.poseQualityScore - 0.90) < 1e-9)
            #expect(abs(snap.biometricEffortScore - 1.0) < 1e-9)

            let expectedFused = expectedPoseW * 0.90 + expectedWatchW * 1.0
            #expect(abs(snap.fusedScore - expectedFused) < 1e-9)
        }
    }

    @Test("Plank prioritizes Vision quality while Pull-Up prioritizes Watch biometrics")
    func plankVsPullUpDivergentWeightBehavior() {
        // High pose quality (0.95), low biometric effort (resting HR, above minimal wrist floor -> ~0.30)
        var plankEngine = HybridFusionEngine(exercise: Self.forearmPlank, targetDurationSeconds: 30.0)
        var pullUpEngine = HybridFusionEngine(exercise: Self.pullUp, targetDurationSeconds: 30.0)

        let plankSnap = plankEngine.ingest(
            pose: Self.makePose(t: 0.0, quality: 0.95, mode: .isometricHold),
            watch: WatchTelemetrySample(timestamp: 0.0, heartRateBPM: 65.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.05),
            at: 0.0
        )
        let pullUpSnap = pullUpEngine.ingest(
            pose: Self.makePose(t: 0.0, quality: 0.95, mode: .isotonicRep),
            watch: WatchTelemetrySample(timestamp: 0.0, heartRateBPM: 65.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.25),
            at: 0.0
        )

        // Plank (0.85 * 0.95 + 0.15 * 0.30 = 0.8525) stays well above 0.72
        #expect(plankSnap.fusedScore > 0.80)
        // Pull-Up (0.30 * 0.95 + 0.70 * 0.30 = 0.495) stays well below 0.72 without Watch HR lift
        #expect(pullUpSnap.fusedScore < 0.55)
    }

    // MARK: - 2. Graceful Sensor-Dropout Fallback Tests

    @Test("Watch disconnect gracefully re-normalizes to poseOnly (1.0/0.0) with banner and still unlocks")
    func watchOfflineFallbackToPoseOnly() {
        var engine = HybridFusionEngine(
            exercise: Self.bodyweightSquat,
            targetDurationSeconds: 15.0,
            sensorStalenessTimeout: 4.0
        )

        // Seconds 0...5: both sensors active
        var snap = engine.ingest(
            pose: Self.makePose(t: 0.0, quality: 0.88),
            watch: WatchTelemetrySample(timestamp: 0.0, heartRateBPM: 90.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.25),
            at: 0.0
        )
        for sec in 1...5 {
            let t = Double(sec)
            snap = engine.ingest(
                pose: Self.makePose(t: t, quality: 0.88),
                watch: WatchTelemetrySample(timestamp: t, heartRateBPM: 90.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.25),
                at: t
            )
            #expect(snap.sensorMode == .bothActive)
        }

        // Seconds 6...9: Watch silent within 4.0s staleness tolerance -> stays bothActive
        for sec in 6...9 {
            let t = Double(sec)
            snap = engine.ingest(pose: Self.makePose(t: t, quality: 0.88), watch: nil, at: t)
            #expect(snap.sensorMode == .bothActive)
        }

        // Seconds 10...15: Watch stale (> 4.0s since t=5) -> transitions cleanly to poseOnly
        for sec in 10...15 {
            let t = Double(sec)
            snap = engine.ingest(pose: Self.makePose(t: t, quality: 0.88), watch: nil, at: t)
            #expect(snap.sensorMode == .poseOnly)
            #expect(snap.effectivePoseWeight == 1.0)
            #expect(snap.effectiveWatchWeight == 0.0)
            #expect(snap.statusBanner == "Watch offline — Camera verification active")
            #expect(abs(snap.fusedScore - 0.88) < 1e-9)
        }

        #expect(abs(snap.elapsedValidSeconds - 15.0) < 1e-9)
        #expect(snap.isUnlockThresholdMet)

        // Watch reconnects at t = 16 -> restores bothActive and clears banner
        let reconnected = engine.ingest(
            pose: Self.makePose(t: 16.0, quality: 0.88),
            watch: WatchTelemetrySample(timestamp: 16.0, heartRateBPM: 90.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.25),
            at: 16.0
        )
        #expect(reconnected.sensorMode == .bothActive)
        #expect(reconnected.statusBanner == nil)
    }

    @Test("Camera occlusion gracefully re-normalizes to watchOnly (0.0/1.0) and unlocks with HR + wrist motion")
    func cameraOccludedFallbackToWatchOnly() {
        var engine = HybridFusionEngine(
            exercise: Self.mountainClimbers,
            targetDurationSeconds: 10.0,
            sensorStalenessTimeout: 4.0
        )

        var snap = engine.ingest(
            pose: Self.makePose(t: 0.0, quality: 0.0, mode: .rhythmicCadence, visible: false),
            watch: WatchTelemetrySample(timestamp: 0.0, heartRateBPM: 102.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.42),
            at: 0.0
        )

        for sec in 1...10 {
            let t = Double(sec)
            snap = engine.ingest(
                pose: Self.makePose(t: t, quality: 0.0, mode: .rhythmicCadence, visible: false),
                watch: WatchTelemetrySample(timestamp: t, heartRateBPM: 102.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.42),
                at: t
            )
            #expect(snap.sensorMode == .watchOnly)
            #expect(snap.effectivePoseWeight == 0.0)
            #expect(snap.effectiveWatchWeight == 1.0)
            #expect(snap.statusBanner == "Camera occluded — Watch verification active")
            #expect(!snap.isStationaryHRSpoofSuspected)
        }

        #expect(abs(snap.elapsedValidSeconds - 10.0) < 1e-9)
        #expect(snap.rollingAverageScore >= 0.90)
        #expect(snap.isUnlockThresholdMet)
    }

    @Test("Pose stream staleness (> 4.0s of nil pose) automatically falls back from bothActive to watchOnly")
    func poseStalenessFallbackToWatchOnly() {
        var engine = HybridFusionEngine(
            exercise: Self.mountainClimbers,
            targetDurationSeconds: 10.0,
            sensorStalenessTimeout: 4.0
        )

        // Active pose + watch at t = 0
        let initial = engine.ingest(
            pose: Self.makePose(t: 0.0, quality: 0.90, mode: .rhythmicCadence),
            watch: WatchTelemetrySample(timestamp: 0.0, heartRateBPM: 102.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.40),
            at: 0.0
        )
        #expect(initial.sensorMode == .bothActive)

        // Pose nil at t = 4.0 -> still within staleness timeout
        let stillFresh = engine.ingest(
            pose: nil,
            watch: WatchTelemetrySample(timestamp: 4.0, heartRateBPM: 102.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.40),
            at: 4.0
        )
        #expect(stillFresh.sensorMode == .bothActive)

        // Pose nil at t = 4.5 (> 4.0s since t = 0.0) -> transitions to watchOnly
        let staleFallback = engine.ingest(
            pose: nil,
            watch: WatchTelemetrySample(timestamp: 4.5, heartRateBPM: 102.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.40),
            at: 4.5
        )
        #expect(staleFallback.sensorMode == .watchOnly)
        #expect(staleFallback.effectivePoseWeight == 0.0)
        #expect(staleFallback.effectiveWatchWeight == 1.0)
        #expect(staleFallback.statusBanner == "Camera occluded — Watch verification active")
    }

    @Test("Explicit minWristAccelRMS override governs stationary HR spoof threshold")
    func explicitMinWristAccelRMSOverride() {
        let customExercise = ExerciseSpec(
            id: "custom_override_test",
            name: "Custom Motion Floor Test",
            pattern: .cardioMobility,
            tier: 2,
            equipment: [.none],
            quietApartmentSafe: true,
            requiresFloorMat: false,
            minWeeksTendonPrep: 0,
            visionSpec: Self.mountainClimbers.visionSpec,
            watchSpec: WatchBiometricSpec(
                expectedMET: 5.5,
                poseWeight: 0.50,
                watchWeight: 0.50,
                targetHRDeltaOverRestingBPM: 20.0,
                wristFlexionArtifactRisk: .low,
                expectedWristAccelBand: .lowCyclic, // default 0.08
                minWristAccelRMS: 0.22              // explicit higher override
            ),
            coaching: CoachingGuidance(framingCue: "Front view", cues: ["Keep moving"])
        )
        var engine = HybridFusionEngine(exercise: customExercise, targetDurationSeconds: 10.0)

        // 0.15 exceeds lowCyclic default (0.08) but is below explicit override (0.22) -> spoof flagged!
        let rejected = engine.ingest(
            pose: nil,
            watch: WatchTelemetrySample(timestamp: 0.0, heartRateBPM: 90.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.15),
            at: 0.0
        )
        #expect(rejected.isStationaryHRSpoofSuspected == true)
        #expect(rejected.biometricEffortScore == 0.0)

        // 0.25 meets explicit override (0.22) -> accepted cleanly
        let accepted = engine.ingest(
            pose: nil,
            watch: WatchTelemetrySample(timestamp: 1.0, heartRateBPM: 90.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.25),
            at: 1.0
        )
        #expect(accepted.isStationaryHRSpoofSuspected == false)
        #expect(accepted.biometricEffortScore >= 0.90)
    }

    @Test("Beginner brief fatigue pause during a 30s interval still unlocks when rolling average >= 0.72")
    func beginnerBriefPauseToleranceUnlocks() {
        var engine = HybridFusionEngine(
            exercise: Self.bodyweightSquat,
            targetDurationSeconds: 30.0,
            unlockScoreThreshold: 0.72
        )

        var snap = engine.ingest(pose: Self.makePose(t: 0.0, quality: 0.90), watch: nil, at: 0.0)
        // 26 seconds of solid work (0.90) + 4 seconds of brief fatigue pause (0.20) => avg ~0.807 >= 0.72
        for sec in 1...26 {
            snap = engine.ingest(pose: Self.makePose(t: Double(sec), quality: 0.90), watch: nil, at: Double(sec))
        }
        for sec in 27...30 {
            snap = engine.ingest(pose: Self.makePose(t: Double(sec), quality: 0.20), watch: nil, at: Double(sec))
        }
        #expect(abs(snap.elapsedValidSeconds - 30.0) < 1e-9)
        #expect(snap.rollingAverageScore >= 0.80)
        #expect(snap.isUnlockThresholdMet == true)
    }

    @Test("Large unverified timestamp gap between two valid samples credits 0s and never unlocks")
    func largeTimestampGapCreditsZeroAndDoesNotUnlock() {
        var engine = HybridFusionEngine(
            exercise: Self.bodyweightSquat,
            targetDurationSeconds: 30.0,
            unlockScoreThreshold: 0.72,
            sensorStalenessTimeout: 4.0
        )

        let first = engine.ingest(
            pose: Self.makePose(t: 0.0, quality: 0.95),
            watch: WatchTelemetrySample(timestamp: 0.0, heartRateBPM: 92.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.30),
            at: 0.0
        )
        #expect(first.elapsedValidSeconds == 0.0)
        #expect(!first.isUnlockThresholdMet)

        // 30-second stall / suspend jump between two valid frames must NOT credit 30s or unlock
        let afterStall = engine.ingest(
            pose: Self.makePose(t: 30.0, quality: 0.95),
            watch: WatchTelemetrySample(timestamp: 30.0, heartRateBPM: 92.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.30),
            at: 30.0
        )
        #expect(afterStall.sensorMode == .bothActive)
        #expect(afterStall.elapsedValidSeconds == 0.0)
        #expect(!afterStall.isUnlockThresholdMet)

        // Subsequent 1.0s continuous tick credits 1.0s normally from re-anchored timestamp
        let resumed = engine.ingest(
            pose: Self.makePose(t: 31.0, quality: 0.95),
            watch: WatchTelemetrySample(timestamp: 31.0, heartRateBPM: 92.0, restingHeartRateBPM: 65.0, wristAccelRMS: 0.30),
            at: 31.0
        )
        #expect(abs(resumed.elapsedValidSeconds - 1.0) < 1e-9)
        #expect(!resumed.isUnlockThresholdMet)
    }

    @Test("Both sensors offline enters degradedUnavailable and pauses valid elapsed time")
    func degradedUnavailablePausesElapsedTime() {
        var engine = HybridFusionEngine(
            exercise: Self.bodyweightSquat,
            targetDurationSeconds: 10.0,
            sensorStalenessTimeout: 4.0
        )

        // Accumulate 4 valid seconds
        for sec in 0...4 {
            let t = Double(sec)
            _ = engine.ingest(pose: Self.makePose(t: t, quality: 0.90), watch: nil, at: t)
        }

        // Camera drops out (occluded) with no Watch for 6 seconds
        var degradedSnap: FusionSnapshot?
        for sec in 5...10 {
            let t = Double(sec)
            degradedSnap = engine.ingest(
                pose: Self.makePose(t: t, quality: 0.0, visible: false),
                watch: nil,
                at: t
            )
            #expect(degradedSnap?.sensorMode == .degradedUnavailable)
            #expect(degradedSnap?.effectivePoseWeight == 0.0)
            #expect(degradedSnap?.effectiveWatchWeight == 0.0)
            #expect(degradedSnap?.fusedScore == 0.0)
            #expect(degradedSnap?.isUnlockThresholdMet == false)
        }

        #expect(abs((degradedSnap?.elapsedValidSeconds ?? -1) - 4.0) < 1e-9)
    }

    // MARK: - 3. Anti-Spoofing & Wrist-Artifact Safety Tests

    @Test("Stationary elevated HR spoofing (caffeine/stress without wrist motion) is rejected and never unlocks")
    func stationaryElevatedHRSpoofingRejected() {
        var engine = HybridFusionEngine(
            exercise: Self.mountainClimbers,
            targetDurationSeconds: 15.0
        )

        // Elevated HR (+35 BPM over resting >= 50% target 32 BPM) while wrist is stationary (0.03 < 0.25 floor)
        var lastSnap: FusionSnapshot?
        for sec in 0...30 {
            let t = Double(sec)
            let spoofSample = WatchTelemetrySample(
                timestamp: t,
                heartRateBPM: 100.0,
                restingHeartRateBPM: 65.0,
                wristAccelRMS: 0.03
            )
            lastSnap = engine.ingest(pose: nil, watch: spoofSample, at: t)
            #expect(lastSnap?.sensorMode == .watchOnly)
            #expect(lastSnap?.isStationaryHRSpoofSuspected == true)
            #expect(lastSnap?.biometricEffortScore == 0.0)
            #expect(lastSnap?.fusedScore == 0.0)
            #expect(lastSnap?.elapsedValidSeconds == 0.0)
            #expect(lastSnap?.isUnlockThresholdMet == false)
        }

        #expect(lastSnap?.rollingAverageScore == 0.0)
    }

    @Test("Watch-only wrist shaking at resting HR cannot unlock without sustained HR lift")
    func watchOnlyWristShakingWithoutHRLiftCannotUnlock() {
        var engine = HybridFusionEngine(
            exercise: Self.mountainClimbers,
            targetDurationSeconds: 15.0
        )

        var lastSnap: FusionSnapshot?
        for sec in 0...25 {
            let t = Double(sec)
            let shakeSample = WatchTelemetrySample(
                timestamp: t,
                heartRateBPM: 67.0, // Resting HR ~65 -> virtually zero lift
                restingHeartRateBPM: 65.0,
                wristAccelRMS: 0.65 // High vigorous wrist shaking
            )
            lastSnap = engine.ingest(pose: nil, watch: shakeSample, at: t)
            #expect(lastSnap?.isStationaryHRSpoofSuspected == false)
            #expect((lastSnap?.biometricEffortScore ?? 1.0) < 0.40)
            #expect(lastSnap?.isUnlockThresholdMet == false)
        }

        #expect((lastSnap?.rollingAverageScore ?? 1.0) < 0.40)
    }

    @Test("Suspected optical wrist-flexion artifact conservatively dampens Watch credit")
    func wristArtifactSuspectedHandledConservatively() {
        var cleanEngine = HybridFusionEngine(exercise: Self.pullUp, targetDurationSeconds: 10.0)
        var artifactEngine = HybridFusionEngine(exercise: Self.pullUp, targetDurationSeconds: 10.0)

        let cleanWatch = WatchTelemetrySample(
            timestamp: 0.0,
            heartRateBPM: 105.0,
            restingHeartRateBPM: 65.0,
            wristAccelRMS: 0.30,
            isWristArtifactSuspected: false
        )
        let artifactWatch = WatchTelemetrySample(
            timestamp: 0.0,
            heartRateBPM: 105.0,
            restingHeartRateBPM: 65.0,
            wristAccelRMS: 0.30,
            isWristArtifactSuspected: true
        )

        let cleanSnap = cleanEngine.ingest(pose: nil, watch: cleanWatch, at: 0.0)
        let artifactSnap = artifactEngine.ingest(pose: nil, watch: artifactWatch, at: 0.0)

        #expect(cleanSnap.biometricEffortScore >= 0.90)
        #expect(artifactSnap.biometricEffortScore <= 0.50)
        #expect(artifactSnap.biometricEffortScore < cleanSnap.biometricEffortScore)

        // Sustained artifacted Watch-only readings cannot unlock on their own
        var lastArtifactSnap = artifactSnap
        for sec in 1...15 {
            let t = Double(sec)
            lastArtifactSnap = artifactEngine.ingest(
                pose: nil,
                watch: WatchTelemetrySample(
                    timestamp: t,
                    heartRateBPM: 105.0,
                    restingHeartRateBPM: 65.0,
                    wristAccelRMS: 0.30,
                    isWristArtifactSuspected: true
                ),
                at: t
            )
        }
        #expect(!lastArtifactSnap.isUnlockThresholdMet)
    }

    // MARK: - 4. Unlock Threshold Gate & End-to-End Integration Tests

    @Test("Unlock gate enforces exact 0.72 rolling score threshold and targetDurationSeconds")
    func unlockThresholdGateAt072() {
        // Case A: Just below threshold (0.71) -> never unlocks even after targetDurationSeconds
        var belowEngine = HybridFusionEngine(
            exercise: Self.bodyweightSquat,
            targetDurationSeconds: 10.0,
            unlockScoreThreshold: 0.72
        )
        var belowSnap: FusionSnapshot?
        for sec in 0...15 {
            let t = Double(sec)
            belowSnap = belowEngine.ingest(pose: Self.makePose(t: t, quality: 0.71), watch: nil, at: t)
        }
        #expect((belowSnap?.elapsedValidSeconds ?? 0) >= 10.0)
        #expect(abs((belowSnap?.rollingAverageScore ?? 0) - 0.71) < 1e-6)
        #expect(belowSnap?.isUnlockThresholdMet == false)

        // Case B: At exact threshold (0.72) -> stays locked before 10s, unlocks at 10.0s
        var atEngine = HybridFusionEngine(
            exercise: Self.bodyweightSquat,
            targetDurationSeconds: 10.0,
            unlockScoreThreshold: 0.72
        )
        for sec in 0...9 {
            let t = Double(sec)
            let snap = atEngine.ingest(pose: Self.makePose(t: t, quality: 0.72), watch: nil, at: t)
            #expect(snap.isUnlockThresholdMet == false)
        }
        let unlockedSnap = atEngine.ingest(pose: Self.makePose(t: 10.0, quality: 0.72), watch: nil, at: 10.0)
        #expect(abs(unlockedSnap.elapsedValidSeconds - 10.0) < 1e-9)
        #expect(abs(unlockedSnap.rollingAverageScore - 0.72) < 1e-9)
        #expect(unlockedSnap.isUnlockThresholdMet == true)
    }

    @Test("End-to-end PoseAngleEvaluator into HybridFusionEngine unlocks a clean 30s squat interval")
    func endToEndPoseAndFusionSquatUnlock() {
        var poseEval = PoseAngleEvaluator(spec: Self.bodyweightSquat.visionSpec)
        var fusion = HybridFusionEngine(
            exercise: Self.bodyweightSquat,
            targetDurationSeconds: 30.0,
            unlockScoreThreshold: 0.72,
            defaultRestingHeartRateBPM: 65.0
        )

        let fps = 12
        let totalSteps = 30 * fps
        var lastPose: PoseFrameResult?
        var lastFusion: FusionSnapshot?

        for step in 0...totalSteps {
            let t = Double(step) / Double(fps)
            // 2.0s clean squat reps -> 15 reps across 30s
            let angleDeg = 127.5 + 42.5 * cos(2.0 * .pi * t / 2.0)
            let radians = angleDeg * (.pi / 180.0)
            let frame = PoseFrame(
                timestamp: t,
                joints: [
                    .leftHip: JointPoint(x: 0.75, y: 0.50, confidence: 0.93),
                    .leftKnee: JointPoint(x: 0.50, y: 0.50, confidence: 0.94),
                    .leftAnkle: JointPoint(
                        x: 0.50 + 0.25 * cos(radians),
                        y: 0.50 + 0.25 * sin(radians),
                        confidence: 0.92
                    )
                ]
            )
            let poseResult = poseEval.evaluate(frame: frame)
            lastPose = poseResult

            // Stream Watch biometrics at 1 Hz (every 12th frame) with omitted restingHR (uses default 65 BPM)
            let watchSample: WatchTelemetrySample? = (step % fps == 0)
                ? WatchTelemetrySample(
                    timestamp: t,
                    heartRateBPM: 88.0,
                    restingHeartRateBPM: nil,
                    wristAccelRMS: 0.24,
                    activeKcal: t * 0.15
                )
                : nil

            lastFusion = fusion.ingest(pose: poseResult, watch: watchSample, at: t)
        }

        #expect(lastPose?.repCount == 15)
        #expect(lastFusion?.sensorMode == .bothActive)
        #expect((lastFusion?.elapsedValidSeconds ?? 0) >= 30.0 - 1e-6)
        #expect((lastFusion?.rollingAverageScore ?? 0) >= 0.85)
        #expect(lastFusion?.isUnlockThresholdMet == true)

        // Reset clears accumulated state cleanly
        fusion.reset()
        let postReset = fusion.ingest(pose: nil, watch: nil, at: 0.0)
        #expect(postReset.elapsedValidSeconds == 0.0)
        #expect(postReset.rollingAverageScore == 0.0)
        #expect(postReset.isUnlockThresholdMet == false)
    }
}
