import Foundation
import PondCore

/// What this phone knows of the partner's side of a round while their post cannot be seen.
public enum DailyPartner: Equatable, Sendable {
    /// No post from the partner.
    case nothing
    /// The partner posted, at `at` when the phone knows when. The post stays sealed.
    case posted(at: Date?)

    /// Whether the partner posted.
    public var hasPosted: Bool {
        self != .nothing
    }
}

/// Where your post is on its way to the server.
public enum DailyDelivery: Equatable, Sendable {
    /// In the outbox, and the phone is sending or about to.
    case sending
    /// In the outbox, and the phone has no connection: it goes once it has one.
    case waitingForNetwork
    /// The server would not take it and the phone has stopped trying. The photos are still on
    /// the phone; "Try again" sends them once more.
    case notSent
    /// The server would not take it because the space has no room left (`quota`). Sending it
    /// again does not help until room is made; the photos stay on the phone.
    case spaceFull
}

/// One round from one member's side, in the words of docs/design/visual.md, section 11: the
/// phase decides the header, both halves of the photo pair and what sits under them.
public enum DailyPhase: Equatable, Sendable {
    /// The round is open and you have not posted.
    case due(partner: DailyPartner)
    /// Your post is made and not yet on the server. The partner's stays sealed until it is.
    case sending(mine: DailyPost, delivery: DailyDelivery, partner: DailyPartner)
    /// Your post is on the server and the partner's is not there yet. While the round is open
    /// this is "Waiting for Miles". The partner may have posted already, if their post has not
    /// reached this phone in its revealed form yet.
    case waiting(mine: DailyPost)
    /// Both posted and both posts can be seen.
    case together(mine: DailyPost, theirs: DailyPost)
    /// The round closed and only you posted.
    case onlyMine(mine: DailyPost)
    /// The round closed and you did not post. `partner` says whether they did; their post
    /// stays locked for good.
    case missed(partner: DailyPartner)
    /// Not a round: a day before the space's first Ripple, a round whose moment is still ahead,
    /// or a round that never opens (`DailySchedule.round(on:)`).
    case notARound

    /// The phase of `round` at `now`, first match wins:
    ///
    /// 1. A post of yours that is not delivered (`delivery` is not nil): `sending`, whatever
    ///    the time. A late post stays possible while it waits in the outbox.
    /// 2. A post of yours: `together` when the partner's can be seen, otherwise `waiting`
    ///    while the round is open (or while the partner's is still sealed: it unlocks at the
    ///    next sync) and `onlyMine` once it has closed without one.
    /// 3. A round that has not opened, or never opens: `notARound`.
    /// 4. A round that has closed: `missed`.
    /// 5. Otherwise `due`.
    ///
    /// - Parameters:
    ///   - mine: your post for the round's day, delivered or not.
    ///   - delivery: nil when `mine` is on the server.
    ///   - theirs: the partner's side as `DailyDay` keeps it: only revealed next to a post of
    ///     yours. Passing a revealed post without one of yours shows nothing of it.
    ///   - partnerPostedAt: when the partner posted, when the phone knows.
    ///
    /// Posts are returned in their `normalized` form.
    public static func of(
        _ round: DailyRound, at now: Date, mine: DailyPost?, delivery: DailyDelivery?, theirs: DailySide,
        partnerPostedAt: Date? = nil
    ) -> DailyPhase {
        let partner: DailyPartner = theirs.hasPosted ? .posted(at: partnerPostedAt) : .nothing
        if let mine {
            let mine = mine.normalized
            if let delivery { return .sending(mine: mine, delivery: delivery, partner: partner) }
            if let theirs = theirs.post { return .together(mine: mine, theirs: theirs.normalized) }
            if theirs.hasPosted || now < round.closesAt { return .waiting(mine: mine) }
            return .onlyMine(mine: mine)
        }
        if now < round.opensAt || round.opensAt >= round.closesAt { return .notARound }
        if now >= round.closesAt { return .missed(partner: partner) }
        return .due(partner: partner)
    }

    /// Your post, when you made one: delivered, on its way, or refused.
    public var mine: DailyPost? {
        switch self {
        case let .sending(mine, _, _), let .waiting(mine), let .together(mine, _), let .onlyMine(mine): return mine
        case .due, .missed, .notARound: return nil
        }
    }

    /// The partner's post, when it can be seen.
    public var theirs: DailyPost? {
        if case let .together(_, theirs) = self { return theirs }
        return nil
    }

    /// Whether this phase asks you to post: the round is open and you have not.
    public var isDue: Bool {
        if case .due = self { return true }
        return false
    }
}
