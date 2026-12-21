import Foundation
import PondCore

/// Converts between an instant and what a clock on the wall shows in a time zone.
///
/// The only thing asked of Foundation is `TimeZone.secondsFromGMT(for:)`. `Calendar` is left
/// out on purpose: what it does with a wall-clock time that is skipped or repeated by a
/// daylight-saving change is a policy that has differed between Foundation versions, and two
/// phones on different system versions must still agree on the day's moment. The days are
/// Gregorian, as `DayStamp` is.
enum WallClock {
    static let secondsInDay = 86_400

    /// The day it is at `instant` on a clock in `zone`. An instant outside the years 1 to 9999
    /// gives the first or last day of that range.
    static func day(at instant: Date, in zone: TimeZone) -> DayStamp {
        let local = instant.timeIntervalSince1970 + TimeInterval(zone.secondsFromGMT(for: instant))
        return DayStamp(dayNumber: Int(saturating: (local / TimeInterval(secondsInDay)).rounded(.down)))
    }

    /// The instant at which a clock in `zone` shows `minute` minutes after midnight on `day`.
    ///
    /// On most days there is exactly one. On the two odd days of a zone with daylight saving:
    /// - A time the clock **skips** (02:30 when 02:00 jumps to 03:00) is read with the offset in
    ///   force before the jump, so it lands as far after the jump as it was into the skipped
    ///   stretch: 02:30 becomes 03:30.
    /// - A time the clock **shows twice** (01:30 when 02:00 falls back to 01:00) means the
    ///   first time it shows.
    static func instant(day: DayStamp, minute: Int, in zone: TimeZone) -> Date {
        // The wall-clock reading as if the zone were UTC. The true instant differs from it by
        // the zone's offset, and a day to either side is safely on each side of any change.
        let wall = TimeInterval(day.dayNumber * secondsInDay + minute * 60)
        let offsetBefore = zone.secondsFromGMT(for: Date(timeIntervalSince1970: wall - TimeInterval(secondsInDay)))
        let offsetAfter = zone.secondsFromGMT(for: Date(timeIntervalSince1970: wall + TimeInterval(secondsInDay)))

        let readBefore = Date(timeIntervalSince1970: wall - TimeInterval(offsetBefore))
        if zone.secondsFromGMT(for: readBefore) == offsetBefore { return readBefore }
        let readAfter = Date(timeIntervalSince1970: wall - TimeInterval(offsetAfter))
        if zone.secondsFromGMT(for: readAfter) == offsetAfter { return readAfter }
        return readBefore
    }
}

extension Int {
    /// The whole number nearest to `value` that an `Int` can hold; 0 for a value that is not
    /// a number. Times read from the network can be anything, and a plain `Int(_:)` traps.
    init(saturating value: Double) {
        guard !value.isNaN else { self = 0; return }
        if value >= Double(Int.max) {
            self = .max
        } else if value <= Double(Int.min) {
            self = .min
        } else {
            self = Int(value)
        }
    }
}
