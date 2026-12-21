import Foundation

/// The rules for text a person typed: a post's caption or a note.
///
/// A limit is counted in characters as a person sees them, so an emoji counts once. Text also
/// may not exceed `bytesPerCharacter` UTF-8 bytes for each character of its limit, which
/// stops a pile of combining marks from passing as one character.
enum DailyText {
    static let bytesPerCharacter = 10

    /// `raw` without the spaces and line breaks around it.
    static func trimmed(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether `text` is within `limit` characters.
    static func fits(_ text: String, limit: Int) -> Bool {
        // The byte count is checked first because it is cheap even for hostile megabytes.
        text.utf8.count <= limit * bytesPerCharacter && text.count <= limit
    }

    /// Whether `text` shows nothing: it is empty, or made only of white space, control
    /// characters and characters Unicode says are invisible by default (a zero-width space,
    /// a byte-order mark, a word joiner).
    static func isBlank(_ text: String) -> Bool {
        text.unicodeScalars.allSatisfy { scalar in
            let properties = scalar.properties
            return properties.isWhitespace || properties.isDefaultIgnorableCodePoint
                || properties.generalCategory == .control
        }
    }

    /// What a person typed, made storable: trimmed, cut to `limit` characters, and nil when
    /// nothing visible is left.
    static func cleaned(_ raw: String, limit: Int) -> String? {
        var text = String(trimmed(raw).prefix(limit))
        while text.utf8.count > limit * bytesPerCharacter { text.removeLast() }
        text = trimmed(text)
        return isBlank(text) ? nil : text
    }

    /// Why stored text breaks the rules, or nil when it follows them.
    static func problem(in text: String, limit: Int) -> Problem? {
        if !fits(text, limit: limit) { return .tooLong }
        if isBlank(text) { return .blank }
        return trimmed(text) == text ? nil : .notTrimmed
    }

    enum Problem: Equatable {
        case blank, tooLong, notTrimmed
    }
}
