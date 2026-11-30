import CaliLockCore
import Foundation

/// Screens reachable directly from a launch argument, for the simulator and screenshots:
/// `-CaliDemoScreen today|ladder|ledger|settings|shield|choose|work|rest|finish`.
public enum DemoScreen: String, CaseIterable, Sendable {
    case today, ladder, ledger, settings, shield, choose, work, rest, finish
}

/// Demo mode: a seeded "Day 9" profile, a pinned clock and fake Screen Time, camera and CloudKit.
///
/// It turns on with `-CaliDemo`, with `-CaliDemoScreen <screen>`, or automatically on the simulator, where
/// FamilyControls authorization and the camera are unavailable.
public struct DemoConfiguration: Sendable, Equatable {
    public let isEnabled: Bool
    public let screen: DemoScreen?

    public init(isEnabled: Bool, screen: DemoScreen?) {
        self.isEnabled = isEnabled
        self.screen = screen
    }

    public static func parse(arguments: [String], isSimulator: Bool) -> DemoConfiguration {
        var screen: DemoScreen?
        if let index = arguments.firstIndex(of: "-CaliDemoScreen"), index + 1 < arguments.count {
            screen = DemoScreen(rawValue: arguments[index + 1].lowercased())
        }
        let enabled = isSimulator || screen != nil || arguments.contains("-CaliDemo")
        return DemoConfiguration(isEnabled: enabled, screen: screen)
    }

    public static var current: DemoConfiguration {
        #if targetEnvironment(simulator)
        let simulator = true
        #else
        let simulator = false
        #endif
        return parse(arguments: ProcessInfo.processInfo.arguments, isSimulator: simulator)
    }

    /// The pinned demo time: today at 14:58, 42 minutes before the next snack.
    public static func pinnedNow(calendar: Calendar, reference: Date = Date()) -> Date {
        calendar.date(bySettingHour: 14, minute: 58, second: 0, of: reference) ?? reference
    }

    /// Day 9 of Ignition: seven completed days out of the last ten, 4 minutes of debt, a 09:40 anchor and an 11:40
    /// snack done today, a 13:40 snack borrowed against during a call. The last session ended at 13:40, so the
    /// next snack is due at 15:40.
    public static func seededProfile(
        now: Date,
        calendar: Calendar,
        includeToday: Bool = true
    ) -> (profile: UserProgressionProfile, lastSessionEndedAt: Date?) {
        let today = calendar.startOfDay(for: now)
        func at(_ dayOffset: Int, _ hour: Int, _ minute: Int) -> Date {
            let day = calendar.date(byAdding: .day, value: dayOffset, to: today) ?? today
            return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
        }
        let floor = ["dead_bug_t1", "glute_bridge_t2", "dead_bug_t1", "glute_bridge_t2", "squat_box_t1"]
        let standing = ["hinge_standing_t1", "march_shoulder_rolls_t1", "squat_box_t1", "hinge_standing_t1", "march_shoulder_rolls_t1"]
        var history: [SessionLogEntry] = []

        let catalog = try? CalisthenicsCatalog.loadBundled()
        let upper = ["pushup_wall_t1", "wall_angels_t1", "pushup_wall_t1", "wall_angels_t1", "pushup_wall_t1"]
        func anchor(_ date: Date, ids: [String], seconds: Int = 300, form: Double, rpe: Int, snoozes: Int = 0) -> SessionLogEntry {
            // Patterns follow the exercises, so ProgressionEngine's 48-hour rotation sees a realistic history.
            let patterns = Array(Set(ids.compactMap { catalog?.exercise(withID: $0)?.pattern })).sorted { $0.rawValue < $1.rawValue }
            return SessionLogEntry(
                date: date, kind: .anchor, stageAtSession: .ignition, exerciseIds: ids,
                patternsWorked: patterns, durationSeconds: seconds, completed: true,
                averageFormScore: form, averageFusedScore: form, reportedRPE: rpe, snoozeCountBeforeCompletion: snoozes
            )
        }
        func borrow(_ date: Date, reason: String) -> SessionLogEntry {
            SessionLogEntry(
                date: date, kind: .anchor, stageAtSession: .ignition, exerciseIds: [], patternsWorked: [],
                durationSeconds: 0, completed: false, averageFormScore: 0, averageFusedScore: 0,
                snoozeCountBeforeCompletion: 1, overrideReason: reason
            )
        }

        // Days 1–8 (offsets −8…−1): six anchors, two missed days.
        let pastDays: [(offset: Int, form: Double, rpe: Int, seconds: Int)] = [
            (-8, 0.84, 6, 300), (-7, 0.86, 7, 300), (-5, 0.88, 6, 300),
            (-4, 0.87, 6, 300), (-2, 0.90, 6, 300), (-1, 0.89, 6, 420)
        ]
        for (index, day) in pastDays.enumerated() {
            // The last two days trained the upper body, so today's anchor rotates to legs, hips and core.
            let ids = day.offset >= -2 ? upper : (index.isMultiple(of: 2) ? floor : standing)
            history.append(anchor(at(day.offset, 9, 40), ids: ids,
                                  seconds: day.seconds, form: day.form, rpe: day.rpe, snoozes: day.offset == -7 ? 1 : 0))
            history.append(SessionLogEntry(
                date: at(day.offset, 12, 10), kind: .exerciseSnack, stageAtSession: .ignition,
                exerciseIds: ["march_shoulder_rolls_t1"], patternsWorked: [.cardioMobility], durationSeconds: 60,
                averageFormScore: 0.9, averageFusedScore: 0.9
            ))
        }
        history.append(borrow(at(-3, 16, 5), reason: "deploy"))

        guard includeToday else {
            return (UserProgressionProfile(currentStage: .ignition, startedAt: at(-8, 8, 0), exerciseDebtMinutes: 4, history: history), nil)
        }

        // Today.
        history.append(anchor(at(0, 9, 40), ids: floor, form: 0.91, rpe: 6))
        history.append(SessionLogEntry(
            date: at(0, 11, 40), kind: .exerciseSnack, stageAtSession: .ignition,
            exerciseIds: ["march_shoulder_rolls_t1"], patternsWorked: [.cardioMobility], durationSeconds: 60,
            averageFormScore: 0.93, averageFusedScore: 0.93
        ))
        history.append(borrow(at(0, 13, 40), reason: "call"))

        let profile = UserProgressionProfile(
            currentStage: .ignition,
            startedAt: at(-8, 8, 0),
            exerciseDebtMinutes: 4,
            history: history
        )
        return (profile, at(0, 13, 40))
    }
}
