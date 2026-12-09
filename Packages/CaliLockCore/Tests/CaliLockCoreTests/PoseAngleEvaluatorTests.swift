import Foundation
import Testing
@testable import CaliLockCore

@Suite("PoseAngleEvaluator Biomechanical State Machine Tests")
struct PoseAngleEvaluatorTests {

    // MARK: - Synthetic Pose Helpers

    /// Builds a 2D `JointPoint` triplet `(a, b, c)` whose exact interior angle at vertex `b` is `angleDeg`.
    private static func makeTripletPoints(
        angleDeg: Double,
        vertex: (Double, Double) = (0.5, 0.5),
        armLength: Double = 0.25,
        confidence: Double = 0.92
    ) -> (a: JointPoint, b: JointPoint, c: JointPoint) {
        let radians = angleDeg * (.pi / 180.0)
        let b = JointPoint(x: vertex.0, y: vertex.1, confidence: confidence)
        let a = JointPoint(x: vertex.0 + armLength, y: vertex.1, confidence: confidence)
        let c = JointPoint(
            x: vertex.0 + armLength * cos(radians),
            y: vertex.1 + armLength * sin(radians),
            confidence: confidence
        )
        return (a, b, c)
    }

    /// Creates a `PoseFrame` placing the `hip -> knee -> ankle` triplet at `kneeAngleDeg`.
    private static func makeSquatFrame(
        timestamp: TimeInterval,
        kneeAngleDeg: Double,
        side: BodySide = .left,
        confidence: Double = 0.92
    ) -> PoseFrame {
        let pts = makeTripletPoints(angleDeg: kneeAngleDeg, confidence: confidence)
        let joints: [BodyJointKey: JointPoint] = [
            BodyJointKey.resolve(.hip, side: side): pts.a,
            BodyJointKey.resolve(.knee, side: side): pts.b,
            BodyJointKey.resolve(.ankle, side: side): pts.c
        ]
        return PoseFrame(timestamp: timestamp, joints: joints)
    }

    /// Creates a push-up `PoseFrame` with independent elbow angle (`shoulder-elbow-wrist`)
    /// and plank body-line angle (`shoulder-hip-ankle`).
    private static func makePushUpFrame(
        timestamp: TimeInterval,
        elbowAngleDeg: Double,
        plankLineAngleDeg: Double,
        side: BodySide = .left,
        confidence: Double = 0.92
    ) -> PoseFrame {
        // Place shoulder at (0.3, 0.7), hip at (0.55, 0.55), then place ankle at exact plankLineAngleDeg
        // and elbow/wrist at exact elbowAngleDeg without colliding on shoulder coordinates.
        let shoulder = JointPoint(x: 0.30, y: 0.70, confidence: confidence)
        let hip = JointPoint(x: 0.55, y: 0.55, confidence: confidence)

        // Vector hip -> shoulder
        let hsX = shoulder.x - hip.x
        let hsY = shoulder.y - hip.y
        let baseAngle = atan2(hsY, hsX)
        let ankleAngle = baseAngle + plankLineAngleDeg * (.pi / 180.0)
        let legLength = 0.30
        let ankle = JointPoint(
            x: hip.x + legLength * cos(ankleAngle),
            y: hip.y + legLength * sin(ankleAngle),
            confidence: confidence
        )

        // Place elbow directly below shoulder, and wrist rotated by elbowAngleDeg from (elbow -> shoulder).
        let elbow = JointPoint(x: shoulder.x, y: shoulder.y - 0.18, confidence: confidence)
        let esBase = atan2(shoulder.y - elbow.y, shoulder.x - elbow.x)
        let wristAngle = esBase + elbowAngleDeg * (.pi / 180.0)
        let forearmLength = 0.18
        let wrist = JointPoint(
            x: elbow.x + forearmLength * cos(wristAngle),
            y: elbow.y + forearmLength * sin(wristAngle),
            confidence: confidence
        )

        let joints: [BodyJointKey: JointPoint] = [
            BodyJointKey.resolve(.shoulder, side: side): shoulder,
            BodyJointKey.resolve(.elbow, side: side): elbow,
            BodyJointKey.resolve(.wrist, side: side): wrist,
            BodyJointKey.resolve(.hip, side: side): hip,
            BodyJointKey.resolve(.ankle, side: side): ankle
        ]
        return PoseFrame(timestamp: timestamp, joints: joints)
    }

    private static var squatSpec: VisionPoseSpec {
        VisionPoseSpec(
            cameraView: .side,
            trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .higherConfidence,
            upThresholdDeg: 160,
            downThresholdDeg: 95,
            hysteresisDeg: 12,
            minRepDurationSec: 1.2,
            maxRepDurationSec: 8.0,
            formChecks: [],
            minJointConfidence: 0.55
        )
    }

    private static var inclinePushUpSpec: VisionPoseSpec {
        VisionPoseSpec(
            cameraView: .side,
            trackingMode: .isotonicRep,
            primaryTriplet: [.shoulder, .elbow, .wrist],
            sideSelection: .higherConfidence,
            upThresholdDeg: 155,
            downThresholdDeg: 95,
            hysteresisDeg: 12,
            minRepDurationSec: 1.2,
            maxRepDurationSec: 8.0,
            formChecks: [
                FormCheckRule(
                    id: "plank_line",
                    triplet: [.shoulder, .hip, .ankle],
                    minValidDeg: 155,
                    maxValidDeg: 185,
                    faultCue: "Keep hips in line — avoid sagging"
                )
            ],
            minJointConfidence: 0.55
        )
    }

    private static var plankSpec: VisionPoseSpec {
        VisionPoseSpec(
            cameraView: .side,
            trackingMode: .isometricHold,
            primaryTriplet: [.shoulder, .hip, .ankle],
            sideSelection: .higherConfidence,
            holdMinValidDeg: 165,
            holdMaxValidDeg: 185,
            formChecks: [],
            minJointConfidence: 0.55
        )
    }

    private static var marchCadenceSpec: VisionPoseSpec {
        VisionPoseSpec(
            cameraView: .side,
            trackingMode: .rhythmicCadence,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .higherConfidence,
            targetCadenceCyclesPerMin: 60.0,
            cadenceAmplitudeMinDeg: 25.0,
            formChecks: [],
            minJointConfidence: 0.55
        )
    }

    // MARK: - 1. Static SIMD Geometry Tests

    @Test("calculateAngle computes exact 2D and 3D angles and handles degenerate inputs safely")
    func calculateAngleGeometryAndSafety() {
        let origin = JointPoint(x: 0, y: 0)
        let right = JointPoint(x: 1, y: 0)
        let up = JointPoint(x: 0, y: 1)
        let left = JointPoint(x: -1, y: 0)
        let diag = JointPoint(x: 1, y: 1)

        #expect(abs(PoseAngleEvaluator.calculateAngle(a: right, b: origin, c: up) - 90.0) < 1e-9)
        #expect(abs(PoseAngleEvaluator.calculateAngle(a: right, b: origin, c: left) - 180.0) < 1e-9)
        #expect(abs(PoseAngleEvaluator.calculateAngle(a: right, b: origin, c: right) - 0.0) < 1e-9)
        #expect(abs(PoseAngleEvaluator.calculateAngle(a: right, b: origin, c: diag) - 45.0) < 1e-9)

        // 3D orthogonal vectors along X and Z axes
        let p3A = JointPoint(x: 1, y: 0, z: 0)
        let p3B = JointPoint(x: 0, y: 0, z: 0)
        let p3C = JointPoint(x: 0, y: 0, z: 1)
        #expect(abs(PoseAngleEvaluator.calculateAngle(a: p3A, b: p3B, c: p3C) - 90.0) < 1e-9)

        // 3D antiparallel vectors along Z axis
        let p3NegZ = JointPoint(x: 0, y: 0, z: -2.5)
        #expect(abs(PoseAngleEvaluator.calculateAngle(a: p3C, b: p3B, c: p3NegZ) - 180.0) < 1e-9)

        // Degenerate zero-length and non-finite inputs must never produce NaN
        let zeroResult = PoseAngleEvaluator.calculateAngle(a: origin, b: origin, c: up)
        #expect(zeroResult == 0.0 && zeroResult.isFinite)

        let nanPoint = JointPoint(x: .nan, y: 0.5)
        let nanResult = PoseAngleEvaluator.calculateAngle(a: nanPoint, b: origin, c: up)
        #expect(nanResult == 0.0 && nanResult.isFinite)
    }

    // MARK: - 2. Side Selection & Occlusion Tests

    @Test("SideSelection modes resolve left, right, higherConfidence, both, and bilateralAverage accurately")
    func sideSelectionModes() throws {
        let leftPts = Self.makeTripletPoints(angleDeg: 100.0, confidence: 0.70)
        let rightPts = Self.makeTripletPoints(angleDeg: 140.0, confidence: 0.95)

        let bothSidesFrame = PoseFrame(
            timestamp: 1.0,
            joints: [
                .leftHip: leftPts.a, .leftKnee: leftPts.b, .leftAnkle: leftPts.c,
                .rightHip: rightPts.a, .rightKnee: rightPts.b, .rightAnkle: rightPts.c
            ]
        )

        // higherConfidence picks right (0.95 > 0.70 -> 140 deg)
        var higherEval = PoseAngleEvaluator(spec: VisionPoseSpec(
            cameraView: .side, trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle], sideSelection: .higherConfidence,
            minJointConfidence: 0.55
        ))
        let higherRes = higherEval.evaluate(frame: bothSidesFrame)
        #expect(higherRes.isPoseVisible)
        #expect(abs(try #require(higherRes.primaryAngleDeg) - 140.0) < 1e-6)

        // left strictly picks left (100 deg)
        var leftEval = PoseAngleEvaluator(spec: VisionPoseSpec(
            cameraView: .side, trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle], sideSelection: .left,
            minJointConfidence: 0.55
        ))
        let leftRes = leftEval.evaluate(frame: bothSidesFrame)
        #expect(abs(try #require(leftRes.primaryAngleDeg) - 100.0) < 1e-6)

        // right strictly picks right (140 deg)
        var rightEval = PoseAngleEvaluator(spec: VisionPoseSpec(
            cameraView: .side, trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle], sideSelection: .right,
            minJointConfidence: 0.55
        ))
        let rightRes = rightEval.evaluate(frame: bothSidesFrame)
        #expect(abs(try #require(rightRes.primaryAngleDeg) - 140.0) < 1e-6)

        // both averages both valid sides (120 deg) and occludes if either drops below confidence
        var bothEval = PoseAngleEvaluator(spec: VisionPoseSpec(
            cameraView: .front, trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle], sideSelection: .both,
            minJointConfidence: 0.55
        ))
        let bothRes = bothEval.evaluate(frame: bothSidesFrame)
        #expect(bothRes.isPoseVisible)
        #expect(abs(try #require(bothRes.primaryAngleDeg) - 120.0) < 1e-6)

        let oneSideOnlyFrame = PoseFrame(
            timestamp: 2.0,
            joints: [.rightHip: rightPts.a, .rightKnee: rightPts.b, .rightAnkle: rightPts.c]
        )
        let bothOccluded = bothEval.evaluate(frame: oneSideOnlyFrame)
        #expect(!bothOccluded.isPoseVisible)
        #expect(bothOccluded.phase == .occluded)
        #expect(bothOccluded.frameQualityScore == 0.0)

        // bilateralAverage averages both when present (120 deg) and falls back when one side is occluded (140 deg)
        var avgEval = PoseAngleEvaluator(spec: VisionPoseSpec(
            cameraView: .front, trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle], sideSelection: .bilateralAverage,
            minJointConfidence: 0.55
        ))
        let avgBothRes = avgEval.evaluate(frame: bothSidesFrame)
        #expect(abs(try #require(avgBothRes.primaryAngleDeg) - 120.0) < 1e-6)
        let avgFallbackRes = avgEval.evaluate(frame: oneSideOnlyFrame)
        #expect(avgFallbackRes.isPoseVisible)
        #expect(abs(try #require(avgFallbackRes.primaryAngleDeg) - 140.0) < 1e-6)
    }

    @Test("Missing or low-confidence joints emit occluded phase with zero quality score")
    func occludedJointsEmitOccludedResult() {
        var evaluator = PoseAngleEvaluator(spec: Self.squatSpec)

        let lowConfFrame = Self.makeSquatFrame(timestamp: 1.0, kneeAngleDeg: 170, confidence: 0.40)
        let lowConfResult = evaluator.evaluate(frame: lowConfFrame)
        #expect(lowConfResult.phase == .occluded)
        #expect(!lowConfResult.isPoseVisible)
        #expect(lowConfResult.frameQualityScore == 0.0)
        #expect(lowConfResult.primaryAngleDeg == nil)
        #expect(lowConfResult.averageConfidence < 0.55)

        let missingJointFrame = PoseFrame(
            timestamp: 2.0,
            joints: [.leftHip: JointPoint(x: 0.4, y: 0.6, confidence: 0.95)]
        )
        let missingResult = evaluator.evaluate(frame: missingJointFrame)
        #expect(missingResult.phase == .occluded)
        #expect(!missingResult.isPoseVisible)
        #expect(missingResult.frameQualityScore == 0.0)
    }

    // MARK: - 3. Isotonic Rep Counting Tests

    @Test("Clean bodyweight squats count exact reps across full 12 FPS trajectories")
    func cleanSquatsCountExactReps() {
        var evaluator = PoseAngleEvaluator(spec: Self.squatSpec)
        let fps = 12.0
        let repPeriod = 2.0
        let totalReps = 5
        let totalFrames = Int(Double(totalReps) * repPeriod * fps)

        var increments = 0
        var seenPhases: Set<RepPhase> = []
        var qualityScores: [Double] = []
        var lastResult: PoseFrameResult?

        for i in 0...totalFrames {
            let t = Double(i) / fps
            // Smooth cosine trajectory: 170° (top) -> 85° (bottom) -> 170° (top)
            let angle = 127.5 + 42.5 * cos(2.0 * .pi * t / repPeriod)
            let result = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: angle))
            if result.repIncremented {
                increments += 1
            }
            seenPhases.insert(result.phase)
            qualityScores.append(result.frameQualityScore)
            lastResult = result
        }

        #expect(increments == totalReps)
        #expect(lastResult?.repCount == totalReps)
        #expect(seenPhases.contains(.neutral))
        #expect(seenPhases.contains(.descending))
        #expect(seenPhases.contains(.bottom))
        #expect(seenPhases.contains(.ascending))

        let avgQuality = qualityScores.reduce(0.0, +) / Double(qualityScores.count)
        #expect(avgQuality >= 0.85)
    }

    @Test("Shallow half-reps never reach downThresholdDeg and count zero reps")
    func shallowHalfRepsRejected() {
        var evaluator = PoseAngleEvaluator(spec: Self.squatSpec)
        let fps = 12.0
        let repPeriod = 2.0
        let totalFrames = Int(4.0 * repPeriod * fps)

        var lastResult: PoseFrameResult?
        var qualityAfterFirstAbort: [Double] = []

        for i in 0...totalFrames {
            let t = Double(i) / fps
            // Shallow dip: 170° down to 112° (never reaches 95° downThreshold)
            let angle = 141.0 + 29.0 * cos(2.0 * .pi * t / repPeriod)
            let result = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: angle))
            #expect(!result.repIncremented)
            if t >= 2.2 {
                qualityAfterFirstAbort.append(result.frameQualityScore)
            }
            lastResult = result
        }

        #expect(lastResult?.repCount == 0)
        let avgLateQuality = qualityAfterFirstAbort.reduce(0.0, +) / Double(qualityAfterFirstAbort.count)
        #expect(avgLateQuality < 0.40)
    }

    @Test("Rapid fake shaking faster than minRepDurationSec is rejected with low quality")
    func rapidFakeShakingRejected() {
        var evaluator = PoseAngleEvaluator(spec: Self.squatSpec)
        let fps = 24.0
        let shakePeriod = 0.6 // Much faster than minRepDurationSec = 1.2s
        let totalFrames = Int(6.0 * shakePeriod * fps)

        var lastResult: PoseFrameResult?
        var lateQualities: [Double] = []

        for i in 0...totalFrames {
            let t = Double(i) / fps
            let angle = 127.5 + 42.5 * cos(2.0 * .pi * t / shakePeriod)
            let result = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: angle))
            #expect(!result.repIncremented)
            if t >= 1.0 {
                lateQualities.append(result.frameQualityScore)
            }
            lastResult = result
        }

        #expect(lastResult?.repCount == 0)
        let avgLateQuality = lateQualities.reduce(0.0, +) / Double(lateQualities.count)
        #expect(avgLateQuality < 0.40)
    }

    @Test("Excessively stalled rep exceeding maxRepDurationSec is rejected, and subsequent clean rep counts")
    func stalledRepRejectedThenNextRepCounts() {
        var evaluator = PoseAngleEvaluator(spec: Self.squatSpec)

        // Rep 1: stalls for 9.5 seconds (> maxRepDurationSec = 8.0)
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 0.0, kneeAngleDeg: 170))
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 1.0, kneeAngleDeg: 130))
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 2.0, kneeAngleDeg: 85))
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 8.5, kneeAngleDeg: 88))
        let stalledFinish = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 9.5, kneeAngleDeg: 168))
        #expect(stalledFinish.repCount == 0)
        #expect(!stalledFinish.repIncremented)

        // Rep 2: clean 2.0-second squat immediately after
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 10.0, kneeAngleDeg: 170))
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 10.6, kneeAngleDeg: 130))
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 11.0, kneeAngleDeg: 85))
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 11.5, kneeAngleDeg: 125))
        let cleanFinish = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 12.0, kneeAngleDeg: 168))
        #expect(cleanFinish.repCount == 1)
        #expect(cleanFinish.repIncremented)
        #expect(cleanFinish.frameQualityScore >= 0.85)
    }

    @Test("Hysteresis prevents jitter around top and bottom thresholds from double-counting")
    func hysteresisPreventsThresholdJitter() {
        var evaluator = PoseAngleEvaluator(spec: Self.squatSpec)

        // Jitter near upThreshold (160) within hysteresis band (148..162) stays .neutral
        let topAngles: [Double] = [165, 155, 161, 150, 159, 152, 164]
        for (idx, deg) in topAngles.enumerated() {
            let res = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: Double(idx) * 0.2, kneeAngleDeg: deg))
            #expect(res.phase == .neutral)
            #expect(res.repCount == 0)
        }

        // Descend cleanly into bottom (<= 95), jitter around 94..104 (< 95 + 12 = 107) stays .bottom
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 2.0, kneeAngleDeg: 135))
        let bottomAngles: [Double] = [92, 100, 94, 105, 91, 103]
        for (idx, deg) in bottomAngles.enumerated() {
            let res = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 2.5 + Double(idx) * 0.2, kneeAngleDeg: deg))
            #expect(res.phase == .bottom)
            #expect(res.repCount == 0)
        }

        // Ascend cleanly to top -> counts exactly 1 rep
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 4.0, kneeAngleDeg: 125))
        let done = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 4.4, kneeAngleDeg: 165))
        #expect(done.repCount == 1)
        #expect(done.repIncremented)
    }

    @Test("Sagging-hip push-up emits plank_line FormFault and degrades frameQualityScore")
    func saggingHipPushUpEmitsFormFault() throws {
        var evaluator = PoseAngleEvaluator(spec: Self.inclinePushUpSpec)

        // Clean push-up frame at bottom with straight 174° torso line
        _ = evaluator.evaluate(frame: Self.makePushUpFrame(timestamp: 0.0, elbowAngleDeg: 168, plankLineAngleDeg: 174))
        let cleanBottom = evaluator.evaluate(frame: Self.makePushUpFrame(timestamp: 0.8, elbowAngleDeg: 88, plankLineAngleDeg: 174))
        #expect(cleanBottom.activeFaults.isEmpty)
        #expect(cleanBottom.frameQualityScore >= 0.90)

        // Sagging-hip frame (136° shoulder-hip-ankle < 155° minValidDeg)
        let saggingBottom = evaluator.evaluate(frame: Self.makePushUpFrame(timestamp: 1.2, elbowAngleDeg: 88, plankLineAngleDeg: 136))
        #expect(saggingBottom.activeFaults.count == 1)
        let fault = try #require(saggingBottom.activeFaults.first)
        #expect(fault.id == "plank_line")
        #expect(abs(fault.measuredAngleDeg - 136.0) < 1.0)
        #expect(fault.faultCue == "Keep hips in line — avoid sagging")
        #expect(saggingBottom.frameQualityScore < cleanBottom.frameQualityScore - 0.30)
    }

    // MARK: - 4. Isometric Hold Tests

    @Test("Drifting plank accumulates validHoldSeconds only while aligned inside 165-185 degrees")
    func driftingPlankPausesHoldOutsideBounds() {
        var evaluator = PoseAngleEvaluator(spec: Self.plankSpec)

        func plankFrame(t: TimeInterval, angleDeg: Double) -> PoseFrame {
            let pts = Self.makeTripletPoints(angleDeg: angleDeg, confidence: 0.94)
            return PoseFrame(
                timestamp: t,
                joints: [
                    .leftShoulder: pts.a,
                    .leftHip: pts.b,
                    .leftAnkle: pts.c
                ]
            )
        }

        // Phase 1: 4.0s valid plank at 176° (t = 0.0 ... 4.0)
        var lastResult = evaluator.evaluate(frame: plankFrame(t: 0.0, angleDeg: 176))
        for step in 1...40 {
            lastResult = evaluator.evaluate(frame: plankFrame(t: Double(step) * 0.1, angleDeg: 176))
            #expect(lastResult.phase == .holding)
            #expect(lastResult.frameQualityScore >= 0.90)
        }
        #expect(abs(lastResult.validHoldSeconds - 4.0) < 1e-6)

        // Phase 2: 3.0s sagging plank at 146° (t = 4.1 ... 7.0) -> hold timer pauses!
        for step in 41...70 {
            lastResult = evaluator.evaluate(frame: plankFrame(t: Double(step) * 0.1, angleDeg: 146))
            #expect(lastResult.phase == .neutral)
            #expect(lastResult.frameQualityScore < 0.45)
        }
        #expect(abs(lastResult.validHoldSeconds - 4.0) < 1e-6)

        // Phase 3: recover to 175° at t = 7.1 (re-anchors without crediting bad interval), hold through t = 10.1 (+3.0s)
        for step in 71...101 {
            lastResult = evaluator.evaluate(frame: plankFrame(t: Double(step) * 0.1, angleDeg: 175))
            #expect(lastResult.phase == .holding)
        }
        #expect(abs(lastResult.validHoldSeconds - 7.0) < 1e-6)
    }

    @Test("Isometric hold pauses accumulation when a critical FormCheckRule fault is active")
    func isometricHoldPausesOnFormFault() {
        let specWithFault = VisionPoseSpec(
            cameraView: .side,
            trackingMode: .isometricHold,
            primaryTriplet: [.shoulder, .hip, .ankle],
            sideSelection: .left,
            holdMinValidDeg: 165,
            holdMaxValidDeg: 185,
            formChecks: [
                FormCheckRule(
                    id: "elbow_stack",
                    triplet: [.shoulder, .elbow, .wrist],
                    minValidDeg: 75,
                    maxValidDeg: 110,
                    faultCue: "Stack elbows directly under shoulders"
                )
            ],
            minJointConfidence: 0.55
        )
        var evaluator = PoseAngleEvaluator(spec: specWithFault)

        // 2.0s clean hold (plank 176°, elbow 90°)
        _ = evaluator.evaluate(frame: Self.makePushUpFrame(timestamp: 0.0, elbowAngleDeg: 90, plankLineAngleDeg: 176))
        _ = evaluator.evaluate(frame: Self.makePushUpFrame(timestamp: 1.0, elbowAngleDeg: 90, plankLineAngleDeg: 176))
        let good = evaluator.evaluate(frame: Self.makePushUpFrame(timestamp: 2.0, elbowAngleDeg: 90, plankLineAngleDeg: 176))
        #expect(abs(good.validHoldSeconds - 2.0) < 1e-6)
        #expect(good.phase == .holding)

        // Primary angle still aligned (176°), but elbow drifts to 140° -> fault active, hold paused
        let faulted = evaluator.evaluate(frame: Self.makePushUpFrame(timestamp: 3.0, elbowAngleDeg: 140, plankLineAngleDeg: 176))
        #expect(faulted.activeFaults.count == 1)
        #expect(faulted.phase == .neutral)
        #expect(abs(faulted.validHoldSeconds - 2.0) < 1e-6)
        #expect(faulted.frameQualityScore < 0.50)
    }

    @Test("Isometric hold rejects large unverified timestamp gaps without crediting stalled time")
    func isometricHoldRejectsLargeTimestampGap() {
        var evaluator = PoseAngleEvaluator(spec: Self.plankSpec)

        func plankFrame(t: TimeInterval, angleDeg: Double) -> PoseFrame {
            let pts = Self.makeTripletPoints(angleDeg: angleDeg, confidence: 0.94)
            return PoseFrame(
                timestamp: t,
                joints: [
                    .leftShoulder: pts.a,
                    .leftHip: pts.b,
                    .leftAnkle: pts.c
                ]
            )
        }

        let start = evaluator.evaluate(frame: plankFrame(t: 0.0, angleDeg: 176))
        #expect(start.phase == .holding)
        #expect(start.validHoldSeconds == 0.0)

        // 25-second camera stall / suspend gap between two valid frames must credit 0s
        let afterGap = evaluator.evaluate(frame: plankFrame(t: 25.0, angleDeg: 176))
        #expect(afterGap.phase == .holding)
        #expect(afterGap.validHoldSeconds == 0.0)

        // Normal 1.0s step after re-anchoring credits 1.0s cleanly
        let resumed = evaluator.evaluate(frame: plankFrame(t: 26.0, angleDeg: 176))
        #expect(resumed.phase == .holding)
        #expect(abs(resumed.validHoldSeconds - 1.0) < 1e-6)
    }

    // MARK: - 5. Rhythmic Cadence Tests

    @Test("Cadence is on target exactly inside the full-score band (0.85–1.50 × the spec's target rate)")
    func cadenceInTargetFollowsFullScoreBand() throws {
        let march = try #require(CalisthenicsCatalog.loadBundled().exercise(withID: "march_shoulder_rolls_t1")?.visionSpec)
        #expect(march.targetCadenceCyclesPerMin == 60)
        let table: [(VisionPoseSpec?, Double?, Bool)] = [
            (march, 55, true), (march, 51, true), (march, 90, true),
            (march, 50.9, false), (march, 90.1, false), (march, 40, false), (march, 0, false), (march, nil, false),
            // No spec: the evaluator's default 60 cpm target.
            (nil, 60, true), (nil, 45, false)
        ]
        for (spec, cpm, expected) in table {
            #expect(PoseAngleEvaluator.isCadenceInTarget(cpm, spec: spec) == expected, "cpm \(String(describing: cpm))")
        }
    }

    @Test("Rhythmic cadence tracks target 60 CPM oscillation accurately and ignores low-amplitude noise")
    func rhythmicCadenceTracksPaceAndRejectsNoise() {
        var evaluator = PoseAngleEvaluator(spec: Self.marchCadenceSpec)
        let fps = 12.0

        // 1. Low-amplitude micro-jitter (10° peak-to-peak < 25° min amplitude) -> 0 CPM
        var jitterResult: PoseFrameResult?
        for i in 0...36 {
            let t = Double(i) / fps
            let angle = 165.0 + 5.0 * sin(2.0 * .pi * t)
            jitterResult = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: angle))
        }
        #expect(jitterResult?.cadenceCyclesPerMinute == 0.0)
        #expect(jitterResult?.phase == .neutral)
        #expect(jitterResult?.frameQualityScore == 0.0)

        // 2. Genuine 60 CPM marching (170° <-> 110°, amplitude 60° >= 25°) for 6 seconds
        evaluator.reset()
        var activeResult: PoseFrameResult?
        for i in 0...72 {
            let t = Double(i) / fps
            let angle = 140.0 + 30.0 * cos(2.0 * .pi * t) // 1 Hz = 60 CPM
            activeResult = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: angle))
        }
        #expect(activeResult?.phase == .cadenceActive)
        let cpm = activeResult?.cadenceCyclesPerMinute ?? 0.0
        #expect(cpm >= 55.0 && cpm <= 65.0)
        #expect((activeResult?.frameQualityScore ?? 0.0) >= 0.85)

        // 3. Stopping motion for 4 seconds decays cadence back to 0 and .neutral
        var stoppedResult: PoseFrameResult?
        for i in 73...120 {
            let t = Double(i) / fps
            stoppedResult = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: 170.0))
        }
        #expect(stoppedResult?.cadenceCyclesPerMinute == 0.0)
        #expect(stoppedResult?.phase == .neutral)
        #expect(stoppedResult?.frameQualityScore == 0.0)

        // 4. Half-pace (30 CPM vs 60 CPM target) scores noticeably below full-pace quality
        evaluator.reset()
        var slowResult: PoseFrameResult?
        for i in 0...96 {
            let t = Double(i) / fps
            let angle = 140.0 + 30.0 * cos(2.0 * .pi * t * 0.5) // 0.5 Hz = 30 CPM
            slowResult = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: angle))
        }
        #expect(slowResult?.phase == .cadenceActive)
        let slowCPM = slowResult?.cadenceCyclesPerMinute ?? 0.0
        #expect(slowCPM >= 27.0 && slowCPM <= 33.0)
        #expect((slowResult?.frameQualityScore ?? 1.0) < (activeResult?.frameQualityScore ?? 0.0) - 0.20)
    }

    @Test("Rhythmic cadence locks onto midpoint-started sine oscillation with minAmplitude < peakToPeak < 2*minAmplitude")
    func rhythmicCadenceMidpointStartDoesNotDeadlock() {
        let highKneeSpec = VisionPoseSpec(
            cameraView: .side,
            trackingMode: .rhythmicCadence,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .higherConfidence,
            targetCadenceCyclesPerMin: 60.0,
            cadenceAmplitudeMinDeg: 45.0,
            formChecks: [],
            minJointConfidence: 0.55
        )
        var evaluator = PoseAngleEvaluator(spec: highKneeSpec)
        let fps = 12.0

        // Oscillates 100°...165° (peakToPeak = 65°, which is >= 45° and < 2*45° = 90°),
        // starting at midpoint 132.5° via sin(2πt) at 60 CPM.
        var lastResult: PoseFrameResult?
        for i in 0...72 {
            let t = Double(i) / fps
            let angle = 132.5 + 32.5 * sin(2.0 * .pi * t)
            lastResult = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: angle))
        }

        #expect(lastResult?.phase == .cadenceActive)
        let cpm = lastResult?.cadenceCyclesPerMinute ?? 0.0
        #expect(cpm >= 55.0 && cpm <= 65.0)
        #expect((lastResult?.frameQualityScore ?? 0.0) >= 0.85)
    }

    @Test("SideSelection .both flags a form fault even when only one side violates bounds")
    func bothSideSelectionFlagsAsymmetricFormFault() throws {
        let spec = VisionPoseSpec(
            cameraView: .front,
            trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .both,
            upThresholdDeg: 160,
            downThresholdDeg: 95,
            hysteresisDeg: 10,
            minRepDurationSec: 1.2,
            maxRepDurationSec: 8.0,
            formChecks: [
                FormCheckRule(
                    id: "torso_line",
                    triplet: [.shoulder, .hip, .ankle],
                    minValidDeg: 155,
                    maxValidDeg: 185,
                    faultCue: "Keep both sides aligned"
                )
            ],
            minJointConfidence: 0.55
        )
        var evaluator = PoseAngleEvaluator(spec: spec)

        let leftOk = Self.makePushUpFrame(timestamp: 1.0, elbowAngleDeg: 160, plankLineAngleDeg: 174, side: .left)
        let rightSag = Self.makePushUpFrame(timestamp: 1.0, elbowAngleDeg: 160, plankLineAngleDeg: 138, side: .right)
        var merged = leftOk.joints.merging(rightSag.joints) { current, _ in current }
        // Add valid knee joints so primaryTriplet [.hip, .knee, .ankle] resolves cleanly on both sides
        merged[.leftKnee] = JointPoint(x: 0.65, y: 0.35, confidence: 0.92)
        merged[.rightKnee] = JointPoint(x: 0.65, y: 0.35, confidence: 0.92)

        let res = evaluator.evaluate(frame: PoseFrame(timestamp: 1.0, joints: merged))
        #expect(res.isPoseVisible)
        let fault = try #require(res.activeFaults.first)
        #expect(fault.id == "torso_line")
        #expect(abs(fault.measuredAngleDeg - 138.0) < 1.0)
    }

    @Test("startsFlexed isotonic exercises arm at bottom, count Rep 1 without skipping, and reject bad reps")
    func startsFlexedIsotonicStateMachine() throws {
        let bottomStartSpec = VisionPoseSpec(
            cameraView: .side,
            trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .higherConfidence,
            upThresholdDeg: 155,
            downThresholdDeg: 95,
            hysteresisDeg: 10,
            minRepDurationSec: 1.2,
            maxRepDurationSec: 8.0,
            formChecks: [],
            minJointConfidence: 0.55,
            startsFlexed: true
        )
        var evaluator = PoseAngleEvaluator(spec: bottomStartSpec)
        let fps = 12.0
        let repPeriod = 2.0
        let totalReps = 5
        let totalFrames = Int(Double(totalReps) * repPeriod * fps)

        var increments = 0
        var firstRepTimestamp: TimeInterval?
        var seenPhases: Set<RepPhase> = []
        var qualityScores: [Double] = []
        var lastResult: PoseFrameResult?

        for i in 0...totalFrames {
            let t = Double(i) / fps
            // Starts flexed at 80° (<= 95°), extends to 170° (>= 155°), returns to 80°.
            let angle = 125.0 - 45.0 * cos(2.0 * .pi * t / repPeriod)
            let result = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: angle))
            if result.repIncremented {
                increments += 1
                if firstRepTimestamp == nil {
                    firstRepTimestamp = t
                }
            }
            seenPhases.insert(result.phase)
            qualityScores.append(result.frameQualityScore)
            lastResult = result
        }

        #expect(increments == totalReps)
        #expect(lastResult?.repCount == totalReps)
        // Rep 1 must complete on the very first cycle (~2.0s), not wait until Rep 2.
        let firstRep = try #require(firstRepTimestamp)
        #expect(firstRep <= repPeriod + 0.1)
        #expect(seenPhases.contains(.neutral))
        #expect(seenPhases.contains(.ascending))
        #expect(seenPhases.contains(.bottom))
        #expect(seenPhases.contains(.descending))
        let avgQuality = qualityScores.reduce(0.0, +) / Double(qualityScores.count)
        #expect(avgQuality >= 0.85)

        // Shallow half-rep (80° -> 135° < 155° -> 80°) must count 0 reps.
        evaluator.reset()
        for i in 0...Int(2.0 * repPeriod * fps) {
            let t = Double(i) / fps
            let angle = 107.5 - 27.5 * cos(2.0 * .pi * t / repPeriod)
            let res = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: angle))
            #expect(!res.repIncremented)
            #expect(res.repCount == 0)
        }

        // Rapid shake (< minRepDurationSec = 1.2s) rejected.
        evaluator.reset()
        for i in 0...Int(3.0 * 0.6 * 24.0) {
            let t = Double(i) / 24.0
            let angle = 125.0 - 45.0 * cos(2.0 * .pi * t / 0.6)
            let res = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: t, kneeAngleDeg: angle))
            #expect(!res.repIncremented)
            #expect(res.repCount == 0)
        }

        // Hysteresis around downThreshold (95..104) stays .neutral; around upThreshold (146..160) stays .bottom.
        evaluator.reset()
        for (idx, deg) in [88.0, 100.0, 92.0, 104.0, 90.0].enumerated() {
            let res = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: Double(idx) * 0.2, kneeAngleDeg: deg))
            #expect(res.phase == .neutral)
            #expect(res.repCount == 0)
        }
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 1.2, kneeAngleDeg: 125.0))
        for (idx, deg) in [160.0, 150.0, 158.0, 147.0, 162.0].enumerated() {
            let res = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 1.6 + Double(idx) * 0.2, kneeAngleDeg: deg))
            #expect(res.phase == .bottom)
            #expect(res.repCount == 0)
        }
        let finish = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 2.8, kneeAngleDeg: 88.0))
        #expect(finish.repCount == 1)
        #expect(finish.repIncremented)

        // JSON decoding defaults startsFlexed to false when omitted and preserves true when present.
        let omittedJSON = """
        {
          "cameraView": "side",
          "trackingMode": "isotonicRep",
          "primaryTriplet": ["hip", "knee", "ankle"],
          "sideSelection": "higherConfidence",
          "upThresholdDeg": 160,
          "downThresholdDeg": 95,
          "hysteresisDeg": 10,
          "minRepDurationSec": 1.2,
          "maxRepDurationSec": 8.0,
          "minJointConfidence": 0.55
        }
        """
        let decodedDefault = try JSONDecoder().decode(VisionPoseSpec.self, from: Data(omittedJSON.utf8))
        #expect(decodedDefault.startsFlexed == false)

        let catalog = try CalisthenicsCatalog.loadBundled()
        for id in ["standing_wy_reach_t1", "prone_snow_angels_t1", "hinged_y_raise_t2", "step_up_chair_t3", "quadruped_hip_ext_t2"] {
            let spec = try #require(catalog.exercise(withID: id)?.visionSpec)
            #expect(spec.startsFlexed == true, "\(id) should decode startsFlexed == true")
        }
    }

    @Test("Reset clears accumulated reps, hold seconds, and state cleanly")
    func resetClearsEvaluatorState() {
        var evaluator = PoseAngleEvaluator(spec: Self.squatSpec)
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 0.0, kneeAngleDeg: 170))
        _ = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 1.0, kneeAngleDeg: 85))
        let afterRep = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 2.0, kneeAngleDeg: 170))
        #expect(afterRep.repCount == 1)

        evaluator.reset()
        let fresh = evaluator.evaluate(frame: Self.makeSquatFrame(timestamp: 0.0, kneeAngleDeg: 170))
        #expect(fresh.repCount == 0)
        #expect(fresh.phase == .neutral)
        #expect(!fresh.repIncremented)
    }
}
