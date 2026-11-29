import AVFoundation
import CaliLockCore
import CaliLockMacKit
import Foundation
import Testing

// MARK: - Deterministic Mock Speech Sink

@MainActor
private final class MockSpeechSynthesizer: AudioSpeechSynthesizing {
    enum Event: Equatable {
        case speak(SpeechUtteranceRequest)
        case stop
    }

    var isSpeaking: Bool = false
    private(set) var events: [Event] = []
    private(set) var spokenRequests: [SpeechUtteranceRequest] = []
    private(set) var stopCount: Int = 0

    var spokenTexts: [String] {
        spokenRequests.map(\.text)
    }

    func speak(_ request: SpeechUtteranceRequest) {
        isSpeaking = true
        events.append(.speak(request))
        spokenRequests.append(request)
    }

    func stopSpeakingImmediately() {
        isSpeaking = false
        stopCount += 1
        events.append(.stop)
    }

    func finishCurrentUtterance() {
        isSpeaking = false
    }
}

// MARK: - Sensors Pipeline Unit Tests

@Suite("Sensors Pipeline Deterministic Unit Tests")
struct SensorsPipelineTests {

    // MARK: - FrameRateGovernor Tests

    @Test("FrameRateGovernor defaults to 12 FPS and admits/drops frames by minFrameIntervalSeconds")
    func frameRateGovernorNominal12FPSAdmissionAndDrop() {
        var governor = FrameRateGovernor()
        #expect(governor.thermalMode == .nominal12FPS)
        #expect(governor.targetFPS == 12.0)
        #expect(abs(governor.minFrameIntervalSeconds - (1.0 / 12.0)) < 1e-9)
        #expect(governor.currentFPS == 0.0)

        // First frame is always admitted.
        #expect(governor.shouldProcessFrame(at: 0.0) == true)

        // Frames arriving sooner than 1/12s (~0.08333s) must be dropped.
        #expect(governor.shouldProcessFrame(at: 0.016) == false)
        #expect(governor.shouldProcessFrame(at: 0.050) == false)
        #expect(governor.shouldProcessFrame(at: 0.080) == false)

        // Frame arriving at exact 1/12s interval is admitted.
        let step = 1.0 / 12.0
        #expect(governor.shouldProcessFrame(at: step) == true)
        #expect(governor.shouldProcessFrame(at: step + 0.04) == false)
        #expect(governor.shouldProcessFrame(at: 2.0 * step) == true)

        // Non-finite and backward timestamps are safely rejected.
        #expect(governor.shouldProcessFrame(at: .nan) == false)
        #expect(governor.shouldProcessFrame(at: .infinity) == false)
        #expect(governor.shouldProcessFrame(at: 0.01) == false)
    }

    @Test("FrameRateGovernor steps down to 8 FPS on .serious/.critical and recovers to 12 FPS on .fair/.nominal")
    func frameRateGovernorThermalStepDownAndRecovery() {
        var governor = FrameRateGovernor()
        #expect(governor.shouldProcessFrame(at: 0.0) == true)

        // Step down on .serious -> 8 FPS (0.125s min interval).
        let seriousMode = governor.updateThermalState(.serious)
        #expect(seriousMode == .throttled8FPS)
        #expect(governor.thermalMode == .throttled8FPS)
        #expect(governor.targetFPS == 8.0)
        #expect(abs(governor.minFrameIntervalSeconds - 0.125) < 1e-9)

        // 0.10s would pass at 12 FPS, but must be dropped at 8 FPS.
        #expect(governor.shouldProcessFrame(at: 0.100) == false)
        #expect(governor.shouldProcessFrame(at: 0.125) == true)

        // .critical remains throttled at 8 FPS.
        #expect(governor.updateThermalState(.critical) == .throttled8FPS)
        #expect(governor.shouldProcessFrame(at: 0.220) == false)
        #expect(governor.shouldProcessFrame(at: 0.250) == true)

        // Recover to 12 FPS on .fair and .nominal.
        #expect(governor.updateThermalState(.fair) == .nominal12FPS)
        #expect(governor.thermalMode == .nominal12FPS)
        #expect(governor.shouldProcessFrame(at: 0.250 + (1.0 / 12.0)) == true)

        #expect(governor.updateThermalState(.nominal) == .nominal12FPS)
        #expect(governor.shouldProcessFrame(at: 0.250 + (2.0 / 12.0)) == true)
    }

    @Test("FrameRateGovernor tracks accurate rolling currentFPS across 12 FPS and 8 FPS regimes")
    func frameRateGovernorRollingFPSEstimate() {
        var governor = FrameRateGovernor(rollingWindowSeconds: 1.5)

        // Simulate a 60 FPS webcam stream over 2.0 seconds under nominal 12 FPS throttling.
        var admittedNominal = 0
        for frameIndex in 0...120 {
            let t = Double(frameIndex) / 60.0
            if governor.shouldProcessFrame(at: t) {
                admittedNominal += 1
            }
        }
        #expect(admittedNominal == 25) // t = 0, 1/12, ..., 24/12
        #expect(abs(governor.currentFPS - 12.0) < 0.25)

        // Transition to .serious thermal pressure and continue 60 FPS webcam feed for 2.0 more seconds.
        governor.updateThermalState(.serious)
        var admittedThrottled = 0
        for frameIndex in 121...240 {
            let t = Double(frameIndex) / 60.0
            if governor.shouldProcessFrame(at: t) {
                admittedThrottled += 1
            }
        }
        #expect(admittedThrottled >= 14 && admittedThrottled <= 16)
        #expect(abs(governor.currentFPS - 8.0) < 0.75)

        // Reset clears rolling history while preserving current thermal mode.
        governor.reset()
        #expect(governor.currentFPS == 0.0)
        #expect(governor.thermalMode == .throttled8FPS)
    }

    @Test("VisionPosePipeline maps all 15 BodyJointKey joints, honors Continuity Camera priority, and resolves primary triplets")
    @MainActor
    func visionJointMappingCameraPriorityAndTripletResolution() {
        // Verify all 15 anatomical joints in BodyJointKey are explicitly mapped.
        let mappedKeys = Set(VisionPosePipeline.visionJointMapping.map(\.1))
        #expect(VisionPosePipeline.visionJointMapping.count == 15)
        #expect(mappedKeys == Set(BodyJointKey.allCases))

        // Verify Continuity Camera discovery preference order.
        let allCameras: [AVCaptureDevice.DeviceType] = [
            .builtInWideAngleCamera,
            .external,
            .continuityCamera
        ]
        #expect(
            VisionPosePipeline.selectPreferredCameraDeviceType(from: allCameras, preferContinuityCamera: true)
                == .continuityCamera
        )
        #expect(
            VisionPosePipeline.selectPreferredCameraDeviceType(from: allCameras, preferContinuityCamera: false)
                == .builtInWideAngleCamera
        )
        #expect(
            VisionPosePipeline.selectPreferredCameraDeviceType(
                from: [.external, .continuityCamera],
                preferContinuityCamera: false
            ) == .external
        )

        // Verify primary triplet resolution matches SideSelection and minJointConfidence.
        let frame = PoseFrame(
            timestamp: 1.0,
            joints: [
                .leftHip: JointPoint(x: 0.40, y: 0.65, confidence: 0.70),
                .leftKnee: JointPoint(x: 0.42, y: 0.45, confidence: 0.72),
                .leftAnkle: JointPoint(x: 0.41, y: 0.20, confidence: 0.71),
                .rightHip: JointPoint(x: 0.60, y: 0.65, confidence: 0.95),
                .rightKnee: JointPoint(x: 0.62, y: 0.45, confidence: 0.96),
                .rightAnkle: JointPoint(x: 0.61, y: 0.20, confidence: 0.94)
            ]
        )

        let higherConfSpec = VisionPoseSpec(
            cameraView: .side,
            trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .higherConfidence,
            minJointConfidence: 0.55
        )
        let higherPoints = VisionPosePipeline.resolvePrimaryTripletPoints(for: higherConfSpec, in: frame)
        #expect(higherPoints.count == 3)
        #expect(higherPoints[0].x == 0.60) // Right side had higher confidence

        let leftSpec = VisionPoseSpec(
            cameraView: .side,
            trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .left,
            minJointConfidence: 0.55
        )
        let leftPoints = VisionPosePipeline.resolvePrimaryTripletPoints(for: leftSpec, in: frame)
        #expect(leftPoints.count == 3)
        #expect(leftPoints[0].x == 0.40)

        // `.both` returns empty if one side falls below minJointConfidence.
        let strictBothSpec = VisionPoseSpec(
            cameraView: .front,
            trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .both,
            minJointConfidence: 0.85
        )
        #expect(VisionPosePipeline.resolvePrimaryTripletPoints(for: strictBothSpec, in: frame).isEmpty)

        // `.bilateralAverage` still falls back to the visible right side above 0.85 confidence.
        let bilateralSpec = VisionPoseSpec(
            cameraView: .front,
            trackingMode: .isotonicRep,
            primaryTriplet: [.hip, .knee, .ankle],
            sideSelection: .bilateralAverage,
            minJointConfidence: 0.85
        )
        let bilateralPoints = VisionPosePipeline.resolvePrimaryTripletPoints(for: bilateralSpec, in: frame)
        #expect(bilateralPoints.count == 3)
        #expect(bilateralPoints[0].x == 0.60)

        // Nil Vision observation produces an empty occluded PoseFrame with empty primaryTripletPoints.
        let occludedFrame = VisionPosePipeline.makePoseFrame(from: nil, timestamp: 2.0)
        #expect(occludedFrame.joints.isEmpty)
        #expect(VisionPosePipeline.resolvePrimaryTripletPoints(for: higherConfSpec, in: occludedFrame).isEmpty)
        var evaluator = PoseAngleEvaluator(spec: higherConfSpec)
        let occludedResult = evaluator.evaluate(frame: occludedFrame)
        #expect(occludedResult.phase == .occluded)
        #expect(occludedResult.isPoseVisible == false)

        // Verify pipeline default initialization and idempotent stop() without camera hardware.
        let pipeline = VisionPosePipeline()
        #expect(pipeline.isRunning == false)
        #expect(pipeline.thermalMode == .nominal12FPS)
        #expect(pipeline.activeCameraName == nil)
        #expect(pipeline.captureSession == nil)
        pipeline.updateExerciseSpec(higherConfSpec)
        pipeline.resetEvaluator()
        pipeline.stop()
        #expect(pipeline.isRunning == false)
    }

    // MARK: - WatchPacketLineParser Tests

    @Test("WatchPacketLineParser decodes split TCP chunks with exact field fidelity and optional defaults")
    func watchParserSplitTCPChunksAndDefaults() throws {
        var parser = WatchPacketLineParser()
        #expect(WatchLANReceiver.bonjourServiceType == "_calilock._tcp")

        // Packet 1 includes all fields explicitly.
        let fullJSON = """
        {"timestamp":1767600001.5,"heartRateBPM":132.5,"restingHeartRateBPM":58.0,"wristAccelRMS":0.42,"activeKcal":14.25,"isWristArtifactSuspected":true}
        """ + "\n"
        let fullData = Data(fullJSON.utf8)

        // Split across 3 arbitrary byte chunks.
        let cut1 = fullData.index(fullData.startIndex, offsetBy: 23)
        let cut2 = fullData.index(fullData.startIndex, offsetBy: 89)

        #expect(parser.append(fullData[..<cut1]).isEmpty)
        #expect(parser.bufferedByteCount == 23)

        #expect(parser.append(fullData[cut1..<cut2]).isEmpty)
        #expect(parser.bufferedByteCount == 89)

        let decoded1 = parser.append(fullData[cut2...])
        #expect(decoded1.count == 1)
        #expect(parser.bufferedByteCount == 0)
        #expect(parser.decodedPacketCount == 1)
        #expect(parser.droppedPacketCount == 0)

        let sample1 = try #require(decoded1.first)
        #expect(sample1.timestamp == 1767600001.5)
        #expect(sample1.heartRateBPM == 132.5)
        #expect(sample1.restingHeartRateBPM == 58.0)
        #expect(sample1.wristAccelRMS == 0.42)
        #expect(sample1.activeKcal == 14.25)
        #expect(sample1.isWristArtifactSuspected == true)

        // Packet 2 omits optional restingHeartRateBPM and isWristArtifactSuspected (must default to nil / false).
        let minimalJSON = """
        {"timestamp":1767600002.5,"heartRateBPM":128.0,"wristAccelRMS":0.31,"activeKcal":14.8}\r\n
        """
        let decoded2 = parser.append(Data(minimalJSON.utf8))
        #expect(decoded2.count == 1)
        let sample2 = try #require(decoded2.first)
        #expect(sample2.timestamp == 1767600002.5)
        #expect(sample2.heartRateBPM == 128.0)
        #expect(sample2.restingHeartRateBPM == nil)
        #expect(sample2.wristAccelRMS == 0.31)
        #expect(sample2.activeKcal == 14.8)
        #expect(sample2.isWristArtifactSuspected == false)
    }

    @Test("WatchPacketLineParser handles multi-packet bursts with trailing partial packets")
    func watchParserMultiPacketBatchAndTrailingPartial() {
        var parser = WatchPacketLineParser()

        let line1 = #"{"timestamp":10.0,"heartRateBPM":112,"wristAccelRMS":0.18,"activeKcal":1.2}"#
        let line2 = #"{"timestamp":11.0,"heartRateBPM":118,"wristAccelRMS":0.24,"activeKcal":1.5}"#
        let line3 = #"{"timestamp":12.0,"heartRateBPM":124,"wristAccelRMS":0.30,"activeKcal":1.9}"#
        let line4FirstHalf = #"{"timestamp":13.0,"heartRateBPM":129,"#
        let line4SecondHalf = #""wristAccelRMS":0.35,"activeKcal":2.3}"# + "\n"

        // Include blank separator lines and CRLF mixed with LF.
        let burst = "\(line1)\n\n\(line2)\r\n\(line3)\n\(line4FirstHalf)"
        let firstBatch = parser.append(Data(burst.utf8))
        #expect(firstBatch.count == 3)
        #expect(firstBatch.map(\.timestamp) == [10.0, 11.0, 12.0])
        #expect(firstBatch.map(\.heartRateBPM) == [112, 118, 124])
        #expect(parser.bufferedByteCount == line4FirstHalf.utf8.count)
        #expect(parser.droppedPacketCount == 0)

        let secondBatch = parser.append(Data(line4SecondHalf.utf8))
        #expect(secondBatch.count == 1)
        #expect(secondBatch.first?.timestamp == 13.0)
        #expect(secondBatch.first?.heartRateBPM == 129)
        #expect(secondBatch.first?.wristAccelRMS == 0.35)
        #expect(parser.bufferedByteCount == 0)
        #expect(parser.decodedPacketCount == 4)
    }

    @Test("WatchPacketLineParser skips malformed JSON safely and enforces bounded runaway-line protection")
    func watchParserMalformedJSONAndRunawayLineResilience() {
        var parser = WatchPacketLineParser(maxLineBytes: 256)

        let valid1 = #"{"timestamp":1.0,"heartRateBPM":105,"wristAccelRMS":0.15,"activeKcal":0.5}"#
        let malformed1 = #"{"timestamp":2.0,"heartRateBPM":BROKEN"#
        let malformed2 = #"{"timestamp":2.5}"# // Missing required fields
        let valid2 = #"{"timestamp":3.0,"heartRateBPM":116,"wristAccelRMS":0.28,"activeKcal":1.1}"#

        let mixedChunk = Data("\(valid1)\n\(malformed1)\n\(malformed2)\n\(valid2)\n".utf8)
        let decoded = parser.append(mixedChunk)
        #expect(decoded.count == 2)
        #expect(decoded.map(\.timestamp) == [1.0, 3.0])
        #expect(parser.decodedPacketCount == 2)
        #expect(parser.droppedPacketCount == 2)

        // Feed an unbounded runaway line exceeding maxLineBytes across multiple chunks with no '\n'.
        let runawayPart1 = Data(repeating: UInt8(ascii: "x"), count: 200)
        let runawayPart2 = Data(repeating: UInt8(ascii: "y"), count: 200)
        #expect(parser.append(runawayPart1).isEmpty)
        #expect(parser.bufferedByteCount == 200)
        #expect(parser.isDiscardingRunawayLine == false)

        #expect(parser.append(runawayPart2).isEmpty)
        #expect(parser.bufferedByteCount == 0)
        #expect(parser.isDiscardingRunawayLine == true)
        #expect(parser.droppedPacketCount == 3)

        // Once the runaway line terminates with '\n', the very next valid packet decodes cleanly.
        let valid3 = #"{"timestamp":4.0,"heartRateBPM":121,"wristAccelRMS":0.33,"activeKcal":1.6}"#
        let recoveryChunk = Data("still-runaway-garbage\n\(valid3)\n".utf8)
        let recovered = parser.append(recoveryChunk)
        #expect(recovered.count == 1)
        #expect(recovered.first?.timestamp == 4.0)
        #expect(recovered.first?.heartRateBPM == 121)
        #expect(parser.isDiscardingRunawayLine == false)
        #expect(parser.bufferedByteCount == 0)

        parser.reset()
        #expect(parser.decodedPacketCount == 0)
        #expect(parser.droppedPacketCount == 0)
        #expect(parser.bufferedByteCount == 0)

        // Verify WatchLANReceiver default init and idempotent stop() without Bonjour/network hardware.
        let receiver = WatchLANReceiver()
        receiver.stop()
    }

    @Test("WatchLANReceiver fails closed when unpaired and requires TLS-PSK pairing credential")
    func watchLANReceiverFailsClosedWhenUnpaired() async throws {
        final class StateBox: @unchecked Sendable {
            private let lock = NSLock()
            var states: [WatchConnectionState] = []
            func append(_ state: WatchConnectionState) { lock.withLock { states.append(state) } }
            var last: WatchConnectionState? { lock.withLock { states.last } }
        }

        let box = StateBox()
        let receiver = WatchLANReceiver(
            pairingCredential: nil,
            pairingProvider: InMemoryWatchLANPairingStore(credential: nil)
        )
        receiver.start(
            onSample: { _ in },
            onStateChange: { state in box.append(state) }
        )
        defer { receiver.stop() }

        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            if case .failed = box.last { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        #expect(box.last == .failed(WatchLANReceiver.pairingRequiredMessage))
    }

    // MARK: - AudioCoach Tests

    @Test("AudioCoach debounces repeated form faults per ID and enforces global form-cue spacing")
    @MainActor
    func audioCoachFormFaultDebouncingAndGlobalSpacing() {
        let sink = MockSpeechSynthesizer()
        let config = AudioCoachConfiguration(
            isEnabled: true,
            speechRate: 0.54,
            volume: 0.85,
            voiceIdentifier: "com.apple.voice.compact.en-US.Samantha",
            formFaultDebounceSeconds: 6.0,
            announceRepCounts: true,
            announceCountdownTransitions: true
        )
        let coach = AudioCoach(
            configuration: config,
            globalFormFaultSpacingSeconds: 2.5,
            synthesizer: sink
        )

        let hipSag = FormFault(id: "plank_line", measuredAngleDeg: 142, faultCue: "Keep hips in line")
        let shallowDepth = FormFault(id: "knee_depth", measuredAngleDeg: 112, faultCue: "Drop a little lower")

        // First fault speaks immediately and forwards voice configuration accurately.
        coach.announceFormFault(hipSag, at: 10.0)
        #expect(sink.spokenTexts == ["Keep hips in line"])
        #expect(sink.spokenRequests.first?.rate == 0.54)
        #expect(sink.spokenRequests.first?.volume == 0.85)
        #expect(sink.spokenRequests.first?.voiceIdentifier == "com.apple.voice.compact.en-US.Samantha")

        // Same fault within 6.0s per-fault debounce is suppressed.
        coach.announceFormFault(hipSag, at: 13.0)
        coach.announceFormFault(hipSag, at: 15.9)
        #expect(sink.spokenTexts == ["Keep hips in line"])

        // Distinct fault within 2.5s global spacing is also suppressed.
        coach.announceFormFault(shallowDepth, at: 11.5)
        #expect(sink.spokenTexts == ["Keep hips in line"])

        // Distinct fault at/after 2.5s global spacing speaks cleanly.
        coach.announceFormFault(shallowDepth, at: 12.5)
        #expect(sink.spokenTexts == ["Keep hips in line", "Drop a little lower"])

        // Original fault speaks again once >= 6.0s elapsed since its own last utterance AND >= 2.5s global spacing.
        coach.announceFormFault(hipSag, at: 16.0)
        #expect(sink.spokenTexts == ["Keep hips in line", "Drop a little lower", "Keep hips in line"])

        // A third distinct fault right after hipSag is blocked until global spacing elapses,
        // and once it speaks, it also enforces global spacing against subsequent alerts.
        let elbowFlare = FormFault(id: "elbow_flare", measuredAngleDeg: 85, faultCue: "Tuck elbows closer")
        coach.announceFormFault(elbowFlare, at: 17.0)
        #expect(sink.spokenTexts.count == 3)
        coach.announceFormFault(elbowFlare, at: 18.5)
        #expect(sink.spokenTexts.count == 4)
        #expect(sink.spokenTexts.last == "Tuck elbows closer")

        // shallowDepth exceeded its own 6.0s debounce (19.0 - 12.5 = 6.5s) but is still within
        // 2.5s global spacing of elbowFlare (19.0 - 18.5 = 0.5s), so it is suppressed until 21.0s.
        coach.announceFormFault(shallowDepth, at: 19.0)
        #expect(sink.spokenTexts.count == 4)
        coach.announceFormFault(shallowDepth, at: 21.0)
        #expect(sink.spokenTexts.count == 5)
        #expect(sink.spokenTexts.last == "Drop a little lower")

        // A backward timestamp jump (new session starting at t=0) resets debounce history cleanly.
        coach.announceFormFault(hipSag, at: 0.5)
        #expect(sink.spokenTexts.count == 6)

        // Explicit resetDebounceHistory() also allows immediate re-announcement at the same timestamp.
        coach.resetDebounceHistory()
        coach.announceFormFault(hipSag, at: 0.5)
        #expect(sink.spokenTexts.count == 7)
    }

    @Test("AudioCoach announces rep counts and preserves urgent 3-2-1 countdown interrupt priority")
    @MainActor
    func audioCoachRepCountsAndCountdownPriority() {
        let sink = MockSpeechSynthesizer()
        let coach = AudioCoach(configuration: .default, synthesizer: sink)

        // Crisp rep counts; ignores zero/negative counts.
        coach.announceRepCount(0)
        coach.announceRepCount(-2)
        coach.announceRepCount(1)
        coach.announceRepCount(2)
        #expect(sink.spokenTexts == ["1", "2"])
        #expect(sink.stopCount == 0)

        // Countdown ignores >3 and <=0, speaks 3-2-1 deduplicated with immediate interrupt priority.
        coach.announceCountdown(secondsRemaining: 5)
        coach.announceCountdown(secondsRemaining: 4)
        #expect(sink.spokenTexts == ["1", "2"])

        coach.announceCountdown(secondsRemaining: 3)
        coach.announceCountdown(secondsRemaining: 3) // Deduplicated!
        #expect(sink.spokenTexts == ["1", "2", "3"])
        #expect(sink.stopCount == 1)

        // While urgent countdown is actively speaking, rep counts and form faults do NOT interrupt it.
        #expect(sink.isSpeaking == true)
        coach.announceRepCount(3)
        coach.announceFormFault(
            FormFault(id: "plank_line", measuredAngleDeg: 140, faultCue: "Lift hips"),
            at: 20.0
        )
        #expect(sink.spokenTexts == ["1", "2", "3"])

        // Next countdown seconds interrupt cleanly.
        coach.announceCountdown(secondsRemaining: 2)
        coach.announceCountdown(secondsRemaining: 1)
        #expect(sink.spokenTexts == ["1", "2", "3", "2", "1"])
        #expect(sink.stopCount == 3)

        // Transition interrupts stale speech and resets countdown deduplication.
        coach.announceTransition("Rest for 30 seconds")
        #expect(sink.spokenTexts.last == "Rest for 30 seconds")
        #expect(sink.stopCount == 4)

        // After utterance finishes, normal rep count resumes and countdown 3 works for next station.
        sink.finishCurrentUtterance()
        coach.announceRepCount(4)
        coach.announceCountdown(secondsRemaining: 3)
        #expect(sink.spokenTexts.suffix(2) == ["4", "3"])
    }

    @Test("AudioCoach honors configuration toggles, mute suppression, speakImmediate, and stopSpeaking")
    @MainActor
    func audioCoachMuteSuppressionAndStopSpeaking() {
        let sink = MockSpeechSynthesizer()
        var config = AudioCoachConfiguration.default
        config.announceRepCounts = false
        config.announceCountdownTransitions = false
        let coach = AudioCoach(configuration: config, synthesizer: sink)

        // Disabled rep counts and countdowns stay silent, while immediate speech still speaks.
        coach.announceRepCount(1)
        coach.announceCountdown(secondsRemaining: 3)
        #expect(sink.spokenTexts.isEmpty)

        coach.speakImmediate("  Begin Wall Push-Ups  ")
        #expect(sink.spokenTexts == ["Begin Wall Push-Ups"])
        #expect(sink.stopCount == 1)
        #expect(sink.isSpeaking == true)

        // Disabling audio coach immediately stops active speech and mutes all subsequent calls.
        coach.configuration.isEnabled = false
        #expect(sink.isSpeaking == false)
        #expect(sink.stopCount == 2)

        coach.configuration.announceRepCounts = true
        coach.configuration.announceCountdownTransitions = true

        coach.announceRepCount(5)
        coach.announceFormFault(
            FormFault(id: "hips", measuredAngleDeg: 135, faultCue: "Brace core"),
            at: 5.0
        )
        coach.announceCountdown(secondsRemaining: 2)
        coach.announceTransition("Next exercise")
        coach.speakImmediate("Immediate alert")
        #expect(sink.spokenTexts == ["Begin Wall Push-Ups"])

        // Explicit stopSpeaking() always reaches the synthesizer even while muted.
        coach.stopSpeaking()
        #expect(sink.stopCount == 3)

        // Re-enabling allows previously muted fault to speak right away (was never recorded while muted).
        coach.configuration.isEnabled = true
        coach.announceFormFault(
            FormFault(id: "hips", measuredAngleDeg: 135, faultCue: "Brace core"),
            at: 5.5
        )
        #expect(sink.spokenTexts == ["Begin Wall Push-Ups", "Brace core"])
    }
}
