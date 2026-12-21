/// Everything the log's questions are asked of: the program, one person's settings and their days.
///
/// A value, with no clock and no storage. Screens ask it what to show ("which rows does this
/// exercise have", "what did I lift last time"); `LiftSession` changes it.
public struct LiftBook: Equatable, Sendable {
    /// The program in the variant the settings choose.
    public var program: Program
    /// The person's settings.
    public var settings: LiftSettings
    /// The days logged so far. A day with nothing logged has no entry.
    public var days: [DayKey: LiftDay]

    /// A book over a program, empty unless settings and days are given.
    public init(program: Program, settings: LiftSettings = LiftSettings(), days: [DayKey: LiftDay] = [:]) {
        self.program = program
        self.settings = settings
        self.days = days
    }

    /// The exercises of a day in the order shown: the program's, then the ones the person added.
    /// Empty for a day outside the program.
    public func exercises(on day: DayKey) -> [DayExercise] {
        guard let planned = program.day(day) else { return [] }
        let fromProgram = planned.exercises.enumerated().map {
            DayExercise(key: DayExercise.programKey($0.offset), exercise: $0.element, added: nil)
        }
        let added = (days[day]?.added ?? []).map { DayExercise(key: $0.key, exercise: $0.exercise, added: $0) }
        return fromProgram + added
    }

    /// The exercise stored under a key on a day, or nil when the day has none.
    public func exercise(_ key: String, on day: DayKey) -> DayExercise? {
        exercises(on: day).first { $0.key == key }
    }

    /// The rows to show for an exercise: what is stored, or the rows it starts with while nothing is.
    public func sets(of item: DayExercise, on day: DayKey) -> [SetLog] {
        days[day]?.exercises[item.key]?.sets ?? SetLog.initial(for: item.exercise, key: item.key)
    }

    /// The target of one row of an exercise under this person's settings.
    public func target(for item: DayExercise, set: SetLog) -> Target {
        settings.target(for: item.exercise, set: item.exercise.plannedSet(at: set.planIndex))
    }
}
