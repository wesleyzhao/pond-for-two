import Foundation
import PondCore

/// A local notification Ripple wants on the phone, as plain values. The shell turns it into
/// a system notification and words it.
public struct DailyNotification: Equatable, Sendable, Identifiable {
    /// Why the phone buzzes.
    public enum Kind: String, Equatable, Sendable {
        /// The day's moment: time to take today's photo.
        case moment
        /// A second nudge for someone who has not posted since the moment.
        case reminder
    }

    /// The same for the same kind and day on every planning, so that scheduling a new plan
    /// replaces what was scheduled before instead of adding to it.
    public let id: String
    /// When it should fire.
    public let fireAt: Date
    /// The day whose round it is about.
    public let day: DayStamp
    /// Moment or reminder.
    public let kind: Kind

    /// A notification of `kind` about `day`'s round, to fire at `fireAt`. Plans use
    /// `DailyNotificationPlan.id(_:for:)` for `id`.
    public init(id: String, fireAt: Date, day: DayStamp, kind: Kind) {
        self.id = id
        self.fireAt = fireAt
        self.day = day
        self.kind = kind
    }
}

/// Decides which local notifications Ripple should have scheduled.
public enum DailyNotificationPlan {
    /// How many coming moments are planned. A phone that is not opened for this many days
    /// stops buzzing until it is opened again.
    public static let momentsAhead = 14

    /// How long after a moment the reminder comes, in seconds: two hours.
    public static let reminderDelay = 2 * 3600

    /// The id of the notification of `kind` for `day`: `daily.moment.2026-12-20`.
    public static func id(_ kind: DailyNotification.Kind, for day: DayStamp) -> String {
        "\(Daily.miniAppID).\(kind.rawValue).\(Daily.key(for: day))"
    }

    /// Everything that should be scheduled as of `now`, soonest first.
    ///
    /// - **Moments**: the moments of the `momentsAhead` days after the open round's, one a
    ///   day. A round that never opens (see `DailySchedule.round(on:)`) gets none.
    /// - **Reminders**: for the round that is open now and for each of those coming days, one
    ///   reminder `reminderDelay` after the day's moment, unless the day is in `postedDays`,
    ///   or the reminder's time has passed, or the round would already have closed by then
    ///   (two moments can be less than two hours apart when the window is wide).
    ///
    /// Nothing here is in the past. `postedDays` are the days this member has a post for,
    /// sent or still in the outbox; posting and planning again is what removes a reminder.
    public static func plan(now: Date, schedule: DailySchedule, postedDays: Set<DayStamp>) -> [DailyNotification] {
        let open = schedule.openRound(at: now)
        let coming = (1...momentsAhead).map { schedule.round(on: open.day.adding(days: $0)) }

        let moments = coming.filter { $0.opensAt < $0.closesAt }.map { round in
            DailyNotification(id: id(.moment, for: round.day), fireAt: round.opensAt, day: round.day, kind: .moment)
        }
        let reminders = ([open] + coming).compactMap { round -> DailyNotification? in
            let fireAt = round.opensAt.addingTimeInterval(TimeInterval(reminderDelay))
            guard !postedDays.contains(round.day), fireAt < round.closesAt else { return nil }
            return DailyNotification(id: id(.reminder, for: round.day), fireAt: fireAt, day: round.day, kind: .reminder)
        }
        return (moments + reminders)
            .filter { $0.fireAt > now }
            .sorted { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }
    }
}
