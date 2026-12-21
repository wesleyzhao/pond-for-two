import XCTest
import PondCore
import DailyCore

final class DailyNoteTests: XCTestCase {
    private let sunday = day(2026, 12, 20)

    func testATextNoteStoresItsDayAndItsText() throws {
        let note = DailyNote(day: sunday, body: .text("that hat!"))
        let json = try Fixture.json(note)
        XCTAssertEqual(json, #"{"day":"2026-12-20","text":"that hat!","v":1}"#)
        XCTAssertEqual(try Fixture.decode(DailyNote.self, json), note)
    }

    func testAHeartStoresItsDayAndTheHeart() throws {
        let note = DailyNote(day: sunday, body: .heart)
        let json = try Fixture.json(note)
        XCTAssertEqual(json, #"{"day":"2026-12-20","heart":true,"v":1}"#)
        XCTAssertEqual(try Fixture.decode(DailyNote.self, json), note)
    }

    func testAFieldAddedByANewerBuildIsIgnored() throws {
        let newer = #"{"v":1,"day":"2026-12-20","text":"hi","replyTo":"abc","heart":false}"#
        XCTAssertEqual(try Fixture.decode(DailyNote.self, newer), DailyNote(day: sunday, body: .text("hi")))
    }

    func testAValueThatIsBothTextAndHeartOrNeitherIsNotANote() {
        let broken = [
            #"{"v":1,"day":"2026-12-20"}"#,
            #"{"v":1,"day":"2026-12-20","heart":false}"#,
            #"{"v":1,"day":"2026-12-20","text":"hi","heart":true}"#,
            #"{"v":1,"day":"2026-12-20","text":null}"#,
        ]
        for json in broken {
            XCTAssertThrowsError(try Fixture.decode(DailyNote.self, json), json)
        }
    }

    func testAValueWithABadDayOrAMissingFieldIsNotANote() {
        let broken = [
            "{}", "[]", "null",
            #"{"day":"2026-12-20","text":"hi"}"#,
            #"{"v":1,"text":"hi"}"#,
            #"{"v":1,"day":"2026-02-30","text":"hi"}"#,
            #"{"v":1,"day":"2026-12-20T00:00:00Z","text":"hi"}"#,
            #"{"v":1,"day":20261220,"text":"hi"}"#,
            #"{"v":1,"day":{"year":2026,"month":12,"day":20},"text":"hi"}"#,
            #"{"v":1,"day":"2026-12-20","text":5}"#,
            #"{"v":1,"day":"2026-12-20","heart":"yes"}"#,
            #"{"v":"1","day":"2026-12-20","heart":true}"#,
        ]
        for json in broken {
            XCTAssertThrowsError(try Fixture.decode(DailyNote.self, json), json)
        }
    }

    func testANewerVersionDecodesAndIsThenRefusedByValidation() throws {
        let newer = try Fixture.decode(DailyNote.self, #"{"v":3,"day":"2026-12-20","heart":true}"#)
        assertInvalid(newer, .unsupportedVersion(3))
    }

    func testTextMustBeTrimmedNotBlankAndWithinTheLimit() {
        XCTAssertEqual(DailyNote.textLimit, 500)
        XCTAssertNoThrow(try DailyNote(day: sunday, body: .text("a")).validate())
        XCTAssertNoThrow(try DailyNote(day: sunday, body: .text(String(repeating: "🦆", count: 500))).validate())
        XCTAssertNoThrow(try DailyNote(day: sunday, body: .heart).validate())
        assertInvalid(DailyNote(day: sunday, body: .text(String(repeating: "a", count: 501))), .textTooLong)
        assertInvalid(DailyNote(day: sunday, body: .text("")), .textBlank)
        assertInvalid(DailyNote(day: sunday, body: .text("\n \n")), .textBlank)
        assertInvalid(DailyNote(day: sunday, body: .text("\u{2060}\u{FEFF}")), .textBlank)
        assertInvalid(DailyNote(day: sunday, body: .text("hi ")), .textNotTrimmed)
        assertInvalid(DailyNote(day: sunday, body: .text("a" + String(repeating: "\u{0301}", count: 9000))), .textTooLong)
    }

    func testANoteUnderADayThatDoesNotExistIsInvalid() {
        assertInvalid(DailyNote(day: day(2026, 2, 30), body: .heart), .notADay)
        assertInvalid(DailyNote(day: day(.max, .max, .max), body: .text("hi")), .notADay)
    }

    func testWhatAMemberTypedBecomesAValidNoteOrNothing() throws {
        XCTAssertEqual(DailyNote.text("  that hat!\n", on: sunday), DailyNote(day: sunday, body: .text("that hat!")))
        XCTAssertNil(DailyNote.text("   ", on: sunday))
        XCTAssertNil(DailyNote.text("\u{200B}", on: sunday), "a zero-width space shows nothing")
        XCTAssertNil(DailyNote.text("", on: sunday))
        let long = try XCTUnwrap(DailyNote.text(String(repeating: "word ", count: 400), on: sunday))
        XCTAssertNoThrow(try long.validate())
        guard case let .text(text) = long.body else { return XCTFail("expected text") }
        XCTAssertLessThanOrEqual(text.count, 500)
    }

    private func assertInvalid(
        _ note: DailyNote, _ expected: DailyNote.Invalid, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try note.validate(), file: file, line: line) { error in
            XCTAssertEqual(error as? DailyNote.Invalid, expected, file: file, line: line)
        }
    }
}
