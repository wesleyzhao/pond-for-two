/// The JSON shapes the workout web app stores, as far as they differ from Paddle's own.
///
/// A day is stored in the same shape as `LiftDay`, with its change time `u` beside the fields.

/// Enough of a backup to tell whether it is one, read before anything else is trusted.
struct WebBackupHeader: Decodable {
    let app: String?
    let v: Int?
    let hasSessions: Bool

    private enum CodingKeys: String, CodingKey {
        case app, v, sessions
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        app = try? fields.decode(String.self, forKey: .app)
        v = try? fields.decode(Int.self, forKey: .v)
        hasSessions = fields.contains(.sessions)
    }
}

/// The backup the web page exports.
struct WebBackup: Decodable {
    let settings: WebSettings?
    let sessions: [String: WebDay]
}

/// The body of the web API's answer: every document of one person.
struct WebRows: Decodable {
    let docs: [Row]

    struct Row: Decodable {
        /// "settings" or a day key.
        let id: String
        /// The document as JSON text.
        let j: String
        /// When it was last changed, in milliseconds since 1970.
        let u: Int
    }
}

/// A day as the web app stores it.
struct WebDay: Decodable {
    let day: LiftDay
    let changedAt: Int

    private enum CodingKeys: String, CodingKey {
        case u
    }

    init(from decoder: Decoder) throws {
        day = try LiftDay(from: decoder)
        changedAt = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(Int.self, forKey: .u) ?? 0
    }
}

/// Settings as the web app stores them: no variant, and renames in its older single-slot form.
struct WebSettings: Decodable {
    let settings: LiftSettings
    /// The rest goal exactly as stored, in seconds. `settings.restSeconds` is this number brought
    /// inside what a rest can be; the import refuses a rest goal outside that, so it checks this one.
    let storedRest: Int
    let changedAt: Int

    private enum CodingKeys: String, CodingKey {
        case maxes, bw, round, unit, rest, names, u
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let maxes = try fields.decodeIfPresent([String: String].self, forKey: .maxes) ?? [:]
        // The web page ignores a rename table it cannot read, so the import does too.
        let renames = (try? fields.decode([String: WebRename].self, forKey: .names)) ?? [:]
        storedRest = try fields.decodeIfPresent(Int.self, forKey: .rest) ?? LiftSettings.defaultRestSeconds
        settings = LiftSettings(
            maxes: maxes.filter { MaxLift(rawValue: $0.key) != nil },
            bodyweight: try fields.decodeIfPresent(String.self, forKey: .bw) ?? "",
            round: try fields.decodeIfPresent(String.self, forKey: .round) ?? LiftSettings.defaultRound,
            unit: try fields.decodeIfPresent(String.self, forKey: .unit) ?? LiftSettings.defaultUnit,
            restSeconds: storedRest,
            names: renames.compactMapValues { $0.rule.map { [$0] } }
        )
        changedAt = try fields.decodeIfPresent(Int.self, forKey: .u) ?? 0
    }
}

/// One entry of the web app's rename table: a name for every week (its oldest form, plain text),
/// a name from a week on, or nothing (a cleared entry, or a shape the page would ignore).
struct WebRename: Decodable {
    /// The rule the entry stands for, or nil when it renames nothing.
    let rule: RenameRule?

    private enum CodingKeys: String, CodingKey {
        case n, from
    }

    init(from decoder: Decoder) throws {
        var name = ""
        var week = 0
        if let text = try? decoder.singleValueContainer().decode(String.self) {
            name = text
        } else if let fields = try? decoder.container(keyedBy: CodingKeys.self) {
            name = (try? fields.decode(String.self, forKey: .n)) ?? ""
            week = (try? fields.decode(Int.self, forKey: .from)) ?? (try? fields.decode(String.self, forKey: .from)).flatMap(Int.init) ?? 0
        }
        name = LiftNames.tidied(name)
        rule = name.isEmpty ? nil : RenameRule(name: name, fromWeek: Swift.max(0, week))
    }
}
