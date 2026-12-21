import Foundation
import PondCore

/// The calendar dates a log uses, as "2026-12-20" text.
///
/// All of it is Gregorian. A date here is a day on the wall calendar, with no time and no zone.
public enum LiftCalendar {
    /// The calendar day an instant falls on in a time zone: what "today" means for a session's date.
    /// The same rule as the rest of Pond (`DayStamp`).
    public static func dayText(for instant: Date, in timeZone: TimeZone) -> String {
        DayStamp(instant, in: timeZone).description
    }

    /// The first and last calendar day of a program week, counted from the day week 1 starts.
    ///
    /// Week 0 runs from `start` for seven days, week 1 the seven after, and so on. Nil when
    /// `week` is not one of the program's sixteen, when `start` is not a real date written as
    /// "2026-12-21", or when the week would run past the year 9999.
    public static func dates(ofWeek week: Int, start: String) -> WeekDates? {
        guard (0..<Program.weekCount).contains(week) else { return nil }
        guard let first = adding(days: week * 7, to: start), let last = adding(days: week * 7 + 6, to: start) else { return nil }
        return WeekDates(first: first, last: last)
    }

    /// Whether text is a real date written as "2026-12-21".
    public static func isDate(_ text: String) -> Bool {
        adding(days: 0, to: text) != nil
    }

    /// The date a number of days after another. Days on the calendar, so a clock change or a year's end makes no difference.
    /// Nil when either date cannot be written as "2026-12-21".
    static func adding(days: Int, to date: String) -> String? {
        let digits = date.split(separator: "-", omittingEmptySubsequences: false)
        guard digits.count == 3, digits[0].count == 4, digits[1].count == 2, digits[2].count == 2,
              digits.allSatisfy({ $0.allSatisfy(\.isASCIIDigit) }),
              let year = Int(digits[0]), let month = Int(digits[1]), let day = Int(digits[2]) else { return nil }
        // Calendar days carry no zone, so the arithmetic is done in UTC, where every day has 24 hours.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let noon = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)),
              dayText(for: noon, in: .gmt) == date,
              let moved = calendar.date(byAdding: .day, value: days, to: noon) else { return nil }
        let text = dayText(for: moved, in: .gmt)
        // A year past 9999 takes five digits, which is no longer a date this type reads.
        return text.count == date.count ? text : nil
    }
}

/// The calendar days a program week covers.
public struct WeekDates: Equatable, Sendable {
    /// The week's first day, "2026-12-21".
    public let first: String
    /// The week's seventh day.
    public let last: String
}
