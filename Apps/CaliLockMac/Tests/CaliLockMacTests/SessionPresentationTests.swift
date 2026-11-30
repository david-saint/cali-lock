import CaliLockCore
import CaliLockMacKit
import Foundation
import Testing

/// Coordinator presentation state consumed by the lock screen and the menu bar.
@Suite("Session presentation state")
@MainActor
struct SessionPresentationTests {
    static func frame(
        at ts: TimeInterval,
        repCount: Int,
        faults: [FormFault] = [],
        quality: Double = 0.94,
        visible: Bool = true
    ) -> VisionOverlayFrame {
        let joints: [BodyJointKey: JointPoint] = [
            .leftShoulder: JointPoint(x: 0.45, y: 0.72),
            .leftElbow: JointPoint(x: 0.50, y: 0.52),
            .leftWrist: JointPoint(x: 0.54, y: 0.35)
        ]
        let result = PoseFrameResult(
            timestamp: ts,
            trackingMode: .isotonicRep,
            primaryAngleDeg: 110,
            phase: .descending,
            repCount: repCount,
            repIncremented: false,
            validHoldSeconds: ts,
            cadenceCyclesPerMinute: 48,
            activeFaults: faults,
            frameQualityScore: quality,
            isPoseVisible: visible,
            averageConfidence: 0.92
        )
        return VisionOverlayFrame(
            poseFrame: PoseFrame(timestamp: ts, joints: joints),
            poseResult: result,
            primaryTripletPoints: Array(joints.values),
            primaryAngleDeg: 110,
            activeFaults: faults,
            currentFPS: 12.0,
            thermalMode: .nominal12FPS,
            activeCameraName: "Mock FaceTime HD Camera"
        )
    }

    static func watch(_ ts: TimeInterval) -> WatchTelemetrySample {
        WatchTelemetrySample(timestamp: ts, heartRateBPM: 112, restingHeartRateBPM: 62, wristAccelRMS: 0.35, activeKcal: ts * 0.1)
    }

    /// Streams 1 Hz Vision + Watch telemetry (rep count = second / 5) until the current work phase ends.
    /// Returns the last rep count fed while the work phase was running.
    @discardableResult
    static func streamWork(_ f: CoordinatorFixture, from start: TimeInterval, seconds: Int) -> Int {
        let stationIndex = f.coordinator.currentStationIndex
        var lastRepFed = 0
        for second in 0...seconds {
            guard f.coordinator.isLocked, !f.coordinator.isCelebrating,
                  f.coordinator.stationPhase == .work,
                  f.coordinator.currentStationIndex == stationIndex else { break }
            let ts = start + TimeInterval(second)
            f.clock.monotonic = ts
            lastRepFed = second / 5
            f.coordinator.ingestVisionFrame(frame(at: ts, repCount: lastRepFed))
            guard f.coordinator.isLocked, f.coordinator.stationPhase == .work,
                  f.coordinator.currentStationIndex == stationIndex else { break }
            f.coordinator.ingestWatchSample(watch(ts))
        }
        return lastRepFed
    }

    // MARK: - Celebration summary

    @Test func celebrationSummaryUsesOnlyRealData() async throws {
        // Watch-only snack: no pose samples, no reps.
        let f = try CoordinatorFixture.make(celebrationDuration: .seconds(3600))
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied
        f.coordinator.startSession(kind: .exerciseSnack)
        let plan = try #require(f.coordinator.activePlan)
        SchedulingPauseCelebrationTests.finishSnack(f)
        let c = try #require(f.coordinator.celebration)
        let entry = try #require(f.coordinator.profile.history.last)
        #expect(c.startedAt == f.clock.now)
        #expect(c.endsAt == c.startedAt.addingTimeInterval(3600))
        #expect(c.kind == .exerciseSnack)
        #expect(c.stationsCompleted == 1)
        #expect(c.totalStations == plan.stations.count)
        #expect(c.moveCount == plan.moves.count)
        #expect(c.roundCount == plan.roundCount)
        #expect(c.movedSeconds == plan.stations[0].workSeconds) // verified work, not the plan length with rests
        #expect(entry.durationSeconds >= plan.totalDurationSeconds)
        #expect(c.verifiedRepCount == 0)
        #expect(c.averageFormScore == nil)
        #expect(c.heartRateBPM == 112)
        #expect(c.token == f.coordinator.lastCompletionToken)

        // Camera + Watch snack: verified reps and the camera form mean.
        let g = try CoordinatorFixture.make()
        defer { g.cleanup() }
        g.coordinator.startSession(kind: .exerciseSnack)
        let station = try #require(g.coordinator.activePlan?.stations.first)
        let lastRep = Self.streamWork(g, from: 0, seconds: station.workSeconds + 2)
        #expect(g.coordinator.isLocked == false)
        let last = try #require(g.coordinator.lastCelebration)
        let set = try #require(g.coordinator.lastCompletedSet)
        let mode = try #require(g.coordinator.catalog.exercise(withID: station.exerciseId)).visionSpec.trackingMode
        #expect(set.trackingMode == mode)
        #expect(set.repCount == lastRep)
        try #require(mode == .rhythmicCadence)
        #expect(last.verifiedRepCount == 0)
        #expect(lastRep > 0)
        let form = try #require(last.averageFormScore)
        #expect(abs(form - 0.94) < 1e-9)
        #expect(last.endsAt == last.startedAt)
        #expect(last.stationsCompleted == 1)
    }

    @Test func celebrationSumsRepsOverRepTrackedStationsOnly() async throws {
        let f = try CoordinatorFixture.make(celebrationDuration: .seconds(3600))
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        let stations = try #require(f.coordinator.activePlan?.stations)
        var expected = 0
        var modes: [TrackingMode] = []
        for i in stations.indices {
            SnapshotScenario.advance(f, toStation: i)
            SnapshotScenario.completeCurrentWork(f)
            let set = try #require(f.coordinator.lastCompletedSet)
            modes.append(set.trackingMode)
            if set.trackingMode == .isotonicRep { expected += set.repCount }
        }
        try #require(modes.contains(.isotonicRep) && modes.contains(where: { $0 != .isotonicRep }))
        #expect(expected > 0)
        #expect(try #require(f.coordinator.celebration).verifiedRepCount == expected)
    }

    @Test func victoryMovedCountsWorkNotRests() async throws {
        // Stage 1 anchor: five 30/30 stations. Work is 2:30; the plan length with rests is 5:00.
        let f = try CoordinatorFixture.make(celebrationDuration: .seconds(3600))
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied
        f.coordinator.startSession(kind: .anchor)
        let plan = try #require(f.coordinator.activePlan)
        try #require(plan.stations.count == 5 && plan.stations.allSatisfy { $0.workSeconds == 30 && $0.restSeconds == 30 })
        SchedulingPauseCelebrationTests.finishSession(f)
        let c = try #require(f.coordinator.celebration)
        #expect(c.movedSeconds == 150)
        let moved = try #require(VictoryCopy.stats(c).first { $0.id == "moved" })
        #expect("\(moved.formatted(moved.value)) \(moved.label)" == "2:30 moved")
    }

    // MARK: - Fault latch

    @Test func formFaultLatchHoldsAndSwaps() {
        let knee = FormFault(id: "knee_valgus", measuredAngleDeg: 140, faultCue: "Push knees out")
        let kneeLater = FormFault(id: "knee_valgus", measuredAngleDeg: 152, faultCue: "Push knees out")
        let chest = FormFault(id: "chest_drop", measuredAngleDeg: 30, faultCue: "Chest tall")
        #expect(FormFaultLatch.releaseDelay == 0.6)

        var latch = FormFaultLatch()
        #expect(latch.presented == nil)
        #expect(latch.ingest(nil, at: 0) == nil)
        #expect(latch.ingest(knee, at: 0) == knee)           // presents immediately
        #expect(latch.ingest(nil, at: 0.3) == knee)          // held after the raw fault clears
        #expect(latch.ingest(nil, at: 0.61) == nil)          // released after 0.6 s
        #expect(latch.presented == nil)

        var swap = FormFaultLatch()
        #expect(swap.ingest(knee, at: 0) == knee)
        #expect(swap.ingest(chest, at: 0.1) == chest)        // a different id swaps immediately
        #expect(swap.ingest(kneeLater, at: 0.2) == kneeLater)

        var same = FormFaultLatch()
        #expect(same.ingest(knee, at: 0) == knee)
        let held = same.ingest(kneeLater, at: 0.5)            // same id keeps the first value
        #expect(held == knee)
        #expect(held?.measuredAngleDeg == 140)
        #expect(same.ingest(nil, at: 1.0) == knee)           // last seen at 0.5 → held until 1.1
        #expect(same.ingest(nil, at: 1.2) == nil)

        var reset = FormFaultLatch()
        reset.ingest(knee, at: 0)
        reset.reset()
        #expect(reset.presented == nil)
        #expect(reset == FormFaultLatch())
    }

    // MARK: - Live readouts

    @Test func presentationStateResetsOnStationAdvance() async throws {
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        f.coordinator.startSession(kind: .anchor)
        let plan = try #require(f.coordinator.activePlan)
        #expect(plan.stations.count > 1)
        let first = plan.stations[0]
        #expect(f.coordinator.currentRepCount == 0)
        #expect(f.coordinator.currentFormScore == nil)
        #expect(f.coordinator.presentedFormFault == nil)
        #expect(f.coordinator.lastCompletedSet == nil)

        // Live readouts during work.
        let fault = FormFault(id: "posture", measuredAngleDeg: 140, faultCue: "Keep chest tall")
        f.clock.monotonic = 1
        f.coordinator.ingestVisionFrame(Self.frame(at: 1, repCount: 3, faults: [fault]))
        #expect(f.coordinator.currentRepCount == 3)
        #expect(f.coordinator.presentedFormFault == fault)
        #expect(abs((f.coordinator.currentFormScore ?? 0) - 0.94) < 1e-9)
        f.clock.monotonic = 1.3
        f.coordinator.ingestVisionFrame(Self.frame(at: 1.3, repCount: 3, quality: 0.84))
        #expect(f.coordinator.presentedFormFault == fault)    // held through the 0.6 s release
        #expect(abs((f.coordinator.currentFormScore ?? 0) - 0.89) < 1e-9)
        f.clock.monotonic = 2
        f.coordinator.advanceWorkoutTick()                     // locked tick lets it fade out
        #expect(f.coordinator.presentedFormFault == nil)

        // Finish the first station's work: the rest screen gets the set summary.
        let lastRep = Self.streamWork(f, from: 2, seconds: first.workSeconds + 4)
        #expect(f.coordinator.currentStationIndex == 0)
        #expect(f.coordinator.stationPhase == .rest)
        let set = try #require(f.coordinator.lastCompletedSet)
        #expect(set.stationIndex == 0)
        #expect(set.exerciseId == first.exerciseId)
        #expect(set.repCount == lastRep)
        #expect(set.cadenceCPM == 48)
        #expect(set.averageFormScore != nil)
        #expect(f.coordinator.presentedFormFault == nil)

        // Rest ends → next station: per-station readouts reset, the summary clears.
        var ticks = 0
        while f.coordinator.currentStationIndex == 0, ticks < first.restSeconds + 2 {
            ticks += 1
            f.coordinator.advanceWorkoutTick()
        }
        #expect(f.coordinator.currentStationIndex == 1)
        #expect(f.coordinator.stationPhase == .work)
        #expect(f.coordinator.currentRepCount == 0)
        #expect(f.coordinator.currentFormScore == nil)
        #expect(f.coordinator.presentedFormFault == nil)
        #expect(f.coordinator.lastCompletedSet == nil)
    }

    // MARK: - Time

    @Test func currentTimeTicksAndDisplayCalendarIsInjected() async throws {
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        let start = f.clock.now
        #expect(f.coordinator.currentTime == start)
        #expect(f.coordinator.displayCalendar == f.calendar)
        #expect(f.coordinator.displayCalendar.timeZone == TimeZone(secondsFromGMT: 0))
        #expect(f.coordinator.displayCalendar.locale?.identifier == "en_US")

        // Reading time does not move it; only ticks and session/pause actions do.
        f.clock.now = start.addingTimeInterval(5)
        #expect(f.coordinator.currentTime == start)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.currentTime == start.addingTimeInterval(5))

        f.clock.now = start.addingTimeInterval(9)
        #expect(f.coordinator.pauseScheduling())
        #expect(f.coordinator.currentTime == start.addingTimeInterval(9))
        f.clock.now = start.addingTimeInterval(12)
        f.coordinator.resumeScheduling()
        #expect(f.coordinator.currentTime == start.addingTimeInterval(12))
        f.clock.now = start.addingTimeInterval(15)
        f.coordinator.startSession(kind: .anchor)
        #expect(f.coordinator.currentTime == start.addingTimeInterval(15))

        // Ticks keep the clock current while locked.
        f.clock.now = start.addingTimeInterval(16)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.isLocked)
        #expect(f.coordinator.currentTime == start.addingTimeInterval(16))
    }

    @Test func programDayNumber() async throws {
        #expect(AppSessionCoordinator.programDayNumber(startedAt: at(9, 0, day: 5), now: at(20, 0, day: 5), calendar: utc) == 1)
        #expect(AppSessionCoordinator.programDayNumber(startedAt: at(23, 59, day: 4), now: at(0, 1, day: 5), calendar: utc) == 2)
        #expect(AppSessionCoordinator.programDayNumber(startedAt: at(9, 0, day: 1), now: at(8, 0, day: 5), calendar: utc) == 5)
        #expect(AppSessionCoordinator.programDayNumber(startedAt: at(9, 0, day: 9), now: at(8, 0, day: 5), calendar: utc) == 1)

        // Day boundaries follow the calendar's zone: 23:30 UTC on the 4th is already the 5th in Tokyo.
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        #expect(AppSessionCoordinator.programDayNumber(startedAt: at(12, 0, day: 4), now: at(23, 30, day: 4), calendar: utc) == 1)
        #expect(AppSessionCoordinator.programDayNumber(startedAt: at(12, 0, day: 4), now: at(23, 30, day: 4), calendar: tokyo) == 2)

        // Fixture profile started three days before "now".
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        #expect(f.coordinator.programDayNumber == 4)
        f.clock.now = f.clock.now.addingTimeInterval(86_400)
        #expect(f.coordinator.programDayNumber == 5)
    }

    @Test func countdownStartedAtTracksNewTrigger() async throws {
        let f = try CoordinatorFixture.make()
        defer { f.cleanup() }
        let start = f.clock.now // 10:30, trigger 11:00
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == start.addingTimeInterval(30 * 60))
        #expect(f.coordinator.countdownStartedAt == start)

        // Same trigger on later ticks: the countdown keeps its start.
        f.clock.now = start.addingTimeInterval(10 * 60)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.countdownStartedAt == start)

        // A completed session moves the trigger: the countdown restarts at that moment.
        let completedAt = start.addingTimeInterval(15 * 60)
        f.clock.now = completedAt
        f.vision.startErrorToThrow = .cameraPermissionDenied
        f.coordinator.startSession(kind: .exerciseSnack)
        SchedulingPauseCelebrationTests.finishSnack(f)
        #expect(f.coordinator.isLocked == false)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == completedAt.addingTimeInterval(120 * 60))
        #expect(f.coordinator.countdownStartedAt == completedAt)

        f.clock.now = completedAt.addingTimeInterval(60)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.countdownStartedAt == completedAt)
    }
}
