import Foundation
import XCTest
@testable import LiftCore

/// Typed weights and reps are read the way the web page's JavaScript reads them.
final class JSNumberTests: XCTestCase {
    func testParseFloatReadsTheNumberTextStartsWith() {
        let cases: [(String, Double?)] = [
            ("135", 135), ("132.5", 132.5), (" 302.5", 302.5), ("185.5 lb", 185.5), ("\t12\n", 12), ("+185", 185), ("-5", -5),
            (".5", 0.5), ("365.", 365), ("205,5", 205), ("1e2", 100), ("3e2kg", 300), ("1.5e2", 150), ("1E-1", 0.1), ("5e", 5), ("5e+", 5),
            ("0x10", 0), ("0", 0), ("-0", 0), ("007", 7),
            ("", nil), (" ", nil), ("abc", nil), ("--205", nil), ("+-1", nil), (".", nil), ("-", nil), ("e5", nil), ("lb 135", nil), ("１３５", nil),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(JSNumber.parseFloat(text), expected, "\"\(text)\"")
        }
    }

    func testParseFloatTreatsNumbersThatAreNotFiniteAsNoNumber() {
        // JavaScript answers Infinity for the first three. No weight is infinite, so Paddle answers nothing.
        for text in ["Infinity", "-Infinity", "1e999", "NaN", "nan", "inf"] {
            XCTAssertNil(JSNumber.parseFloat(text), text)
        }
    }

    func testParseIntReadsTheWholeNumberTextStartsWith() {
        let cases: [(String, Double?)] = [
            ("12", 12), (" 8 each", 8), ("12.9", 12), ("-3", -3), ("+4", 4), ("1e3", 1), ("0x1F", 31), ("0X10", 16), ("-0x10", -16), ("010", 10),
            ("", nil), ("many", nil), (".5", nil), ("0x", nil), ("0xZ", nil), ("- 3", nil), ("１２", nil),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(JSNumber.parseInt(text), expected, "\"\(text)\"")
        }
    }

    func testParseIntTreatsNumbersTooLargeToBeFiniteAsNoNumber() {
        // JavaScript answers Infinity or -Infinity for each. Added up, the two make NaN, which no count of reps can be.
        let digits = String(repeating: "9", count: 400), hex = "0x" + String(repeating: "F", count: 400)
        for text in [digits, "-" + digits, "+" + digits, hex, "-" + hex, " " + digits + " reps"] {
            XCTAssertNil(JSNumber.parseInt(text), "\(text.prefix(8))… of \(text.count) characters")
        }
        XCTAssertEqual(JSNumber.parseInt(String(repeating: "9", count: 308)), 1e308, "the largest numbers that are still finite are read")
        XCTAssertEqual(JSNumber.parseInt("-0x" + String(repeating: "F", count: 255)), -pow(16, 255))
    }

    func testRoundTakesHalvesUpwardAsMathRoundDoes() {
        let cases: [(Double, Double)] = [(2.5, 3), (3.5, 4), (-2.5, -2), (-3.5, -3), (2.4999, 2), (-2.5001, -3), (0, 0), (0.5, 1), (-0.5, 0), (7, 7)]
        for (value, expected) in cases {
            XCTAssertEqual(JSNumber.round(value), expected, "\(value)")
        }
    }

    func testANumberIsWrittenWithoutATrailingPointZero() {
        XCTAssertEqual(JSNumber.text(135), "135")
        XCTAssertEqual(JSNumber.text(132.5), "132.5")
        XCTAssertEqual(JSNumber.text(0), "0")
        XCTAssertEqual(JSNumber.text(-5), "-5")
        XCTAssertEqual(JSNumber.text(0.1), "0.1")
        XCTAssertEqual(JSNumber.text(1_000_000), "1000000")
    }

    func testNumbersNoWeightReachesArePrintedUnlikeThePage() {
        // The edges the doc comment of JSNumber.text names. Up to here the text is the page's:
        XCTAssertEqual(JSNumber.text(999_999_999_999_999), "999999999999999")
        XCTAssertEqual(JSNumber.text(0.0001), "0.0001")
        // Past it the page prints "1000000000000000", "500000000000000000000" and "0.00001".
        XCTAssertEqual(JSNumber.text(1e15), "1000000000000000.0")
        XCTAssertEqual(JSNumber.text(5e20), "5e+20")
        XCTAssertEqual(JSNumber.text(0.00001), "1e-05")
    }
}
