import Foundation
import PondCore

/// Something one member left under a day both have posted: a line of text, or a heart.
///
/// It is stored as the member's own record in `Daily.notesCollection` under a UUID as key,
/// with the day in the value, so a day can hold any number of notes from each partner.
/// A heart is from its owner to the partner's post of that day.
public struct DailyNote: Equatable, Sendable {
    /// What a note says.
    public enum Body: Equatable, Sendable {
        /// A line of text, at most `textLimit` characters.
        case text(String)
        /// A heart on the partner's post.
        case heart
    }

    /// Version of this value's shape. A breaking change raises it.
    public var v = 1
    /// The day the note is under, in the space's calendar.
    public var day: DayStamp
    /// The text, or the heart.
    public var body: Body

    /// A note under `day`. Nothing is checked here; see `validate()`.
    public init(day: DayStamp, body: Body) {
        self.day = day
        self.body = body
    }
}

/// The stored shape: `{"v":1,"day":"2026-12-20","text":"…"}` for text and
/// `{"v":1,"day":"2026-12-20","heart":true}` for a heart. A value with both, or with
/// neither, is not a note.
extension DailyNote: Codable {
    private enum CodingKeys: String, CodingKey {
        case v, day, text, heart
    }

    /// Reads the stored shape above. Throws when `v` or `day` is missing, when a field is of
    /// the wrong type, when the day is not a day that exists written as YYYY-MM-DD, and when
    /// the value has both text and a heart, or neither. The text itself is not checked
    /// here; see `validate()`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let day = Daily.day(fromKey: try container.decode(String.self, forKey: .day)) else {
            throw DecodingError.dataCorruptedError(forKey: .day, in: container, debugDescription: "not a day")
        }
        let text = try container.decodeIfPresent(String.self, forKey: .text)
        let heart = try container.decodeIfPresent(Bool.self, forKey: .heart) ?? false
        switch (text, heart) {
        case let (text?, false): self.init(day: day, body: .text(text))
        case (nil, true): self.init(day: day, body: .heart)
        default:
            throw DecodingError.dataCorruptedError(
                forKey: .text, in: container, debugDescription: "a note is either text or a heart"
            )
        }
        v = try container.decode(Int.self, forKey: .v)
    }

    /// Writes the stored shape above: the day as YYYY-MM-DD, then either `text` or
    /// `"heart":true`, never both.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(v, forKey: .v)
        try container.encode(Daily.key(for: day), forKey: .day)
        switch body {
        case let .text(text): try container.encode(text, forKey: .text)
        case .heart: try container.encode(true, forKey: .heart)
        }
    }
}

extension DailyNote {
    /// The most characters a note's text may have, counted as a person sees them.
    public static let textLimit = 500

    /// Why a note breaks the rules.
    public enum Invalid: Error, Equatable, Sendable {
        /// The value was written by a build with a newer shape.
        case unsupportedVersion(Int)
        /// `day` is not a day that exists.
        case notADay
        /// The text shows nothing: it is empty, or only spaces and invisible characters.
        case textBlank
        /// The text is over `textLimit`.
        case textTooLong
        /// The text has spaces or line breaks around it.
        case textNotTrimmed
    }

    /// Throws when this note breaks a rule. Call it before writing a note; a stored note
    /// that fails it is not shown.
    public func validate() throws {
        guard v == 1 else { throw Invalid.unsupportedVersion(v) }
        guard day.isRealDay else { throw Invalid.notADay }
        guard case let .text(text) = body else { return }
        switch DailyText.problem(in: text, limit: Self.textLimit) {
        case .blank: throw Invalid.textBlank
        case .tooLong: throw Invalid.textTooLong
        case .notTrimmed: throw Invalid.textNotTrimmed
        case nil: return
        }
    }

    /// What a member typed, made into a note under `day`: trimmed and cut to `textLimit`.
    /// Nil when nothing is left to say.
    public static func text(_ typed: String, on day: DayStamp) -> DailyNote? {
        DailyText.cleaned(typed, limit: textLimit).map { DailyNote(day: day, body: .text($0)) }
    }
}
