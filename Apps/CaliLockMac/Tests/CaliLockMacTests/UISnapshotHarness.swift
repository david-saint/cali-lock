import AppKit
import CaliLockCore
import CaliLockMacKit
import Foundation
import SwiftUI
import Testing
import Vision

// MARK: - UI Snapshot Harness
//
// Offscreen PNG renders of CaliLock's real SwiftUI surfaces so designers can see the current UI
// without launching the app. Every service is a deterministic mock from TestDoubles.swift, so no
// kiosk lock, PresentationOptions change, Dock hiding, camera capture, Bonjour, LaunchAgent, or
// speech ever happens. Views are hosted in NSHostingView inside a borderless NSWindow that is never
// ordered on screen, then captured with bitmapImageRepForCachingDisplay + cacheDisplay at 2x.
//
// The PNG suites are SKIPPED unless CALILOCK_SNAPSHOT_DIR is set:
//
//   cd Apps/CaliLockMac
//   CALILOCK_SNAPSHOT_DIR=/path/to/out swift test --filter 'UISnapshotHarness|MenuBarSnapshotCases'
//
// Output: one PNG per surface/state plus manifest.json describing each file. Every render is read back
// with Vision text recognition and fails if any text was truncated to an ellipsis.
// Every fixture runs on a fixed clock (lock: Mon 2026-01-05 10:30 UTC; menu bar and Preferences:
// Fri 2026-01-09 UTC) with en_US and the frozen motion policy, except lock_rest_reduced (.reduced).

enum SnapshotOutput {
    static let environmentKey = "CALILOCK_SNAPSHOT_DIR"

    static var directory: URL? {
        guard let raw = ProcessInfo.processInfo.environment[environmentKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !raw.isEmpty
        else {
            return nil
        }
        return URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
    }

    static var isEnabled: Bool { directory != nil }
}

@Suite(
    "UI Snapshot Harness (offscreen PNG renders)",
    .enabled(if: SnapshotOutput.isEnabled, "Set CALILOCK_SNAPSHOT_DIR to render UI snapshots"),
    .serialized
)
@MainActor
struct UISnapshotHarness {
    // MARK: Lock Overlay (primary display)

    @Test("Lock overlay: isotonic work phase mid-set with reps, live joint angle and Watch HR")
    func lockWork() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        let exercise = try #require(f.coordinator.currentExercise)
        #expect(exercise.visionSpec.trackingMode == .isotonicRep)

        SnapshotScenario.streamWork(f, seconds: 13)
        #expect(f.coordinator.stationPhase == .work)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_work",
            surface: "LockOverlayView",
            state: "Work phase, station \(f.coordinator.currentStationIndex + 1)/\(f.coordinator.totalStationsCount) "
                + "\(exercise.name) (isotonic), \(f.coordinator.latestVisionFrame?.poseResult.repCount ?? 0) reps, "
                + "\(SnapshotScenario.angleLabel(f)) live angle, \(SnapshotScenario.hrLabel(f)) Watch HR, "
                + "\(f.coordinator.phaseRemainingSeconds)s work left",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: SnapshotScenario.planNotes(f),
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay: rest phase showing the next station")
    func lockRest() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)

        SnapshotScenario.completeCurrentWork(f)
        try #require(f.coordinator.stationPhase == .rest)
        SnapshotScenario.tickRest(f, seconds: 9)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_rest",
            surface: "LockOverlayView",
            state: "Rest phase after station \(f.coordinator.currentStationIndex + 1) "
                + "(\(f.coordinator.currentStation?.exerciseName ?? "?")), \(f.coordinator.phaseRemainingSeconds)s rest left, "
                + "next: \(f.coordinator.nextStation?.exerciseName ?? "none")",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: SnapshotScenario.planNotes(f),
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay: isometric hold exercise")
    func lockHold() async throws {
        let f = try SnapshotScenario.splitBMomentumFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)

        let stations = try #require(f.coordinator.activePlan?.stations)
        let holdIndex = try #require(
            stations.firstIndex { station in
                f.coordinator.catalog.exercise(withID: station.exerciseId)?.visionSpec.trackingMode == .isometricHold
            },
            "Expected the Stage 2 Split B anchor to contain an isometric hold station"
        )
        SnapshotScenario.advance(f, toStation: holdIndex)
        try #require(f.coordinator.currentStationIndex == holdIndex)
        try #require(f.coordinator.stationPhase == .work)
        SnapshotScenario.streamWork(f, seconds: 17)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_hold",
            surface: "LockOverlayView",
            state: "Isometric hold, station \(holdIndex + 1)/\(stations.count) "
                + "\(f.coordinator.currentExercise?.name ?? "?"), "
                + "\(Int(f.coordinator.latestVisionFrame?.poseResult.validHoldSeconds ?? 0))s held, "
                + "\(SnapshotScenario.angleLabel(f)) live angle, \(f.coordinator.phaseRemainingSeconds)s left",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: SnapshotScenario.planNotes(f),
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay: active form fault")
    func lockFault() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        let exercise = try #require(f.coordinator.currentExercise)
        let fault = SnapshotScenario.representativeFault(for: exercise)

        SnapshotScenario.streamWork(f, seconds: 9, faultOnLastFrame: fault)
        try #require(f.coordinator.latestVisionFrame?.activeFaults.isEmpty == false)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_fault",
            surface: "LockOverlayView",
            state: "Active form fault on \(exercise.name): \"\(fault.faultCue)\" (fault id \(fault.id), "
                + "\(Int(fault.measuredAngleDeg))° measured)",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: "Fault comes from the exercise's first catalog formChecks rule when present; the primary "
                + "(elbow/knee/hip) angle stays at its live value and turns coral because a fault is active.",
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay: celebration (celebrating, kiosk still locked)")
    func lockVictory() async throws {
        let f = try SnapshotScenario.ignitionFixture(celebrationDuration: .seconds(3600))
        defer { f.cleanup() }
        let celebration = try await SnapshotScenario.reachCelebration(f)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_victory",
            surface: "LockOverlayView",
            state: "Celebration at startedAt + 1.6 s: isCelebrating, isLocked, "
                + "\(VictoryCopy.headline(celebration)) (\(celebration.stationsCompleted)/\(celebration.totalStations) stations, "
                + "\(celebration.verifiedRepCount) reps, \(celebration.movedSeconds) s moved)",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: "Rendered from the kiosk content builder with celebrationDuration 3600 s, frozen at "
                + "celebration.startedAt + 1.6 s (confetti mid-burst, stats at their final values).",
            motion: .frozen(referenceDate: celebration.startedAt.addingTimeInterval(1.6))
        )
    }

    @Test("Lock overlay: celebration as it starts")
    func lockVictoryStart() async throws {
        let f = try SnapshotScenario.ignitionFixture(celebrationDuration: .seconds(3600))
        defer { f.cleanup() }
        let celebration = try await SnapshotScenario.reachCelebration(f)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_victory_start",
            surface: "LockOverlayView",
            state: "Celebration at startedAt + 0.35 s (before the confetti burst at + 0.6 s)",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: "Same fixture as lock_victory, frozen at celebration.startedAt + 0.35 s.",
            motion: .frozen(referenceDate: celebration.startedAt.addingTimeInterval(0.35))
        )
    }

    @Test("Lock overlay: victory frame holds through the unlock fade")
    func lockVictoryFade() async throws {
        let f = try SnapshotScenario.ignitionFixture(celebrationDuration: .seconds(3600))
        defer { f.cleanup() }
        _ = try await SnapshotScenario.reachCelebration(f)

        f.coordinator.skipCelebration()
        try #require(f.coordinator.isLocked == false)
        let last = try #require(f.coordinator.lastCelebration)
        try #require(f.kiosk.lastUnlockAnimated == true)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_victory_fade",
            surface: "LockOverlayView",
            state: "After skipCelebration(): isLocked == false, activePlan == nil, lastCelebration kept; the frame the "
                + "kiosk window shows while it fades out (must match lock_victory)",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: "unlock(animated: true) keeps the window on screen for 0.35 s; VictoryPresentation keeps the "
                + "victory frame up from lastCelebration. Frozen at lastCelebration.startedAt + 1.6 s.",
            motion: .frozen(referenceDate: last.startedAt.addingTimeInterval(1.6))
        )
    }

    @Test("Lock overlay: round two (repeated move lit, finished move checked)")
    func lockRound2() async throws {
        // Ignition runs one round of different moves, so round two is shown on Momentum (5 moves x 2).
        let f = try SnapshotScenario.splitBMomentumFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        let plan = try #require(f.coordinator.activePlan)
        let station = try #require(plan.stations.firstIndex { $0.roundIndex == 2 }) + 1
        SnapshotScenario.advance(f, toStation: station)
        try #require(f.coordinator.currentStationIndex == station)
        try #require(f.coordinator.stationPhase == .work)
        SnapshotScenario.streamWork(f, seconds: 10)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_round2",
            surface: "LockOverlayView",
            state: "Round 2: station \(f.coordinator.currentStationIndex + 1)/\(f.coordinator.totalStationsCount) "
                + "\(f.coordinator.currentStation?.exerciseName ?? "?"), \(f.coordinator.currentRepCount) reps",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: SnapshotScenario.planNotes(f),
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay: six moves, round two, move four (long names, debt in the lead line)")
    func lockSixMoves() async throws {
        let f = try SnapshotScenario.sixMoveMomentumFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        let plan = try #require(f.coordinator.activePlan)
        let moveIds = plan.stations.reduce(into: [String]()) { ids, station in
            if !ids.contains(station.exerciseId) { ids.append(station.exerciseId) }
        }
        try #require(moveIds.count == 6, "expected 6 distinct moves, got \(moveIds.count): \(SnapshotScenario.planNotes(f))")
        try #require(plan.stations.count == 12, "expected 6 moves x 2 rounds: \(SnapshotScenario.planNotes(f))")
        let longNames = Set(plan.stations.map(\.exerciseName)).filter { $0.count >= 20 }
        try #require(longNames.count >= 2, "expected two long move names: \(SnapshotScenario.planNotes(f))")
        try #require(plan.debtMinutesIncluded == 2)

        // Round 2, move 4: station index moves + 3.
        let target = moveIds.count + 3
        SnapshotScenario.advance(f, toStation: target)
        try #require(f.coordinator.currentStationIndex == target)
        try #require(f.coordinator.stationPhase == .work)
        let rail = StationRailModel(stations: plan.stations, currentIndex: target)
        try #require(rail.currentMoveIndex == 3 && rail.currentRound == 2 && rail.totalRounds == 2)
        SnapshotScenario.streamWork(f, seconds: 10)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_six_moves",
            surface: "LockOverlayView",
            state: "Stage 2 Momentum with 2 min exercise debt: \(rail.summary), \(rail.roundTitle), "
                + "station \(target + 1)/\(plan.stations.count) \(f.coordinator.currentStation?.exerciseName ?? "?") "
                + "(move \((rail.currentMoveIndex ?? 0) + 1)), \(f.coordinator.currentRepCount) reps",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: "Long names: \(longNames.sorted().joined(separator: ", ")). "
                + "Lead line: \u{201C}\(plan.framingMessage)\u{201D} " + SnapshotScenario.planNotes(f),
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay: work phase with sensor diagnostics on")
    func lockWorkDiagnostics() async throws {
        let f = try SnapshotScenario.ignitionFixture(
            preferences: CaliLockAppPreferences(showSensorDiagnostics: true)
        )
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        SnapshotScenario.streamWork(f, seconds: 13)
        #expect(f.coordinator.preferences.showSensorDiagnostics)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_work_diagnostics",
            surface: "LockOverlayView",
            state: "lock_work with Preferences → Show sensor diagnostics on (blend bar, fps, watch status)",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: SnapshotScenario.planNotes(f),
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay: rest phase under Reduce Motion")
    func lockRestReduced() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        SnapshotScenario.completeCurrentWork(f)
        try #require(f.coordinator.stationPhase == .rest)
        SnapshotScenario.tickRest(f, seconds: 9)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_rest_reduced",
            surface: "LockOverlayView",
            state: "lock_rest with StudioMotionPolicy.reduced (crossfades only; the breathing ring breathes by opacity)",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: "Reduced motion animates crossfades, so the breathing ring's opacity depends on when the capture lands.",
            motion: .reduced
        )
    }

    @Test("Lock overlay: final five seconds of a work phase")
    func lockFinal5() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        SnapshotScenario.streamWork(f, until: { $0.coordinator.phaseRemainingSeconds == 4 })
        try #require(f.coordinator.phaseRemainingSeconds == 4)
        try #require(f.coordinator.stationPhase == .work)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_final5",
            surface: "LockOverlayView",
            state: "Work phase with 4 s left (final-five numeric roll and 2 Hz bar pulse; frozen at the settled pose)",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: SnapshotScenario.planNotes(f),
            motion: SnapshotScenario.frozen(f)
        )
    }

    // Extra lock states that are cheap to reach and useful for the redesign.

    @Test("Lock overlay (extra): rhythmic cadence exercise snack")
    func lockCadence() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .exerciseSnack)
        let exercise = try #require(f.coordinator.currentExercise)
        SnapshotScenario.streamWork(f, seconds: 21)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_cadence",
            surface: "LockOverlayView",
            state: "Exercise snack, single station \(exercise.name) (\(exercise.visionSpec.trackingMode.rawValue)), "
                + "\(Int(f.coordinator.latestVisionFrame?.poseResult.cadenceCyclesPerMinute ?? 0)) CPM",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: "Single-station plan: the timeline callout reads \"Then unlock \u{2192}\" and no rest is drawn.",
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay (extra): camera unavailable, Apple Watch-only verification")
    func lockCameraOff() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        try #require(f.coordinator.cameraErrorMessage != nil)
        SnapshotScenario.streamWork(f, seconds: 11, includeVision: false)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_camera_off",
            surface: "LockOverlayView",
            state: "Camera permission denied, Watch-only fusion (\(f.coordinator.latestFusionSnapshot?.sensorMode.rawValue ?? "?")), "
                + "banner: \(f.coordinator.latestFusionSnapshot?.statusBanner ?? f.coordinator.cameraErrorMessage ?? "none")",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay (extra): camera unavailable and no Apple Watch, so the set runs on its timer")
    func lockCameraOffNoWatch() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        f.vision.startErrorToThrow = .cameraPermissionDenied
        try await SnapshotScenario.startLockedSession(f, kind: .anchor, connectWatch: false)
        for _ in 0..<11 { f.coordinator.advanceWorkoutTick() }
        try #require(f.coordinator.latestFusionSnapshot == nil && f.coordinator.cameraOffTimerRunsSet)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_camera_off_nowatch",
            surface: "LockOverlayView",
            state: "Camera permission denied, no Watch, no sensor mode: the timer runs the set (\(f.coordinator.phaseRemainingSeconds)s left)",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test(
        "Lock overlay at 1024x640 with no Watch: camera only, camera only with a fault, camera off; the cue stays",
        arguments: ["camonly", "camonly_fault", "camera_off_nowatch"]
    )
    func lockNoWatchCompact(_ variant: String) async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        let cameraOff = variant == "camera_off_nowatch"
        if cameraOff { f.vision.startErrorToThrow = .cameraPermissionDenied }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor, connectWatch: false)
        let exercise = try #require(f.coordinator.currentExercise)
        let fault = variant == "camonly_fault" ? SnapshotScenario.representativeFault(for: exercise) : nil
        if cameraOff {
            for _ in 0..<11 { f.coordinator.advanceWorkoutTick() }
        } else {
            SnapshotScenario.streamWork(f, seconds: 9, includeWatch: false, faultOnLastFrame: fault)
            try #require(f.coordinator.latestFusionSnapshot?.sensorMode == .poseOnly)
        }
        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_\(variant)_1024x640",
            surface: "LockOverlayView",
            state: "No Watch at 1024x640: " + (cameraOff ? "camera denied, the timer runs the set" : "camera only")
                + (fault.map { ", form fault \"\($0.faultCue)\"" } ?? ""),
            size: CGSize(width: 1024, height: 640),
            appearance: .darkAqua,
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay (extra): emergency escape hold in progress")
    func lockEscapeHold() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        SnapshotScenario.streamWork(f, seconds: 6)
        f.kiosk.onEscapeProgressChanged?(
            EmergencyEscapeProgress(isHolding: true, elapsedSeconds: 8.4, requiredSeconds: 15.0, triggered: false)
        )
        try #require(f.coordinator.escapeProgress.isHolding)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_escape_hold",
            surface: "LockOverlayView",
            state: "Ctrl+Opt+Cmd+Esc hold at 8.4s of 15s (coral tick ring in the safety dock)",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: "Progress injected through the kiosk mock's onEscapeProgressChanged callback, the same path the "
                + "real KioskLockController uses.",
            motion: SnapshotScenario.frozen(f)
        )
    }

    // MARK: Larger Text display sizes and Stage 4

    @Test(
        "Lock overlay at Larger Text display sizes, recovery drawer closed and open",
        arguments: SnapshotScenario.lockCompactSizes, [false, true]
    )
    func lockCompact(_ size: CGSize, drawerOpen: Bool) async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        SnapshotScenario.streamWork(f, seconds: 13)
        let file = "lock_\(drawerOpen ? "drawer" : "work")_\(Int(size.width))x\(Int(size.height))"
        let view = drawerOpen
            ? AnyView(LockOverlayView(coordinator: f.coordinator, initialRecoveryDrawerOpen: true))
            : SnapshotScenario.primaryOverlay(f)

        try SnapshotRenderer.render(
            view,
            file: file,
            surface: "LockOverlayView",
            state: "lock_work on a \(Int(size.width))x\(Int(size.height)) pt screen (Larger Text display size)"
                + (drawerOpen ? " with the recovery-phrase drawer open" : ""),
            size: size,
            appearance: .darkAqua,
            notes: "The kiosk window takes the screen's point size. " + SnapshotScenario.planNotes(f),
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Lock overlay: Stage 4 isotonic anchor with 15 rep pips")
    func lockStage4() async throws {
        let f = try SnapshotScenario.masteryFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        let exercise = try #require(f.coordinator.currentExercise)
        try #require(exercise.visionSpec.trackingMode == .isotonicRep)
        SnapshotScenario.streamWork(f, seconds: 13)
        let target = StationHeroMetrics.targetRepCount(for: try #require(f.coordinator.currentStation?.workSeconds))
        #expect(target == 15)

        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: "lock_stage4",
            surface: "LockOverlayView",
            state: "Stage 4 Mastery work phase: \(exercise.name), \(f.coordinator.currentRepCount) of \(target) reps",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: SnapshotScenario.planNotes(f),
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test(
        "Lock overlay: Stage 4 round 1 on move 7, the dense rail's \"+N more\" above and below",
        arguments: [CGSize(width: 1280, height: 800), CGSize(width: 1024, height: 640)]
    )
    func lockStage4Move7(_ size: CGSize) async throws {
        let f = try SnapshotScenario.masteryFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        SnapshotScenario.advance(f, toStation: 6)
        try #require(f.coordinator.currentStationIndex == 6 && f.coordinator.stationPhase == .work)
        SnapshotScenario.streamWork(f, seconds: 13)
        let file = "lock_stage4_\(Int(size.width))x\(Int(size.height))_move07"
        try SnapshotRenderer.render(
            SnapshotScenario.primaryOverlay(f),
            file: file,
            surface: "LockOverlayView",
            state: "Stage 4 Mastery, station 7 of \(f.coordinator.totalStationsCount): rows hidden above and below the current one",
            size: size,
            appearance: .darkAqua,
            notes: SnapshotScenario.planNotes(f),
            motion: SnapshotScenario.frozen(f)
        )
    }

    // MARK: Secondary display

    @Test("Secondary display during a session")
    func secondaryDisplay() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        SnapshotScenario.streamWork(f, seconds: 13)

        let view = SnapshotScenario.overlayFromBuilder(f.kiosk.lastContentBuilder, isPrimary: false)
            ?? AnyView(SecondaryDisplayLockView(coordinator: f.coordinator))

        try SnapshotRenderer.render(
            view,
            file: "curtain", // file name kept so renders compare across runs
            surface: "SecondaryDisplayLockView",
            state: "Secondary monitor lock mid-work on \(f.coordinator.currentStation?.exerciseName ?? "?"), "
                + "\(f.coordinator.phaseRemainingSeconds)s left",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            motion: SnapshotScenario.frozen(f)
        )
    }

    // MARK: Menu bar popover

    @Test("Menu bar: idle next-scheduled-reset countdown (light + dark)")
    func menuBarIdle() async throws {
        // Stage 1 interval is 120 min; the last session ended 13:57, so at 15:10 the countdown reads 47 min.
        let f = try await SnapshotScenario.menuBarIdleFixture()
        defer { f.cleanup() }
        #expect(f.coordinator.scheduleDecision.action == LockAction.none)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == SnapshotScenario.friday(15, 57))
        let week = SnapshotScenario.weekStrip(f)
        #expect(week.doneCount == 5 && week.countedDays == 7 && week.summary == "5 of 7")
        #expect(f.coordinator.countdownStartedAt == SnapshotScenario.friday(13, 57))

        for appearance in SnapshotAppearance.both {
            try SnapshotRenderer.render(
                MenuBarView(coordinator: f.coordinator),
                file: "menubar_idle_\(appearance.suffix)",
                surface: "MenuBarView",
                state: "Idle: next reset countdown (\(f.coordinator.menuBarStatusSubtitle)); "
                    + "this week \(week.summary)",
                width: 320,
                appearance: appearance.name,
                notes: SnapshotScenario.menuBarClockNote,
                motion: SnapshotScenario.frozen(f)
            )
        }
    }

    @Test("Menu bar: 2-minute heads-up countdown (light + dark)")
    func menuBarHeadsUp() async throws {
        // Last session ended 13:11:24: the 120 min trigger at 15:11:24 is 84 s away at 15:10:00 (1:24).
        // The heads-up is first seen with the full 2:00 lead at 15:09:24, so the guard floor stays unarmed.
        let f = try SnapshotScenario.fridayFixture(
            hour: 15, minute: 9, second: 24, lastSessionEndedAt: SnapshotScenario.friday(13, 11, 24)
        )
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        f.clock.now = SnapshotScenario.friday(15, 10, 0)
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)
        #expect(f.coordinator.scheduleDecision.nextTriggerDate == SnapshotScenario.friday(15, 11, 24))

        for appearance in SnapshotAppearance.both {
            try SnapshotRenderer.render(
                MenuBarView(coordinator: f.coordinator),
                file: "menubar_headsup_\(appearance.suffix)",
                surface: "MenuBarView",
                state: "Heads-up (\(f.coordinator.menuBarStatusSubtitle))",
                width: 320,
                appearance: appearance.name,
                notes: SnapshotScenario.menuBarClockNote,
                motion: SnapshotScenario.frozen(f)
            )
        }
    }

    @Test("Menu bar: session active (light + dark)")
    func menuBarActive() async throws {
        let f = try SnapshotScenario.fridayFixture(hour: 15, minute: 10, lastSessionEndedAt: SnapshotScenario.friday(13, 57))
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        SnapshotScenario.streamWork(f, seconds: 13)

        for appearance in SnapshotAppearance.both {
            try SnapshotRenderer.render(
                MenuBarView(coordinator: f.coordinator),
                file: "menubar_active_\(appearance.suffix)",
                surface: "MenuBarView",
                state: "Session active: \(f.coordinator.menuBarStatusSubtitle)",
                width: 320,
                appearance: appearance.name,
                notes: "Start/Snack/Recovery buttons and Quit are disabled while locked. "
                    + SnapshotScenario.menuBarClockNote,
                motion: SnapshotScenario.frozen(f)
            )
        }
    }

    // MARK: Preferences

    @Test("Preferences window, every tab (light + dark)")
    func preferences() async throws {
        let f = try SnapshotScenario.preferencesFixture()
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()

        for tab in PreferencesTab.allCases {
            for appearance in SnapshotAppearance.both {
                let file = tab == .schedule
                    ? "prefs_\(appearance.suffix)"
                    : "prefs_\(SnapshotScenario.fileSlug(for: tab))_\(appearance.suffix)"
                try SnapshotRenderer.render(
                    PreferencesView(coordinator: f.coordinator, initialTab: tab),
                    file: file,
                    surface: "PreferencesView",
                    state: "\(tab.title) tab",
                    size: SnapshotScenario.preferencesSize,
                    appearance: appearance.name,
                    notes: "640x620 is PreferencesView's idealWidth/idealHeight (the Settings scene's natural size). "
                        + SnapshotScenario.menuBarClockNote,
                    motion: SnapshotScenario.frozen(f)
                )
            }
        }

        // The whole session log, so the override and snooze rows get reviewed (P6).
        try SnapshotRenderer.render(
            PreferencesView(coordinator: f.coordinator, initialTab: .emergencyValve),
            file: "prefs_emergency_log_dark",
            surface: "PreferencesView",
            state: "Emergency tab, the whole session log (override, free and debt snoozes, active recovery, snack, anchors)",
            size: CGSize(width: 640, height: 1200),
            appearance: .darkAqua,
            notes: "640x1200 so every log row renders. " + SnapshotScenario.menuBarClockNote,
            motion: SnapshotScenario.frozen(f)
        )
    }

    @Test("Preferences: two-digit hours fill the time field; tendon prep complete (dark)")
    func preferencesEdgeStates() async throws {
        var profile = SnapshotScenario.fridayProfile(startedAt: at(8, 0, day: 9).addingTimeInterval(-50 * 86_400))
        profile.activeHours.weekendStartMinute = 10 * 60
        profile.activeHours.weekendEndMinute = 12 * 60 + 45
        let f = try SnapshotScenario.fridayFixture(hour: 15, minute: 10, lastSessionEndedAt: SnapshotScenario.friday(13, 57), profile: profile)
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        for (tab, file, state) in [
            (PreferencesTab.schedule, "prefs_two_digit_hours_dark", "Schedule tab, weekend 10:00 AM to 12:45 PM"),
            (.equipment, "prefs_equipment_complete_dark", "Equipment tab, tendon prep complete"),
        ] {
            try SnapshotRenderer.render(
                PreferencesView(coordinator: f.coordinator, initialTab: tab),
                file: file,
                surface: "PreferencesView",
                state: state,
                size: SnapshotScenario.preferencesSize,
                appearance: .darkAqua,
                notes: SnapshotScenario.menuBarClockNote,
                motion: SnapshotScenario.frozen(f)
            )
        }
    }

    @Test("Preferences: gear switches during and after tendon prep; the OpenRouter provider (dark)")
    func preferencesGearAndProvider() async throws {
        let complete = SnapshotScenario.fridayProfile(startedAt: at(8, 0, day: 9).addingTimeInterval(-50 * 86_400))
        for (profile, pullUpOnly, file, state) in [
            (SnapshotScenario.fridayProfile(), true, "prefs_equipment_pullup_dark", "Equipment tab, tendon prep in progress, pull-up bar on"),
            (complete, false, "prefs_equipment_complete_gear_dark", "Equipment tab, tendon prep complete, both gear switches on"),
        ] {
            let f = try SnapshotScenario.fridayFixture(hour: 15, minute: 10, lastSessionEndedAt: SnapshotScenario.friday(13, 57), profile: profile)
            defer { f.cleanup() }
            f.coordinator.updateEquipment { $0.hasPullUpBar = true; $0.hasParallettes = !pullUpOnly }
            await f.coordinator.evaluateSchedulerTick()
            try SnapshotRenderer.render(
                PreferencesView(coordinator: f.coordinator, initialTab: .equipment),
                file: file,
                surface: "PreferencesView",
                state: state,
                size: SnapshotScenario.preferencesSize,
                appearance: .darkAqua,
                notes: SnapshotScenario.menuBarClockNote,
                motion: SnapshotScenario.frozen(f)
            )
        }

        let f = try SnapshotScenario.fridayFixture(hour: 15, minute: 10, lastSessionEndedAt: SnapshotScenario.friday(13, 57))
        defer { f.cleanup() }
        f.coordinator.updateAudioCoachConfiguration { $0.provider = .openRouter }
        await f.coordinator.evaluateSchedulerTick()
        try SnapshotRenderer.render(
            PreferencesView(coordinator: f.coordinator, initialTab: .sensorsAndAudio),
            file: "prefs_audio_openrouter_dark",
            surface: "PreferencesView",
            state: "Sensors & audio tab, OpenRouter voice provider (its model menu)",
            size: MenuBarSnapshotCases.diagnosticsSize,
            appearance: .darkAqua,
            notes: "640x1400 so the whole Audio coach section is visible. " + SnapshotScenario.menuBarClockNote,
            motion: SnapshotScenario.frozen(f)
        )
    }
}

// MARK: - Appearances

struct SnapshotAppearance: Sendable {
    let name: NSAppearance.Name
    let suffix: String

    static let light = SnapshotAppearance(name: .aqua, suffix: "light")
    static let dark = SnapshotAppearance(name: .darkAqua, suffix: "dark")
    static let both = [light, dark]
}

// MARK: - Scenario Drivers

@MainActor
enum SnapshotScenario {
    static let lockSize = CGSize(width: 1512, height: 982)
    /// Screens at Larger Text: 13-inch (1024x640), 14-inch MacBook Pro (1147x741) and 1280x800.
    nonisolated static let lockCompactSizes = [CGSize(width: 1024, height: 640), CGSize(width: 1147, height: 741), CGSize(width: 1280, height: 800)]
    static let preferencesSize = CGSize(width: 640, height: 620)

    static let menuBarClockNote = "MenuBarView and PreferencesView read coordinator.currentTime and displayCalendar, so "
        + "this renders on the fixture clock (Fri 2026-01-09 UTC, en_US, frozen motion), not the wall clock."

    // MARK: Fixtures

    /// Default CoordinatorFixture: Stage 1 Ignition, day 4, floor mat, Monday 2026-01-05 10:30 UTC.
    static func ignitionFixture(
        preferences: CaliLockAppPreferences = .default,
        celebrationDuration: Duration = .zero
    ) throws -> CoordinatorFixture {
        try CoordinatorFixture.make(preferences: preferences, celebrationDuration: celebrationDuration)
    }

    /// Frozen motion at the fixture's clock (every element at its settled pose, TimelineViews drawn at `now`).
    static func frozen(_ f: CoordinatorFixture) -> StudioMotionPolicy {
        .frozen(referenceDate: f.clock.now)
    }

    /// Runs a Stage 1 anchor to its last station and completes it, so the celebration starts
    /// (`celebrationDuration` must be long enough that the real Task never ends the celebration mid-test).
    static func reachCelebration(_ f: CoordinatorFixture) async throws -> SessionCelebration {
        try await startLockedSession(f, kind: .anchor)
        let stations = try #require(f.coordinator.activePlan?.stations)
        let lastIndex = stations.count - 1
        advance(f, toStation: lastIndex)
        try #require(f.coordinator.currentStationIndex == lastIndex)
        completeCurrentWork(f)
        try #require(f.coordinator.isCelebrating && f.coordinator.isLocked && f.coordinator.celebration != nil)
        return try #require(f.coordinator.celebration)
    }

    /// Stage 2 Momentum (or `stage`) on day 21 with a Push+Squat anchor 12h ago, so the anchor picks Split B
    /// (Pull, Hinge, Core); at Momentum it contains a floor isometric hold (Bird-Dog).
    static func splitBMomentumFixture(stage: ProgressionStage = .momentum) throws -> CoordinatorFixture {
        let now = at(10, 30)
        let recentSplitA = SessionLogEntry(
            date: now.addingTimeInterval(-12 * 3600),
            kind: .anchor,
            stageAtSession: stage,
            exerciseIds: ["pushup_incline_t2", "squat_bodyweight_t2"],
            patternsWorked: [.push, .squat],
            durationSeconds: 600,
            completed: true
        )
        let profile = UserProgressionProfile(
            currentStage: stage,
            startedAt: utc.date(byAdding: .day, value: -20, to: now)!,
            equipment: .bodyweightOnly,
            restingHeartRateBPM: 62.0,
            history: [recentSplitA]
        )
        return try CoordinatorFixture.make(profile: profile, now: now)
    }

    /// Stage 2 Momentum in training week 3 (no deload) carrying 2 min of exercise debt: the 12-minute anchor is
    /// 12 stations, 6 distinct moves x 2 rounds, including "March-in-Place + Shoulder Rolls" and
    /// "Chair-Assisted Box Squat". Default fixture clock (Mon 2026-01-05 10:30 UTC).
    static func sixMoveMomentumFixture() throws -> CoordinatorFixture {
        let now = at(10, 30, day: 5)
        let profile = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: utc.date(byAdding: .day, value: -20, to: now)!,
            equipment: .bodyweightOnly,
            restingHeartRateBPM: 62.0,
            exerciseDebtMinutes: 2
        )
        return try CoordinatorFixture.make(profile: profile, now: now)
    }

    /// Stage 4 Mastery, 200 days in, bodyweight only: the anchor opens on a 45 s isotonic move (15-rep target).
    static func masteryFixture() throws -> CoordinatorFixture {
        let now = at(10, 30, day: 5)
        let profile = UserProgressionProfile(
            currentStage: .mastery,
            startedAt: utc.date(byAdding: .day, value: -200, to: now)!,
            equipment: .bodyweightOnly,
            restingHeartRateBPM: 62.0
        )
        return try CoordinatorFixture.make(profile: profile, now: now)
    }

    /// A UTC time on Friday 2026-01-09, the menu bar and Preferences fixture day.
    static func friday(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        at(hour, minute, second, day: 9)
    }

    /// Stable ids so persisted fixture state and every ForEach over history are identical run to run.
    private static func fixtureID(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "5EB1AC00-0000-4000-8000-%012d", n))!
    }

    /// Completed anchors Mon-Thu plus Fri 13:52 (alternating Day A / Day B). On the Sunday-first en_US calendar week
    /// the strip reads Sun missed, Mon-Fri done (today's anchor included), Sat upcoming: "5 of 7".
    static func fridayAnchors(stage: ProgressionStage = .ignition) -> [SessionLogEntry] {
        let dayA = (ids: ["pushup_wall_t1", "squat_box_t1", "march_shoulder_rolls_t1"],
                    patterns: [MovementPattern.push, .squat, .cardioMobility])
        let dayB = (ids: ["wall_angels_t1", "hinge_standing_t1", "dead_bug_t1"],
                    patterns: [MovementPattern.pull, .hinge, .core])
        let starts: [(day: Int, hour: Int, minute: Int)] = [(5, 10, 14), (6, 11, 32), (7, 9, 48), (8, 14, 6), (9, 13, 52)]
        return starts.enumerated().map { index, start in
            let shape = index.isMultiple(of: 2) ? dayA : dayB
            return SessionLogEntry(
                id: fixtureID(index + 1),
                date: at(start.hour, start.minute, day: start.day),
                kind: .anchor,
                stageAtSession: stage,
                exerciseIds: shape.ids,
                patternsWorked: shape.patterns,
                durationSeconds: stage.anchorDurationMinutes * 60,
                averageFormScore: [0.86, 0.9, 0.84, 0.91, 0.88][index],
                averageFusedScore: [0.84, 0.88, 0.83, 0.9, 0.87][index]
            )
        }
    }

    /// Program started Thu 2026-01-01 08:00 UTC (day 9 on the fixture Friday, as in the concept); Stage 3 and up
    /// started 70 days earlier, so a later stage never shows week-one numbers.
    static func fridayProfile(
        stage: ProgressionStage = .ignition,
        startedAt: Date? = nil,
        extraHistory: [SessionLogEntry] = []
    ) -> UserProgressionProfile {
        UserProgressionProfile(
            currentStage: stage,
            startedAt: startedAt ?? utc.date(byAdding: .day, value: stage >= .resilience ? -70 : 0, to: at(8, 0, day: 1))!,
            equipment: .bodyweightOnly,
            activeHours: .defaultSchedule,
            restingHeartRateBPM: 62.0,
            history: (fridayAnchors(stage: stage) + extraHistory).sorted { $0.date < $1.date }
        )
    }

    /// Fixed-date fixture on `day` January 2026 UTC (Friday the 9th by default, en_US calendar) at the given time,
    /// launched at 09:00 that day (the launch floor sits at 11:00, long before any fixture trigger). MenuBarView and
    /// PreferencesView read `coordinator.currentTime` / `displayCalendar`, so these renders never depend on the wall clock.
    static func fridayFixture(
        hour: Int,
        minute: Int,
        second: Int = 0,
        day: Int = 9,
        lastSessionEndedAt: Date?,
        profile: UserProgressionProfile? = nil,
        preferences: CaliLockAppPreferences = .default,
        celebrationDuration: Duration = .zero
    ) throws -> CoordinatorFixture {
        try CoordinatorFixture.make(
            profile: profile ?? fridayProfile(),
            preferences: preferences,
            now: at(hour, minute, second, day: day),
            lastSessionEndedAt: lastSessionEndedAt,
            launchedAt: at(9, 0, day: day),
            celebrationDuration: celebrationDuration
        )
    }

    /// A countdown as the running app shows it: the coordinator is created when the last session ended and ticked
    /// there, then the clock moves to `now`, so `countdownStartedAt` is the session end and the progress line shows the
    /// time already elapsed (a coordinator created at `now` would start the countdown there and draw an empty line).
    static func countdownFixture(
        sessionEnded: Date,
        now: Date,
        profile: UserProgressionProfile? = nil
    ) async throws -> CoordinatorFixture {
        let parts = utc.dateComponents([.day, .hour, .minute], from: sessionEnded)
        let f = try fridayFixture(
            hour: parts.hour!, minute: parts.minute!, day: parts.day!, lastSessionEndedAt: sessionEnded, profile: profile
        )
        await f.coordinator.evaluateSchedulerTick()
        f.clock.now = now
        await f.coordinator.evaluateSchedulerTick()
        return f
    }

    /// Idle popover at Fri 15:10, 47 min before the 15:57 trigger; the countdown began at 13:57 (73 of 120 min gone).
    static func menuBarIdleFixture() async throws -> CoordinatorFixture {
        try await countdownFixture(sessionEnded: friday(13, 57), now: friday(15, 10))
    }

    /// Preferences fixture: Friday 15:10 with a varied history on top of the week's anchors (a snack that ended
    /// 14:20, so the last session was 50 min ago, an emergency override, a free and a debt snooze, and an active-recovery swap).
    static func preferencesFixture() throws -> CoordinatorFixture {
        let extras = [
            SessionLogEntry(id: fixtureID(11), date: at(17, 5, day: 7), kind: .anchor, stageAtSession: .ignition,
                            exerciseIds: [], patternsWorked: [], durationSeconds: 0, completed: false,
                            usedEmergencyOverride: true, overrideReason: KioskLockController.emergencyHoldEscapeReason),
            SessionLogEntry(id: fixtureID(14), date: at(11, 40, day: 7), kind: .anchor, stageAtSession: .ignition,
                            exerciseIds: [], patternsWorked: [], durationSeconds: 0, completed: false,
                            overrideReason: LockPolicyEngine.freeSnoozeMarker),
            SessionLogEntry(id: fixtureID(15), date: at(16, 20, day: 6), kind: .anchor, stageAtSession: .ignition,
                            exerciseIds: [], patternsWorked: [], durationSeconds: 0, completed: false,
                            overrideReason: LockPolicyEngine.debtSnoozeMarker),
            SessionLogEntry(id: fixtureID(12), date: at(10, 0, day: 8), kind: .activeRecovery, stageAtSession: .ignition,
                            exerciseIds: ["wall_angels_t1"], patternsWorked: [.pull, .cardioMobility],
                            durationSeconds: 180, averageFormScore: 0.79, averageFusedScore: 0.8,
                            usedActiveRecoverySwap: true),
            SessionLogEntry(id: fixtureID(13), date: friday(14, 19), kind: .exerciseSnack, stageAtSession: .ignition,
                            exerciseIds: ["march_shoulder_rolls_t1"], patternsWorked: [.cardioMobility],
                            durationSeconds: 60, averageFormScore: 0.91, averageFusedScore: 0.88)
        ]
        return try fridayFixture(
            hour: 15, minute: 10,
            lastSessionEndedAt: friday(14, 20),
            profile: fridayProfile(extraHistory: extras)
        )
    }

    /// The popover's "This week" model, exactly as MenuBarView builds it.
    static func weekStrip(_ f: CoordinatorFixture) -> WeekStripModel {
        WeekStripModel.make(
            history: f.coordinator.profile.history,
            startedAt: f.coordinator.profile.startedAt,
            activeHours: f.coordinator.profile.activeHours,
            now: f.coordinator.currentTime,
            calendar: f.coordinator.displayCalendar
        )
    }

    // MARK: Session driving

    /// Lets coordinator-spawned Tasks (vision start, watch state hops onto the main actor) run.
    static func drain() async {
        for _ in 0..<6 {
            await Task.yield()
        }
        try? await Task.sleep(for: .milliseconds(30))
    }

    static func startLockedSession(
        _ f: CoordinatorFixture,
        kind: SessionKind,
        connectWatch: Bool = true
    ) async throws {
        f.vision.activeCameraName = "FaceTime HD Camera"
        f.coordinator.startSession(kind: kind)
        try #require(f.coordinator.isLocked, "startSession(kind:) did not engage the (mock) kiosk")
        await f.coordinator.startVisionForCurrentStation()
        await drain()
        if connectWatch {
            f.watch.simulateConnected(peerName: "Apple Watch")
            await drain()
        }
    }

    /// Streams `seconds` of 1 Hz verified Vision + Apple Watch telemetry into the current work station.
    static func streamWork(
        _ f: CoordinatorFixture,
        seconds: Int,
        includeVision: Bool = true,
        includeWatch: Bool = true,
        faultOnLastFrame: FormFault? = nil,
        lastFrameAngle: Double? = nil
    ) {
        guard seconds > 0 else { return }
        let startIndex = f.coordinator.currentStationIndex
        for second in 1...seconds {
            guard f.coordinator.isLocked,
                  f.coordinator.stationPhase == .work,
                  f.coordinator.currentStationIndex == startIndex
            else { return }
            let isLast = (second == seconds)
            ingestOneSecond(
                f,
                stationSecond: second,
                includeVision: includeVision,
                includeWatch: includeWatch,
                fault: isLast ? faultOnLastFrame : nil,
                angleOverride: isLast ? lastFrameAngle : nil
            )
        }
    }

    /// Streams 1 Hz verified telemetry into the current work station until `condition` holds (or the phase ends).
    static func streamWork(
        _ f: CoordinatorFixture,
        until condition: (CoordinatorFixture) -> Bool,
        maxSeconds: Int = 90
    ) {
        let startIndex = f.coordinator.currentStationIndex
        for second in 1...maxSeconds {
            guard !condition(f),
                  f.coordinator.isLocked,
                  f.coordinator.stationPhase == .work,
                  f.coordinator.currentStationIndex == startIndex
            else { return }
            ingestOneSecond(f, stationSecond: second, includeVision: true, includeWatch: true, fault: nil, angleOverride: nil)
        }
    }

    /// Streams verified telemetry until the current station's work phase ends (rest, next station, or unlock).
    static func completeCurrentWork(_ f: CoordinatorFixture) {
        let startIndex = f.coordinator.currentStationIndex
        let limit = (f.coordinator.currentStation?.workSeconds ?? 60) + 10
        for second in 1...limit {
            guard f.coordinator.isLocked,
                  f.coordinator.stationPhase == .work,
                  f.coordinator.currentStationIndex == startIndex
            else { return }
            ingestOneSecond(f, stationSecond: second, includeVision: true, includeWatch: true, fault: nil, angleOverride: nil)
        }
    }

    static func tickRest(_ f: CoordinatorFixture, seconds: Int) {
        for _ in 0..<seconds {
            guard f.coordinator.isLocked, f.coordinator.stationPhase == .rest else { return }
            f.clock.monotonic += 1
            f.coordinator.advanceWorkoutTick()
        }
    }

    /// Completes stations (work + full rest) until `index` is the current station in its work phase.
    static func advance(_ f: CoordinatorFixture, toStation index: Int) {
        var guardCounter = 0
        while f.coordinator.isLocked, f.coordinator.currentStationIndex < index, guardCounter < 64 {
            guardCounter += 1
            if f.coordinator.stationPhase == .work {
                completeCurrentWork(f)
            }
            if f.coordinator.stationPhase == .rest {
                tickRest(f, seconds: (f.coordinator.currentStation?.restSeconds ?? 30) + 1)
            }
        }
    }

    private static func ingestOneSecond(
        _ f: CoordinatorFixture,
        stationSecond: Int,
        includeVision: Bool,
        includeWatch: Bool,
        fault: FormFault?,
        angleOverride: Double?
    ) {
        f.clock.monotonic += 1
        let ts = f.clock.monotonic
        let spec = f.coordinator.currentExercise?.visionSpec
        let mode = spec?.trackingMode ?? .isotonicRep

        if includeVision {
            let angle = angleOverride ?? livePrimaryAngle(spec: spec, second: stationSecond)
            let faults = fault.map { [$0] } ?? []
            let poseResult: PoseFrameResult
            switch mode {
            case .isotonicRep:
                let reps = stationSecond / 3
                poseResult = PoseFrameResult(
                    timestamp: ts,
                    trackingMode: .isotonicRep,
                    primaryAngleDeg: angle,
                    phase: [.descending, .bottom, .ascending][stationSecond % 3],
                    repCount: reps,
                    repIncremented: stationSecond % 3 == 0,
                    activeFaults: faults,
                    frameQualityScore: faults.isEmpty ? 0.94 : 0.62,
                    isPoseVisible: true,
                    averageConfidence: 0.92
                )
            case .isometricHold:
                poseResult = PoseFrameResult(
                    timestamp: ts,
                    trackingMode: .isometricHold,
                    primaryAngleDeg: angle,
                    phase: .holding,
                    validHoldSeconds: TimeInterval(stationSecond),
                    activeFaults: faults,
                    frameQualityScore: faults.isEmpty ? 0.93 : 0.6,
                    isPoseVisible: true,
                    averageConfidence: 0.9
                )
            case .rhythmicCadence:
                poseResult = PoseFrameResult(
                    timestamp: ts,
                    trackingMode: .rhythmicCadence,
                    primaryAngleDeg: angle,
                    phase: .cadenceActive,
                    cadenceCyclesPerMinute: 54 + Double(stationSecond % 5),
                    activeFaults: faults,
                    frameQualityScore: 0.92,
                    isPoseVisible: true,
                    averageConfidence: 0.9
                )
            }
            let joints = SyntheticPose.standingJoints()
            let triplet = [joints[.leftShoulder]!, joints[.leftElbow]!, joints[.leftWrist]!]
            f.coordinator.ingestVisionFrame(
                VisionOverlayFrame(
                    poseFrame: PoseFrame(timestamp: ts, joints: joints),
                    poseResult: poseResult,
                    primaryTripletPoints: triplet,
                    primaryAngleDeg: angle,
                    activeFaults: faults,
                    currentFPS: 12.0,
                    thermalMode: .nominal12FPS,
                    activeCameraName: "FaceTime HD Camera"
                )
            )
        }

        if includeWatch, f.coordinator.isLocked {
            f.coordinator.ingestWatchSample(
                WatchTelemetrySample(
                    timestamp: ts,
                    heartRateBPM: 104 + Double(min(stationSecond, 14)),
                    restingHeartRateBPM: 62,
                    wristAccelRMS: 0.34,
                    activeKcal: Double(stationSecond) * 0.11
                )
            )
        }
    }

    /// Plausible live angle for the exercise's primary joint triplet.
    static func livePrimaryAngle(spec: VisionPoseSpec?, second: Int) -> Double {
        guard let spec else { return 104 }
        switch spec.trackingMode {
        case .isotonicRep:
            let down = spec.downThresholdDeg ?? 95
            return down + 9 + Double(second % 3)
        case .isometricHold:
            let lo = spec.holdMinValidDeg ?? 165
            let hi = spec.holdMaxValidDeg ?? 180
            return ((lo + hi) * 0.5).rounded()
        case .rhythmicCadence:
            return 118 + Double((second * 7) % 12)
        }
    }

    static func representativeFault(for exercise: ExerciseSpec) -> FormFault {
        if let rule = exercise.visionSpec.formChecks.first {
            return FormFault(id: rule.id, measuredAngleDeg: max(0, rule.minValidDeg - 14), faultCue: rule.faultCue)
        }
        return FormFault(id: "alignment", measuredAngleDeg: 138, faultCue: "Keep your body in one straight line")
    }

    // MARK: View construction

    /// Builds the view the coordinator handed to the kiosk (primary overlay or secondary display).
    static func overlayFromBuilder(
        _ builder: (@MainActor (NSScreen, Bool) -> AnyView)?,
        isPrimary: Bool
    ) -> AnyView? {
        guard let builder, let screen = NSScreen.main ?? NSScreen.screens.first else { return nil }
        return builder(screen, isPrimary)
    }

    static func primaryOverlay(_ f: CoordinatorFixture) -> AnyView {
        overlayFromBuilder(f.kiosk.lastContentBuilder, isPrimary: true)
            ?? AnyView(LockOverlayView(coordinator: f.coordinator))
    }

    // MARK: Labels

    static func angleLabel(_ f: CoordinatorFixture) -> String {
        guard let angle = f.coordinator.latestVisionFrame?.primaryAngleDeg else { return "no" }
        return "\(Int(angle.rounded()))°"
    }

    static func hrLabel(_ f: CoordinatorFixture) -> String {
        guard let hr = f.coordinator.latestWatchSample?.heartRateBPM else { return "no" }
        return "\(Int(hr.rounded())) BPM"
    }

    static func planNotes(_ f: CoordinatorFixture) -> String {
        guard let plan = f.coordinator.activePlan else { return "No active plan." }
        let names = plan.stations.map(\.exerciseName).joined(separator: " → ")
        return "Real ProgressionEngine plan (\(plan.kind.rawValue), \(plan.stations.count) stations): \(names)."
    }

    static func fileSlug(for tab: PreferencesTab) -> String {
        switch tab {
        case .schedule: "schedule"
        case .equipment: "equipment"
        case .sensorsAndAudio: "sensors"
        case .emergencyValve: "emergency"
        }
    }
}

// MARK: - Synthetic Pose

enum SyntheticPose {
    /// Normalized (origin bottom-left) standing skeleton, used only to give overlay frames realistic joints.
    static func standingJoints(confidence: Double = 0.92) -> [BodyJointKey: JointPoint] {
        func p(_ x: Double, _ y: Double) -> JointPoint { JointPoint(x: x, y: y, confidence: confidence) }
        return [
            .nose: p(0.50, 0.86),
            .neck: p(0.50, 0.78),
            .leftShoulder: p(0.44, 0.76),
            .rightShoulder: p(0.56, 0.76),
            .leftElbow: p(0.40, 0.62),
            .rightElbow: p(0.60, 0.62),
            .leftWrist: p(0.43, 0.50),
            .rightWrist: p(0.57, 0.50),
            .root: p(0.50, 0.50),
            .leftHip: p(0.46, 0.50),
            .rightHip: p(0.54, 0.50),
            .leftKnee: p(0.45, 0.30),
            .rightKnee: p(0.55, 0.30),
            .leftAnkle: p(0.45, 0.10),
            .rightAnkle: p(0.55, 0.10)
        ]
    }
}

// MARK: - Offscreen Renderer

/// One manifest.json entry: what a PNG shows, so a reviewer can read the renders without the test source.
struct SnapshotRecord: Codable, Sendable {
    let file: String
    let surface: String
    let state: String
    let appearance: String
    let pointWidth: Double
    let pointHeight: Double
    let notes: String?
    /// The StudioMotionPolicy the render was hosted with ("frozen(2026-01-05T10:30:13.000Z)", "reduced", ...).
    let motion: String
}

/// An offscreen window that reports a Retina backing scale. A plain window that is never ordered on screen gets a 1x
/// backing, so SwiftUI resolves `displayScale` = 1 and rasterises text and drawing-handler images at 1x; cacheDisplay
/// then upsamples them into the 2x bitmap. Reporting 2x makes the renders match what a Retina display draws.
final class RetinaSnapshotWindow: NSWindow {
    override var backingScaleFactor: CGFloat { SnapshotRenderer.scale }
}

@MainActor
enum SnapshotRenderer {
    static let scale: CGFloat = 2.0
    /// Far outside any display arrangement; the window is never ordered on screen anyway.
    static let offscreenOrigin = CGPoint(x: -40_000, y: -40_000)
    /// Mon 2026-01-05 10:30 UTC, the default fixture clock.
    static let defaultMotion = StudioMotionPolicy.frozen(referenceDate: Date(timeIntervalSince1970: 1_767_609_000))

    private static var didPrepareApplication = false

    /// Ensures an NSApplication exists for AppKit/SwiftUI hosting without giving the test process a
    /// Dock icon or activating it. Never touches presentationOptions.
    static func prepareApplication() {
        guard !didPrepareApplication else { return }
        didPrepareApplication = true
        let app = NSApplication.shared
        if app.activationPolicy() != .prohibited {
            _ = app.setActivationPolicy(.prohibited)
        }
    }

    /// Renders `content` to an sRGB-tagged 2x bitmap through the same hosting, settle and cacheDisplay path
    /// as `render`, without writing a file or touching the manifest.
    static func bitmap<Content: View>(
        _ content: Content,
        size: CGSize? = nil,
        width: CGFloat? = nil,
        appearance appearanceName: NSAppearance.Name,
        motion: StudioMotionPolicy = defaultMotion
    ) throws -> NSBitmapImageRep {
        prepareApplication()

        let appearance = try #require(NSAppearance(named: appearanceName))
        let hostingView = NSHostingView(rootView: hostedRoot(content, motion: motion))
        hostingView.appearance = appearance

        // Resolve the snapshot size: explicit, or the view's natural fitting size at `width`.
        let targetSize: CGSize
        if let size {
            targetSize = size
        } else {
            hostingView.frame = NSRect(x: 0, y: 0, width: width ?? 400, height: 100)
            hostingView.layoutSubtreeIfNeeded()
            let fitting = hostingView.fittingSize
            targetSize = CGSize(width: ceil(width ?? fitting.width), height: ceil(fitting.height))
        }

        let window = RetinaSnapshotWindow(
            contentRect: NSRect(origin: offscreenOrigin, size: targetSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = appearance
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.contentView = hostingView
        hostingView.frame = NSRect(origin: .zero, size: targetSize)

        defer {
            // Removing the hosting view dismantles NSViewRepresentables (stops CALI's AVQueuePlayer).
            window.contentView = nil
            window.close()
        }

        settle(hostingView, window: window)

        let bounds = hostingView.bounds
        let pixelWidth = Int((bounds.width * scale).rounded())
        let pixelHeight = Int((bounds.height * scale).rounded())

        // Prefer AppKit's caching rep when it already matches 2x; otherwise build an explicit 2x rep
        // (an offscreen window may report a 1x backing scale).
        let rep: NSBitmapImageRep
        if let cachingRep = hostingView.bitmapImageRepForCachingDisplay(in: bounds),
           cachingRep.pixelsWide == pixelWidth,
           cachingRep.pixelsHigh == pixelHeight {
            rep = cachingRep
        } else {
            rep = try #require(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil,
                    pixelsWide: pixelWidth,
                    pixelsHigh: pixelHeight,
                    bitsPerSample: 8,
                    samplesPerPixel: 4,
                    hasAlpha: true,
                    isPlanar: false,
                    colorSpaceName: .deviceRGB,
                    bytesPerRow: 0,
                    bitsPerPixel: 32
                )
            )
            rep.size = bounds.size
        }

        appearance.performAsCurrentDrawingAppearance {
            hostingView.cacheDisplay(in: bounds, to: rep)
        }

        return rep.retagging(with: .sRGB) ?? rep
    }

    /// Writes `<file>.png` and its manifest record, and fails if any text in the render was cut short.
    static func render<Content: View>(
        _ content: Content,
        file: String,
        surface: String,
        state: String,
        size: CGSize? = nil,
        width: CGFloat? = nil,
        appearance appearanceName: NSAppearance.Name,
        notes: String? = nil,
        motion: StudioMotionPolicy = defaultMotion
    ) throws {
        let directory = try #require(SnapshotOutput.directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let rep = try bitmap(content, size: size, width: width, appearance: appearanceName, motion: motion)
        let url = directory.appendingPathComponent("\(file).png", isDirectory: false)
        try #require(rep.representation(using: .png, properties: [:])).write(to: url, options: .atomic)
        try SnapshotManifest.upsert(
            SnapshotRecord(
                file: url.lastPathComponent,
                surface: surface,
                state: state,
                appearance: appearanceName == .darkAqua ? "dark" : "light",
                pointWidth: Double(rep.pixelsWide) / scale,
                pointHeight: Double(rep.pixelsHigh) / scale,
                notes: notes,
                motion: SnapshotMotion.describe(motion)
            ),
            in: directory
        )

        let truncated = try TruncatedText.lines(in: rep)
        #expect(truncated.isEmpty, "\(file).png cuts text short: \(truncated)")
    }

    /// Poster-only CALI, the motion policy and en_US; frozen renders also strip every animation from transactions.
    private static func hostedRoot<Content: View>(_ content: Content, motion: StudioMotionPolicy) -> AnyView {
        let configured = content
            .environment(\.displayScale, scale)
            .environment(\.caliMascotVideoPlaybackEnabled, false)
            .environment(\.studioMotionPolicy, motion)
            .environment(\.locale, Locale(identifier: "en_US"))
        if case .frozen = motion {
            return AnyView(
                configured.transaction { transaction in
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            )
        }
        return AnyView(configured)
    }

    /// Forces layout and lets SwiftUI/Core Animation commit (async image loads, Observation updates).
    private static func settle(_ view: NSView, window: NSWindow) {
        for _ in 0..<4 {
            view.layoutSubtreeIfNeeded()
            view.needsDisplay = true
            window.displayIfNeeded()
            CATransaction.flush()
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        }
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }
}

enum SnapshotMotion {
    static func describe(_ motion: StudioMotionPolicy) -> String {
        switch motion {
        case .automatic: "automatic"
        case .full: "full"
        case .reduced: "reduced"
        case .frozen(let referenceDate):
            "frozen(\(referenceDate.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))))"
        }
    }
}

enum SnapshotManifest {
    static func upsert(_ record: SnapshotRecord, in directory: URL) throws {
        let url = directory.appendingPathComponent("manifest.json", isDirectory: false)
        var records: [SnapshotRecord] = []
        if let data = try? Data(contentsOf: url),
           let existing = try? JSONDecoder().decode([SnapshotRecord].self, from: data) {
            records = existing.filter { $0.file != record.file }
        }
        records.append(record)
        records.sort { $0.file < $1.file }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(records).write(to: url, options: .atomic)
    }
}

/// Text the layout cut short, read back from the render: a word running into an ellipsis ("Chair-Assisted Bo…"; text
/// recognition reads a bold ellipsis as two or three dots).
/// Commands that open a further step end in an ellipsis by convention, so those words are allowed.
enum TruncatedText {
    static let commandsWithEllipsis: Set<String> = ["Preferences", "Regenerate", "Requesting"]

    static func lines(in rep: NSBitmapImageRep) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: try #require(rep.cgImage)).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.filter { line in
            line.matches(of: #/(\w+)(…|\.\.+)/#).contains { !commandsWithEllipsis.contains(String($0.1)) }
        }
    }
}
