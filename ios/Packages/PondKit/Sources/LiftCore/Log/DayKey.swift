/// Which training day: a week and a day of the program, both counted from zero.
///
/// Its text form, "w0d1" for week 1 day 2, is the key of the day's record and the id the web
/// app's logs use.
public struct DayKey: Hashable, Comparable, Sendable {
    /// The week, 0 for week 1.
    public let week: Int
    /// The day within the week, 0 for day 1.
    public let day: Int

    /// The day at a week and a day, both counted from zero. Not checked against any program.
    public init(week: Int, day: Int) {
        self.week = week
        self.day = day
    }

    /// Reads "w<week>d<day>". Nil for anything else, including padded numbers such as "w01d1".
    public init?(_ text: String) {
        guard text.hasPrefix("w"), let split = text.firstIndex(of: "d") else { return nil }
        let weekText = text[text.index(after: text.startIndex)..<split]
        let dayText = text[text.index(after: split)...]
        guard weekText.allSatisfy(\.isASCIIDigit), dayText.allSatisfy(\.isASCIIDigit),
              let week = Int(weekText), let day = Int(dayText) else { return nil }
        self.init(week: week, day: day)
        guard self.text == text else { return nil }
    }

    /// "w0d1" for week 1 day 2.
    public var text: String {
        "w\(week)d\(day)"
    }

    /// Days sort in the order they are trained.
    public static func < (left: DayKey, right: DayKey) -> Bool {
        (left.week, left.day) < (right.week, right.day)
    }
}

extension DayKey: Codable {
    /// Reads the text form. Refuses text that is not a day key.
    public init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let key = DayKey(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "not a day key"))
        }
        self = key
    }

    /// Writes the text form, "w0d1".
    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(text)
    }
}

extension Character {
    /// Whether this is one of "0" to "9" and nothing wider.
    var isASCIIDigit: Bool {
        isASCII && isNumber
    }
}
