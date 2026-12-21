/// One row of an exercise as a person logged it.
///
/// Weight and reps are kept exactly as typed. They are read as numbers only for arithmetic,
/// and leniently ("135 lb" counts as 135).
public struct SetLog: Codable, Equatable, Sendable {
    /// The id shown for the single row of a rep-total exercise before anything is stored for it.
    /// It becomes a new id when the exercise is first written.
    public static let unsavedID = "v0"

    /// Unique within the day. A planned set's id comes from its place in the plan (see `plannedID`);
    /// a set a person added has a random id.
    public var id: String
    /// Which planned set this row follows, or nil for a row with no plan behind it.
    public var planIndex: Int?
    /// The weight as typed, in the person's unit. Empty when none was entered.
    public var weight: String
    /// The reps as typed. Empty when none were entered.
    public var reps: String
    /// Whether the person ticked the set as finished.
    public var done: Bool
    /// A note on this set.
    public var note: String

    /// An empty row unless given otherwise.
    public init(id: String, planIndex: Int? = nil, weight: String = "", reps: String = "", done: Bool = false, note: String = "") {
        self.id = id
        self.planIndex = planIndex
        self.weight = weight
        self.reps = reps
        self.done = done
        self.note = note
    }

    /// The id of the set that stands for a planned set: "p3.s0" for exercise "p3", first planned set.
    ///
    /// The id depends only on the position, so two phones that open the same day agree on it.
    public static func plannedID(exercise key: String, planIndex: Int) -> String {
        "\(key).s\(planIndex)"
    }

    /// The rows an exercise starts with: one per planned set, or one open row for a rep total.
    public static func initial(for exercise: Exercise, key: String) -> [SetLog] {
        switch exercise.kind {
        case .percent, .setsAndReps:
            return exercise.sets.indices.map { SetLog(id: plannedID(exercise: key, planIndex: $0), planIndex: $0) }
        case .total:
            return [SetLog(id: unsavedID)]
        case .text, .run:
            return []
        }
    }

    /// Whether anything was entered on the row.
    public var hasData: Bool {
        !weight.isEmpty || !reps.isEmpty || done || !note.isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case id, done, note
        case planIndex = "pi"
        case weight = "w"
        case reps = "r"
    }

    /// Reads a stored row. Only the id is required; a missing field is empty.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try fields.decode(String.self, forKey: .id),
            planIndex: try fields.decodeIfPresent(Int.self, forKey: .planIndex),
            weight: try fields.decodeIfPresent(String.self, forKey: .weight) ?? "",
            reps: try fields.decodeIfPresent(String.self, forKey: .reps) ?? "",
            done: try fields.decodeIfPresent(Bool.self, forKey: .done) ?? false,
            note: try fields.decodeIfPresent(String.self, forKey: .note) ?? ""
        )
    }
}
