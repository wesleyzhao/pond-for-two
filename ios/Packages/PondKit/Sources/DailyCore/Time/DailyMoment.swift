import Foundation
import PondCore

/// The instant of a day's moment: the surprise minute at which both partners are nudged.
///
/// Nothing is stored and no server is asked. The moment is a pure function of the space, the
/// day and the couple's window, so two phones that have never spoken reach the same instant.
public enum DailyMoment {
    /// Names the algorithm in the seed. Changing how the minute is drawn means changing this,
    /// and both partners need a build that knows the new one.
    private static let seedName = "daily.moment.v1"

    /// The minute after midnight, on a clock in the space's time zone, of `day`'s moment.
    ///
    /// - It is a whole minute inside the window: `start` or later, before `end`.
    /// - Every minute of the window is equally likely, and one day's minute says nothing about
    ///   the next day's.
    /// - An invalid window counts as the default one (`DailyWindow.normalized`).
    ///
    /// `space` is the space's id exactly as the server gave it.
    public static func minute(space: String, day: DayStamp, window: DailyWindow) -> Int {
        let window = window.normalized
        var random = SeededRandom(seedName, space, day.description)
        return window.start + Int(random.unit() * Double(window.end - window.start))
    }

    /// The instant of `day`'s moment.
    ///
    /// `zone` must be the space's time zone, the one the couple shares in Pond's settings, and
    /// never the phone's own: that is what makes partners in different cities, or one who is
    /// traveling, hear at the same instant. `day` is a day of that zone's calendar.
    ///
    /// On a day when the zone's clocks change, a minute the clock skips lands in the stretch
    /// right after the jump (02:30 becomes 03:30), and a minute the clock shows twice means
    /// the first showing. So on such a day the moment can fall up to the length of the jump
    /// after the window's end, and only when the window reaches into the skipped stretch.
    ///
    /// This is where the function departs from the sketch in docs/design/lean.md, section 6,
    /// which adds the minute as elapsed time to the start of the day. The two agree except
    /// after a clock change on its day, where the sketch is off by the jump and can leave the
    /// window (21:30 for a window that ends at 21:00). Here the minute is read on the clock.
    ///
    /// The moment is never before its day and can be after it: where the skipped stretch ends
    /// at midnight (Greenland's zones skip 23:00 to 24:00 one Saturday in March), a minute in
    /// it lands in the first hour of the next calendar day. `DailySchedule` takes that into
    /// account when it says which round is open.
    ///
    /// `day` should be a day that exists; keys from the network are checked by
    /// `Daily.day(fromKey:)`. One that does not exist never traps: it is read as the nearest
    /// day there is (30 February as 2 March, a year past 9999 as 9999) and gets a minute of
    /// its own there.
    public static func instant(space: String, day: DayStamp, window: DailyWindow, zone: TimeZone) -> Date {
        WallClock.instant(day: day, minute: minute(space: space, day: day, window: window), in: zone)
    }
}
