import Foundation

/// What the Today screen shows for one round, from one member's side.
///
/// The first four cases are the design's; `missed` is what a round that closed without a
/// post needs, so that a past day can be opened in the same view.
public enum DailyToday: Equatable, Sendable {
    /// The round has not opened: its moment is still ahead, at `until`. Neither partner
    /// knows the time before the nudge, so a screen says only that it has not happened yet.
    case waiting(until: Date)
    /// Time to post. `partnerPosted` is all that is known of the partner's side: their post
    /// stays sealed until yours is stored.
    case open(partnerPosted: Bool)
    /// Your post is made and still in this phone's outbox. The partner's stays sealed until
    /// yours is delivered.
    case sending
    /// Your post is stored. `theirs` is the partner's post once it has been revealed, and
    /// nil while they have not posted or their post has not arrived yet.
    case posted(mine: DailyPost, theirs: DailyPost?)
    /// The round closed and you never posted. The partner's post, if any, stays sealed.
    case missed(partnerPosted: Bool)
}

extension DailyToday {
    /// The state of `round` at `now`.
    ///
    /// Pass the open round (`DailySchedule.openRound(at:)`) for the Today screen, or a past
    /// round to show that day. The rules, first match wins:
    ///
    /// 1. You have a post that is still in the outbox: `sending`.
    /// 2. You have a post: `posted`, with the partner's when it is revealed.
    /// 3. The round has not opened: `waiting`.
    /// 4. The round has closed: `missed`.
    /// 5. Otherwise `open`.
    ///
    /// - Parameters:
    ///   - mine: Your post for the round's day, if you made one.
    ///   - mineIsInOutbox: Whether that post is still waiting to be sent. Ignored without a post.
    ///   - partnerPosted: Whether the partner has a post for the day, sealed or not.
    ///   - theirs: The partner's post when it has been revealed. It is only passed on next to
    ///     a post of your own, so a mistake upstream cannot show it early. Having it counts
    ///     as the partner having posted.
    ///
    /// Posts are returned in their `normalized` form, safe to show.
    public static func state(
        of round: DailyRound, at now: Date, mine: DailyPost?, mineIsInOutbox: Bool, partnerPosted: Bool,
        theirs: DailyPost?
    ) -> DailyToday {
        let partnerPosted = partnerPosted || theirs != nil
        if let mine {
            return mineIsInOutbox ? .sending : .posted(mine: mine.normalized, theirs: theirs?.normalized)
        }
        if now < round.opensAt { return .waiting(until: round.opensAt) }
        if now >= round.closesAt { return .missed(partnerPosted: partnerPosted) }
        return .open(partnerPosted: partnerPosted)
    }
}

extension DailySchedule {
    /// Whether today's moment is still ahead at `instant`, so the open round belongs to an
    /// earlier day, normally yesterday. The Today screen then shows that round under a line
    /// saying today's has not happened yet.
    public func isBeforeTodaysMoment(_ instant: Date) -> Bool {
        openRound(at: instant).day != day(at: instant)
    }
}
