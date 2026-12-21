import XCTest
@testable import LiftCore

/// How one field of the CSV export is written.
final class LiftCSVTests: XCTestCase {
    /// Compared byte by byte: Swift's own comparison treats a quote with a combining mark as one character.
    private func assertQuoted(_ field: String, as expected: String, line: UInt = #line) {
        XCTAssertEqual(Array(LiftCSV.quoted(field).utf8), Array(expected.utf8), line: line)
    }

    func testAPlainFieldIsWrittenAsItIs() {
        for field in ["", "Squat", "135 lb", "5 × 5", "it's fine", "a\tb"] {
            assertQuoted(field, as: field)
        }
    }

    func testAFieldWithACommaAQuoteOrALineBreakIsPutInQuotesWithItsQuotesDoubled() {
        assertQuoted("a,b", as: "\"a,b\"")
        assertQuoted("say \"hi\"", as: "\"say \"\"hi\"\"\"")
        assertQuoted("\"", as: "\"\"\"\"")
        assertQuoted("two\nlines", as: "\"two\nlines\"")
        assertQuoted("two\r\nlines", as: "\"two\r\nlines\"")
    }

    func testAQuoteFollowedByACombiningMarkIsStillDoubled() {
        // To Swift a quote and the accent after it are one character, which is not equal to a quote.
        assertQuoted("a\"\u{0301},b", as: "\"a\"\"\u{0301},b\"")
        assertQuoted("\"\u{0301}", as: "\"\"\"\u{0301}\"")
        assertQuoted(",\u{0301}", as: "\",\u{0301}\"")
        assertQuoted("\n\u{0301}", as: "\"\n\u{0301}\"")
    }

    func testAFieldWithALoneCarriageReturnIsQuotedThoughThePageLeavesItBare() {
        // The page quotes on a comma, a quote or a line feed only. Most readers end the row at
        // a bare carriage return, so Paddle quotes it.
        assertQuoted("a\rb", as: "\"a\rb\"")
    }

    func testOtherLineSeparatorsAreLeftBareAsOnThePage() {
        for field in ["a\u{2028}b", "a\u{2029}b", "a\u{0085}b", "a\u{000B}b", "a\u{000C}b"] {
            assertQuoted(field, as: field)
        }
    }

    func testANoteWithAQuoteAndACombiningMarkStaysOneFieldInTheExport() throws {
        var book = LiftBook(program: try Fixtures.program(.full))
        book.days[DayKey(week: 0, day: 0)] = LiftDay(note: "a\"\u{0301},b")
        let last = try XCTUnwrap(book.csv().split(separator: "\n").last)
        XCTAssertEqual(Array(last.utf8), Array("1,,1,,Day note,,,,,,,,,,\"a\"\"\u{0301},b\"".utf8))
    }
}
