/// The question a couple got on one day.
///
/// Stored in `questions.days`, shared by the space and written once, under the day's key.
/// The first phone to open a day pins the question; the other phone shows what was pinned.
///
/// The record is a copy of the question, not a pointer to it: besides the id it carries the
/// text, the kind, a pick's options and the pack's title. History therefore never changes
/// when a later build edits a pack, and a build that does not have the question (its partner
/// runs a newer one) can still show it and take an answer.
public struct QuestionOfDay: Codable, Equatable, Sendable {
    /// The value version this build reads and writes.
    public static let version = 1

    /// The version of this value's shape. Always `version` for a value this build holds.
    public let v: Int
    /// The question's id, for example `deep-015`. What the picker counts as asked.
    public let question: String
    /// The id of the pack the question came from.
    public let pack: String
    /// The pack's title as it was when the day was pinned. A record that has none reads with
    /// the pack's id here: the title is shown above the question and nothing else depends on
    /// it, so a day is never lost for lack of one.
    public let packTitle: String
    /// Whether it is answered in words or by choosing.
    public let kind: QuestionKind
    /// The question as the couple read it that day.
    public let text: String
    /// The two choices of a pick, in the order they are shown. Empty for an open question.
    public let options: [String]

    /// Pins `question`, which belongs to `pack`.
    public init(_ question: Question, in pack: QuestionPack) {
        self.v = QuestionOfDay.version
        self.question = question.id
        self.pack = pack.id
        self.packTitle = pack.title
        self.kind = question.kind
        self.text = question.text
        self.options = question.options
    }

    private enum CodingKeys: String, CodingKey {
        case v, question, pack, packTitle, kind, text, options
    }

    /// Reads a pinned question written by any phone, refusing one that could not be shown or
    /// answered: a blank id, pack or text, or options that do not fit the kind.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try RecordVersion.require(QuestionOfDay.version, in: container, forKey: .v)
        v = QuestionOfDay.version
        question = try QuestionOfDay.filled(.question, in: container)
        pack = try QuestionOfDay.filled(.pack, in: container)
        let title = try container.decodeIfPresent(String.self, forKey: .packTitle) ?? ""
        packTitle = title.isBlank ? pack : title
        kind = try container.decode(QuestionKind.self, forKey: .kind)
        text = try QuestionOfDay.filled(.text, in: container)
        options = try container.decodeIfPresent([String].self, forKey: .options) ?? []
        guard kind.accepts(options: options) else {
            throw DecodingError.dataCorruptedError(
                forKey: .options, in: container,
                debugDescription: "A pick has exactly \(Question.optionCount) different options and an open question has none."
            )
        }
    }

    /// Writes every field; `options` only for a pick, as the question file does.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(v, forKey: .v)
        try container.encode(question, forKey: .question)
        try container.encode(pack, forKey: .pack)
        try container.encode(packTitle, forKey: .packTitle)
        try container.encode(kind, forKey: .kind)
        try container.encode(text, forKey: .text)
        if !options.isEmpty {
            try container.encode(options, forKey: .options)
        }
    }

    private static func filled(_ key: CodingKeys, in container: KeyedDecodingContainer<CodingKeys>) throws -> String {
        let value = try container.decode(String.self, forKey: key)
        guard !value.isBlank else {
            throw DecodingError.dataCorruptedError(forKey: key, in: container, debugDescription: "\"\(key.stringValue)\" is blank.")
        }
        return value
    }
}
