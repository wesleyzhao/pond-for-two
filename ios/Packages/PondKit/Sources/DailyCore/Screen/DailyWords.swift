import Foundation
import PondCore

/// One half of Ripple's photo pair (docs/design/visual.md, 9.10): a photo, or what stands in
/// for one, with its words.
public enum DailyHalf: Equatable, Sendable {
    /// A post: its back photo with the selfie inset.
    case photo(DailyPost)
    /// Your half while the round is due: the breathing rings round the camera.
    case call(title: String, line: String)
    /// The partner posted and the post stays hidden: the lock. Drawn only where a photo exists.
    case sealed(title: String, line: String)
    /// The partner has not posted: the hourglass.
    case waiting(title: String, line: String)
    /// A past day without a photo: the dash.
    case empty(title: String, line: String)
    /// A post a newer build wrote.
    case needsUpdate

    /// What VoiceOver says for the half.
    public var spoken: String {
        switch self {
        case .photo: return ""
        case let .call(title, line), let .sealed(title, line), let .waiting(title, line), let .empty(title, line):
            return "\(title). \(line)"
        case .needsUpdate: return "Update Pond to see this."
        }
    }
}

/// How the header of a round reads.
public struct DailyHeading: Equatable, Sendable {
    /// The state as a title ("Time for today's Ripple"), or a day ("Yesterday").
    public enum Style: Equatable, Sendable {
        /// `StateHeader`: `.title` bold.
        case state
        /// A day's name over the pair: `.title2` bold.
        case day
    }

    public let style: Style
    public let title: String
    public let subtitle: String

    public init(style: Style, title: String, subtitle: String) {
        self.style = style
        self.title = title
        self.subtitle = subtitle
    }
}

/// Timing under a photo half (9.11).
public enum DailyTiming: Equatable, Sendable {
    /// Taken within five minutes of the moment.
    case onTime
    /// "24 min late", "2 h late".
    case late(String)
    /// The partner has not posted yet.
    case notYet
    /// Nothing to say yet.
    case hidden

    /// The words, or nil for `hidden`.
    public var text: String? {
        switch self {
        case .onTime: return "On time"
        case let .late(words): return words
        case .notYet: return "Not yet"
        case .hidden: return nil
        }
    }
}

/// Every sentence Ripple's screens and its switcher tile say, in one place and tested on Linux.
///
/// Times are written in the space's time zone, with AM or PM whatever the phone's clock
/// setting (principle 6 of docs/design/visual.md): every sentence around them is English. No
/// sentence uses a pronoun for the partner (row 13 of section 14): their name is repeated.
public struct DailyWords: Sendable {
    /// The partner's name, "Miles". "Your partner" while the space has not been fetched.
    public let partner: String
    /// The space's time zone.
    public let zone: TimeZone
    /// False while the partner has no phone in the space: the waiting words say so.
    public let partnerHasJoined: Bool

    public init(partner: String, zone: TimeZone, partnerHasJoined: Bool = true) {
        let trimmed = partner.trimmingCharacters(in: .whitespacesAndNewlines)
        self.partner = trimmed.isEmpty ? "Your partner" : trimmed
        self.zone = zone
        self.partnerHasJoined = partnerHasJoined
    }

    /// The mini app's name, as the tile and every notification title say it.
    public static let title = "Ripple"

    // MARK: Times and spans

    private var english: Date.FormatStyle {
        Date.FormatStyle(locale: Locale(identifier: "en_US"), timeZone: zone)
    }

    /// "2:14 PM".
    public func time(_ date: Date) -> String {
        date.formatted(english.hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits))
    }

    /// "Sunday, December 20".
    public func longDay(_ day: DayStamp) -> String {
        noon(of: day).formatted(english.weekday(.wide).month(.wide).day())
    }

    /// "Thu, Dec 3": the title of a past day's screen.
    public func shortDay(_ day: DayStamp) -> String {
        noon(of: day).formatted(english.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// "December 2026".
    public func month(_ month: DailyMonthID) -> String {
        noon(of: DayStamp(year: month.year, month: month.month, day: 1)).formatted(english.month(.wide).year())
    }

    /// "December".
    public func monthName(_ month: DailyMonthID) -> String {
        noon(of: DayStamp(year: month.year, month: month.month, day: 1)).formatted(english.month(.wide))
    }

    /// Midday of `day` in the zone: a time that is on that day on every clock change.
    private func noon(of day: DayStamp) -> Date {
        WallClock.instant(day: day, minute: 12 * 60, in: zone)
    }

    /// "14 min", "2 h", "under a minute".
    public static func span(_ span: DailySpan) -> String {
        switch span {
        case .minutes(0): return "under a minute"
        case let .minutes(minutes): return "\(minutes) min"
        case let .hours(hours): return "\(hours) h"
        }
    }

    /// "1:42": minutes and seconds left.
    public static func clock(_ seconds: Int) -> String {
        let seconds = max(0, seconds)
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }

    /// How late a post was: "On time", "24 min late", "2 h late".
    public static func timing(of post: DailyPost) -> DailyTiming {
        switch post.lateness {
        case .onTime: return .onTime
        case let .late(span): return .late(lateWords(span))
        }
    }

    private static func lateWords(_ span: DailySpan) -> String {
        if case .minutes(0) = span { return "Late" }
        return "\(Self.span(span)) late"
    }

    /// "23 min ago", "just now".
    public static func ago(_ span: DailySpan) -> String {
        if case .minutes(0) = span { return "just now" }
        return "\(Self.span(span)) ago"
    }

    // MARK: Headers

    /// The header of a round.
    ///
    /// - Parameters:
    ///   - isRootYesterday: the root shows the round of the day before, because today's
    ///     moment is still ahead (20): the header is then the day, not the state.
    public func heading(for view: DailyRoundView, at now: Date, isRootYesterday: Bool = false) -> DailyHeading {
        let round = view.round
        let momentAt = "moment at \(time(round.opensAt))"
        if isRootYesterday {
            let isStillDue = view.phase.isDue
            return DailyHeading(
                style: .day, title: "Yesterday",
                subtitle: isStillDue ? "Still open · \(momentAt)" : "\(longDay(round.day)) · \(momentAt)"
            )
        }
        let closed = "The moment was at \(time(round.opensAt)). The round closed the next day."
        switch view.phase {
        case .due:
            switch round.countdown(at: now) {
            case let .onTime(left):
                return DailyHeading(style: .state, title: "Time for today's Ripple", subtitle: "\(Self.clock(left)) left to be on time.")
            case let .late(span):
                return DailyHeading(
                    style: .state, title: "Time for today's Ripple",
                    subtitle: "The moment was at \(time(round.opensAt)), \(Self.ago(span))."
                )
            }
        case let .sending(_, delivery, _):
            switch delivery {
            case .sending:
                return DailyHeading(style: .state, title: "Sending your photo", subtitle: "This takes a few seconds.")
            case .waitingForNetwork:
                return DailyHeading(
                    style: .state, title: "Sending your photo",
                    subtitle: "No connection. It goes as soon as this phone is online."
                )
            case .notSent:
                return DailyHeading(
                    style: .state, title: "Your photo wasn't sent",
                    subtitle: "This couldn't be sent. See Pond settings, Diagnostics."
                )
            case .spaceFull:
                return DailyHeading(style: .state, title: "This space is full", subtitle: Self.spaceFullLine)
            }
        case let .waiting(mine):
            let title = partnerHasJoined ? "Waiting for \(partner)" : "\(partner) hasn't joined yet"
            return DailyHeading(
                style: .state, title: title,
                subtitle: "The moment was at \(time(round.opensAt)). You posted at \(time(mine.takenAt))."
            )
        case .together:
            return DailyHeading(style: .state, title: "You both posted", subtitle: "\(longDay(round.day)) · \(momentAt)")
        case .onlyMine:
            return DailyHeading(style: .state, title: "Only you posted", subtitle: closed)
        case let .missed(partner):
            if view.couldNotSend {
                return DailyHeading(style: .state, title: "Your photo wasn't sent", subtitle: Self.spaceWasFullLine)
            }
            return DailyHeading(style: .state, title: partner.hasPosted ? "You missed this one" : "Nobody posted", subtitle: closed)
        case .notARound:
            if round.opensAt > now {
                return DailyHeading(style: .state, title: "Not yet", subtitle: "\(longDay(round.day))'s Ripple hasn't happened yet.")
            }
            return DailyHeading(style: .state, title: "No Ripple this day", subtitle: "This was before your first Ripple.")
        }
    }

    // MARK: The pair

    /// Your half and the partner's, in that order.
    public func halves(for view: DailyRoundView, at now: Date) -> (mine: DailyHalf, theirs: DailyHalf) {
        switch view.phase {
        case let .due(partner):
            return (.call(title: "Your photo", line: "Not taken yet"), partnerHalf(partner, line: sealedDueLine(at: now, view: view)))
        case let .sending(mine, _, partner):
            return (photoHalf(mine), partnerHalf(partner, line: "Unlocks when yours is delivered."))
        case let .waiting(mine):
            return (photoHalf(mine), waitingHalf)
        case let .together(mine, theirs):
            return (photoHalf(mine), photoHalf(theirs))
        case let .onlyMine(mine):
            return (photoHalf(mine), .empty(title: "No photo from \(partner)", line: "\(partner) didn't post that day."))
        case let .missed(partner):
            let mine = DailyHalf.empty(title: "No photo from you", line: "You didn't post that day.")
            if partner.hasPosted { return (mine, .sealed(title: "\(self.partner) posted", line: "It stays locked.")) }
            return (mine, .empty(title: "No photo from \(self.partner)", line: "\(self.partner) didn't post that day."))
        case .notARound:
            if view.round.opensAt > now {
                return (.empty(title: "No photo yet", line: "Not taken yet"), .empty(title: "No photo yet", line: "Not taken yet"))
            }
            return (.empty(title: "No photo from you", line: "Before your first Ripple."), .empty(title: "No photo from \(partner)", line: "Before your first Ripple."))
        }
    }

    private func photoHalf(_ post: DailyPost) -> DailyHalf {
        post == DailyBoard.unreadable ? .needsUpdate : .photo(post)
    }

    private var waitingHalf: DailyHalf {
        .waiting(
            title: "\(partner) hasn't posted yet",
            line: partnerHasJoined ? "\(partner)'s photo shows here once it's posted." : "\(partner) hasn't joined yet."
        )
    }

    private func partnerHalf(_ partner: DailyPartner, line: String) -> DailyHalf {
        partner.hasPosted ? .sealed(title: "\(self.partner) posted", line: line) : waitingHalf
    }

    private func sealedDueLine(at now: Date, view: DailyRoundView) -> String {
        guard case let .due(partner: .posted(at: at?)) = view.phase else { return "Post yours to see it." }
        return "\(Self.ago(DailySpan(from: at, to: now)).capitalizedFirst). Post yours to see it."
    }

    /// The timing lines of a round on screen. As `timings(for:)` with its phase, and on a day
    /// you missed, "On time" under your partner's sealed half when their post reached the
    /// server within the five minutes: the time a sealed record arrived is not sealed (only its
    /// body is), and a photo is never taken after it is posted, so that much is certain. A
    /// later arrival says nothing: how late the photo was is in the sealed body.
    public func timings(for view: DailyRoundView) -> (mine: DailyTiming, theirs: DailyTiming) {
        let timings = timings(for: view.phase)
        guard case .missed(partner: .posted) = view.phase,
              let at = view.partnerPostedAt, at <= view.round.onTimeUntil
        else { return timings }
        return (timings.mine, .onTime)
    }

    /// The timing line under each half: yours, then the partner's.
    public func timings(for phase: DailyPhase) -> (mine: DailyTiming, theirs: DailyTiming) {
        switch phase {
        case .due: return (.hidden, .hidden)
        case let .sending(mine, _, _): return (Self.timing(of: mine), .hidden)
        case let .waiting(mine): return (Self.timing(of: mine), .notYet)
        case let .together(mine, theirs): return (Self.timing(of: mine), Self.timing(of: theirs))
        case let .onlyMine(mine): return (Self.timing(of: mine), .hidden)
        case .missed, .notARound: return (.hidden, .hidden)
        }
    }

    // MARK: Under the pair and the pinned action

    /// The quiet line under the week strip, or under the captions of a closed round.
    public func lineUnderPair(for phase: DailyPhase, streak: Int, isToday: Bool) -> String? {
        let next = streak + 1
        switch phase {
        case .due: return isToday ? "Today makes \(next) if you both post." : nil
        case let .sending(_, delivery, _):
            guard isToday, delivery != .notSent, delivery != .spaceFull else { return nil }
            return "Today makes \(next) once yours is delivered."
        case .waiting: return isToday ? "Today counts once \(partner) posts." : nil
        case .together, .notARound: return nil
        case .onlyMine: return "A day counts when you both post."
        case let .missed(partner): return partner.hasPosted ? "You see a photo only on the days you post too." : nil
        }
    }

    /// The footnote under "Open camera".
    public func cameraFootnote(for round: DailyRound, at now: Date, isRootYesterday: Bool) -> String {
        if isRootYesterday { return "A late one still counts until today's moment." }
        switch round.countdown(at: now) {
        case .onTime: return "On time until \(time(round.onTimeUntil))."
        case .late: return "On time ended at \(time(round.onTimeUntil)). A late one still counts."
        }
    }

    /// The camera's bar: "1:42 left to be on time", "23 min late", "2 h late".
    public func cameraTiming(for round: DailyRound, at now: Date) -> String {
        switch round.countdown(at: now) {
        case let .onTime(left): return "\(Self.clock(left)) left to be on time"
        case let .late(span): return Self.lateWords(span)
        }
    }

    /// Under "This space is full": what happened and what is kept.
    public static let spaceFullLine = "Pond has no room left for new photos in this space. Your photo is kept on this phone."

    /// The line in review when the photos were taken for a round that has since closed.
    public func staleCapture(_ day: DayStamp) -> String {
        "These photos were for \(longDay(day)), and that round has closed. Take new ones for this one."
    }

    /// The line on the camera when the front photo could not be taken.
    public static let frontPhotoFailed = "The front photo didn't work."

    /// Under a day whose post could not be sent before its round closed, the space being full.
    public static let spaceWasFullLine = "It couldn't be sent: the space was full."
    /// Under a day's pair when a second post of yours for it was not sent
    /// (`DailyRoundView.secondNotSent`).
    public static let secondPhotoLine = "A second photo wasn't sent: this day already had yours."

    /// The switcher's line while a newer Pond has written Ripple's times (`DailyModel.needsUpdate`).
    public static let needsUpdateLine = "Update Pond to see Ripple"

    /// The root while a newer Pond has written Ripple's times: no moment is shown, because
    /// this build cannot know it.
    public static let needsUpdateScreen = (
        title: "Update Pond",
        detail: "A newer version of Pond changed when Ripple's moments are. Update Pond to see today's Ripple."
    )

    /// "12 days in a row", or nil for no run.
    public static func run(_ streak: Int) -> String? {
        guard streak > 0 else { return nil }
        return streak == 1 ? "1 day in a row" : "\(streak) days in a row"
    }

    // MARK: Cards

    /// The card at the top while today's moment, or the first one, is still ahead.
    public var aheadCard: (title: String, detail: String) {
        ("Today's Ripple hasn't happened yet.", partnerHasJoined ? "You'll both hear at the same time." : "You'll hear when it's time.")
    }

    /// The card while you wait for the partner.
    public var waitingCard: (title: String, detail: String) {
        ("You'll get a notification when \(partner) posts", "You don't need to keep this open.")
    }

    /// The card that offers the invite while the partner has not joined.
    public var inviteCard: (title: String, detail: String) {
        ("\(partner) hasn't joined yet", "Ripple shows two photos side by side. Share the invite so \(partner) can join.")
    }

    /// Under "This week" before the first round.
    public static let firstRoundLine = "Your photos show here from the first Ripple on."

    // MARK: The calendar

    /// What VoiceOver says for a day's cell: "Thursday, December 3. Miles posted, you didn't."
    public func spoken(_ cell: DailyMonth.Cell) -> String {
        let date = longDay(cell.day)
        switch cell.mark {
        case .both: return "\(date). You both posted."
        case .mineOnly: return "\(date). You posted, \(partner) didn't."
        case .theirsOnly: return "\(date). \(partner) posted, you didn't."
        case .neither: return "\(date). Nobody posted."
        case .underway: return "\(date). Nobody has posted yet."
        case .ahead, .notARound: return date
        }
    }

    /// "December so far: 17 days together." or, for a past month, "December: 17 days together."
    public func monthLine(_ month: DailyMonthID, together: Int, isCurrent: Bool) -> String {
        let days = together == 1 ? "1 day" : "\(together) days"
        return "\(monthName(month))\(isCurrent ? " so far" : ""): \(days) together."
    }

    // MARK: The switcher

    /// The tile's one line for the round on the root, or nil when there is no news.
    public func glance(for board: DailyBoard, firstLookPending: Bool) -> String? {
        guard let shown = board.shown else { return nil }
        switch shown.phase {
        case let .due(partner): return partner.hasPosted ? "\(self.partner) posted. Your turn." : "Time to post"
        case let .sending(_, delivery, _):
            switch delivery {
            case .notSent: return "Your photo wasn't sent"
            case .spaceFull: return "This space is full"
            case .sending, .waitingForNetwork: return "Sending your photo"
            }
        case .waiting: return partnerHasJoined ? "Waiting for \(partner)" : "\(partner) hasn't joined yet"
        case .together: return firstLookPending ? "Both in. Have a look." : "You both posted"
        case .onlyMine, .missed, .notARound: return nil
        }
    }

    // MARK: What the partner's phone is told

    /// The notification the partner's phone may show when your post arrives.
    public static func postNotice(from me: String, partnerPosted: Bool) -> String {
        partnerPosted ? "\(me) posted today's Ripple. See it now." : "\(me) posted today's Ripple. Post yours to see it."
    }

    /// The notification the partner's phone may show when a note arrives.
    public static func noteNotice(from me: String, text: String) -> String {
        let line = "\(me): \(text)"
        guard line.utf16.count > 300 else { return line }
        var cut = ""
        for character in line {
            if (cut + String(character)).utf16.count > 299 { break }
            cut.append(character)
        }
        return cut + "…"
    }
}

extension String {
    /// The text with its first letter in upper case: "Just now", "22 min ago".
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
