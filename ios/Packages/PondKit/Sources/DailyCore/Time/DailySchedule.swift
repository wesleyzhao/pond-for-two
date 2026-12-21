import Foundation
import PondCore

/// Everything that fixes when a couple's moments are: their space, their window, the space's
/// time zone and the days whose moment is already fixed. Both phones hold the same values, so
/// both get the same answers.
public struct DailySchedule: Equatable, Sendable {
    /// The space's id exactly as the server gave it: `Space.id`, never the copy inside an
    /// invite. The moment depends on its exact spelling, capital letters included.
    public let space: String
    /// The couple's window, for the days not fixed yet. An invalid one counts as the default.
    public let window: DailyWindow
    /// The space's time zone, shared in Pond's settings. Never the phone's own zone: a
    /// partner who travels keeps the couple's days and moments.
    public let zone: TimeZone
    /// The minute of each day whose moment is fixed (`DailyFixedMoment`). Those days ignore
    /// the window. A minute outside the day is ignored.
    public let fixed: [DayStamp: Int]

    /// The schedule of `space` with its window, its time zone and its fixed days.
    public init(space: String, window: DailyWindow, zone: TimeZone, fixed: [DayStamp: Int] = [:]) {
        self.space = space
        self.window = window
        self.zone = zone
        self.fixed = fixed
    }

    /// The day it is for the couple at `instant`: the day on a clock in the space's zone.
    public func day(at instant: Date) -> DayStamp {
        WallClock.day(at: instant, in: zone)
    }

    /// The minute of `day`'s moment: the fixed one, otherwise the window's
    /// (`DailyMoment.minute(space:day:window:)`).
    public func minute(on day: DayStamp) -> Int {
        fixedMinute(on: day) ?? DailyMoment.minute(space: space, day: day, window: window)
    }

    /// The minute `day`'s moment is fixed at, if it is.
    public func fixedMinute(on day: DayStamp) -> Int? {
        guard let minute = fixed[day], DailyFixedMoment(minute: minute).isValid else { return nil }
        return minute
    }

    /// The instant of `day`'s moment.
    public func moment(on day: DayStamp) -> Date {
        WallClock.instant(day: day, minute: minute(on: day), in: zone)
    }

    /// `day`'s round: from its moment to the next round's opening.
    ///
    /// The next opening is the next day's moment, with one exception. Where the zone's clock
    /// skips the end of a day, or a whole day, that day's moment lands on the next calendar
    /// day and can come out later than the next day's own. The round before then closes at
    /// the earlier of the two, and the overtaken day's round has no length: it never opens
    /// and nobody can post in it. That keeps exactly one round open at any instant.
    public func round(on day: DayStamp) -> DailyRound {
        let opensAt = moment(on: day)
        let nextOpening = min(moment(on: day.adding(days: 1)), moment(on: day.adding(days: 2)))
        return DailyRound(day: day, opensAt: opensAt, closesAt: max(opensAt, nextOpening))
    }

    /// The round that is open at `instant`: the latest one whose moment has come. Before
    /// today's moment that is still an earlier day's round, normally yesterday's; `closesAt`
    /// of the result is when it closes and the next one opens.
    ///
    /// An instant outside the years 1 to 9999 has no open round; the first or last day's
    /// round is returned and `isOpen(at:)` says no.
    public func openRound(at instant: Date) -> DailyRound {
        var day = day(at: instant)
        // One step back is the usual case: today's moment is still ahead. A second is needed
        // where yesterday's moment landed on today's calendar day and is still ahead too.
        // No clock has skipped more than a day, so a third never is.
        var stepsBack = 0
        while stepsBack < 2, moment(on: day) > instant {
            day = day.adding(days: -1)
            stepsBack += 1
        }
        return round(on: day)
    }

    /// How long before a moment a change of window can still move it (experience 7.1).
    public static let changeNotice: TimeInterval = 3600

    /// How many days back from now a day is still fixed when it was not. A phone that was
    /// closed longer than this leaves the oldest days to be worked out from the window.
    public static let fixingReach = 400

    /// The days to fix now, from the space's first day `first`, with the minute of each: every
    /// day not fixed yet whose moment has come or comes within the hour. With `newWindow`, a
    /// change about to be made, also every day whose moment under the new window would come
    /// within the hour: such a day keeps the time it has now, and the change moves only the
    /// days after it. Never a day more than one day after today, never a day after `limit`,
    /// and never a day in `taken`, which already has a record (one this build ignores, it does
    /// not write over: the rule "once" would refuse it every time).
    public func daysToFix(
        at now: Date, from first: DayStamp, changingTo newWindow: DailyWindow? = nil, taken: Set<DayStamp> = [],
        through limit: DayStamp? = nil
    ) -> [DayStamp: Int] {
        let soon = now.addingTimeInterval(Self.changeNotice)
        let changed = newWindow.map { DailySchedule(space: space, window: $0, zone: zone, fixed: fixed) }
        // Tomorrow at the latest: a moment within the hour is today's or, near midnight, or
        // where the clock skips the end of a day, tomorrow's.
        var last = day(at: now).adding(days: 1)
        if let limit, limit < last { last = limit }
        var day = max(first, last.adding(days: -Self.fixingReach))
        var days: [DayStamp: Int] = [:]
        while day <= last {
            if fixedMinute(on: day) == nil, !taken.contains(day) {
                let comes = moment(on: day) <= soon
                let wouldCome = changed.map { $0.moment(on: day) <= soon } ?? false
                if comes || wouldCome { days[day] = minute(on: day) }
            }
            day = day.adding(days: 1)
        }
        return days
    }

    /// This schedule with `days` fixed too. A day fixed already keeps its minute.
    public func fixing(_ days: [DayStamp: Int]) -> DailySchedule {
        DailySchedule(space: space, window: window, zone: zone, fixed: fixed.merging(days) { kept, _ in kept })
    }
}
