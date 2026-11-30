import CaliLockCore
@testable import CaliLockMacKit
import Foundation
import SwiftUI
import Testing

/// Preferences copy that depends on which optional gear is switched on.
@Suite("Preferences tabs")
@MainActor
struct PreferencesTabTests {
    @Test func tendonPrepFootnoteFollowsTheGearSwitches() {
        func note(_ bar: Bool, _ bars: Bool, unlocked: Bool) -> String {
            EquipmentPreferencesTab.tendonPrepFootnote(UserEquipmentConfig(hasPullUpBar: bar, hasParallettes: bars), unlocked: unlocked)
        }
        let waiting = "Tendons adapt more slowly than muscle, so those moves wait six weeks."
        for (bar, bars) in [(false, false), (true, false), (false, true), (true, true)] {
            #expect(note(bar, bars, unlocked: false) == waiting)
        }
        #expect(note(false, false, unlocked: true) == "Pull-up bar and parallette moves join your circuits once you turn them on below.")
        #expect(note(true, false, unlocked: true) == "Parallette moves join your circuits once you turn them on below.")
        #expect(note(false, true, unlocked: true) == "Pull-up bar moves join your circuits once you turn it on below.")
        #expect(note(true, true, unlocked: true) == "Your pull-up bar and parallette moves are in your circuits.")
    }

    @Test("Schedule time picker preserves 1-minute precision, clamps bounds, and stays DST-safe")
    func scheduleTimePickerWallClockConversion() throws {
        var calendar = Calendar(identifier: .gregorian)
        let ny = try #require(TimeZone(identifier: "America/New_York"))
        calendar.timeZone = ny

        let springForwardRef = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 15, minute: 10))
        )
        let fallBackRef = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 11, day: 1, hour: 15, minute: 10))
        )

        // Exact 1-minute precision across both DST transition days (no ±1h drift).
        for reference in [springForwardRef, fallBackRef] {
            for minute in [0, 1, 8 * 60 + 37, 9 * 60, 12 * 60 + 45, 21 * 60 + 3, 1439] {
                let date = SchedulePreferencesTab.wallClockDate(
                    forMinuteOfDay: minute,
                    reference: reference,
                    calendar: calendar
                )
                let roundTripped = SchedulePreferencesTab.minuteOfDay(from: date, calendar: calendar)
                #expect(roundTripped == minute, "Expected \(minute), got \(roundTripped) for ref \(reference)")
            }
        }

        // Out-of-range inputs clamp cleanly into 0...1439.
        let low = SchedulePreferencesTab.wallClockDate(forMinuteOfDay: -30, reference: springForwardRef, calendar: calendar)
        let high = SchedulePreferencesTab.wallClockDate(forMinuteOfDay: 2000, reference: springForwardRef, calendar: calendar)
        #expect(SchedulePreferencesTab.minuteOfDay(from: low, calendar: calendar) == 0)
        #expect(SchedulePreferencesTab.minuteOfDay(from: high, calendar: calendar) == 1439)
    }

    @Test("The voice status line reads AudioCoach's summary once for its words and colour")
    func voiceStatusWordsAndAccent() {
        var gemini = AudioCoachConfiguration()
        gemini.provider = .gemini
        gemini.geminiVoice = "Kore"
        let cases: [(String, String, Color)] = [
            ("Disabled", "Voice coaching is off", DirectionCTheme.boneSecondary),
            ("Ready · On-Device", "Using the on-device voice", DirectionCTheme.volt),
            ("Ready · Gemini (gemini-3.8-flash-tts)", "Using Gemini · Kore", DirectionCTheme.volt),
            ("Fallback: On-Device (Gemini key not set)", "Using the on-device voice until you add your Gemini key", DirectionCTheme.boneSecondary),
            ("Gemini key not set", "Add your Gemini key to hear the coach", DirectionCTheme.coral),
            ("Gemini unavailable (timeout)", "Gemini unavailable (timeout)", DirectionCTheme.coral),
            ("Fallback: On-Device (HTTP 500)", "Fallback: on-device (HTTP 500)", DirectionCTheme.coral),
            ("Synthesizing via Gemini…", "Synthesizing via Gemini…", DirectionCTheme.volt),
        ]
        for (summary, text, accent) in cases {
            let status = VoiceStatus(summary: summary)
            #expect(status.text(gemini) == text, "\(summary)")
            #expect(status.accent == accent, "\(summary)")
        }
    }

    @Test("History names a recovery-phrase unlock under the current and the legacy logged reason")
    func historyRendersBothRecoveryPhraseReasons() {
        for reason in [KioskLockController.recoveryPhraseEscapeReason, KioskLockController.legacyRecoveryPhraseEscapeReason] {
            let entry = SessionLogEntry(
                date: Date(timeIntervalSince1970: 0), kind: .anchor, stageAtSession: .ignition, exerciseIds: [],
                patternsWorked: [], durationSeconds: 0, completed: false, usedEmergencyOverride: true, overrideReason: reason
            )
            #expect(SessionHistoryRow(entry: entry, calendar: Calendar(identifier: .gregorian)).reasonText == "Recovery phrase", "\(reason)")
        }
    }
}
