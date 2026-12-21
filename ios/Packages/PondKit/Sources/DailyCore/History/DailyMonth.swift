import Foundation
import PondCore

/// A month of the Gregorian calendar, the unit the history calendar pages through.
public struct DailyMonthID: Hashable, Comparable, Sendable {
    /// The year, 1 to 9999.
    public let year: Int
    /// The month, 1 to 12.
    public let month: Int

    /// The month with these numbers, or nil when they do not name one.
    public init?(year: Int, month: Int) {
        guard (1...9999).contains(year), (1...12).contains(month) else { return nil }
        self.year = year
        self.month = month
    }

    /// The month `day` is in. Numbers outside a real date are pulled to the nearest month.
    public init(containing day: DayStamp) {
        year = min(max(day.year, 1), 9999)
        month = min(max(day.month, 1), 12)
    }

    /// The month before this one; the first month there is stays itself.
    public var previous: DailyMonthID {
        DailyMonthID(year: month == 1 ? year - 1 : year, month: month == 1 ? 12 : month - 1) ?? self
    }

    /// The month after this one; the last month there is stays itself.
    public var next: DailyMonthID {
        DailyMonthID(year: month == 12 ? year + 1 : year, month: month == 12 ? 1 : month + 1) ?? self
    }

    /// Whether `lhs` is an earlier month than `rhs`: by year, then by month.
    public static func < (lhs: DailyMonthID, rhs: DailyMonthID) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }

    /// The first day of the month.
    var firstDay: DayStamp {
        DayStamp(year: year, month: month, day: 1)
    }

    /// How many days the month has.
    var numberOfDays: Int {
        switch month {
        case 2: return year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }
}

/// One month of the history calendar: rows of weeks, each day marked with who posted.
public struct DailyMonth: Equatable, Sendable {
    /// What a day's cell shows.
    public enum Mark: Equatable, Sendable {
        /// Both posted.
        case both
        /// Only you posted.
        case mineOnly
        /// Only the partner posted; their photo stays locked.
        case theirsOnly
        /// The round opened and nobody posted.
        case neither
        /// The day's round has not opened yet.
        case ahead
        /// The open round, in which nobody has posted yet: neither missed nor done.
        case underway
        /// A day before the space's first Ripple: not a round at all, and no gap in a run.
        case notARound

        /// Whether the cell shows only its number: a day with no round behind it yet.
        public var isNumberOnly: Bool {
            switch self {
            case .ahead, .underway, .notARound: return true
            case .both, .mineOnly, .theirsOnly, .neither: return false
            }
        }
    }

    /// One day in the grid.
    public struct Cell: Equatable, Sendable, Identifiable {
        /// The day.
        public let day: DayStamp
        /// Who posted on it.
        public let mark: Mark
        /// The day identifies the cell.
        public var id: DayStamp { day }

        /// The cell of `day` showing `mark`.
        public init(day: DayStamp, mark: Mark) {
            self.day = day
            self.mark = mark
        }
    }

    /// Which month this is.
    public let id: DailyMonthID

    /// The weeks, top to bottom. Every row has seven places, in the order of the week; a
    /// place is nil where the row reaches outside the month, before the 1st and after the
    /// last day. There are as many rows as the month needs, four to six.
    public let weeks: [[Cell?]]

    /// The grid of `id`, marked from `days` (as `DailyHistory.days` gives them).
    ///
    /// Days after `openDay`, the day of the open round, are `ahead`; other days without an
    /// entry are `neither`.
    ///
    /// The first weekday rule: a row starts on `calendar.firstWeekday` (1 is Sunday, 2 is
    /// Monday), which follows the phone's region. That number is the only thing read from
    /// `calendar`. The days themselves are always Gregorian, as `DayStamp` is, even when the
    /// phone uses another calendar.
    public init(_ id: DailyMonthID, days: [DailyDay], openDay: DayStamp, calendar: Calendar) {
        self.init(id, days: days, openDay: openDay, firstWeekday: calendar.firstWeekday)
    }

    /// The grid of `id` as the history screen draws it, which also knows when the space's
    /// Ripple began: as `init(_:days:openDay:calendar:)`, and in addition a day before
    /// `firstDay` that nobody posted on is `notARound`, and `openDay` is `underway` while
    /// nobody has posted in it. Nil `firstDay`: the first round is not known, and every day up
    /// to `openDay` is a round.
    public init(_ id: DailyMonthID, days: [DailyDay], openDay: DayStamp, firstDay: DayStamp?, calendar: Calendar) {
        self.init(id, days: days, openDay: openDay, firstWeekday: calendar.firstWeekday, firstDay: firstDay, marksUnderway: true)
    }

    /// The grid with rows starting on `firstWeekday`. A number outside 1 to 7 wraps around.
    init(
        _ id: DailyMonthID, days: [DailyDay], openDay: DayStamp, firstWeekday: Int, firstDay: DayStamp? = nil,
        marksUnderway: Bool = false
    ) {
        self.id = id
        let rule = DailyMarks(days: days, openDay: openDay, firstDay: firstDay, marksUnderway: marksUnderway)
        let firstWeekday = (firstWeekday % 7 + 6) % 7 + 1
        let leadingBlanks = (id.firstDay.weekday - firstWeekday + 7) % 7

        var places = [Cell?](repeating: nil, count: leadingBlanks)
        for offset in 0..<id.numberOfDays {
            let day = id.firstDay.adding(days: offset)
            places.append(Cell(day: day, mark: rule.mark(day)))
        }
        places += [Cell?](repeating: nil, count: (7 - places.count % 7) % 7)
        weeks = stride(from: 0, to: places.count, by: 7).map { Array(places[$0..<$0 + 7]) }
    }
}

/// How one day's cell is marked, shared by the month grid and the week strip.
struct DailyMarks {
    let statusByDay: [DayStamp: DailyDay.Status]
    let openDay: DayStamp
    let firstDay: DayStamp?
    let marksUnderway: Bool

    init(days: [DailyDay], openDay: DayStamp, firstDay: DayStamp?, marksUnderway: Bool) {
        statusByDay = Dictionary(days.map { ($0.day, $0.status) }, uniquingKeysWith: { first, _ in first })
        self.openDay = openDay
        self.firstDay = firstDay
        self.marksUnderway = marksUnderway
    }

    func mark(_ day: DayStamp) -> DailyMonth.Mark {
        if day > openDay { return .ahead }
        let status = statusByDay[day]
        switch status {
        case .both: return .both
        case .mineOnly: return .mineOnly
        case .theirsOnly: return .theirsOnly
        case .neither, nil:
            if let firstDay, day < firstDay { return .notARound }
            if marksUnderway, day == openDay { return .underway }
            return .neither
        }
    }
}
