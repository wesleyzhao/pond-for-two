import Foundation

/// How the time of a note or an answer is written, by how long ago it was made: the nearer,
/// the shorter. The days are the couple's days, so both phones write the same thing.
public enum StampStyle: Hashable, Sendable {
    /// Made today: "2:41 PM".
    case time
    /// On one of the six days before today: "Sat 2:10 PM".
    case weekdayAndTime
    /// Earlier, in this year: "Dec 3, 2:10 PM".
    case dateAndTime
    /// In another year: "Dec 3, 2025".
    case dateAndYear

    /// - Parameter zone: the couple's home time zone.
    public init(for date: Date, now: Date, in zone: TimeZone) {
        let day = DayStamp(date, in: zone)
        let today = DayStamp(now, in: zone)
        switch day.days(until: today) {
        case ...0:
            // Also a moment the other phone's clock puts a little ahead of this one's.
            self = .time
        case 1...6:
            self = .weekdayAndTime
        default:
            self = day.year == today.year ? .dateAndTime : .dateAndYear
        }
    }
}

extension StampStyle {
    /// The words for `date` as they stand under a note or beside an answer: "2:41 PM",
    /// "Sat 2:10 PM", "Dec 3, 2:10 PM" or "Dec 3, 2025". A clock time always carries AM or
    /// PM, whatever the phone's own clock setting, because every sentence around it is English.
    public static func text(for date: Date, now: Date, in zone: TimeZone) -> String {
        let base = Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: zone)
        let time = date.formatted(base.hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits))
        switch StampStyle(for: date, now: now, in: zone) {
        case .time:
            return time
        case .weekdayAndTime:
            return "\(date.formatted(base.weekday(.abbreviated))) \(time)"
        case .dateAndTime:
            return "\(date.formatted(base.month(.abbreviated).day())), \(time)"
        case .dateAndYear:
            return date.formatted(base.month(.abbreviated).day().year())
        }
    }
}
