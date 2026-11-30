import AppKit
import CaliLockCore
@testable import CaliLockMacKit
import Foundation
import SwiftUI
import Testing

/// Offscreen renders of the Studio Black popover's pause, week, hold and session states, the status item glyph over
/// light and dark menu bars, and the Sensors tab with diagnostics on. Gated like UISnapshotHarness
/// (CALILOCK_SNAPSHOT_DIR); `MenuBarMeasurements` at the end runs in every `swift test`. Popover and Preferences
/// cases run on `SnapshotScenario` fixtures (Fri 2026-01-09 UTC unless noted, en_US); the status item cases keep the
/// default fixture clock (Mon 2026-01-05 10:30 UTC). Countdowns start when the last session ended, as in the running
/// app.
@Suite(
    "Menu bar + Preferences snapshot cases (Studio Black)",
    .enabled(if: SnapshotOutput.isEnabled, "Set CALILOCK_SNAPSHOT_DIR to render UI snapshots"),
    .serialized
)
@MainActor
struct MenuBarSnapshotCases {
    static let locale = Locale(identifier: "en_US")
    static let statusItemSize = CGSize(width: 100, height: 24)
    static let diagnosticsSize = CGSize(width: 640, height: 1400)

    /// The status item cases' clock (the default CoordinatorFixture time).
    static let fixtureNow = at(10, 30)

    static func renderPopover(_ f: CoordinatorFixture, file: String, state: String, showsChoices: Bool = false) throws {
        for appearance in SnapshotAppearance.both {
            try SnapshotRenderer.render(
                MenuBarView(coordinator: f.coordinator, showsPauseDurationChoices: showsChoices),
                file: "\(file)_\(appearance.suffix)",
                surface: "MenuBarView",
                state: state,
                width: 320,
                appearance: appearance.name,
                notes: "Fixture clock Fri 2026-01-09 UTC, en_US, frozen motion. Always dark (Studio Black).",
                motion: SnapshotScenario.frozen(f)
            )
        }
    }

    // MARK: - Popover pause states

    @Test("Menu bar: paused until 4:10 PM (light + dark)")
    func menuBarPaused() async throws {
        let f = try SnapshotScenario.fridayFixture(hour: 15, minute: 10, lastSessionEndedAt: SnapshotScenario.friday(13, 57))
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        try #require(f.coordinator.pauseScheduling())
        await f.coordinator.evaluateSchedulerTick()
        try #require(f.coordinator.pausedUntil == SnapshotScenario.friday(16, 10))
        try #require(f.coordinator.pauseEligibility.unavailableReason == .alreadyPaused)

        try Self.renderPopover(f, file: "menubar_paused", state: "Paused until 4:10 PM; Pause tile reads Resume / now")
    }

    /// Counting down from 13:57 to 15:57: paused at 14:40 and resumed at 14:45, which leaves the trigger where it was.
    static func pausedAndResumedFixture() async throws -> CoordinatorFixture {
        let f = try await SnapshotScenario.countdownFixture(
            sessionEnded: SnapshotScenario.friday(13, 57), now: SnapshotScenario.friday(14, 40)
        )
        try #require(f.coordinator.pauseScheduling())
        f.clock.now = SnapshotScenario.friday(14, 45)
        f.coordinator.resumeScheduling()
        await f.coordinator.evaluateSchedulerTick()
        return f
    }

    @Test("Menu bar: today's pause already used (light + dark)")
    func menuBarPauseUsed() async throws {
        // Paused at 14:40, resumed at 14:45, rendered at 15:10.
        let f = try await Self.pausedAndResumedFixture()
        defer { f.cleanup() }
        f.clock.now = SnapshotScenario.friday(15, 10)
        await f.coordinator.evaluateSchedulerTick()
        try #require(f.coordinator.pausedUntil == nil)
        try #require(f.coordinator.pauseEligibility.unavailableReason == .alreadyUsedToday)
        #expect(f.coordinator.countdownStartedAt == SnapshotScenario.friday(13, 57))

        try Self.renderPopover(f, file: "menubar_pause_used", state: "Countdown after an early resume; Pause tile disabled, 'used today'")
    }

    @Test("Menu bar: Stage 3 resume-time chooser open (light + dark)")
    func menuBarPauseChoice() async throws {
        // Stage 3 counts 75 min from the 14:25 session to 15:40. At 15:10 that is 30 min away, inside now + 32 min, so
        // even the 30 min pause holds the lock (its end plus the 2 min heads-up passes the trigger) and all three
        // durations stay on offer once the chooser drops pauses that defer nothing.
        let f = try await SnapshotScenario.countdownFixture(
            sessionEnded: SnapshotScenario.friday(14, 25),
            now: SnapshotScenario.friday(15, 10),
            profile: SnapshotScenario.fridayProfile(stage: .resilience)
        )
        defer { f.cleanup() }
        try #require(f.coordinator.scheduleDecision.nextTriggerDate == SnapshotScenario.friday(15, 40))
        #expect(f.coordinator.countdownStartedAt == SnapshotScenario.friday(14, 25))
        let eligibility = f.coordinator.pauseEligibility
        try #require(eligibility.isAvailable && eligibility.requiresResumeTimeChoice)
        try #require(eligibility.allowedDurationsMinutes == [30, 60, 120])

        try Self.renderPopover(
            f, file: "menubar_pause_choice",
            state: "Stage 3 Resilience: Pause / 30 min – 2 h with the chooser open (1 h default)", showsChoices: true
        )
    }

    // MARK: - More popover states

    /// Popover states beyond the pause family, each reached through the real coordinator.
    enum PopoverState: String, CaseIterable, Sendable {
        case weekWed = "week_wed"
        case weekWeekendOff = "week_weekend_off"
        case snoozed
        case heldCall = "held_call"
        case heldMeeting = "held_meeting"
        case heldMeetingLong = "held_meeting_long"
        case outsideHours = "outside_hours"
        case sessionRest = "session_rest"
        case sessionCelebrating = "session_celebrating"

        var title: String {
            switch self {
            case .weekWed: "Wed 7 Jan: Sun missed, Mon and Tue done, today not done yet, Thu-Sat upcoming"
            case .weekWeekendOff: "Weekend locks off: Sun and Sat off, Mon-Fri done"
            case .snoozed: "Lock due 3:05 PM snoozed (free, 15 min) at 3:10 PM, three minutes later"
            case .heldCall: "Lock due 3:05 PM held by a live call"
            case .heldMeeting: "Lock due 3:05 PM held by the calendar meeting \u{201C}Design review\u{201D} (title quoted)"
            case .heldMeetingLong: "Lock due 3:05 PM held by a calendar meeting whose title is too long to quote (generic sentence)"
            case .outsideHours: "Fri 9:30 PM, after the 9 AM to 9 PM active hours"
            case .sessionRest: "Session running, rest after the first station"
            case .sessionCelebrating: "Celebration (session complete, kiosk still locked)"
            }
        }

        var mode: MenuBarHeroModel.Mode {
            switch self {
            case .weekWed, .weekWeekendOff: .countdown
            case .snoozed: .snoozed
            case .heldCall, .heldMeeting, .heldMeetingLong: .heldForCall
            case .outsideHours: .outsideHours
            case .sessionRest, .sessionCelebrating: .session
            }
        }

        @MainActor
        func fixture() async throws -> CoordinatorFixture {
            typealias S = SnapshotScenario
            switch self {
            case .weekWed:
                // No anchor yet today; a snack ended 14:20, so the next reset (the anchor) is at 16:20.
                var profile = S.fridayProfile()
                profile.history = profile.history.filter { $0.date < at(0, 0, day: 7) }
                return try await S.countdownFixture(sessionEnded: at(14, 20, day: 7), now: at(15, 10, day: 7), profile: profile)
            case .weekWeekendOff:
                var profile = S.fridayProfile()
                profile.activeHours.enableWeekendLocks = false
                return try await S.countdownFixture(sessionEnded: S.friday(13, 57), now: S.friday(15, 10), profile: profile)
            case .snoozed:
                let f = try S.fridayFixture(hour: 15, minute: 10, lastSessionEndedAt: S.friday(13, 5))
                f.coordinator.startSession(kind: .anchor)
                try #require(f.coordinator.requestSnooze(request: .freeOrDebtSnooze).granted)
                f.clock.now = S.friday(15, 13)
                await f.coordinator.evaluateSchedulerTick()
                return f
            case .heldCall:
                let f = try S.fridayFixture(hour: 15, minute: 10, lastSessionEndedAt: S.friday(13, 5))
                f.callDetector.status = ActiveCallStatus(isMicrophoneActive: true)
                await f.coordinator.evaluateSchedulerTick()
                return f
            case .heldMeeting, .heldMeetingLong:
                let f = try S.fridayFixture(hour: 15, minute: 10, lastSessionEndedAt: S.friday(13, 5))
                let title = self == .heldMeeting ? "Design review" : "Customer call \u{2013} Acme renewal and pricing review"
                f.callDetector.status = ActiveCallStatus(isInCalendarMeeting: true, activeMeetingTitle: title)
                await f.coordinator.evaluateSchedulerTick()
                return f
            case .outsideHours:
                let f = try S.fridayFixture(hour: 21, minute: 30, lastSessionEndedAt: S.friday(20, 40))
                await f.coordinator.evaluateSchedulerTick()
                return f
            case .sessionRest:
                let f = try S.fridayFixture(hour: 15, minute: 10, lastSessionEndedAt: S.friday(13, 57))
                try await S.startLockedSession(f, kind: .anchor)
                S.completeCurrentWork(f)
                try #require(f.coordinator.stationPhase == .rest)
                S.tickRest(f, seconds: 9)
                return f
            case .sessionCelebrating:
                let f = try S.fridayFixture(
                    hour: 15, minute: 10, lastSessionEndedAt: S.friday(13, 57), celebrationDuration: .seconds(3600)
                )
                _ = try await S.reachCelebration(f)
                return f
            }
        }
    }

    @Test("Menu bar: week, snooze, call, off-hours and session states (light + dark)", arguments: PopoverState.allCases)
    func menuBarState(_ state: PopoverState) async throws {
        let f = try await state.fixture()
        defer { f.cleanup() }
        #expect(MenuBarHeroModel(coordinator: f.coordinator, locale: Self.locale).mode == state.mode)
        try Self.renderPopover(f, file: "menubar_\(state.rawValue)", state: "\(state.title); \(f.coordinator.menuBarStatusSubtitle)")
    }

    // MARK: - Status item

    static func renderStatusItem(_ f: CoordinatorFixture, name: String, state: String) throws {
        for (appearance, backdrop) in [(SnapshotAppearance.light, 0.95), (SnapshotAppearance.dark, 0.16)] {
            let label = ZStack {
                Color(white: backdrop)
                MenuBarStatusLabel(coordinator: f.coordinator)
                    .font(.system(size: 13, weight: .medium))
            }
            try SnapshotRenderer.render(
                label,
                file: "statusitem_\(name)_\(appearance.suffix)",
                surface: "MenuBarStatusLabel",
                state: state,
                size: Self.statusItemSize,
                appearance: appearance.name,
                notes: "Status item over an explicit \(appearance.suffix) menu-bar backdrop; wedge volt on dark, olive on light.",
                motion: .frozen(referenceDate: Self.fixtureNow)
            )
        }
    }

    @Test("Status item: idle countdown, heads-up, paused, held for a call, call cooldown (light + dark backdrops)")
    func statusItem() async throws {
        // The last session ended 08:54, before the 09:00 window opened, so the countdown to 10:54 began at 09:00:
        // at 10:30 the wedge is 90 of 114 min full, as in the running app.
        let idle = try CoordinatorFixture.make(now: at(9, 0), lastSessionEndedAt: Self.fixtureNow.addingTimeInterval(-96 * 60))
        defer { idle.cleanup() }
        await idle.coordinator.evaluateSchedulerTick()
        idle.clock.now = Self.fixtureNow
        await idle.coordinator.evaluateSchedulerTick()
        try #require(idle.coordinator.scheduleDecision.action == LockAction.none)
        #expect(idle.coordinator.countdownStartedAt == at(9, 0))
        try Self.renderStatusItem(idle, name: "idle", state: "Countdown 24m")

        // First tick at the full 2:00 lead (36 s earlier) so the heads-up counts as seen and the guard floor stays unarmed.
        let headsUp = try CoordinatorFixture.make(
            now: Self.fixtureNow.addingTimeInterval(-36),
            lastSessionEndedAt: Self.fixtureNow.addingTimeInterval(-(120 * 60 - 84))
        )
        defer { headsUp.cleanup() }
        await headsUp.coordinator.evaluateSchedulerTick()
        headsUp.clock.now = Self.fixtureNow
        await headsUp.coordinator.evaluateSchedulerTick()
        try #require(headsUp.coordinator.scheduleDecision.action == .headsUp)
        try Self.renderStatusItem(headsUp, name: "headsup", state: "Heads-up 1:24, coral wedge")

        let paused = try CoordinatorFixture.make(lastSessionEndedAt: Self.fixtureNow.addingTimeInterval(-73 * 60))
        defer { paused.cleanup() }
        try #require(paused.coordinator.pauseScheduling())
        try #require(paused.coordinator.pausedUntil != nil)
        try Self.renderStatusItem(paused, name: "paused", state: "Paused, held wedge")

        // Overdue during a live call: held. Then the call ends 30 s ago: back in 2 minutes, coral.
        let call = try CoordinatorFixture.make(lastSessionEndedAt: Self.fixtureNow.addingTimeInterval(-125 * 60))
        defer { call.cleanup() }
        func title() -> String { MenuBarStatusItemModel(hero: MenuBarHeroModel(coordinator: call.coordinator, locale: Self.locale)).title }
        call.callDetector.status = ActiveCallStatus(isMicrophoneActive: true)
        await call.coordinator.evaluateSchedulerTick()
        try #require(title() == "Call")
        try Self.renderStatusItem(call, name: "held_call", state: "Held for a live call: 'Call', held wedge")
        call.callDetector.status = ActiveCallStatus(lastCallEndedAt: Self.fixtureNow.addingTimeInterval(-30))
        await call.coordinator.evaluateSchedulerTick()
        try #require(title() == "2m")
        try Self.renderStatusItem(call, name: "call_cooldown", state: "Call over 30 s ago: '2m', coral wedge a quarter gone")
    }

    // MARK: - Preferences

    @Test("Preferences: Sensors & audio with sensor diagnostics on (dark)")
    func preferencesSensorDiagnostics() async throws {
        let f = try SnapshotScenario.fridayFixture(
            hour: 15, minute: 10,
            lastSessionEndedAt: SnapshotScenario.friday(13, 57),
            preferences: CaliLockAppPreferences(showSensorDiagnostics: true)
        )
        defer { f.cleanup() }
        await f.coordinator.evaluateSchedulerTick()
        try #require(f.coordinator.preferences.showSensorDiagnostics)

        try SnapshotRenderer.render(
            PreferencesView(coordinator: f.coordinator, initialTab: .sensorsAndAudio),
            file: "prefs_sensors_diagnostics_dark",
            surface: "PreferencesView",
            state: "Sensors & audio tab, \u{201C}Show sensor diagnostics\u{201D} on",
            size: Self.diagnosticsSize,
            appearance: .darkAqua,
            notes: "640x1400 so the whole Camera & Apple Watch section is visible. Fixture clock Fri 2026-01-09 UTC.",
            motion: SnapshotScenario.frozen(f)
        )
    }
}

// MARK: - Always-run menu bar checks (in memory)

@Suite("Menu bar week strip and countdown", .serialized)
@MainActor
struct MenuBarMeasurements {
    /// A cramped chip strip or a today halo drawn off its dot reads as broken: every day keeps one mark, the marks
    /// sit on one pitch and one centre line, and today's mark shares its column's centre, whether today is still to do
    /// (halo alone) or done (halo around a dot).
    @Test("Week strip: day marks on one pitch, today's mark centred on its day")
    func weekStrip() throws {
        // Still to do today; this one is the component_weekstrip.png render.
        try expectMarksCentred(
            [(.done, false), (.missed, false), (.today, true), (.upcoming, false), (.off, false), (.done, true)],
            writing: "component_weekstrip.png"
        )
        // A full week with today done.
        try expectMarksCentred([(.done, false), (.missed, false), (.done, false), (.done, true), (.upcoming, false), (.upcoming, false), (.off, false)])
    }

    private func expectMarksCentred(_ states: [(WeekStripDay.State, Bool)], writing file: String? = nil) throws {
        let days = states.enumerated().map { i, day in
            WeekStripDay(
                date: Date(timeIntervalSinceReferenceDate: Double(i) * 86_400),
                letter: ["S", "M", "T", "W", "T", "F", "S"][i], state: day.0, isToday: day.1
            )
        }
        let rep = try SnapshotRenderer.bitmap(
            MenuBarWeekStrip(model: WeekStripModel(days: days)).padding(12).background(Color.black), appearance: .darkAqua
        )
        if let file, let directory = SnapshotOutput.directory {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try #require(rep.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(file))
        }

        // Ink-weighted centre of each day's column, above the initials (2x pixels; the strip starts 12 pt in).
        let pitch = Int(MenuBarWeekStrip.pitch * 2)
        let marks = days.indices.map { i in
            var (ink, x, y) = (0.0, 0.0, 0.0)
            for px in 24 + i * pitch ..< 24 + (i + 1) * pitch {
                for py in 20..<60 {
                    let c = rep.colorAt(x: px, y: py) ?? .black
                    let w = Double(max(c.redComponent, c.greenComponent, c.blueComponent))
                    (ink, x, y) = (ink + w, x + w * (Double(px) + 0.5), y + w * (Double(py) + 0.5))
                }
            }
            return (x: x / ink, y: y / ink)
        }
        for (i, mark) in marks.enumerated() {
            let column = (x: 24 + (Double(i) + 0.5) * Double(pitch), y: marks[0].y)
            #expect(
                abs(mark.x - column.x) <= 0.5 && abs(mark.y - column.y) <= 0.5,
                "day \(i) (\(days[i].state)\(days[i].isToday ? ", today" : "")) mark centre \(mark) is off its column \(column)"
            )
        }
    }

    @Test("Pause then resume with the trigger unchanged keeps the countdown's start")
    func pauseAndResumeKeepCountdownStart() async throws {
        let f = try await MenuBarSnapshotCases.pausedAndResumedFixture()
        defer { f.cleanup() }
        try #require(f.coordinator.scheduleDecision.nextTriggerDate == SnapshotScenario.friday(15, 57))
        #expect(f.coordinator.countdownStartedAt == SnapshotScenario.friday(13, 57))
    }
}
