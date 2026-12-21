import Foundation
import PondCore

/// The minute a day's moment fell on, written down once for the space when that day's round
/// opened or was about to (`Daily.moments`, keyed by the day).
///
/// A day's moment is worked out from the couple's window (`DailyMoment`) only until it is
/// fixed. Once a phone has seen the round open, or the moment is within the hour, or a window
/// change is made, the minute is written with the rule "once": the first write is kept, a
/// different one is refused, and nothing ever rewrites it. So a change of window, on either
/// phone, at any time, moves only days whose moment is still more than an hour away.
public struct DailyFixedMoment: Codable, Equatable, Sendable {
    /// Minutes after midnight on a clock in the space's time zone, as `DailyWindow` counts.
    public var minute: Int

    public init(minute: Int) {
        self.minute = minute
    }

    /// Whether the minute is one of a day. A record that is not is ignored, on its own: the
    /// day's moment is then worked out from the window, as it was before.
    public var isValid: Bool {
        (0..<DailyWindow.minutesInDay).contains(minute)
    }

    /// Whether a record for `day`, written at `writtenAt` (the server's time once it is on
    /// the server), counts. A phone fixes a day only when its moment is within the hour, so
    /// never earlier than the start of the day before: a record written before that (by a
    /// phone whose clock ran ahead) is ignored for good, and the window decides that day.
    ///
    /// The reader's own clock plays no part. A phone whose clock runs a day or more behind so
    /// still reads the moment the server holds, and shows the time its partner sees.
    public static func counts(for day: DayStamp, writtenAt: Date, in zone: TimeZone) -> Bool {
        writtenAt >= WallClock.instant(day: day.adding(days: -1), minute: 0, in: zone)
    }
}
