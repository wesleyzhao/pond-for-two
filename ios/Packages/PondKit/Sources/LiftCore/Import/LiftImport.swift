import Foundation

/// Brings a log over from the workout web app, once.
///
/// Two sources hold the same documents: the backup the web page exports, and the rows its API
/// returns. Neither says whose log it is, so the caller picks the program to read it against:
/// the full variant for the web app's person "w", the scaled one for "e".
///
/// Nothing is trusted. The text is limited in size, every field must have the right type,
/// every time and count must be one the web app could have written, and every stored position
/// must exist in the program, because a log is addressed by position and would otherwise
/// attach sets to the wrong lifts.
///
/// Two things are limited only by the size of the text: how many sets are stored for one planned
/// exercise, and how long a note is. A day far larger than any the web page writes is therefore
/// read as it is. Whether it can be stored is not decided here: the records contract takes a
/// value of at most 65,536 bytes (docs/RECORDS.md, section 1.4).
public enum LiftImport {
    /// The largest text accepted, in bytes. A whole 16-week log is well under a tenth of this.
    public static let mostBytes = 5_000_000
    /// The largest single document accepted from the rows form, in UTF-16 units: the web API's own limit.
    public static let mostDocumentLength = 500_000
    /// How far past the moment of the import a time in the log may lie, in days: the web API's own limit.
    /// A change time further ahead would win newest-edit-wins against every later edit.
    public static let mostDaysAhead = 30
    /// How many missing positions an error names.
    static let positionsNamed = 5

    /// The variant a person of the web app trained: "w" the full program, "e" the scaled one. Nil for anyone else.
    public static func variant(ofWebPerson person: String) -> Variant? {
        switch person {
        case "w": return .full
        case "e": return .scaled
        default: return nil
        }
    }

    /// Reads the backup the web page exports: `{ "app": "sfs", "v": 1, "saved", "settings", "sessions" }`.
    ///
    /// `now` is the moment of the import, which bounds the times in the log (see `mostDaysAhead`).
    /// `newID` supplies ids for sets that are not the planned set of their position.
    public static func backup(_ json: Data, against program: Program, now: Date, newID: () -> String) throws -> ImportedLog {
        try checkSize(json.count)
        let header = try decode(WebBackupHeader.self, from: json)
        guard header.app == "sfs", header.hasSessions else { throw LiftImportError.notABackup }
        guard header.v == 1 else { throw LiftImportError.unsupportedVersion(header.v) }
        let backup = try decode(WebBackup.self, from: json)
        let settings = backup.settings.map { (stored: $0, changedAt: $0.changedAt) }
        let days = backup.sessions.mapValues { Imported(value: $0.day, changedAt: $0.changedAt) }
        return try converter(for: program, now: now).convert(settings: settings, days: days, newID: newID)
    }

    /// Reads the rows the web API returns: `{ "docs": [{ "id", "j", "u" }] }`, where `id` is
    /// "settings" or a day key, `j` is the document as JSON text and `u` its change time.
    /// `now` and `newID` are as for `backup`.
    public static func rows(_ json: Data, against program: Program, now: Date, newID: () -> String) throws -> ImportedLog {
        try checkSize(json.count)
        var settings: (stored: WebSettings, changedAt: Int)?
        var days: [String: Imported<LiftDay>] = [:]
        for row in try decode(WebRows.self, from: json).docs {
            let length = row.j.utf16.count
            guard length <= mostDocumentLength else { throw LiftImportError.tooLarge(size: length, limit: mostDocumentLength) }
            guard row.u >= 0 else { throw LiftImportError.invalid("\(row.id): a change time before 1970") }
            let document = Data(row.j.utf8)
            if row.id == "settings" {
                guard settings == nil else { throw LiftImportError.invalid("settings appears twice") }
                settings = (stored: try decode(WebSettings.self, from: document, at: row.id), changedAt: row.u)
            } else {
                guard days[row.id] == nil else { throw LiftImportError.invalid("\(row.id) appears twice") }
                days[row.id] = Imported(value: try decode(WebDay.self, from: document, at: row.id).day, changedAt: row.u)
            }
        }
        return try converter(for: program, now: now).convert(settings: settings, days: days, newID: newID)
    }

    private static func checkSize(_ bytes: Int) throws {
        guard bytes <= mostBytes else { throw LiftImportError.tooLarge(size: bytes, limit: mostBytes) }
    }

    private static func converter(for program: Program, now: Date) -> WebLogConverter {
        let ahead = mostDaysAhead * 24 * 60 * 60 * 1000
        return WebLogConverter(program: program, latestTime: LiftClock.milliseconds(now).addingClamped(ahead))
    }

    private static func decode<Wire: Decodable>(_ type: Wire.Type, from json: Data, at place: String = "") throws -> Wire {
        do {
            return try JSONDecoder().decode(type, from: json)
        } catch let error as DecodingError {
            // A number that is not whole is reported by some decoders as text that is not JSON,
            // without saying where, so the number is looked for here.
            if error.namesNoPlace, let number = WholeNumbers.firstNotWhole(in: json) {
                let field = place.isEmpty ? number : "\(place).\(number)"
                throw LiftImportError.unreadable("\(field) is not a whole number, or is too large")
            }
            throw LiftImportError.unreadable(error.summary(prefix: place))
        } catch {
            throw LiftImportError.unreadable(place.isEmpty ? "not JSON" : "\(place): not JSON")
        }
    }
}

/// A document that was imported, with the time it was last changed in the web app.
public struct Imported<Value: Equatable & Sendable>: Equatable, Sendable {
    /// The document.
    public var value: Value
    /// The web app's change time, in milliseconds since 1970. Kept so that newest-edit-wins goes on working.
    public var changedAt: Int

    /// A document with the time it was last changed.
    public init(value: Value, changedAt: Int) {
        self.value = value
        self.changedAt = changedAt
    }
}

/// One person's log as read from the web app.
public struct ImportedLog: Equatable, Sendable {
    /// The settings, when the source had them. The variant is the one of the program imported against.
    public var settings: Imported<LiftSettings>?
    /// The days, each with its own change time, with set ids rewritten in Paddle's terms.
    public var days: [DayKey: Imported<LiftDay>]
}

/// Why an import was refused. Nothing is imported when one is thrown.
public enum LiftImportError: Error, Equatable, Sendable {
    /// The text is larger than anything the web app writes. Both numbers are in the same unit:
    /// bytes for the whole text, UTF-16 units for one stored row.
    case tooLarge(size: Int, limit: Int)
    /// The text is not JSON, or a field has the wrong type. The message says where.
    case unreadable(String)
    /// The JSON is not a backup of the workout web app.
    case notABackup
    /// The backup is of a version this build does not know. Nil when it names none.
    case unsupportedVersion(Int?)
    /// The log refers to days, exercises or planned sets the program does not have: most likely
    /// it belongs to the other variant. `first` names the first few, `count` says how many there are.
    case positionsNotInProgram(first: [String], count: Int)
    /// A value is of the right type but cannot be right: a negative run count, an unknown unit,
    /// a time far in the future.
    case invalid(String)
}

private extension DecodingError {
    /// The fields leading to the problem, outermost first. Empty when the decoder names none.
    var path: [String] {
        let context: Context?
        switch self {
        case .typeMismatch(_, let found), .valueNotFound(_, let found), .keyNotFound(_, let found), .dataCorrupted(let found):
            context = found
        @unknown default:
            context = nil
        }
        let path = (context?.codingPath ?? []).map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }
        if case .keyNotFound(let key, _) = self { return path + [key.stringValue] }
        return path
    }

    /// Whether the text could not be read and the decoder does not say where.
    var namesNoPlace: Bool {
        if case .dataCorrupted = self { return path.isEmpty }
        return false
    }

    /// Where the problem is and what it is, in one line, without the surrounding data.
    /// `prefix` names the document when it is one of several.
    func summary(prefix: String) -> String {
        if namesNoPlace { return prefix.isEmpty ? "not JSON" : "\(prefix): not JSON" }
        let fields = prefix.isEmpty ? path : [prefix] + path
        let place = fields.isEmpty ? "the text" : fields.joined(separator: ".")
        switch self {
        case .typeMismatch: return "\(place) has the wrong type"
        case .valueNotFound: return "\(place) is empty"
        case .keyNotFound: return "\(place) is missing"
        default: return "\(place) is not readable"
        }
    }
}
