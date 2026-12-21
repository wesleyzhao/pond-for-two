import PondCore

/// Why a note cannot be posted.
///
/// The first three are about what the member wrote. The last two are about what the app
/// handed over, and mean a mistake in the app, not something to tell the member.
public enum QuestionNoteProblem: Error, Equatable, Sendable {
    /// Nothing that shows: no text, or only spaces, line breaks and invisible characters.
    case empty
    /// The text has `count` characters and the limit is `limit`.
    case tooLong(count: Int, limit: Int)
    /// The text is within its limit in characters but takes `bytes` bytes to store, and the
    /// limit is `limit` (`Questions.textByteLimit`).
    case tooLarge(bytes: Int, limit: Int)
    /// The day is not one a record can name: it does not exist (February 30), or its year
    /// is outside 1 to 9999.
    case noSuchDay
    /// A heart was put on the answer of a member whose id is blank.
    case noMember
}

/// Something a member left under a day's revealed pair of answers: a note in words, or a
/// heart on one of the two answers.
///
/// Stored in `questions.notes`, owned by its author, under a UUID as key. The day it belongs
/// to is in the value, because the key says nothing about it.
public struct QuestionNote: Codable, Equatable, Sendable {
    /// What a note is.
    public enum Content: Equatable, Sendable {
        /// A line in the "Talk about it" thread.
        case text(String)
        /// A heart on the answer that this member gave.
        case heart(MemberID)
    }

    /// The value version this build reads and writes.
    public static let version = 1
    /// The most characters a note in words can have. The least is one.
    public static let textLimit = 1_000

    /// The version of this value's shape. Always `version` for a value this build holds.
    public let v: Int
    /// The day whose pair of answers the note is under.
    public let day: DayStamp
    /// The words, or whose answer the heart is on.
    public let content: Content

    /// A note in words under `day`'s pair, or the reason it cannot be posted: it shows
    /// nothing, it has more than `textLimit` characters, or it takes more than
    /// `Questions.textByteLimit` bytes.
    ///
    /// The text is tidied before it is checked: a character the server refuses in a record's
    /// value (U+0000) is dropped, wherever it stands, and then the spaces and line breaks
    /// around the text go.
    ///
    /// A `day` that no record can name is refused as `noSuchDay`, before the text is looked
    /// at: a note is only ever made that every phone can read back.
    public static func text(_ text: String, on day: DayStamp) -> Result<QuestionNote, QuestionNoteProblem> {
        guard Questions.hasKey(day) else { return .failure(.noSuchDay) }
        let tidy = text.storable.trimmed
        guard !tidy.isBlank else { return .failure(.empty) }
        guard tidy.count <= textLimit else { return .failure(.tooLong(count: tidy.count, limit: textLimit)) }
        let bytes = tidy.utf8.count
        guard bytes <= Questions.textByteLimit else { return .failure(.tooLarge(bytes: bytes, limit: Questions.textByteLimit)) }
        return .success(QuestionNote(day: day, content: .text(tidy)))
    }

    /// A heart on the answer `member` gave on `day`, or the reason there cannot be one: the
    /// day is one no record can name (`noSuchDay`), or the member's id is blank (`noMember`).
    /// Whether that member exists and answered that day is not known here.
    public static func heart(onAnswerOf member: MemberID, on day: DayStamp) -> Result<QuestionNote, QuestionNoteProblem> {
        guard Questions.hasKey(day) else { return .failure(.noSuchDay) }
        guard !member.rawValue.isBlank else { return .failure(.noMember) }
        return .success(QuestionNote(day: day, content: .heart(member)))
    }

    private init(day: DayStamp, content: Content) {
        self.v = QuestionNote.version
        self.day = day
        self.content = content
    }

    private enum CodingKeys: String, CodingKey {
        case v, day, text, heart
    }

    /// Reads a note written by any phone. A note must name a day that exists and be exactly
    /// one of the two things a note can be, within the limits of `text(_:on:)` and
    /// `heart(onAnswerOf:on:)`: what those two make is what this reads, no more and no less.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try RecordVersion.require(QuestionNote.version, in: container, forKey: .v)
        guard let day = Questions.day(fromKey: try container.decode(String.self, forKey: .day)) else {
            throw DecodingError.dataCorruptedError(forKey: .day, in: container, debugDescription: "\"day\" is not a day written as YYYY-MM-DD.")
        }
        let text = try container.decodeIfPresent(String.self, forKey: .text)
        let heart = try container.decodeIfPresent(String.self, forKey: .heart)
        switch (text, heart) {
        case (let text?, nil):
            guard case .success(let note) = QuestionNote.text(text, on: day) else {
                throw DecodingError.dataCorruptedError(forKey: .text, in: container, debugDescription: "\"text\" is blank, too long or too large.")
            }
            self = note
        case (nil, let member?):
            guard case .success(let note) = QuestionNote.heart(onAnswerOf: MemberID(member), on: day) else {
                throw DecodingError.dataCorruptedError(forKey: .heart, in: container, debugDescription: "\"heart\" names no member.")
            }
            self = note
        case (nil, nil), (.some, .some):
            throw DecodingError.dataCorruptedError(
                forKey: .v, in: container, debugDescription: "A note is either \"text\" or \"heart\", exactly one of them."
            )
        }
    }

    /// Writes `v`, the day as its key, and either `text` or `heart`.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(v, forKey: .v)
        try container.encode(Questions.key(for: day), forKey: .day)
        switch content {
        case .text(let text): try container.encode(text, forKey: .text)
        case .heart(let member): try container.encode(member.rawValue, forKey: .heart)
        }
    }
}
