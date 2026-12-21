import Foundation

/// One set of one exercise on one day.
public struct SetRef: Codable, Hashable, Sendable {
    /// The day the set is on.
    public var day: DayKey
    /// The key of the exercise in the day.
    public var exercise: String
    /// The id of the set.
    public var set: String

    /// The set with an id, in an exercise of a day.
    public init(day: DayKey, exercise: String, set: String) {
        self.day = day
        self.exercise = exercise
        self.set = set
    }
}

/// A set being timed, or the set a rest follows.
public struct TimedSet: Codable, Equatable, Sendable {
    /// When the set or the rest began, in milliseconds since 1970.
    public var start: Int
    /// The set being timed or rested after.
    public var set: SetRef
    /// How the set is named on the timer bar: "Squat · set 3".
    public var label: String

    /// A set timed from `start`, or the set a rest that began at `start` follows.
    public init(start: Int, set: SetRef, label: String) {
        self.start = start
        self.set = set
        self.label = label
    }
}

/// The set and rest timer. It belongs to the phone, not to the log: it is never synced.
///
/// Only the start is stored, so the time shown is always "now minus start" and survives the app
/// being closed.
public enum LiftTimer: Codable, Equatable, Sendable {
    /// Nothing is being timed. `lastSet` is the set the last rest followed, so "next set" can go on from it.
    case idle(lastSet: SetRef?)
    /// A set is being lifted.
    case set(TimedSet)
    /// A rest is running after a set.
    case rest(TimedSet)

    /// The set being timed, rested after, or last rested after.
    public var currentSet: SetRef? {
        switch self {
        case .idle(let lastSet): return lastSet
        case .set(let timed), .rest(let timed): return timed.set
        }
    }

    /// The instant a running rest reaches its goal, for planning the "rest is over" notification.
    /// Nil when no rest is running or the goal is zero.
    public func restGoal(restSeconds: Int) -> Date? {
        guard case .rest(let timed) = self, restSeconds > 0 else { return nil }
        return LiftClock.date(timed.start.addingClamped(restSeconds.multipliedClamped(by: 1000)))
    }

    /// Whether the timer was started so long ago that it must have been forgotten.
    public func isStale(now: Date) -> Bool {
        switch self {
        case .idle: return false
        case .set(let timed), .rest(let timed): return LiftClock.milliseconds(now).subtractingClamped(timed.start) > LiftLimits.staleTimer
        }
    }
}

/// Instants as the log stores them: whole milliseconds since 1970.
public enum LiftClock {
    /// The instant in whole milliseconds since 1970, rounded to the nearest. An instant too far
    /// from 1970 to count is the largest or smallest whole number.
    public static func milliseconds(_ instant: Date) -> Int {
        let milliseconds = (instant.timeIntervalSince1970 * 1000).rounded()
        return Int(exactly: milliseconds) ?? (milliseconds > 0 ? .max : .min)
    }

    /// The instant a number of milliseconds since 1970.
    public static func date(_ milliseconds: Int) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }
}
