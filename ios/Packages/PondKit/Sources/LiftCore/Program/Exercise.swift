/// How an exercise is logged.
public enum ExerciseKind: String, Codable, Equatable, Sendable, CaseIterable {
    /// A line with nothing to count, such as the warm-up: done or not done.
    case text
    /// Conditioning counted in repeats, such as "15-10s".
    case run
    /// Sets and reps, with any weight.
    case setsAndReps = "sr"
    /// Sets and reps where every set is a percent of a one-rep max.
    case percent = "pct"
    /// A number of reps to reach in as many sets as it takes.
    case total

    /// Whether the exercise is logged as rows of weight and reps.
    public var hasSets: Bool {
        self == .setsAndReps || self == .percent || self == .total
    }
}

/// One set the program asks for.
public struct PlannedSet: Codable, Equatable, Sendable {
    /// The reps as the sheet writes them: "5", "5 each leg", "AMAP" (as many as possible) or "max" (to failure).
    /// Empty on an added exercise with no reps given.
    public var reps: String
    /// The percent of the exercise's max to lift, on percent exercises.
    public var percent: Double?
    /// The top of a percent range ("90-95"), where the sheet gives one.
    public var percentHigh: Double?
    /// A weight the sheet fixes for this set, used as written.
    public var fixedWeight: String?

    /// A planned set of `reps`, with a percent of the max or a fixed weight when the plan gives one.
    public init(reps: String, percent: Double? = nil, percentHigh: Double? = nil, fixedWeight: String? = nil) {
        self.reps = reps
        self.percent = percent
        self.percentHigh = percentHigh
        self.fixedWeight = fixedWeight
    }
}

/// One exercise of a day: a line of the program, or one a person added to their own day.
public struct Exercise: Equatable, Sendable {
    /// How it is logged.
    public var kind: ExerciseKind
    /// The name the program gives it. A person may show it under another name (see `RenameRule`).
    public var name: String
    /// The line as the sheet has it, name included. Empty for added exercises.
    public var raw: String
    /// Extra lines of advice shown under the name.
    public var cues: [String]
    /// Whether the sheet pairs this exercise with the one before it.
    public var supersetWithPrevious: Bool
    /// Whether the sheet pairs this exercise with the one after it.
    public var supersetWithNext: Bool
    /// How many repeats a run asks for.
    public var count: Int?
    /// The rep total a `total` exercise asks for.
    public var target: Int?
    /// The one-rep max a percent exercise is based on.
    public var max: MaxLift?
    /// The share of that max the percents apply to: 0.7 for a front squat based on the squat max.
    public var maxFactor: Double
    /// When set, the target weight is this percent of bodyweight instead of a percent of a max.
    public var bodyweightPercent: Double?
    /// The sets the program asks for. Empty for text, run and total exercises.
    public var sets: [PlannedSet]

    /// An exercise as the program or a person defines it.
    public init(
        kind: ExerciseKind,
        name: String,
        raw: String = "",
        cues: [String] = [],
        supersetWithPrevious: Bool = false,
        supersetWithNext: Bool = false,
        count: Int? = nil,
        target: Int? = nil,
        max: MaxLift? = nil,
        maxFactor: Double = 1,
        bodyweightPercent: Double? = nil,
        sets: [PlannedSet] = []
    ) {
        self.kind = kind
        self.name = name
        self.raw = raw
        self.cues = cues
        self.supersetWithPrevious = supersetWithPrevious
        self.supersetWithNext = supersetWithNext
        self.count = count
        self.target = target
        self.max = max
        self.maxFactor = maxFactor
        self.bodyweightPercent = bodyweightPercent
        self.sets = sets
    }

    /// The planned set at a stored plan index, or nil when the index points at nothing.
    public func plannedSet(at planIndex: Int?) -> PlannedSet? {
        guard let planIndex, sets.indices.contains(planIndex) else { return nil }
        return sets[planIndex]
    }

    /// The plan as shown under the name: the sheet's line without the name it starts with.
    ///
    /// Lines that do not start with the name ("150 reps Abs") are shown whole.
    public var planText: String {
        guard raw.lowercased().hasPrefix(name.lowercased()) else { return raw }
        let rest = raw.dropFirst(name.count)
        return String(rest.drop { $0.isWhitespace || $0 == "," || $0 == ":" || $0 == "-" })
    }
}

extension Exercise: Decodable {
    private enum CodingKeys: String, CodingKey {
        case kind, name, raw, cues, supersetWithPrevious, supersetWithNext, count, target, max, maxFactor, bodyweightPercent, sets
    }

    /// Reads an exercise of the bundled program, where fields at their usual value are left out.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: try fields.decode(ExerciseKind.self, forKey: .kind),
            name: try fields.decode(String.self, forKey: .name),
            raw: try fields.decode(String.self, forKey: .raw),
            cues: try fields.decodeIfPresent([String].self, forKey: .cues) ?? [],
            supersetWithPrevious: try fields.decodeIfPresent(Bool.self, forKey: .supersetWithPrevious) ?? false,
            supersetWithNext: try fields.decodeIfPresent(Bool.self, forKey: .supersetWithNext) ?? false,
            count: try fields.decodeIfPresent(Int.self, forKey: .count),
            target: try fields.decodeIfPresent(Int.self, forKey: .target),
            max: try fields.decodeIfPresent(MaxLift.self, forKey: .max),
            maxFactor: try fields.decodeIfPresent(Double.self, forKey: .maxFactor) ?? 1,
            bodyweightPercent: try fields.decodeIfPresent(Double.self, forKey: .bodyweightPercent),
            sets: try fields.decodeIfPresent([PlannedSet].self, forKey: .sets) ?? []
        )
    }
}

/// An exercise the sheet offers in place of another when something is injured.
public struct InjurySwap: Codable, Equatable, Sendable {
    /// The line as the sheet has it: "DB Shrugs 5 x 15 for clean".
    public var text: String
    /// The exercise to do instead.
    public var name: String
    /// How many sets it asks for.
    public var sets: Int
    /// The reps of each set, as written.
    public var reps: String
    /// What it stands in for, as the sheet words it ("for clean"). May be empty.
    public var reason: String

    private enum CodingKeys: String, CodingKey {
        case text, name, sets, reps
        case reason = "for"
    }
}
