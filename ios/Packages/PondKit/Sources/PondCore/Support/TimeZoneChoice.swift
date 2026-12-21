import Foundation

/// One row of the list a couple picks their time zone from: a city, and under it what its
/// zone is called and how far it is from Greenwich today.
public struct TimeZoneChoice: Identifiable, Hashable, Sendable {
    /// The zone's IANA name: "America/Los_Angeles". What is stored.
    public let id: String
    /// "Los Angeles"
    public let city: String
    /// "Pacific Time · GMT-8", or the offset alone where the zone has no name of its own.
    public let detail: String

    public init(id: String, city: String, detail: String) {
        self.id = id
        self.city = city
        self.detail = detail
    }
}

/// The list of time zones, and the words for one of them.
public enum TimeZoneChoices {
    /// The city a zone is named after: the last part of its name, with spaces where the name
    /// has underscores. "America/Argentina/Buenos_Aires" is "Buenos Aires"; "GMT" is "GMT".
    public static func city(of identifier: String) -> String {
        let last = identifier.split(separator: "/").last.map(String.init) ?? identifier
        return last.replacingOccurrences(of: "_", with: " ")
    }

    /// How far a zone is from Greenwich: "GMT-8", "GMT+5:30", and "GMT" for none.
    public static func offsetLabel(seconds: Int) -> String {
        guard seconds != 0 else { return "GMT" }
        let minutes = abs(seconds) / 60
        let sign = seconds < 0 ? "-" : "+"
        let part = minutes % 60 == 0 ? "" : String(format: ":%02d", minutes % 60)
        return "GMT\(sign)\(minutes / 60)\(part)"
    }

    /// The row for one zone. The offset is the one in force at `now`, so it follows summer time.
    public static func choice(for zone: TimeZone, at now: Date, locale: Locale = .current) -> TimeZoneChoice {
        let offset = offsetLabel(seconds: zone.secondsFromGMT(for: now))
        let name = zone.localizedName(for: .generic, locale: locale)?.trimmingCharacters(in: .whitespacesAndNewlines)
        // Some zones are only ever called by their offset; saying it twice helps nobody.
        let named = name.flatMap { $0.isEmpty || $0.hasPrefix("GMT") ? nil : $0 }
        return TimeZoneChoice(
            id: zone.identifier, city: city(of: zone.identifier),
            detail: named.map { "\($0) · \(offset)" } ?? offset
        )
    }

    /// Every zone the system knows, sorted by city. Two zones with the same city keep the
    /// order of their names, so the list is the same on both phones.
    public static func all(
        identifiers: [String] = TimeZone.knownTimeZoneIdentifiers, at now: Date, locale: Locale = .current
    ) -> [TimeZoneChoice] {
        identifiers
            .compactMap { TimeZone(identifier: $0) }
            .map { choice(for: $0, at: now, locale: locale) }
            .sorted { first, second in
                let one = folded(first.city), two = folded(second.city)
                return one == two ? first.id < second.id : one < two
            }
    }

    /// The rows a search finds: those whose city, zone name or IANA name holds every word
    /// typed, whatever its case or accents. Nothing typed finds everything.
    public static func matching(_ query: String, in choices: [TimeZoneChoice]) -> [TimeZoneChoice] {
        let words = folded(query).split(whereSeparator: { $0.isWhitespace || $0 == "_" || $0 == "/" }).map(String.init)
        guard !words.isEmpty else { return choices }
        return choices.filter { choice in
            let text = folded("\(choice.city) \(choice.detail) \(choice.id.replacingOccurrences(of: "_", with: " "))")
            return words.allSatisfy { text.contains($0) }
        }
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
    }
}
