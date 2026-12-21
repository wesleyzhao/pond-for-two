/// An exercise a person added to one of their days, on top of the program.
///
/// It is logged like a sets-and-reps exercise, under the key "a" followed by its id.
public struct AddedExercise: Equatable, Sendable {
    /// Unique within the day.
    public var id: String
    /// Why it was added, when it came from an injury swap ("for clean"). Empty otherwise.
    public var reason: String
    /// The name the person gave it.
    public var name: String
    /// The reps asked of each set, as typed. One entry per set; entries may be empty.
    public var reps: [String]

    /// An exercise to add to a day, with the reps asked of each of its sets.
    public init(id: String, reason: String = "", name: String, reps: [String]) {
        self.id = id
        self.reason = reason
        self.name = name
        self.reps = reps
    }

    /// The key its log is stored under in the day.
    public var key: String {
        "a" + id
    }

    /// The added exercise in the shape program exercises have.
    public var exercise: Exercise {
        Exercise(kind: .setsAndReps, name: name, sets: reps.map { PlannedSet(reps: $0) })
    }
}

/// Stored in the web app's shape: `{ "id", "for", "e": { "k": "sr", "n", "sets": [{ "r" }] } }`.
extension AddedExercise: Codable {
    private enum CodingKeys: String, CodingKey {
        case id
        case reason = "for"
        case plan = "e"
    }

    private struct Plan: Codable {
        var k: String
        var n: String
        var sets: [Row]

        struct Row: Codable {
            var r: String?
        }
    }

    /// Reads the web app's shape. Refuses anything but a sets-and-reps exercise: the only kind a person can add.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let plan = try fields.decode(Plan.self, forKey: .plan)
        guard plan.k == ExerciseKind.setsAndReps.rawValue else {
            throw DecodingError.dataCorruptedError(forKey: .plan, in: fields, debugDescription: "an added exercise must be of kind sr")
        }
        self.init(
            id: try fields.decode(String.self, forKey: .id),
            reason: try fields.decodeIfPresent(String.self, forKey: .reason) ?? "",
            name: plan.n,
            reps: plan.sets.map { $0.r ?? "" }
        )
    }

    /// Writes the web app's shape: `{ id, for, e: { k: "sr", n, sets: [{ r }] } }`.
    public func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try fields.encode(reason, forKey: .reason)
        let plan = Plan(k: ExerciseKind.setsAndReps.rawValue, n: name, sets: reps.map { Plan.Row(r: $0) })
        try fields.encode(plan, forKey: .plan)
    }
}
