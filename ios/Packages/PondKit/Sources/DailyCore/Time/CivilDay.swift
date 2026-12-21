import Foundation
import PondCore

/// Day arithmetic on the Gregorian calendar, with no clock and no time zone involved.
///
/// Written out instead of asking `Calendar` because both phones must get the same answer and
/// this arithmetic has exactly one. The formulas are the well-known "days from civil" pair
/// (Howard Hinnant, "chrono-Compatible Low-Level Date Algorithms").
///
/// Kept internal: other mini apps extend `DayStamp` too, and two public helpers with one name
/// would clash in the app target.
extension DayStamp {
    /// `dayNumber` of 0001-01-01 and of 9999-12-31, the range a record key can name.
    static let firstDayNumber = -719_162
    static let lastDayNumber = 2_932_896

    /// Whole days from 1970-01-01, which is day 0.
    ///
    /// `DayStamp` accepts any three numbers, so every number is first brought into range: the
    /// year into 1 to 9999, the month into 1 to 12, the day into 1 to 31. A day its month
    /// does not have runs on into the next month, so 2026-02-30 counts as 2 March. The result
    /// is therefore always between `firstDayNumber` and `lastDayNumber`, and no input traps.
    var dayNumber: Int {
        let year = min(max(self.year, 1), 9999)
        let month = min(max(self.month, 1), 12)
        let day = min(max(self.day, 1), 31)
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = shiftedYear / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }

    /// The day that is `dayNumber` whole days from 1970-01-01. A number outside
    /// `firstDayNumber` to `lastDayNumber` gives the first or last day of that range.
    init(dayNumber: Int) {
        let shifted = min(max(dayNumber, Self.firstDayNumber), Self.lastDayNumber) + 719_468
        let era = shifted / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
        self.init(
            year: yearOfEra + era * 400 + (month <= 2 ? 1 : 0),
            month: month,
            day: dayOfYear - (153 * shiftedMonth + 2) / 5 + 1
        )
    }

    /// The day `days` after this one; a negative count goes back. The result stays inside
    /// the years 1 to 9999: going past either end gives the first or last day.
    func adding(days: Int) -> DayStamp {
        let wholeRange = Self.lastDayNumber - Self.firstDayNumber
        return DayStamp(dayNumber: dayNumber + min(max(days, -wholeRange), wholeRange))
    }

    /// Whether this is a day that exists: a year from 1 to 9999, a month from 1 to 12 and a
    /// day that month has in that year.
    var isRealDay: Bool {
        DayStamp(dayNumber: dayNumber) == self
    }

    /// The day of the week, numbered as `Calendar.firstWeekday` numbers it: 1 is Sunday, 7 is
    /// Saturday.
    var weekday: Int {
        // 1970-01-01 was a Thursday, weekday 5.
        let sinceThursday = dayNumber % 7
        return (sinceThursday + 7 + 4) % 7 + 1
    }
}
