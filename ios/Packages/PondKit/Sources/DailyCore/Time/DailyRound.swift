import Foundation
import PondCore

/// One day's round: the stretch of time in which that day's post can be made.
///
/// A round opens at its day's moment and closes when the next round opens, which is the next
/// day's moment (`DailySchedule.round(on:)` names the one rare exception). So exactly one
/// round is open at any instant and a late post stays possible until the next nudge.
public struct DailyRound: Equatable, Sendable {
    /// The day the round belongs to, in the space's calendar. It is the key of its posts.
    public let day: DayStamp
    /// The day's moment. The round is open from this instant on.
    public let opensAt: Date
    /// When the next round opens. This round is open up to, not including, this instant.
    public let closesAt: Date

    /// A round for `day` open from `opensAt` up to `closesAt`.
    public init(day: DayStamp, opensAt: Date, closesAt: Date) {
        self.day = day
        self.opensAt = opensAt
        self.closesAt = closesAt
    }

    /// Whether a post for this round can be made at `instant`.
    public func isOpen(at instant: Date) -> Bool {
        opensAt <= instant && instant < closesAt
    }
}

extension DailyRound {
    /// How long after the moment a post still counts as on time, in seconds: five minutes.
    public static let onTimeGrace = 300

    /// The longest a day lasts on a clock, in seconds: 26 hours. A day is 24 hours plus
    /// however far the clocks are set back during it. In the zone database's rules for 2026
    /// onward the largest set-back is two hours: Antarctica/Troll goes from 03:00 back to
    /// 01:00 on the last Sunday of October. Everywhere else it is an hour or less. Larger
    /// ones have happened: Antarctica/Casey went back three hours each March from 2018 to
    /// 2023, and has no rule after that.
    static let longestDay = 26 * 3600

    /// A bound on how long a round lasts, in seconds: 50 hours. No honest post is later
    /// than this, so `DailyPost.validate()` refuses a larger `lateBy`.
    ///
    /// Where it comes from: a round opens at its day's moment and closes no later than the
    /// next day's. Take the same clock reading one day on: that is one day of the zone
    /// later, at most `longestDay`. The next moment is later than that reading by no more
    /// than the difference between two minutes of the window, which is less than the
    /// window, and the window is at most the whole day. So a round is shorter than
    /// `longestDay` plus 24 hours. The longest there can be is the widest window in Troll on
    /// that Sunday, a moment at 00:00 and the next at 23:59 on Monday: 49 hours 59 minutes.
    ///
    /// A zone that sets its clocks back further than two hours again would need a larger
    /// `longestDay`; a test reads the machine's zone database to notice.
    public static let longestDuration = longestDay + DailyWindow.minutesInDay * 60

    /// When the five minutes of grace end. `lateBy(takenAt:)` counts whole seconds, so a
    /// photo taken within the second that starts here is still stored as on time.
    public var onTimeUntil: Date {
        opensAt.addingTimeInterval(TimeInterval(Self.onTimeGrace))
    }

    /// What a post taken at `takenAt` stores as `DailyPost.lateBy`: 0 when it was taken
    /// within `onTimeGrace` of the moment (or before it, on a phone whose clock runs
    /// behind), otherwise the whole seconds from the moment to the photo.
    public func lateBy(takenAt: Date) -> Int {
        let seconds = Int(saturating: takenAt.timeIntervalSince(opensAt).rounded(.down))
        return seconds <= Self.onTimeGrace ? 0 : seconds
    }
}
