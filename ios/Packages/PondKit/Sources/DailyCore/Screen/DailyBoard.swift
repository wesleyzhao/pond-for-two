import Foundation
import PondCore

/// Everything the phone holds about the couple's posts, gathered from the records before
/// anything about them is trusted. `DailyModel` fills it in; every screen is worked out from
/// it by pure functions, so the rules are tested here and not in the views.
public struct DailyLedger: Equatable, Sendable {
    /// Your post records, on the server or still in the outbox.
    public var mine: [DailyPostEntry]
    /// The days whose post of yours is still in the outbox.
    public var pending: Set<DayStamp>
    /// Posts of yours the server refused, by day, for days on which you have no post record.
    /// They are shown as not sent, with "Try again"; they count for nothing else.
    public var notSent: [DayStamp: DailyPost]
    /// The days of `notSent` the server refused because the space is full.
    public var spaceFull: Set<DayStamp>
    /// Days whose post of yours could not be sent because the space was full, and whose round
    /// closed before there was room. The post is gone; the day says so, quietly.
    public var unsentForFullSpace: Set<DayStamp>
    /// Days a second post of yours was not sent because the day already had yours.
    public var secondNotSent: Set<DayStamp>
    /// The partner's post records, sealed or readable.
    public var theirs: [DailyPostEntry]
    /// When the partner's post of a day reached the server, as far as the phone knows.
    public var partnerPostedAt: [DayStamp: Date]
    /// True while the phone cannot reach the server: a post in the outbox waits for it.
    public var isOffline: Bool

    public init(
        mine: [DailyPostEntry] = [], pending: Set<DayStamp> = [], notSent: [DayStamp: DailyPost] = [:],
        theirs: [DailyPostEntry] = [], partnerPostedAt: [DayStamp: Date] = [:], isOffline: Bool = false,
        spaceFull: Set<DayStamp> = [], unsentForFullSpace: Set<DayStamp> = [], secondNotSent: Set<DayStamp> = []
    ) {
        self.secondNotSent = secondNotSent
        self.spaceFull = spaceFull
        self.unsentForFullSpace = unsentForFullSpace
        self.mine = mine
        self.pending = pending
        self.notSent = notSent
        self.theirs = theirs
        self.partnerPostedAt = partnerPostedAt
        self.isOffline = isOffline
    }

    /// The days at least one of you posted on, up to `openDay`, newest first: what the screens
    /// show. A post still in the outbox counts here.
    public func days(through openDay: DayStamp) -> [DailyDay] {
        DailyHistory.days(mine: mine, theirs: theirs, through: openDay)
    }

    /// The same for the cells of the week and the month, which also show a post of yours the
    /// server refused: its photo is still on the phone, with "Not sent" (or "This space is
    /// full") on its day. It counts for nothing else.
    public func cellDays(through openDay: DayStamp) -> [DailyDay] {
        let parked = notSent.map { DailyPostEntry(key: Daily.key(for: $0.key), post: $0.value) }
        return DailyHistory.days(mine: mine + parked, theirs: theirs, through: openDay)
    }

    /// The same, counting only posts of yours that are on the server: what the run and the
    /// numbers count, so that "Today makes 13" turns into 13 when yours is delivered.
    public func deliveredDays(through openDay: DayStamp) -> [DailyDay] {
        let delivered = mine.filter { entry in
            Daily.day(fromKey: entry.key).map { !pending.contains($0) } ?? false
        }
        return DailyHistory.days(mine: delivered, theirs: theirs, through: openDay)
    }

    /// The first day there is a post of either of you for, if any.
    var earliestPostDay: DayStamp? {
        (mine + theirs).compactMap { Daily.day(fromKey: $0.key) }.min()
    }

    /// Where your post of `day` is on its way, or nil when it is on the server or there is none.
    func delivery(on day: DayStamp, hasRecord: Bool) -> DailyDelivery? {
        if hasRecord {
            guard pending.contains(day) else { return nil }
            return isOffline ? .waitingForNetwork : .sending
        }
        guard notSent[day] != nil else { return nil }
        return spaceFull.contains(day) ? .spaceFull : .notSent
    }
}

/// One round as a screen shows it: the round, its phase, and when the partner posted.
public struct DailyRoundView: Equatable, Sendable {
    public let round: DailyRound
    public let phase: DailyPhase
    /// When the partner's post reached the server, when the phone knows.
    public let partnerPostedAt: Date?
    /// True on a day you have no post for because yours could not be sent: the space was full
    /// until the round closed (`DailyLedger.unsentForFullSpace`).
    public let couldNotSend: Bool
    /// True on a day a second post of yours was not sent because the day already had yours
    /// (`DailyLedger.secondNotSent`): the screen says so in one quiet line.
    public let secondNotSent: Bool

    public init(round: DailyRound, phase: DailyPhase, partnerPostedAt: Date?, couldNotSend: Bool = false, secondNotSent: Bool = false) {
        self.secondNotSent = secondNotSent
        self.round = round
        self.phase = phase
        self.partnerPostedAt = partnerPostedAt
        self.couldNotSend = couldNotSend
    }

    /// The day the round belongs to.
    public var day: DayStamp { round.day }
}

/// What Ripple's root shows (docs/design/visual.md, section 11): which card leads, the round
/// under it, and the week strip with the run.
public struct DailyBoard: Equatable, Sendable {
    /// What the top of the root says.
    public enum Lead: Equatable, Sendable {
        /// The space's first round is still ahead: "Today's Ripple hasn't happened yet." and no
        /// pair.
        case firstRoundAhead
        /// Today's moment is still ahead: the same card, then yesterday's round, which is still
        /// open until today's moment.
        case beforeTodaysMoment
        /// Today's round is open.
        case today
    }

    public let lead: Lead
    /// The round under the lead; nil before the first one.
    public let shown: DailyRoundView?
    /// Days in a row you both posted, counting delivered posts only (`DailyHistory.streak`).
    public let streak: Int
    /// The week strip: seven cells, the week that holds `today`, starting on the phone's
    /// first weekday.
    public let week: [DailyMonth.Cell]
    /// The day on the space's calendar at the moment the board was made.
    public let today: DayStamp
    /// The day of the open round: today, or yesterday before today's moment.
    public let openDay: DayStamp

    /// The board at `now`.
    ///
    /// - Parameters:
    ///   - firstDay: the space's first round, from `DailyStart`. Nil when no phone has written
    ///     it yet: then the next round to open is taken as the first. A post on an earlier day
    ///     moves the first day back to it, whatever the record says.
    public static func make(
        now: Date, schedule: DailySchedule, ledger: DailyLedger, firstDay: DayStamp?
    ) -> DailyBoard {
        let open = schedule.openRound(at: now)
        let today = schedule.day(at: now)
        let first = DailyBoard.firstDay(firstDay, now: now, schedule: schedule, ledger: ledger)
        let delivered = ledger.deliveredDays(through: open.day)
        let shownDays = ledger.cellDays(through: open.day)
        let streak = DailyHistory.streak(in: delivered, openDay: open.day)
        let week = DailyBoard.week(endingOn: today, days: shownDays, openDay: open.day, firstDay: first)

        guard open.day >= first else {
            return DailyBoard(lead: .firstRoundAhead, shown: nil, streak: streak, week: week, today: today, openDay: open.day)
        }
        let shown = roundView(open.day, at: now, schedule: schedule, ledger: ledger, firstDay: first)
        let lead: Lead = open.day == today ? .today : .beforeTodaysMoment
        return DailyBoard(lead: lead, shown: shown, streak: streak, week: week, today: today, openDay: open.day)
    }

    /// The round of `day` as its screen shows it, for the root and for a day opened from the
    /// history. `firstDay` as `make` takes it.
    public static func roundView(
        _ day: DayStamp, at now: Date, schedule: DailySchedule, ledger: DailyLedger, firstDay: DayStamp?
    ) -> DailyRoundView {
        let round = schedule.round(on: day)
        let first = DailyBoard.firstDay(firstDay, now: now, schedule: schedule, ledger: ledger)
        let openDay = schedule.openRound(at: now).day
        let entry = ledger.days(through: max(openDay, day)).first { $0.day == day }
        let myPost = entry?.mine.post
        let theirs = entry?.theirs ?? .missing
        let partnerAt = ledger.partnerPostedAt[day]
        let phase: DailyPhase
        if let myPost {
            phase = .of(round, at: now, mine: myPost, delivery: ledger.delivery(on: day, hasRecord: true), theirs: theirs, partnerPostedAt: partnerAt)
        } else if entry?.mine == .sealed {
            // A post of yours this build cannot read; it counts as posted.
            phase = theirs.hasPosted ? .waiting(mine: DailyBoard.unreadable) : .onlyMine(mine: DailyBoard.unreadable)
        } else if let refused = ledger.notSent[day] {
            phase = .of(round, at: now, mine: refused, delivery: ledger.delivery(on: day, hasRecord: false), theirs: theirs, partnerPostedAt: partnerAt)
        } else if day < first, !theirs.hasPosted {
            phase = .notARound
        } else {
            phase = .of(round, at: now, mine: nil, delivery: nil, theirs: theirs, partnerPostedAt: partnerAt)
        }
        let couldNotSend = myPost == nil && entry?.mine != .sealed && ledger.notSent[day] == nil && ledger.unsentForFullSpace.contains(day)
        return DailyRoundView(
            round: round, phase: phase, partnerPostedAt: partnerAt, couldNotSend: couldNotSend,
            secondNotSent: ledger.secondNotSent.contains(day)
        )
    }

    /// The first round's day: the record's, moved back to the earliest post, or, with no
    /// record, the next round to open.
    public static func firstDay(_ recorded: DayStamp?, now: Date, schedule: DailySchedule, ledger: DailyLedger) -> DayStamp {
        let first = recorded ?? DailyStart.next(at: now, schedule: schedule).firstDay ?? schedule.day(at: now)
        guard let earliest = ledger.earliestPostDay else { return first }
        return min(first, earliest)
    }

    /// The seven days that end with `today`, today last: the six before it show what was
    /// posted, which a calendar week starting today would leave empty.
    static func week(
        endingOn today: DayStamp, days: [DailyDay], openDay: DayStamp, firstDay: DayStamp
    ) -> [DailyMonth.Cell] {
        let start = today.adding(days: -6)
        let marks = DailyMarks(days: days, openDay: openDay, firstDay: firstDay, marksUnderway: true)
        return (0..<7).map { offset in
            let day = start.adding(days: offset)
            return DailyMonth.Cell(day: day, mark: marks.mark(day))
        }
    }

    /// Stands in for a post of yours that a newer build wrote: the screens show its half as
    /// "Update Pond to see this".
    public static let unreadable = DailyPost(
        back: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)),
        front: UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)),
        takenAt: Date(timeIntervalSince1970: 0), lateBy: 0
    )
}

/// The three numbers at the top of the history and the line under its calendar.
public struct DailyStats: Equatable, Sendable {
    /// Days in a row you both posted, ending now.
    public let streak: Int
    /// The longest such run there has been.
    public let longestRun: Int
    /// Every day you both posted.
    public let bothPosted: Int

    public init(streak: Int, longestRun: Int, bothPosted: Int) {
        self.streak = streak
        self.longestRun = longestRun
        self.bothPosted = bothPosted
    }

    /// The numbers of `days` (as `DailyLedger.deliveredDays` gives them) with the open round
    /// on `openDay`. The longest run is never shorter than the current one.
    public init(days: [DailyDay], openDay: DayStamp) {
        let both = Set(days.filter { $0.status == .both && $0.day.isRealDay && $0.day <= openDay }.map(\.day.dayNumber))
        var longest = 0
        for number in both where !both.contains(number - 1) {
            var length = 1
            while both.contains(number + length) { length += 1 }
            longest = max(longest, length)
        }
        let streak = DailyHistory.streak(in: days, openDay: openDay)
        self.init(streak: streak, longestRun: max(longest, streak), bothPosted: both.count)
    }

    /// How many days of `month`, up to `openDay`, you both posted.
    public static func together(in month: DailyMonthID, days: [DailyDay], openDay: DayStamp) -> Int {
        Set(days.filter { $0.status == .both && DailyMonthID(containing: $0.day) == month && $0.day <= openDay && $0.day.isRealDay }.map(\.day)).count
    }
}
