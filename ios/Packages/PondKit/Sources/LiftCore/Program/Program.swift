/// The 16-week training program in one variant: three days a week, each a list of exercises.
///
/// A program is data. It is bundled with the app (see `Program.bundled`) and never edited by a
/// person; what a person does is stored separately, by position (see `LiftDay`).
public struct Program: Decodable, Equatable, Sendable {
    /// The file format this build reads.
    public static let schemaVersion = 1
    /// How many weeks the program has.
    public static let weekCount = 16
    /// How many training days a week has.
    public static let daysPerWeek = 3
    /// Exercises in the whole program. Both variants have the same number at every day.
    public static let exerciseCount = 465

    /// The version of the file's shape.
    public let schemaVersion: Int
    /// Which variant the file holds.
    public let variant: Variant
    /// A neutral name for the variant: "Full" or "Scaled".
    public let title: String
    /// The sixteen weeks, in order.
    public let weeks: [Week]

    /// One week of the program.
    public struct Week: Decodable, Equatable, Sendable {
        /// Advice shown on every day of the week.
        public let notes: [String]
        /// The week's three training days, in order.
        public let days: [Day]
    }

    /// One training day.
    public struct Day: Decodable, Equatable, Sendable {
        /// Advice shown on this day only.
        public let notes: [String]
        /// The day's exercises in order. A log refers to them by this position.
        public let exercises: [Exercise]
        /// Exercises offered in place of others when injured.
        public let swaps: [InjurySwap]

        /// The day's main lifts, for a one-line subtitle: its first three percent-based exercises.
        public var title: String {
            exercises.filter { $0.kind == .percent }.prefix(3).map(\.name).joined(separator: ", ")
        }
    }

    /// The day at a key, or nil when the key is outside the program.
    public func day(_ key: DayKey) -> Day? {
        guard weeks.indices.contains(key.week), weeks[key.week].days.indices.contains(key.day) else { return nil }
        return weeks[key.week].days[key.day]
    }

    /// Every day of the program in order.
    public var dayKeys: [DayKey] {
        weeks.indices.flatMap { week in weeks[week].days.indices.map { DayKey(week: week, day: $0) } }
    }
}
