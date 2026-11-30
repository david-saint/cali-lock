import CaliLockCore
import Foundation

enum Fixture {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Monday 30 November 2026 at `hour:minute` UTC.
    static func date(hour: Int, minute: Int = 0, day: Int = 30) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    static let catalog: CalisthenicsCatalog = try! CalisthenicsCatalog.loadBundled()

    static func profile(debt: Int = 0, stage: ProgressionStage = .ignition) -> UserProgressionProfile {
        UserProgressionProfile(
            currentStage: stage,
            startedAt: date(hour: 8, day: 22),
            exerciseDebtMinutes: debt
        )
    }

    static func isolatedDefaults() -> UserDefaults {
        let name = "calilock.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}
