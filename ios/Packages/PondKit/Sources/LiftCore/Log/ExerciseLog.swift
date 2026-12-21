/// What a person logged for one exercise on one day.
///
/// Nothing is stored for an exercise until it is first touched; until then its rows are the
/// plan's (see `LiftBook.sets`).
public struct ExerciseLog: Codable, Equatable, Sendable {
    /// A note on the exercise as a whole.
    public var note: String
    /// How many repeats of a run were done.
    public var runCount: Int
    /// Whether a text exercise, such as the warm-up, was marked done.
    public var done: Bool
    /// A name the person gave this exercise for this day only. Nil when there is none.
    public var dayName: String?
    /// The rows, in the order shown. Empty for a run or a text exercise.
    public var sets: [SetLog]

    /// A log with nothing in it unless given.
    public init(note: String = "", runCount: Int = 0, done: Bool = false, dayName: String? = nil, sets: [SetLog] = []) {
        self.note = note
        self.runCount = runCount
        self.done = done
        self.dayName = dayName
        self.sets = sets
    }

    /// Whether anything was logged: a set with data, a run count, a tick or a note.
    public var hasData: Bool {
        sets.contains(where: \.hasData) || runCount > 0 || done || !note.isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case note, done, sets
        case runCount = "c"
        case dayName = "nm"
    }

    /// Reads a stored exercise. Missing fields take their empty value; an empty day name means none.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let name = try fields.decodeIfPresent(String.self, forKey: .dayName) ?? ""
        self.init(
            note: try fields.decodeIfPresent(String.self, forKey: .note) ?? "",
            runCount: try fields.decodeIfPresent(Int.self, forKey: .runCount) ?? 0,
            done: try fields.decodeIfPresent(Bool.self, forKey: .done) ?? false,
            dayName: name.isEmpty ? nil : name,
            sets: try fields.decodeIfPresent([SetLog].self, forKey: .sets) ?? []
        )
    }
}
