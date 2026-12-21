import Foundation
import PondCore

/// One planned "today's question is waiting" notification, as plain values. The app turns
/// it into a local notification; nothing here knows the notification framework.
public struct QuestionReminder: Equatable, Sendable, Identifiable {
    /// `questions.reminder.<day>`: stable, so planning again replaces and never doubles.
    public let id: String
    /// The instant the reminder fires.
    public let fireAt: Date
    /// The day whose question it is about.
    public let day: DayStamp
}

/// Plans the one daily reminder Deep End sends, at the time the couple chose.
public enum QuestionReminders {
    /// How many days ahead reminders are planned, today included. A phone that is not
    /// opened for longer stops being reminded until it is opened once.
    public static let horizonDays = 14

    /// The reminders still to come, soonest first: one for each of the next 14 days,
    /// starting today, that I have not answered and whose reminder time is not past.
    ///
    /// - Parameters:
    ///   - now: The current instant. Today is the day it falls on in `zone`.
    ///   - reminderMinute: The couple's reminder time, in minutes after midnight
    ///     (`QuestionSettings.reminderMinute`). Outside 0..<1440 nothing is planned.
    ///   - zone: The space's time zone, so both partners are reminded at the same instant.
    ///   - answeredDays: The days I have already answered; they need no reminder.
    ///
    /// On the day the clock jumps forward, a reminder set inside the skipped hour fires at
    /// the first instant after the jump. On the day it falls back, a reminder set inside
    /// the repeated hour fires the first time the clock shows it.
    public static func upcoming(
        now: Date, reminderMinute: Int, zone: TimeZone, answeredDays: Set<DayStamp>
    ) -> [QuestionReminder] {
        let today = DayStamp(now, in: zone)
        return (0..<horizonDays).compactMap { offset in
            guard let day = GregorianDay.day(today, adding: offset), !answeredDays.contains(day),
                  let fireAt = GregorianDay.instant(on: day, minute: reminderMinute, in: zone), fireAt > now
            else { return nil }
            return QuestionReminder(id: id(for: day), fireAt: fireAt, day: day)
        }
    }

    /// The id of the reminder for `day`. The app cancels by it when the day is answered.
    public static func id(for day: DayStamp) -> String {
        "\(Questions.miniAppID).reminder.\(Questions.key(for: day))"
    }
}
