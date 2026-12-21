import XCTest
@testable import QuestionsCore

/// What counts as text that shows nothing. Ids, question texts, answers and notes all use
/// this one rule.
final class TextTests: XCTestCase {
    /// Code points that leave no mark, each with the reason it is here.
    static let invisible: [(name: String, text: String)] = [
        ("null", "\u{0000}"), ("escape", "\u{001B}"), ("delete", "\u{007F}"),
        ("space", " "), ("tab", "\t"), ("line break", "\n"), ("no-break space", "\u{00A0}"),
        ("ideographic space", "\u{3000}"), ("line separator", "\u{2028}"),
        ("zero-width space", "\u{200B}"), ("zero-width joiner", "\u{200D}"), ("word joiner", "\u{2060}"),
        ("byte order mark", "\u{FEFF}"), ("soft hyphen", "\u{00AD}"), ("right-to-left mark", "\u{200F}"),
        ("variation selector", "\u{FE0F}"), ("Hangul filler", "\u{3164}"), ("Hangul choseong filler", "\u{115F}"),
        ("halfwidth Hangul filler", "\u{FFA0}"), ("Mongolian vowel separator", "\u{180E}"),
        ("interlinear annotation anchor", "\u{FFF9}"), ("language tag", "\u{E0001}"),
        ("blank Braille pattern", "\u{2800}"),
    ]

    func testTextThatShowsNothingIsBlank() {
        XCTAssertTrue("".isBlank)
        for (name, text) in TextTests.invisible {
            XCTAssertTrue(text.isBlank, name)
            XCTAssertTrue((text + text).isBlank, name)
        }
        XCTAssertTrue(TextTests.invisible.map(\.text).joined().isBlank, "all of them together")
    }

    func testOneCharacterThatShowsIsEnough() {
        let everyInvisible = TextTests.invisible.map(\.text).joined()
        for shown in ["x", "é", "0", ".", "ñ", "中", "ก", "한", "❤️", "👨‍👩‍👧‍👦", "🇯🇵", "\u{0301}", "⠁"] {
            XCTAssertFalse(shown.isBlank, shown)
            XCTAssertFalse((everyInvisible + shown + everyInvisible).isBlank, shown)
        }
    }

    func testStorableTextHasNoCharacterTheServerRefuses() {
        XCTAssertEqual("a\u{0}b".storable, "ab")
        XCTAssertEqual("\u{0}".storable, "")
        XCTAssertEqual("\u{0}\u{0}a\u{0}\u{0}".storable, "a")
        XCTAssertEqual(" \u{0} ".storable, "  ", "nothing else is touched, not even the spaces around it")
    }

    func testStorableTextKeepsEverythingTheServerStores() {
        // Other control characters, line breaks, invisible characters and joined emoji are
        // all stored by the server, so they stay as written.
        let kept = ["", "plain", "a\u{1}b\u{1F}c\u{7F}d\u{9F}", "a\tb\r\nc\u{B}d\u{C}e\u{85}f", "می\u{200C}خواهم", "❤️", "👨‍👩‍👧‍👦", "🇯🇵"]
        for text in kept + [TextTests.invisible.map(\.text).filter { $0 != "\u{0}" }.joined()] {
            XCTAssertEqual(Array(text.storable.unicodeScalars), Array(text.unicodeScalars), text.debugDescription)
        }
    }

    func testTrimmingRemovesOnlyTheSpacesAndLineBreaksAround() {
        XCTAssertEqual("  a b \n".trimmed, "a b")
        XCTAssertEqual(" \u{200D}a ".trimmed, "\u{200D}a", "invisible characters inside the text stay")
    }
}
