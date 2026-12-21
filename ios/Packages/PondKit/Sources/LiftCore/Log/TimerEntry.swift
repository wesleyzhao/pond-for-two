/// A timed set or a timed rest, as kept in the day's log.
public struct TimerEntry: Codable, Equatable, Sendable {
    /// What was timed.
    public enum Kind: String, Codable, Equatable, Sendable {
        /// A set being lifted.
        case set
        /// Stored as "break", the web app's word for it.
        case rest = "break"
    }

    /// Whether a set or a rest was timed.
    public var kind: Kind
    /// When it began, in milliseconds since 1970.
    public var start: Int
    /// When it ended, in milliseconds since 1970.
    public var end: Int
    /// The key of the exercise the set belongs to.
    public var exercise: String
    /// The id of the set that was timed, or that the rest followed.
    public var setID: String
    /// How the set was named when timed: "Squat · set 3".
    public var label: String
    /// A remark the app adds, such as which other set ended this one.
    public var note: String?

    /// An entry for a set or a rest that ran from `start` to `end`.
    public init(kind: Kind, start: Int, end: Int, exercise: String, setID: String, label: String, note: String? = nil) {
        self.kind = kind
        self.start = start
        self.end = end
        self.exercise = exercise
        self.setID = setID
        self.label = label
        self.note = note
    }

    /// How long it lasted, in milliseconds. Negative when it is stored as ending before it began.
    public var duration: Int {
        end.subtractingClamped(start)
    }

    private enum CodingKeys: String, CodingKey {
        case note
        case kind = "t"
        case start = "a"
        case end = "b"
        case exercise = "ex"
        case setID = "sid"
        case label = "lab"
    }

    /// Reads a stored entry. The kind and both times are required.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let note = try fields.decodeIfPresent(String.self, forKey: .note) ?? ""
        self.init(
            kind: try fields.decode(Kind.self, forKey: .kind),
            start: try fields.decode(Int.self, forKey: .start),
            end: try fields.decode(Int.self, forKey: .end),
            exercise: try fields.decodeIfPresent(String.self, forKey: .exercise) ?? "",
            setID: try fields.decodeIfPresent(String.self, forKey: .setID) ?? "",
            label: try fields.decodeIfPresent(String.self, forKey: .label) ?? "",
            note: note.isEmpty ? nil : note
        )
    }
}
