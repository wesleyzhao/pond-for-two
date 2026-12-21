import Foundation

extension Questions {
    /// The most bytes a text a member writes (an answer, a pick's line, a note) can take in
    /// UTF-8, on top of its limit in characters.
    ///
    /// A character as a person sees it can be made of any number of code points, so a text
    /// within its character limit can still be larger than the 65,536 bytes the server
    /// accepts for one record value. The member would lock in an answer that never arrives.
    /// 32,000 is about half of that, which leaves room for what JSON adds and for the
    /// record's other fields. It is 16 bytes for each of an answer's 2,000 characters:
    /// writing in any language stays far below it, and only walls of joined emoji or stacked
    /// accents reach it.
    ///
    /// The margin assumes the server measures a value the way docs/RECORDS.md section 1.4
    /// says: the UTF-8 bytes of compact JSON in which text other than `"`, `\` and the
    /// characters below U+0020 is written as it is. The worst accepted text is then one of
    /// 32,000 bytes in which 1,999 of the 2,000 characters are control characters, each
    /// written as six bytes instead of one: about 42,000 bytes as JSON. A server that
    /// escaped every character outside ASCII would need a lower limit here.
    public static let textByteLimit = 32_000
}

extension String {
    /// The text without the characters the server refuses inside a record's value.
    ///
    /// docs/RECORDS.md section 1.4 names two: U+0000, and a surrogate that is not half of a
    /// pair. A Swift string cannot hold the second, so U+0000 is the one that is taken out.
    /// A keyboard does not type it, but pasted text can carry it.
    ///
    /// It is dropped, not refused: it shows nothing, so a member told that their text has a
    /// character that is not allowed could neither find it nor delete it, and dropping it
    /// loses nothing they wrote. Every text a member writes goes through here first, before
    /// it is trimmed, measured and checked for being empty, and so does a stored text when
    /// it is read. Other control characters stay: the server stores them.
    var storable: String {
        guard unicodeScalars.contains(Unicode.Scalar.null) else { return self }
        var kept = String.UnicodeScalarView()
        kept.append(contentsOf: unicodeScalars.lazy.filter { $0 != Unicode.Scalar.null })
        return String(kept)
    }

    /// The text without the spaces and line breaks around it.
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Whether the text shows nothing: it is empty, or holds only spaces, line breaks and
    /// characters that leave no mark on a screen.
    var isBlank: Bool { !unicodeScalars.contains(where: \.leavesAMark) }
}

extension Unicode.Scalar {
    /// Whether the code point shows something on a screen.
    ///
    /// It does not when it is a space or line break, a control or format character, or one
    /// that Unicode says is not displayed by default: zero-width spaces and joiners, the
    /// soft hyphen, variation selectors, the Hangul fillers. The Braille pattern with no
    /// dots is a symbol to Unicode and a blank to the eye, so it is named here too.
    var leavesAMark: Bool {
        let invisible = properties.isWhitespace
            || properties.generalCategory == .control
            || properties.generalCategory == .format
            || properties.isDefaultIgnorableCodePoint
            || self == Unicode.Scalar.blankBraille
        return !invisible
    }

    private static let blankBraille: Unicode.Scalar = "\u{2800}"

    /// U+0000, the character no record value may contain.
    static let null: Unicode.Scalar = "\u{0000}"
}
