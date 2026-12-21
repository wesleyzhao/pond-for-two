/// One person's log of one training day. Its record key is the day's `DayKey` text, "w0d1".
///
/// The JSON keeps the web app's shape (`date`, `note`, `ex`, `add`, `log`), so an existing log
/// imports as a copy.
public struct LiftDay: Codable, Equatable, Sendable {
    /// The version of this shape.
    public var v: Int
    /// The calendar date the session was done, "2026-12-20", or empty while not set.
    public var date: String
    /// A note on the whole session.
    public var note: String
    /// What was logged, by exercise key: "p3" for the program's fourth exercise of the day,
    /// "a" plus an id for an added one.
    public var exercises: [String: ExerciseLog]
    /// Exercises the person added to this day, in the order added.
    public var added: [AddedExercise]
    /// Timed sets and rests, in the order they ended.
    public var timerLog: [TimerEntry]

    /// A day with nothing logged unless given.
    public init(
        date: String = "",
        note: String = "",
        exercises: [String: ExerciseLog] = [:],
        added: [AddedExercise] = [],
        timerLog: [TimerEntry] = []
    ) {
        self.v = 1
        self.date = date
        self.note = note
        self.exercises = exercises
        self.added = added
        self.timerLog = timerLog
    }

    /// Whether the day counts as logged: something ticked, a run counted, or a timed set or rest.
    ///
    /// Weights typed without a tick, and notes, do not count.
    public var isLogged: Bool {
        exercises.values.contains { $0.done || $0.runCount > 0 || $0.sets.contains(where: \.done) } || !timerLog.isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case v, date, note
        case exercises = "ex"
        case added = "add"
        case timerLog = "log"
    }

    /// Reads a stored day. Missing fields take their empty value.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            date: try fields.decodeIfPresent(String.self, forKey: .date) ?? "",
            note: try fields.decodeIfPresent(String.self, forKey: .note) ?? "",
            exercises: try fields.decodeIfPresent([String: ExerciseLog].self, forKey: .exercises) ?? [:],
            added: try fields.decodeIfPresent([AddedExercise].self, forKey: .added) ?? [],
            timerLog: try fields.decodeIfPresent([TimerEntry].self, forKey: .timerLog) ?? []
        )
        v = try fields.decodeIfPresent(Int.self, forKey: .v) ?? 1
    }
}
