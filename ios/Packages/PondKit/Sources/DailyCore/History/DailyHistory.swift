import Foundation
import PondCore

/// One member's post record as the phone holds it, before anything about it is trusted.
public struct DailyPostEntry: Equatable, Sendable {
    /// The record's key, which should be a day (`Daily.key(for:)`).
    public let key: String
    /// The post, or nil while the record is sealed.
    public let post: DailyPost?

    /// The record under `key`, with its post when it is readable.
    public init(key: String, post: DailyPost?) {
        self.key = key
        self.post = post
    }
}

/// Turns the two members' post records into the days the history shows, and counts the streak.
public enum DailyHistory {
    /// The days on which at least one of you posted, newest first.
    ///
    /// - A record whose key is not a day is left out.
    /// - A record for a day after `openDay`, the day of the open round, is left out: that
    ///   round has not opened here, whatever the other phone's clock said.
    /// - A day belongs to the record's key, not to when the photo was taken: a post made in
    ///   the first minutes of the next round counts for that next day.
    /// - If one member has more than one record for a day, a readable one wins over a sealed
    ///   one, and of two readable ones the earlier photo. Two photos taken at the same
    ///   instant are told apart by what they hold, the smaller back media id first, so the
    ///   order the records arrive in never changes the answer.
    /// - Posts are in their `normalized` form, and the partner's is sealed on a day you did
    ///   not post.
    public static func days(mine: [DailyPostEntry], theirs: [DailyPostEntry], through openDay: DayStamp) -> [DailyDay] {
        let mySides = sides(of: mine, through: openDay)
        let theirSides = sides(of: theirs, through: openDay)
        return Set(mySides.keys).union(theirSides.keys).sorted(by: >).map { day in
            DailyDay(day: day, mine: mySides[day] ?? .missing, theirs: theirSides[day] ?? .missing)
        }
    }

    /// How many days in a row both of you posted, ending now.
    ///
    /// The exact rule:
    /// - Counting starts at `openDay`, the day of the open round, when both have already
    ///   posted in it. Otherwise it starts at the day before: a round that is still open
    ///   does not count yet and does not break the streak.
    /// - From there it goes back one calendar day at a time and stops at the first day that
    ///   is not a `both` day. A closed round either of you missed therefore ends the streak,
    ///   and the next `both` day starts a new one at 1.
    /// - A sealed post counts as posted. Days after `openDay` are ignored, and so are days
    ///   that do not exist.
    public static func streak(in days: [DailyDay], openDay: DayStamp) -> Int {
        // Counted in day numbers, which go back one at a time across months and years.
        let complete = Set(days.filter { $0.status == .both && $0.day.isRealDay }.map(\.day.dayNumber))
        var number = complete.contains(openDay.dayNumber) ? openDay.dayNumber : openDay.dayNumber - 1
        var count = 0
        while complete.contains(number) {
            count += 1
            number -= 1
        }
        return count
    }

    /// One member's side of each day they have a record for.
    private static func sides(of entries: [DailyPostEntry], through openDay: DayStamp) -> [DayStamp: DailySide] {
        var sides: [DayStamp: DailySide] = [:]
        for entry in entries {
            guard let day = Daily.day(fromKey: entry.key), day <= openDay else { continue }
            let side = entry.post.map { DailySide.revealed($0.normalized) } ?? .sealed
            sides[day] = preferred(sides[day], side)
        }
        return sides
    }

    /// The side to keep when a member has two records for one day. Which of the two was
    /// given first makes no difference.
    private static func preferred(_ held: DailySide?, _ new: DailySide) -> DailySide {
        guard let held else { return new }
        switch (held.post, new.post) {
        case let (heldPost?, newPost?): return rank(newPost) < rank(heldPost) ? new : held
        case (nil, _?): return new
        default: return held
        }
    }

    /// Where a post stands among one member's posts for a day; the smallest is the one kept.
    ///
    /// The time the photo was taken comes first; one that is not a number counts as later
    /// than every real time. The other fields follow, the back media id first, so that two
    /// different posts taken at the same instant still have one order.
    private static func rank(_ post: DailyPost) -> (TimeInterval, String, String, Int, String, Int) {
        let taken = post.takenAt.timeIntervalSince1970
        return (
            taken.isNaN ? .infinity : taken, post.back.uuidString, post.front.uuidString,
            post.lateBy, post.caption ?? "", post.v
        )
    }
}
