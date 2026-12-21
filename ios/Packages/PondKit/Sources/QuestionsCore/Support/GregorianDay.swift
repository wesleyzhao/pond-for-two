import Foundation
import PondCore

/// Day arithmetic for this module. Every function works on the Gregorian calendar and takes
/// the time zone it means; nothing here reads the phone's current calendar, zone or clock.
enum GregorianDay {
    /// A Gregorian calendar whose days begin and end in `zone`.
    static func calendar(in zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    /// Whether the stamp names a day that exists: February 30 does not, nor does month 13,
    /// nor any day of a year before year 1.
    static func exists(_ day: DayStamp) -> Bool {
        noon(of: day).map { DayStamp($0, in: .gmt) == day } ?? false
    }

    /// The day `count` days after `day` (before it, when `count` is negative), or nil if
    /// `day` does not exist. Months, leap years and year ends are the calendar's.
    static func day(_ day: DayStamp, adding count: Int) -> DayStamp? {
        guard exists(day), let noon = noon(of: day),
              let moved = calendar(in: .gmt).date(byAdding: .day, value: count, to: noon) else { return nil }
        return DayStamp(moved, in: .gmt)
    }

    /// The instant on `day` at which a clock in `zone` reads `minute` minutes after midnight.
    ///
    /// Two days a year the clock does not behave: when it jumps forward, a time inside the
    /// skipped hour is answered with the first instant after the jump; when it falls back, a
    /// time that happens twice is answered with the first of the two. Nil if the day does
    /// not exist, if `minute` is outside 0..<1440, or if `zone` skipped the whole day, as
    /// Samoa skipped December 30, 2011 when it moved across the date line.
    static func instant(on day: DayStamp, minute: Int, in zone: TimeZone) -> Date? {
        let calendar = calendar(in: zone)
        guard exists(day), minutesInADay.contains(minute),
              let start = calendar.date(from: DateComponents(year: day.year, month: day.month, day: day.day)),
              let instant = calendar.nextDate(
                  after: start.addingTimeInterval(-1),
                  matching: DateComponents(hour: minute / 60, minute: minute % 60, second: 0),
                  matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward
              ),
              DayStamp(instant, in: zone) == day else { return nil }
        return instant
    }

    /// The minutes after midnight a clock can show.
    static let minutesInADay = 0..<1440

    /// Noon UTC on `day`: an instant that is on the same day everywhere day arithmetic is done.
    private static func noon(of day: DayStamp) -> Date? {
        calendar(in: .gmt).date(from: DateComponents(year: day.year, month: day.month, day: day.day, hour: 12))
    }
}
