import Foundation

/// Gregorian UTC calendar in en_US, so fixture dates and clock strings never depend on the machine.
let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    calendar.locale = Locale(identifier: "en_US")
    return calendar
}()

/// `h:m:s` UTC on `day` January 2026; the default day is Monday the 5th, the fixture clock's day.
func at(_ h: Int, _ m: Int, _ s: Int = 0, day: Int = 5) -> Date {
    utc.date(from: DateComponents(year: 2026, month: 1, day: day, hour: h, minute: m, second: s))!
}
