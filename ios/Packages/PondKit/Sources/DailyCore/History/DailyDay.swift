import Foundation
import PondCore

/// What this phone knows of one member's post for a day.
public enum DailySide: Equatable, Sendable {
    /// No post.
    case missing
    /// A post exists and its content is not readable here: the partner's, while you have
    /// not posted for that day.
    case sealed
    /// A post and its content, in a form safe to show.
    case revealed(DailyPost)

    /// Whether the member posted, readable or not.
    public var hasPosted: Bool {
        self != .missing
    }

    /// The post when it can be shown.
    public var post: DailyPost? {
        if case let .revealed(post) = self { return post }
        return nil
    }
}

/// One day of Ripple from one member's point of view: your side and your partner's.
public struct DailyDay: Equatable, Sendable, Identifiable {
    /// Who posted on a day.
    public enum Status: Equatable, Sendable {
        /// Both posted: the day shows both photos.
        case both
        /// Only you posted: your photo and an empty place for the partner's.
        case mineOnly
        /// Only the partner posted: their photo stays locked.
        case theirsOnly
        /// Nobody posted.
        case neither
    }

    /// The day, in the space's calendar.
    public let day: DayStamp
    /// Your post.
    public let mine: DailySide
    /// Your partner's post. It is only ever `revealed` next to a post of your own.
    public let theirs: DailySide

    /// The day identifies the entry.
    public var id: DayStamp { day }

    /// A day with the two sides as given, except that the partner's post is sealed again
    /// when you have none: nothing upstream can reveal it early.
    public init(day: DayStamp, mine: DailySide, theirs: DailySide) {
        self.day = day
        self.mine = mine
        self.theirs = mine.hasPosted || !theirs.hasPosted ? theirs : .sealed
    }

    /// Who posted.
    public var status: Status {
        switch (mine.hasPosted, theirs.hasPosted) {
        case (true, true): return .both
        case (true, false): return .mineOnly
        case (false, true): return .theirsOnly
        case (false, false): return .neither
        }
    }
}
