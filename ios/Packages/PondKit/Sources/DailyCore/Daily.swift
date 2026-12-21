import Foundation
import PondCore

/// The names that code and stored data use for the daily photo mini app, shown as "Ripple".
///
/// Names never change; what the app is called on screen is a separate string. The record
/// collections are declared below with these names (`posts`, `windows`, `moments`, `notes`,
/// `starts`).
///
/// Where the rest of this module is:
/// - `Time/`: when things happen. `DailyMoment` is the day's surprise instant, `DailyRound`
///   the stretch in which that day's post can be made, `DailySchedule` the couple's space,
///   window and time zone together.
/// - `Model/`: what is stored. `DailyPost`, `DailyWindow` and `DailyNote`, each with its
///   validation, and the values a screen words (`DailyLateness`, `DailySpan`).
/// - `State/`: `DailyToday`, what the Today screen shows for a round.
/// - `History/`: past days (`DailyHistory`, `DailyDay`), the month calendar (`DailyMonth`),
///   the streak, and the notes under a day (`DailyThread`).
/// - `Plan/`: the local notifications to schedule and the photo sizes to try.
/// - `Capture/`: `DailyCapture`, the camera's steps, kept on the phone so a closed camera
///   comes back where it was.
/// - `Screen/`: `DailyPhase`, `DailyBoard` and `DailyWords`: what each screen shows and says.
/// - `App/`: `DailyModel`, the mini app's model behind the shell's seam.
///
/// Everything here is a pure function of its arguments: the time, the time zone and the
/// calendar are always passed in.
public enum Daily {
    /// The mini app's id.
    public static let miniAppID = "daily"

    /// Each member's post for a day. A record's key and gate are both the day, see `key(for:)`,
    /// which is what keeps a partner's post sealed until you have posted for the same day.
    public static let postsCollection = "daily.posts"

    /// Settings the couple shares.
    public static let settingsCollection = "daily.settings"

    /// The key of the `DailyWindow` record in `settingsCollection`.
    public static let windowKey = "window"

    /// Notes and hearts under a day both have posted. A record's key is a UUID and its value
    /// carries the day.
    public static let notesCollection = "daily.notes"

    /// The collection that marks when a space's Ripple began. One record for the space, key
    /// `startKey`, written once: the first phone to open Ripple writes the day of the next
    /// moment, and the server keeps the first such write. Days before it are not rounds.
    public static let startCollection = "daily.start"

    /// The key of the `DailyStart` record.
    public static let startKey = "first"

    /// Each member's posts: their own records, sealed from the partner until the partner has
    /// a post with the same gate, the day.
    public static let posts = RecordCollection<DailyPost>(postsCollection, ownership: .own, rule: .sealed)

    /// The couple's window, one record for the space (key `windowKey`); the newest edit wins.
    /// Its version is `DailyWindow.version`.
    public static let windows = RecordCollection<DailyWindow>(settingsCollection, version: DailyWindow.version)

    /// The days whose moment is fixed, for the space: under the day's own key
    /// (`key(for:)`), and if the record there does not count, under one more key per member
    /// (`momentKey(for:by:)`).
    public static let momentsCollection = "daily.moments"

    /// Each day's fixed moment (`DailyFixedMoment`), written once and never changed.
    public static let moments = RecordCollection<DailyFixedMoment>(momentsCollection, rule: .once)

    /// Notes and hearts: each member's own records, keyed by a UUID; the newest edit wins.
    public static let notes = RecordCollection<DailyNote>(notesCollection, ownership: .own)

    /// The day the space's first round opened, written once for the space.
    public static let starts = RecordCollection<DailyStart>(startCollection, rule: .once)

    /// The record key, and gate, of a post for `day`: `YYYY-MM-DD`.
    public static func key(for day: DayStamp) -> String {
        day.description
    }

    /// A member's own key for `day`'s moment, `YYYY-MM-DD.<member>`: where that member fixes
    /// the day when the record under the day's key does not count (a phone whose clock ran
    /// ahead wrote it), so such a record never leaves a day that cannot be fixed.
    public static func momentKey(for day: DayStamp, by member: MemberID) -> String {
        "\(key(for: day)).\(member.rawValue)"
    }

    /// The day a moment record's key names, and the member for a member's own key (nil for
    /// the day's own key). Nil when the key is neither: a member part that is empty or holds
    /// a dot is refused. Whether the member is one of the space's is for the reader to check.
    public static func moment(fromKey key: String) -> (day: DayStamp, member: MemberID?)? {
        if let day = day(fromKey: key) { return (day, nil) }
        let parts = key.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[1].isEmpty, let day = day(fromKey: String(parts[0])) else { return nil }
        return (day, MemberID(String(parts[1])))
    }

    /// The day a record key names, or nil when the key is not exactly `YYYY-MM-DD` for a day
    /// that exists. Keys arrive from the network, so nothing looser is accepted: `2026-2-3`,
    /// `2026-02-30` and a key with anything after the day are all refused.
    public static func day(fromKey key: String) -> DayStamp? {
        let bytes = Array(key.utf8)
        guard bytes.count == 10, bytes[4] == dash, bytes[7] == dash,
              let year = number(bytes[0..<4]), let month = number(bytes[5..<7]), let day = number(bytes[8..<10])
        else { return nil }
        let stamp = DayStamp(year: year, month: month, day: day)
        return stamp.isRealDay ? stamp : nil
    }

    private static let dash = UInt8(ascii: "-")

    /// The value of a run of ASCII digits, or nil when any byte is something else.
    private static func number(_ digits: ArraySlice<UInt8>) -> Int? {
        var value = 0
        for byte in digits {
            guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) else { return nil }
            value = value * 10 + Int(byte - UInt8(ascii: "0"))
        }
        return value
    }
}
