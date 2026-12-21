import Foundation
import PondCore

/// When a space's Ripple began: the day of its first round.
///
/// Moments are worked out on the phones (PLAN E3), so no server says when a new space's first
/// one is. The first phone to open Ripple writes the day of the next moment from then into a
/// shared record that is written once (`Daily.starts`), and the server keeps the first write,
/// so both phones agree. Before that day there are no rounds: nobody has missed anything, the
/// root says the first Ripple is still to come, and the calendar draws those days as numbers
/// only.
public struct DailyStart: Codable, Equatable, Sendable {
    /// The first round's day, `YYYY-MM-DD` in the space's calendar.
    public var day: String

    /// A start on `day`.
    public init(day: DayStamp) {
        self.day = Daily.key(for: day)
    }

    /// The day, or nil when the stored text is not a day.
    public var firstDay: DayStamp? {
        Daily.day(fromKey: day)
    }

    /// The start a phone writes at `now`: the day of the next round to open. The round open at
    /// `now`, if any, is already under way and is not the first: it would start the couple
    /// with a round that is late or missed.
    public static func next(at now: Date, schedule: DailySchedule) -> DailyStart {
        DailyStart(day: schedule.openRound(at: now).day.adding(days: 1))
    }
}
