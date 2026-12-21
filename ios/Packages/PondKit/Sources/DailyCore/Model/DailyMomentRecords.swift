import Foundation
import PondCore

/// The records of `Daily.moments` as the days they decide.
///
/// A day has its own key, and one more key per member of the space
/// (`Daily.momentKey(for:by:)`), each written once. Of a day's records that count
/// (`DailyFixedMoment.counts`), the one the server stamped first decides the day: its minute
/// when it is one, the window when it is malformed or written by a newer build. A record that
/// reaches the server later always has a later stamp, so it never takes over a day already
/// decided, whichever key it is under. A record still on its way has no stamp yet: it decides
/// only while no record on the server counts, and gives way when one arrives. Equal stamps
/// go by key: the day's key, then the members' by id.
///
/// A record that does not count decides nothing, so a phone whose clock ran ahead cannot
/// leave a day that nobody can fix: the day's key is then passed over, and each member still
/// has a key of their own.
struct DailyMomentRecords {
    /// One record as read: its key, value (nil when it cannot be read), when it was written
    /// (the server's time; the phone's own while it is on its way) and whether it is on its way.
    struct Read {
        let key: String
        let value: DailyFixedMoment?
        let writtenAt: Date
        let isPending: Bool
    }

    /// The minute of each day a record decides with a minute.
    let fixed: [DayStamp: Int]
    /// The days a record that counts decides, readable or not.
    let decided: Set<DayStamp>
    /// The keys in use, by day.
    private let keys: [DayStamp: Set<String>]
    /// The keys whose record is still on its way to the server.
    private let pending: Set<String>

    /// - Parameter members: the space's members; a member key of anyone else is ignored.
    init(_ records: [Read], members: Set<MemberID>, zone: TimeZone) {
        var byDay: [DayStamp: [(read: Read, order: String)]] = [:]
        var keys: [DayStamp: Set<String>] = [:]
        var pending: Set<String> = []
        for record in records {
            guard let named = Daily.moment(fromKey: record.key) else { continue }
            if let member = named.member, !members.contains(member) { continue }
            keys[named.day, default: []].insert(record.key)
            if record.isPending { pending.insert(record.key) }
            // The day's own key sorts before every member's.
            let order = named.member.map { "1" + $0.rawValue } ?? "0"
            byDay[named.day, default: []].append((record, order))
        }
        var fixed: [DayStamp: Int] = [:]
        var decided: Set<DayStamp> = []
        for (day, found) in byDay {
            let counting = found.filter { DailyFixedMoment.counts(for: day, writtenAt: $0.read.writtenAt, in: zone) }
            let deciding = counting.min { first, second in
                if first.read.isPending != second.read.isPending { return !first.read.isPending }
                if first.read.writtenAt != second.read.writtenAt { return first.read.writtenAt < second.read.writtenAt }
                return first.order < second.order
            }
            guard let deciding else { continue }
            decided.insert(day)
            if let moment = deciding.read.value, moment.isValid { fixed[day] = moment.minute }
        }
        self.fixed = fixed
        self.decided = decided
        self.keys = keys
        self.pending = pending
    }

    /// Where `me` writes `day`'s moment: the day's own key while it is free, otherwise my own
    /// key while that is free. Nil when the day is decided or both are used: a member whose
    /// own record does not count either has a clock that runs ahead, and the partner's key
    /// is the day's last way to be fixed. Nil too while the record under the day's key is on
    /// its way: whether it counts is known only once the server has stamped it.
    ///
    /// Writing my own key a second time would change nothing that can be seen: the record is
    /// written once, and the same value again is no change. The check only spares the write.
    func keyToWrite(for day: DayStamp, me: MemberID) -> String? {
        guard !decided.contains(day) else { return nil }
        let used = keys[day] ?? []
        let own = Daily.key(for: day)
        if !used.contains(own) { return own }
        guard !pending.contains(own) else { return nil }
        let mine = Daily.momentKey(for: day, by: me)
        return used.contains(mine) ? nil : mine
    }
}
