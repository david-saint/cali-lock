import CaliLockCore
import Foundation
import Testing
@testable import CaliLockiOSKit

@Suite("iOS HealthKit Mirroring, HybridFusion Gating, 30s Strict Hold, and Profile Sync")
struct GapClosureTests {
    // MARK: - Watch Mirroring Decoder

    @Test("WatchMirrorPayloadDecoder decodes valid WatchTelemetrySample JSON and rejects bad payloads")
    func mirrorPayloadDecoding() throws {
        let sample = WatchTelemetrySample(
            timestamp: 120.5,
            heartRateBPM: 118.0,
            restingHeartRateBPM: 62.0,
            wristAccelRMS: 0.42,
            activeKcal: 12.4,
            isWristArtifactSuspected: false
        )
        let encoded = try JSONEncoder().encode(sample)
        let decoded = try WatchMirrorPayloadDecoder.decode(encoded)
        #expect(decoded == sample)

        #expect(throws: WatchMirrorPayloadError.emptyPayload) {
            try WatchMirrorPayloadDecoder.decode(Data())
        }
        #expect(throws: WatchMirrorPayloadError.invalidJSON) {
            try WatchMirrorPayloadDecoder.decode(Data("not-json".utf8))
        }

        let bogusHR = WatchTelemetrySample(
            timestamp: 10,
            heartRateBPM: 420,
            wristAccelRMS: 0.3,
            activeKcal: 1
        )
        let bogusData = try JSONEncoder().encode(bogusHR)
        #expect(throws: WatchMirrorPayloadError.outOfBoundsHeartRate(420)) {
            try WatchMirrorPayloadDecoder.decode(bogusData)
        }
    }

    // MARK: - HybridFusionEngine Gating in SessionFlowMachine

    private func poseResult(at timestamp: TimeInterval = 0, visible: Bool, quality: Double) -> PoseFrameResult {
        PoseFrameResult(
            timestamp: timestamp,
            trackingMode: .isotonicRep,
            primaryAngleDeg: visible ? 105 : nil,
            phase: visible ? .bottom : .occluded,
            repCount: 0,
            repIncremented: false,
            validHoldSeconds: 0,
            cadenceCyclesPerMinute: 0,
            activeFaults: [],
            frameQualityScore: quality,
            isPoseVisible: visible
        )
    }

    private func activeWatchSample(at timestamp: TimeInterval, bpm: Double = 115, rms: Double = 0.45) -> WatchTelemetrySample {
        WatchTelemetrySample(
            timestamp: timestamp,
            heartRateBPM: bpm,
            restingHeartRateBPM: 62,
            wristAccelRMS: rms,
            activeKcal: 5
        )
    }

    @Test("Dual-sensor Pose + Watch fusion advances station at S >= 0.72 and logs bothActive")
    func dualSensorFusionAdvancesStation() {
        var m = SessionFlowMachine(
            profile: Fixture.profile(),
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar
        )
        let lockAt = Fixture.date(hour: 11)
        _ = m.evaluate(now: lockAt)
        _ = m.send(.startReset, now: lockAt)
        _ = m.send(.begin, now: lockAt)

        guard case let .working(first) = m.state else {
            Issue.record("expected working state")
            return
        }
        let workSeconds = first.station.workSeconds

        // Stream 1 Hz clean Pose + Watch samples across the station duration.
        for sec in 0...workSeconds {
            let t = lockAt.addingTimeInterval(TimeInterval(sec))
            _ = m.send(.poseFrame(poseResult(visible: true, quality: 0.90)), now: t)
            _ = m.send(.watchSample(activeWatchSample(at: t.timeIntervalSinceReferenceDate, bpm: 115, rms: 0.45)), now: t)
            if case .resting = m.state { break }
        }

        guard case let .resting(session) = m.state else {
            Issue.record("expected station to transition to resting after meeting S >= 0.72, got \(m.state)")
            return
        }
        #expect(session.observedSensorModes.contains(.bothActive))
        #expect(!session.fusedScores.isEmpty)
        #expect((session.fusedScores.reduce(0, +) / Double(session.fusedScores.count)) >= 0.72)
    }

    @Test("Stationary elevated-HR spoof with occluded camera holds locked past workSeconds")
    func stationaryHRSpoofHoldsLocked() {
        var m = SessionFlowMachine(
            profile: Fixture.profile(),
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar
        )
        let lockAt = Fixture.date(hour: 11)
        _ = m.evaluate(now: lockAt)
        _ = m.send(.startReset, now: lockAt)
        _ = m.send(.begin, now: lockAt)

        guard case let .working(first) = m.state else {
            Issue.record("expected working state")
            return
        }
        let workSeconds = first.station.workSeconds

        // Camera occluded + high HR but zero wrist acceleration (sitting still with coffee) past workSeconds.
        for sec in 0...(workSeconds + 15) {
            let t = lockAt.addingTimeInterval(TimeInterval(sec))
            _ = m.send(.poseFrame(poseResult(visible: false, quality: 0.0)), now: t)
            _ = m.send(.watchSample(activeWatchSample(at: t.timeIntervalSinceReferenceDate, bpm: 120, rms: 0.01)), now: t)
            _ = m.send(.tick, now: t)
        }

        guard case let .working(stillWorking) = m.state else {
            Issue.record("expected stationary spoof to keep station locked in .working, got \(m.state)")
            return
        }
        #expect(stillWorking.stationIndex == 0)
        #expect(stillWorking.latestFusion?.sensorMode == .watchOnly)
        #expect(stillWorking.latestFusion?.isStationaryHRSpoofSuspected == true)
        #expect(stillWorking.latestFusion?.isUnlockThresholdMet == false)
    }

    @Test("Camera occluded with real Watch HR + wrist movement switches to watchOnly and unlocks station")
    func cameraOccludedWatchOnlyFallbackUnlocks() {
        var m = SessionFlowMachine(
            profile: Fixture.profile(),
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar
        )
        let lockAt = Fixture.date(hour: 11)
        _ = m.evaluate(now: lockAt)
        _ = m.send(.startReset, now: lockAt)
        _ = m.send(.begin, now: lockAt)

        guard case let .working(first) = m.state else {
            Issue.record("expected working state")
            return
        }
        let workSeconds = first.station.workSeconds

        var sawWatchOnlyBanner = false
        for sec in 0...(workSeconds + 2) {
            let t = lockAt.addingTimeInterval(TimeInterval(sec))
            _ = m.send(.poseFrame(poseResult(visible: false, quality: 0.0)), now: t)
            _ = m.send(.watchSample(activeWatchSample(at: t.timeIntervalSinceReferenceDate, bpm: 125, rms: 0.55)), now: t)
            if case let .working(active) = m.state,
               active.latestFusion?.sensorMode == .watchOnly,
               active.latestFusion?.statusBanner == HybridFusionEngine.watchOnlyBanner {
                sawWatchOnlyBanner = true
            }
            if case .resting = m.state { break }
        }

        #expect(sawWatchOnlyBanner)
        guard case let .resting(session) = m.state else {
            Issue.record("expected Watch-only verified effort to unlock station, got \(m.state)")
            return
        }
        #expect(session.observedSensorModes.contains(.watchOnly))
    }

    @Test("Watch dropout mid-set re-normalizes to poseOnly banner and unlocks via camera")
    func watchDropoutFallsBackToPoseOnly() {
        var m = SessionFlowMachine(
            profile: Fixture.profile(),
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar
        )
        let lockAt = Fixture.date(hour: 11)
        _ = m.evaluate(now: lockAt)
        _ = m.send(.startReset, now: lockAt)
        _ = m.send(.begin, now: lockAt)

        guard case let .working(first) = m.state else {
            Issue.record("expected working state")
            return
        }
        let workSeconds = first.station.workSeconds

        var sawPoseOnlyBanner = false
        for sec in 0...(workSeconds + 2) {
            let t = lockAt.addingTimeInterval(TimeInterval(sec))
            _ = m.send(.poseFrame(poseResult(visible: true, quality: 0.92)), now: t)
            // Watch sends only for the first 3 seconds, then drops out.
            if sec <= 3 {
                _ = m.send(.watchSample(activeWatchSample(at: t.timeIntervalSinceReferenceDate, bpm: 115, rms: 0.45)), now: t)
            }
            if case let .working(active) = m.state,
               active.latestFusion?.sensorMode == .poseOnly,
               active.latestFusion?.statusBanner == HybridFusionEngine.poseOnlyBanner {
                sawPoseOnlyBanner = true
            }
            if case .resting = m.state { break }
        }

        #expect(sawPoseOnlyBanner)
        guard case .resting = m.state else {
            Issue.record("expected camera-only fallback to unlock station after Watch dropout, got \(m.state)")
            return
        }
    }

    @Test("Work timer tracks verified sensor time and flags effort hold instead of freezing at 0:00")
    func workTimerTracksVerifiedTimeAndFlagsEffortHold() {
        var m = SessionFlowMachine(
            profile: Fixture.profile(),
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar
        )
        let lockAt = Fixture.date(hour: 11)
        _ = m.evaluate(now: lockAt)
        _ = m.send(.startReset, now: lockAt)
        _ = m.send(.begin, now: lockAt)

        guard case let .working(first) = m.state else {
            Issue.record("expected working state")
            return
        }
        let workSeconds = first.station.workSeconds

        // Stream low-effort valid pose frames (quality 0.55 < 0.72) across the full station duration.
        var lastT = lockAt
        for sec in 0...workSeconds {
            lastT = lockAt.addingTimeInterval(TimeInterval(sec))
            _ = m.send(.poseFrame(poseResult(visible: true, quality: 0.55)), now: lastT)
            _ = m.send(.tick, now: lastT)
        }

        guard case let .working(held) = m.state else {
            Issue.record("expected station to remain in .working while rolling effort < 0.72, got \(m.state)")
            return
        }
        #expect(held.isSensorGated)
        #expect(held.workRemainingSeconds(at: lastT) == 0)
        #expect(held.isHoldingForEffortThreshold)
        #expect(!held.isTimerPausedForSensorVerification)
    }

    @Test("Stationary-HR spoof flags timer paused for sensor verification and keeps remaining time synced")
    func stationarySpoofFlagsTimerPaused() {
        var m = SessionFlowMachine(
            profile: Fixture.profile(),
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar
        )
        let lockAt = Fixture.date(hour: 11)
        _ = m.evaluate(now: lockAt)
        _ = m.send(.startReset, now: lockAt)
        _ = m.send(.begin, now: lockAt)

        guard case let .working(first) = m.state else {
            Issue.record("expected working state")
            return
        }
        let workSeconds = first.station.workSeconds

        // 5 seconds of valid Watch effort, then 10 seconds of stationary elevated-HR spoof.
        var t = lockAt
        for sec in 0...5 {
            t = lockAt.addingTimeInterval(TimeInterval(sec))
            _ = m.send(.poseFrame(poseResult(visible: false, quality: 0.0)), now: t)
            _ = m.send(.watchSample(activeWatchSample(at: t.timeIntervalSinceReferenceDate, bpm: 125, rms: 0.55)), now: t)
            _ = m.send(.tick, now: t)
        }
        for sec in 6...15 {
            t = lockAt.addingTimeInterval(TimeInterval(sec))
            _ = m.send(.watchSample(activeWatchSample(at: t.timeIntervalSinceReferenceDate, bpm: 125, rms: 0.01)), now: t)
            _ = m.send(.poseFrame(poseResult(visible: false, quality: 0.0)), now: t)
            _ = m.send(.tick, now: t)
        }

        guard case let .working(paused) = m.state else {
            Issue.record("expected working state during stationary spoof, got \(m.state)")
            return
        }
        #expect(paused.isTimerPausedForSensorVerification)
        // Remaining time stays anchored at the 5 verified seconds, not the 15 wall-clock seconds.
        #expect(paused.workRemainingSeconds(at: t) == workSeconds - 5)
    }

    @Test("Camera unavailable + Watch dropout falls back to degraded timer so user is never trapped")
    func cameraUnavailableWatchDropoutFallsBackToTimer() {
        var m = SessionFlowMachine(
            profile: Fixture.profile(),
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar
        )
        let lockAt = Fixture.date(hour: 11)
        _ = m.evaluate(now: lockAt)
        _ = m.send(.startReset, now: lockAt)
        _ = m.send(.begin, now: lockAt)
        _ = m.send(.cameraAvailabilityChanged(available: false), now: lockAt)

        guard case let .working(first) = m.state else {
            Issue.record("expected working state")
            return
        }
        let workSeconds = first.station.workSeconds

        // Watch sends for 3 seconds, then drops out completely while camera is unavailable.
        var sawFallbackActive = false
        for sec in 0...(workSeconds + 10) {
            let t = lockAt.addingTimeInterval(TimeInterval(sec))
            if sec <= 3 {
                _ = m.send(.watchSample(activeWatchSample(at: t.timeIntervalSinceReferenceDate, bpm: 125, rms: 0.55)), now: t)
            }
            _ = m.send(.tick, now: t)
            if case let .working(active) = m.state, active.isUsingDegradedTimerFallback {
                sawFallbackActive = true
                #expect(!active.isTimerPausedForSensorVerification)
            }
            if case .resting = m.state { break }
        }

        #expect(sawFallbackActive)
        guard case .resting = m.state else {
            Issue.record("expected degraded hardware fallback to advance station to resting, got \(m.state)")
            return
        }
    }

    // MARK: - Stage 3 Strict Override 30-Second Hold Tracker

    @Test("StrictOverrideHoldTracker enforces non-empty reason and continuous 30s hold")
    func strictOverrideThirtySecondHold() {
        var tracker = StrictOverrideHoldTracker()
        let t0 = Date(timeIntervalSince1970: 1_750_000_000)

        // Cannot start hold without a reason tag.
        #expect(!tracker.canBeginHold)
        let deniedEmpty = tracker.beginHold(at: t0)
        #expect(!deniedEmpty)

        tracker.reason = "   "
        let deniedWhitespace = tracker.beginHold(at: t0)
        #expect(!deniedWhitespace)

        tracker.reason = "  deploy  "
        #expect(tracker.canBeginHold)
        let started = tracker.beginHold(at: t0)
        #expect(started)
        #expect(tracker.isHolding)

        // At 29.9s, still holding — NOT completed.
        let beforeThreshold = tracker.tick(at: t0.addingTimeInterval(29.9))
        #expect(beforeThreshold == nil)
        #expect(tracker.isHolding)
        #expect(tracker.progress > 0.99)

        // Lifting finger cancels and resets to 0.
        tracker.cancelHold()
        #expect(!tracker.isHolding)
        #expect(tracker.elapsedSeconds == 0)
        #expect(tracker.progress == 0)

        // Restarting requires the full 30s again.
        let t1 = t0.addingTimeInterval(40)
        let restarted = tracker.beginHold(at: t1)
        #expect(restarted)
        let halfway = tracker.tick(at: t1.addingTimeInterval(15))
        #expect(halfway == nil)
        let completed = tracker.tick(at: t1.addingTimeInterval(30))
        #expect(completed == "deploy")
        #expect(!tracker.isHolding)
    }

    // MARK: - Remote Profile Merge in SessionFlowMachine

    @Test("SessionFlowMachine merges newer CloudKit schedule without losing local history")
    func machineMergesRemoteProfile() {
        let now = Fixture.date(hour: 10)
        var localProfile = Fixture.profile()
        let localEntry = SessionLogEntry(
            date: now.addingTimeInterval(-3_600),
            kind: .exerciseSnack,
            stageAtSession: .ignition,
            exerciseIds: ["wall_angels_t1"],
            patternsWorked: [.pull],
            durationSeconds: 60,
            completed: true,
            averageFormScore: 0.9,
            averageFusedScore: 0.9
        )
        localProfile.history = [localEntry]

        var m = SessionFlowMachine(
            profile: localProfile,
            catalog: Fixture.catalog,
            deviceName: "iPhone",
            calendar: Fixture.calendar
        )

        var macProfile = Fixture.profile()
        macProfile.activeHours = ActiveHoursSchedule(
            weekdayStartMinute: 8 * 60,
            weekdayEndMinute: 19 * 60,
            enableWeekendLocks: false
        )
        let remoteSnap = SyncedProfileSnapshot(from: macProfile, deviceName: "Mac", updatedAt: now)

        let result = m.mergeRemoteProfile(remoteSnap, localUpdatedAt: now.addingTimeInterval(-600), now: now)
        #expect(result.changed)
        #expect(result.adoptedRemoteSchedule)
        #expect(m.profile.activeHours == macProfile.activeHours)
        #expect(m.profile.history.contains(where: { $0.id == localEntry.id }))
    }
}
