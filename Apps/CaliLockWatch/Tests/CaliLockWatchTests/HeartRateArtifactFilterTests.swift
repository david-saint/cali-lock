import CaliLockCore
import CaliLockWatchKit
import Foundation
import Testing

@Suite("HeartRateArtifactFilter Optical Spike, Bounds & Reminder Tests")
struct HeartRateArtifactFilterTests {

    @Test("Rejects non-finite and out-of-bounds readings (<40 or >210 BPM) while holding last stable BPM")
    func boundsAndNonFiniteRejection() {
        var filter = HeartRateArtifactFilter()
        #expect(filter.currentFilteredBPM == nil)
        #expect(filter.isWristArtifactSuspected == false)

        // Initial out-of-bounds dropout before any valid reading yields nil filtered BPM.
        let initialLow = filter.ingest(rawBPM: 28.0, at: 1.0)
        #expect(initialLow.filteredBPM == nil)
        #expect(initialLow.disposition == .rejectedOutOfBounds(bpm: 28.0))
        #expect(initialLow.isWristArtifactSuspected == true)
        #expect(initialLow.consecutiveArtifactCount == 1)

        // Establish valid baseline at 96 BPM.
        let valid1 = filter.ingest(rawBPM: 96.0, at: 2.0)
        #expect(valid1.disposition == .accepted)
        #expect(valid1.filteredBPM == 96.0)
        #expect(valid1.isWristArtifactSuspected == false)
        #expect(valid1.consecutiveArtifactCount == 0)

        // Extreme optical ceiling (>210 BPM) is rejected without poisoning rolling median.
        let highSpike = filter.ingest(rawBPM: 224.0, at: 3.0)
        #expect(highSpike.disposition == .rejectedOutOfBounds(bpm: 224.0))
        #expect(highSpike.filteredBPM == 96.0)
        #expect(highSpike.isWristArtifactSuspected == true)

        // Non-finite NaN and Infinity are safely rejected.
        let nanSample = filter.ingest(rawBPM: .nan, at: 4.0)
        #expect(nanSample.disposition == .rejectedNonFinite)
        #expect(nanSample.filteredBPM == 96.0)
        #expect(nanSample.isWristArtifactSuspected == true)

        let infSample = filter.ingest(rawBPM: .infinity, at: 5.0)
        #expect(infSample.disposition == .rejectedNonFinite)
        #expect(infSample.filteredBPM == 96.0)

        // Exact physiological bounds (40 and 210) are valid when reachable within maxDeltaJump.
        var boundaryFilter = HeartRateArtifactFilter()
        #expect(boundaryFilter.ingest(rawBPM: 40.0, at: 1.0).disposition == .accepted)

        var upperFilter = HeartRateArtifactFilter()
        #expect(upperFilter.ingest(rawBPM: 210.0, at: 1.0).disposition == .accepted)
    }

    @Test("Enforces maxDeltaJump = 35 BPM against wrist-flexion spikes and sudden dropouts")
    func maxDeltaJumpGuardRejectsSpikesAndDropouts() {
        var filter = HeartRateArtifactFilter()
        #expect(filter.configuration.maxDeltaJumpBPM == 35.0)

        #expect(filter.ingest(rawBPM: 100.0, at: 1.0).disposition == .accepted)

        // +35.0 BPM exact boundary is allowed.
        let atBoundary = filter.ingest(rawBPM: 135.0, at: 2.0)
        #expect(atBoundary.disposition == .accepted)
        #expect(atBoundary.isWristArtifactSuspected == false)

        // +35.5 BPM sudden push-up wrist-flexion spike is rejected.
        let spikeUp = filter.ingest(rawBPM: 170.5, at: 3.0)
        #expect(spikeUp.disposition == .rejectedSpikeJump(deltaBPM: 35.5))
        #expect(spikeUp.isWristArtifactSuspected == true)
        #expect(spikeUp.filteredBPM == atBoundary.filteredBPM)

        // -50 BPM sudden wrist-occlusion dropout (135 -> 85) is also rejected.
        let dropDown = filter.ingest(rawBPM: 85.0, at: 4.0)
        #expect(dropDown.disposition == .rejectedSpikeJump(deltaBPM: 50.0))
        #expect(dropDown.isWristArtifactSuspected == true)
        #expect(dropDown.consecutiveArtifactCount == 2)

        // Returning to realistic reading clears artifact state immediately.
        let recovered = filter.ingest(rawBPM: 138.0, at: 5.0)
        #expect(recovered.disposition == .accepted)
        #expect(recovered.isWristArtifactSuspected == false)
        #expect(recovered.consecutiveArtifactCount == 0)
    }

    @Test("Rolling median window suppresses sub-threshold jitter while tracking gradual HR climb")
    func rollingMedianSmoothingAndClimbTracking() {
        var filter = HeartRateArtifactFilter(
            configuration: .init(medianWindowSize: 5)
        )

        // Feed steady 100-104 BPM with one sub-threshold +28 BPM optical jitter spike (130 BPM).
        let readings: [Double] = [100, 102, 130, 101, 103]
        var lastOutput: HeartRateFilterOutput?
        for (idx, bpm) in readings.enumerated() {
            lastOutput = filter.ingest(rawBPM: bpm, at: Double(idx + 1))
        }

        // Sorted window: [100, 101, 102, 103, 130] -> exact median is 102.0 (jitter suppressed!).
        #expect(lastOutput?.disposition == .accepted)
        #expect(lastOutput?.filteredBPM == 102.0)
        #expect(filter.bufferedSampleCount == 5)

        // Gradual legitimate workout ramp (+15 BPM/tick <= 35 BPM) tracks smoothly upward.
        let climb: [Double] = [115, 128, 140, 146, 150]
        for (offset, bpm) in climb.enumerated() {
            lastOutput = filter.ingest(rawBPM: bpm, at: Double(10 + offset))
            #expect(lastOutput?.disposition == .accepted)
        }
        // Trailing 5 samples are [115, 128, 140, 146, 150] -> median 140.0.
        #expect(lastOutput?.filteredBPM == 140.0)
    }

    @Test("Re-anchors cleanly after stale gap exceeding staleResetIntervalSeconds")
    func staleGapRecoveryPreventsLatching() {
        var filter = HeartRateArtifactFilter(
            configuration: .init(staleResetIntervalSeconds: 30.0)
        )

        #expect(filter.ingest(rawBPM: 82.0, at: 10.0).disposition == .accepted)

        // 35 seconds later after sensor gap, HR legitimately climbed to 136 BPM (+54 > 35).
        let afterGap = filter.ingest(rawBPM: 136.0, at: 45.0)
        #expect(afterGap.disposition == .accepted)
        #expect(afterGap.filteredBPM == 136.0)
        #expect(afterGap.isWristArtifactSuspected == false)
        #expect(filter.bufferedSampleCount == 1)
    }

    @Test("Proactively reminds user to slide watch 1 inch above wrist bone on high-risk catalog exercises")
    func highRiskExerciseWristPlacementReminderAndReactiveTrigger() throws {
        let catalog = try CalisthenicsCatalog.loadBundled()
        let highRiskPushup = try #require(
            catalog.exercise(withID: "pushup_incline_t2")
                ?? catalog.exercises.first(where: { $0.watchSpec.wristFlexionArtifactRisk == .high })
        )
        let squat = try #require(
            catalog.exercise(withID: "squat_bodyweight_t2")
                ?? catalog.exercises.first(where: { $0.watchSpec.wristFlexionArtifactRisk == .low })
        )

        #expect(highRiskPushup.watchSpec.wristFlexionArtifactRisk == .high)
        #expect(squat.watchSpec.wristFlexionArtifactRisk == .low)

        var filter = HeartRateArtifactFilter(
            configuration: .init(sustainedArtifactReminderThreshold: 3)
        )

        // Low-risk squat should NOT trigger proactive reminder.
        #expect(filter.setActiveExercise(squat) == nil)
        #expect(filter.activeReminder == nil)

        // High-risk push-up MUST proactively trigger wrist-placement reminder once.
        let proactive = filter.setActiveExercise(highRiskPushup)
        #expect(proactive != nil)
        #expect(proactive?.reason == .highRiskExercise)
        #expect(proactive?.exerciseID == highRiskPushup.id)
        #expect(proactive?.message.localizedStandardContains("1 inch") == true)
        #expect(filter.activeReminder == proactive)

        // Dismissing and re-selecting the same exercise within the same session should not spam.
        filter.dismissReminder()
        #expect(filter.activeReminder == nil)
        #expect(filter.setActiveExercise(highRiskPushup) == nil)

        // Switching to a low-risk exercise then hitting 3 consecutive spikes triggers reactive reminder.
        _ = filter.setActiveExercise(squat)
        _ = filter.ingest(rawBPM: 100.0, at: 1.0)
        #expect(filter.ingest(rawBPM: 180.0, at: 2.0).triggeredReminder == nil)
        #expect(filter.ingest(rawBPM: 185.0, at: 3.0).triggeredReminder == nil)

        let thirdArtifact = filter.ingest(rawBPM: 190.0, at: 4.0)
        #expect(thirdArtifact.triggeredReminder?.reason == .sustainedWristArtifact)
        #expect(thirdArtifact.triggeredReminder?.message.localizedStandardContains("1 inch") == true)
        #expect(filter.activeReminder == thirdArtifact.triggeredReminder)
    }
}
