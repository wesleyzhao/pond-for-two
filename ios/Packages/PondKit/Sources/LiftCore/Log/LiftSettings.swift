/// One person's Paddle settings. Its record key is "prefs".
///
/// Numbers a person types (maxes, bodyweight, the rounding step) are kept as typed, as the web
/// app keeps them.
public struct LiftSettings: Codable, Equatable, Sendable {
    /// The version of this shape.
    public var v: Int
    /// Which variant of the program this person trains.
    public var variant: Variant
    /// One-rep maxes by lift (`MaxLift` raw values), as typed. A missing or empty entry means not set.
    public var maxes: [String: String]
    /// Bodyweight, as typed.
    public var bodyweight: String
    /// The step target weights are rounded to: "1", "2.5", "5" or "10".
    public var round: String
    /// The unit shown beside weights. A label only: nothing is converted.
    public var unit: String
    /// How long a rest should last before the phone says so, in seconds. 0 means never.
    ///
    /// Always from 0 to `LiftLimits.longestRest`. A number outside that is brought inside it (see
    /// `restSeconds(within:)`) wherever it comes from: the initializer, stored settings, or a
    /// value assigned here.
    public var restSeconds: Int {
        didSet { restSeconds = LiftSettings.restSeconds(within: restSeconds) }
    }
    /// Renames from a week on, by rename key (see `LiftNames.renameKey`), each list sorted by week.
    public var names: [String: [RenameRule]]
    /// The date week 1 starts, "2026-12-21", when the person has set one.
    public var start: String?

    /// Settings as a new person has them, unless given otherwise. A rest goal outside what a rest
    /// can be is brought inside it.
    public init(
        variant: Variant = .full,
        maxes: [String: String] = [:],
        bodyweight: String = "",
        round: String = LiftSettings.defaultRound,
        unit: String = LiftSettings.defaultUnit,
        restSeconds: Int = LiftSettings.defaultRestSeconds,
        names: [String: [RenameRule]] = [:],
        start: String? = nil
    ) {
        self.v = 1
        self.variant = variant
        self.maxes = maxes
        self.bodyweight = bodyweight
        self.round = round
        self.unit = unit
        self.restSeconds = LiftSettings.restSeconds(within: restSeconds)
        self.names = names
        self.start = start
    }

    /// The rounding step a new person starts with.
    public static let defaultRound = "5"
    /// The unit label a new person starts with.
    public static let defaultUnit = "lb"
    /// The rest goal a new person starts with, in seconds.
    public static let defaultRestSeconds = 120
    /// The rounding steps offered.
    public static let roundOptions = ["1", "2.5", "5", "10"]
    /// The unit labels offered.
    public static let unitOptions = ["lb", "kg"]
    /// The rest lengths offered, in seconds.
    public static let restOptions = [60, 90, 120, 180, 240]

    /// A rest goal brought inside what a rest can be: never negative, never over `LiftLimits.longestRest`.
    public static func restSeconds(within seconds: Int) -> Int {
        Swift.min(Swift.max(seconds, 0), LiftLimits.longestRest)
    }

    /// The max typed for a lift, or empty.
    public func max(_ lift: MaxLift) -> String {
        maxes[lift.rawValue] ?? ""
    }

    private enum CodingKeys: String, CodingKey {
        case v, variant, maxes, round, unit, names, start
        case bodyweight = "bw"
        case restSeconds = "rest"
    }

    /// Reads stored settings. Missing fields take their default, and a rest goal outside what a
    /// rest can be is brought inside it, as the initializer does for any rest goal.
    ///
    /// Settings that name a variant this version does not know are refused whole, on purpose:
    /// reading them under another variant would show the person a program they are not on.
    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            variant: try fields.decodeIfPresent(Variant.self, forKey: .variant) ?? .full,
            maxes: try fields.decodeIfPresent([String: String].self, forKey: .maxes) ?? [:],
            bodyweight: try fields.decodeIfPresent(String.self, forKey: .bodyweight) ?? "",
            round: try fields.decodeIfPresent(String.self, forKey: .round) ?? LiftSettings.defaultRound,
            unit: try fields.decodeIfPresent(String.self, forKey: .unit) ?? LiftSettings.defaultUnit,
            restSeconds: try fields.decodeIfPresent(Int.self, forKey: .restSeconds) ?? LiftSettings.defaultRestSeconds,
            names: try fields.decodeIfPresent([String: [RenameRule]].self, forKey: .names) ?? [:],
            start: try fields.decodeIfPresent(String.self, forKey: .start)
        )
        v = try fields.decodeIfPresent(Int.self, forKey: .v) ?? 1
    }
}

/// "From this week on, show this exercise under this name."
///
/// An exercise can have several, one per week a rename starts. The rule with the latest week at
/// or before the week on screen applies. An empty name means the program's own name again.
public struct RenameRule: Codable, Equatable, Sendable {
    /// The name to show, or empty for the program's own.
    public var name: String
    /// The first week it applies to, 0 for week 1.
    public var fromWeek: Int

    /// A rule that shows `name` from `fromWeek` on.
    public init(name: String, fromWeek: Int) {
        self.name = name
        self.fromWeek = fromWeek
    }

    private enum CodingKeys: String, CodingKey {
        case name = "n"
        case fromWeek = "from"
    }
}
