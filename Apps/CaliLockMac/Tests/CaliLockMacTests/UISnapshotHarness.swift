import AppKit
import CaliLockCore
import CaliLockMacKit
import Foundation
import SwiftUI
import Testing

// MARK: - UI Snapshot Harness
//
// Offscreen PNG renders of CaliLock's real SwiftUI surfaces so designers can see the current UI
// without launching the app. Every service is a deterministic mock from TestDoubles.swift, so no
// kiosk lock, PresentationOptions change, Dock hiding, camera capture, Bonjour, LaunchAgent, or
// speech ever happens. Views are hosted in NSHostingView inside a borderless NSWindow that is never
// ordered on screen, then captured with bitmapImageRepForCachingDisplay + cacheDisplay at 2x.
//
// The suite is SKIPPED unless CALILOCK_SNAPSHOT_DIR is set:
//
//   cd Apps/CaliLockMac
//   CALILOCK_SNAPSHOT_DIR=/path/to/out swift test --filter UISnapshotHarness
//
// Output: one PNG per surface/state plus manifest.json describing each file.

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
            notes: SnapshotScenario.planNotes(f)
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
            notes: SnapshotScenario.planNotes(f)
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
            notes: SnapshotScenario.planNotes(f)
                + " Plan has more than 6 stations, so the rail uses its ScrollView variant."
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
                + "(elbow/knee/hip) angle stays at its live value and turns coral because a fault is active."
        )
    }

    @Test("Lock overlay: victory / completion state")
    func lockVictory() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .exerciseSnack)
        let builder = f.kiosk.lastContentBuilder

        SnapshotScenario.completeCurrentWork(f)
        try #require(f.coordinator.isLocked == false)
        try #require(f.coordinator.lastCompletionToken != nil)

        // The kiosk mock keeps the content builder the coordinator handed it, so this renders exactly
        // the view the overlay window would hold. In production KioskLockController.unlock() tears the
        // overlay windows down in the same call that completes the session, so nobody sees this state.
        let view = SnapshotScenario.overlayFromBuilder(builder, isPrimary: true)
            ?? AnyView(LockOverlayView(coordinator: f.coordinator))

        try SnapshotRenderer.render(
            view,
            file: "lock_victory",
            surface: "LockOverlayView",
            state: "Post-completion: isLocked == false, lastCompletionToken set, so isVictoryCelebration == true "
                + "(CALI victory_celebrate poster)",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: "Reachable only by rendering after completion. In the real app the kiosk unlocks and closes "
                + "the overlay windows in completeActiveSession(), so this frame is never on screen. activePlan is "
                + "nil here, so the rail, headline, and timers fall back to empty/default values."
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
            state: "Exercise Snack, single station \(exercise.name) (\(exercise.visionSpec.trackingMode.rawValue)), "
                + "\(Int(f.coordinator.latestVisionFrame?.poseResult.cadenceCyclesPerMinute ?? 0)) CPM",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua,
            notes: "Single-station plan: the timeline label reads FINAL STATION."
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
            appearance: .darkAqua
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
                + "real KioskLockController uses."
        )
    }

    // MARK: Secondary display curtain

    @Test("Secondary display curtain during a session")
    func curtain() async throws {
        let f = try SnapshotScenario.ignitionFixture()
        defer { f.cleanup() }
        try await SnapshotScenario.startLockedSession(f, kind: .anchor)
        SnapshotScenario.streamWork(f, seconds: 13)

        let view = SnapshotScenario.overlayFromBuilder(f.kiosk.lastContentBuilder, isPrimary: false)
            ?? AnyView(SecondaryLockCurtainView(coordinator: f.coordinator))

        try SnapshotRenderer.render(
            view,
            file: "curtain",
            surface: "SecondaryLockCurtainView",
            state: "Secondary monitor curtain mid-work on \(f.coordinator.currentStation?.exerciseName ?? "?"), "
                + "\(f.coordinator.phaseRemainingSeconds)s left",
            size: SnapshotScenario.lockSize,
            appearance: .darkAqua
        )
    }

    // MARK: Menu bar popover

    @Test("Menu bar: idle next-scheduled-reset countdown (light + dark)")
    func menuBarIdle() async throws {
        let now = SnapshotScenario.wallClockNow()
        let calendar = SnapshotScenario.middayCalendar(for: now)
        // Stage 1 interval is 120 min; last session 73 min ago leaves a 47 min countdown.
        let f = try SnapshotScenario.realClockFixture(now: now, calendar: calendar, lastSessionEndedAt: now.addingTimeInterval(-73 * 60))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == LockAction.none)

        for appearance in SnapshotAppearance.both {
            try SnapshotRenderer.render(
                MenuBarView(coordinator: f.coordinator),
                file: "menubar_idle_\(appearance.suffix)",
                surface: "MenuBarView",
                state: "Idle: NEXT SCHEDULED RESET countdown (\(f.coordinator.menuBarStatusSubtitle))",
                width: 320,
                appearance: appearance.name,
                notes: SnapshotScenario.menuBarClockNote
            )
        }
    }

    @Test("Menu bar: 2-minute heads-up countdown (light + dark)")
    func menuBarHeadsUp() async throws {
        let now = SnapshotScenario.wallClockNow()
        let calendar = SnapshotScenario.middayCalendar(for: now)
        // 120 min interval minus 84 s: inside the 120 s heads-up window.
        let f = try SnapshotScenario.realClockFixture(now: now, calendar: calendar, lastSessionEndedAt: now.addingTimeInterval(-(120 * 60 - 84)))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        #expect(f.coordinator.scheduleDecision.action == .headsUp)

        for appearance in SnapshotAppearance.both {
            try SnapshotRenderer.render(
                MenuBarView(coordinator: f.coordinator),
                file: "menubar_headsup_\(appearance.suffix)",
                surface: "MenuBarView",
                state: "Heads-up: \(f.coordinator.menuBarCompactLabel) left (\(f.coordinator.menuBarStatusSubtitle))",
                width: 320,
                appearance: appearance.name
            )
        }
    }

    @Test("Menu bar: session active (light + dark)")
    func menuBarActive() async throws {
        let now = SnapshotScenario.wallClockNow()
        let calendar = SnapshotScenario.middayCalendar(for: now)
        let f = try SnapshotScenario.realClockFixture(now: now, calendar: calendar, lastSessionEndedAt: nil)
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
                notes: "Start/Snack/Recovery buttons and Quit are disabled while locked."
            )
        }
    }

    // MARK: Preferences

    @Test("Preferences window, every tab (light + dark)")
    func preferences() async throws {
        let now = SnapshotScenario.wallClockNow()
        let calendar = SnapshotScenario.middayCalendar(for: now)
        let f = try SnapshotScenario.realClockFixture(
            now: now,
            calendar: calendar,
            lastSessionEndedAt: now.addingTimeInterval(-50 * 60),
            history: SnapshotScenario.sampleHistory(now: now, calendar: calendar)
        )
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
                    notes: "640x620 is PreferencesView's idealWidth/idealHeight (the Settings scene's natural size)."
                )
            }
        }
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
    static let preferencesSize = CGSize(width: 640, height: 620)

    static let menuBarClockNote = "MenuBarView reads Date() and Calendar.current directly (not the coordinator clock), "
        + "so menu bar fixtures run on the real clock with a calendar whose time zone puts 'now' at local midday."

    // MARK: Fixtures

    /// Default CoordinatorFixture: Stage 1 Ignition, day 4, floor mat, Monday 2026-01-05 10:30 UTC.
    static func ignitionFixture() throws -> CoordinatorFixture {
        try CoordinatorFixture.make()
    }

    /// Stage 2 Momentum on day 21 with a Push+Squat anchor 12h ago, so the anchor picks Split B
    /// (Pull, Hinge, Core) which contains a floor isometric hold (Bird-Dog).
    static func splitBMomentumFixture() throws -> CoordinatorFixture {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 10, minute: 30))!
        let recentSplitA = SessionLogEntry(
            date: now.addingTimeInterval(-12 * 3600),
            kind: .anchor,
            stageAtSession: .momentum,
            exerciseIds: ["pushup_incline_t2", "squat_bodyweight_t2"],
            patternsWorked: [.push, .squat],
            durationSeconds: 600,
            completed: true
        )
        let profile = UserProgressionProfile(
            currentStage: .momentum,
            startedAt: cal.date(byAdding: .day, value: -20, to: now)!,
            equipment: .bodyweightOnly,
            restingHeartRateBPM: 62.0,
            history: [recentSplitA]
        )
        return try CoordinatorFixture.make(profile: profile, now: now)
    }

    /// Fixture on the real wall clock (MenuBarView/PreferencesView read Date() directly).
    static func realClockFixture(
        now: Date,
        calendar: Calendar,
        lastSessionEndedAt: Date?,
        history: [SessionLogEntry] = []
    ) throws -> CoordinatorFixture {
        let profile = UserProgressionProfile(
            currentStage: .ignition,
            startedAt: calendar.date(byAdding: .day, value: -3, to: now)!,
            equipment: .bodyweightOnly,
            activeHours: .defaultSchedule,
            restingHeartRateBPM: 62.0,
            history: history
        )
        return try CoordinatorFixture.make(
            profile: profile,
            now: now,
            lastSessionEndedAt: lastSessionEndedAt,
            calendar: calendar
        )
    }

    /// Real wall-clock time truncated to whole seconds, so profile dates survive the settings-store
    /// JSON round-trip exactly (sub-second drift flips "days remaining" style computations).
    static func wallClockNow() -> Date {
        Date(timeIntervalSinceReferenceDate: Date().timeIntervalSinceReferenceDate.rounded(.down))
    }

    /// Gregorian calendar whose fixed-offset time zone makes `now` land at ~12:00 local time, keeping
    /// real-clock scenarios inside the default 09:00-21:00 active window on the same calendar day.
    static func middayCalendar(for now: Date) -> Calendar {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let secondsIntoUTCDay = Int(now.timeIntervalSince(utc.startOfDay(for: now)))
        var offset = 12 * 3600 - secondsIntoUTCDay
        offset = (offset / 60) * 60
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: offset) ?? TimeZone(secondsFromGMT: 0)!
        return cal
    }

    static func sampleHistory(now: Date, calendar: Calendar) -> [SessionLogEntry] {
        func daysAgo(_ days: Int, hour: Int) -> Date {
            let base = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now))!
            return calendar.date(byAdding: .hour, value: hour, to: base)!
        }
        return [
            SessionLogEntry(date: daysAgo(3, hour: 11), kind: .anchor, stageAtSession: .ignition,
                            exerciseIds: ["pushup_wall_t1", "squat_box_t1"], patternsWorked: [.push, .squat],
                            durationSeconds: 300, averageFormScore: 0.86, averageFusedScore: 0.84),
            SessionLogEntry(date: daysAgo(2, hour: 14), kind: .exerciseSnack, stageAtSession: .ignition,
                            exerciseIds: ["march_shoulder_rolls_t1"], patternsWorked: [.cardioMobility],
                            durationSeconds: 60, averageFormScore: 0.91, averageFusedScore: 0.88),
            SessionLogEntry(date: daysAgo(2, hour: 17), kind: .anchor, stageAtSession: .ignition,
                            exerciseIds: [], patternsWorked: [], durationSeconds: 0, completed: false,
                            usedEmergencyOverride: true, overrideReason: "hotkey_15s_hold"),
            SessionLogEntry(date: daysAgo(1, hour: 10), kind: .activeRecovery, stageAtSession: .ignition,
                            exerciseIds: ["wall_angels_t1"], patternsWorked: [.pull, .cardioMobility],
                            durationSeconds: 180, averageFormScore: 0.79, averageFusedScore: 0.8,
                            usedActiveRecoverySwap: true),
            SessionLogEntry(date: daysAgo(0, hour: 9), kind: .anchor, stageAtSession: .ignition,
                            exerciseIds: ["wall_angels_t1", "hinge_standing_t1", "dead_bug_t1"],
                            patternsWorked: [.pull, .hinge, .core], durationSeconds: 300,
                            averageFormScore: 0.88, averageFusedScore: 0.86)
        ]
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

    /// Builds the view the coordinator handed to the kiosk (primary overlay or secondary curtain).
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

struct SnapshotRecord: Codable, Sendable {
    let file: String
    let surface: String
    let state: String
    let appearance: String
    let pointWidth: Double
    let pointHeight: Double
    let pixelWidth: Int
    let pixelHeight: Int
    let scale: Double
    let sampledDistinctColors: Int
    let nonBackgroundFraction: Double
    let notes: String?
}

@MainActor
enum SnapshotRenderer {
    static let scale: CGFloat = 2.0
    /// Far outside any display arrangement; the window is never ordered on screen anyway.
    static let offscreenOrigin = CGPoint(x: -40_000, y: -40_000)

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

    @discardableResult
    static func render<Content: View>(
        _ content: Content,
        file: String,
        surface: String,
        state: String,
        size: CGSize? = nil,
        width: CGFloat? = nil,
        appearance appearanceName: NSAppearance.Name,
        notes: String? = nil
    ) throws -> SnapshotRecord {
        let directory = try #require(SnapshotOutput.directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        prepareApplication()

        let appearance = try #require(NSAppearance(named: appearanceName))
        let hostingView = NSHostingView(rootView: AnyView(content))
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

        let window = NSWindow(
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

        let tagged = rep.retagging(with: .sRGB) ?? rep
        let png = try #require(tagged.representation(using: .png, properties: [:]))
        let url = directory.appendingPathComponent("\(file).png", isDirectory: false)
        try png.write(to: url, options: .atomic)

        let stats = PixelStats.measure(tagged)
        let record = SnapshotRecord(
            file: url.lastPathComponent,
            surface: surface,
            state: state,
            appearance: appearanceName == .darkAqua ? "dark" : "light",
            pointWidth: Double(bounds.width),
            pointHeight: Double(bounds.height),
            pixelWidth: tagged.pixelsWide,
            pixelHeight: tagged.pixelsHigh,
            scale: Double(scale),
            sampledDistinctColors: stats.distinctColors,
            nonBackgroundFraction: stats.nonBackgroundFraction,
            notes: notes
        )
        try SnapshotManifest.upsert(record, in: directory)

        #expect(stats.distinctColors >= 8, "\(file).png looks blank (\(stats.distinctColors) distinct sampled colors)")
        #expect(stats.nonBackgroundFraction > 0.005, "\(file).png is almost entirely background")
        return record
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

enum PixelStats {
    struct Result {
        let distinctColors: Int
        let nonBackgroundFraction: Double
    }

    /// Samples a 96x96 grid; "background" is the top-left pixel's colour.
    static func measure(_ rep: NSBitmapImageRep) -> Result {
        let width = rep.pixelsWide
        let height = rep.pixelsHigh
        guard width > 0, height > 0 else { return Result(distinctColors: 0, nonBackgroundFraction: 0) }

        func key(_ x: Int, _ y: Int) -> UInt32 {
            guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return 0 }
            let r = UInt32((color.redComponent * 255).rounded()) >> 2
            let g = UInt32((color.greenComponent * 255).rounded()) >> 2
            let b = UInt32((color.blueComponent * 255).rounded()) >> 2
            let a = UInt32((color.alphaComponent * 255).rounded()) >> 2
            return (r << 18) | (g << 12) | (b << 6) | a
        }

        let background = key(1, 1)
        let steps = 96
        var seen = Set<UInt32>()
        var differing = 0
        var total = 0
        for row in 0..<steps {
            for col in 0..<steps {
                let x = min(width - 1, col * width / steps)
                let y = min(height - 1, row * height / steps)
                let k = key(x, y)
                seen.insert(k)
                if k != background { differing += 1 }
                total += 1
            }
        }
        return Result(distinctColors: seen.count, nonBackgroundFraction: Double(differing) / Double(max(1, total)))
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
