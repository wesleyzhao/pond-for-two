import XCTest
import DailyCore

final class DailyWindowTests: XCTestCase {
    func testTheDefaultWindowIsTenInTheMorningToNineAtNight() throws {
        let window = DailyWindow()
        XCTAssertEqual(window.v, 2)
        XCTAssertEqual(Daily.windows.version, DailyWindow.version, "the record says which shape it is")
        XCTAssertEqual(window.start, 10 * 60)
        XCTAssertEqual(window.end, 21 * 60)
        XCTAssertNoThrow(try window.validate())
    }

    func testTheStoredShapeIsThreeNumbers() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let json = String(decoding: try encoder.encode(DailyWindow(start: 480, end: 720)), as: UTF8.self)
        XCTAssertEqual(json, #"{"end":720,"start":480,"v":2}"#)
        XCTAssertEqual(try JSONDecoder().decode(DailyWindow.self, from: Data(json.utf8)), DailyWindow(start: 480, end: 720))
    }

    func testAFieldAddedByANewerBuildIsIgnoredAndAMissingOneIsAnError() throws {
        let newer = Data(#"{"v":2,"start":600,"end":1260,"quietDays":[1,7]}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(DailyWindow.self, from: newer), DailyWindow())
        for broken in [#"{"v":1,"start":600}"#, #"{"start":600,"end":1260}"#, #"{"v":1,"start":"600","end":1260}"#, "[]", "null"] {
            XCTAssertThrowsError(try JSONDecoder().decode(DailyWindow.self, from: Data(broken.utf8)), broken)
        }
    }

    func testAWindowOfExactlyTheMinimumLengthIsValidAndOneMinuteLessIsNot() {
        XCTAssertNoThrow(try DailyWindow(start: 600, end: 660).validate())
        assertInvalid(DailyWindow(start: 600, end: 659), .tooShort)
        XCTAssertEqual(DailyWindow.minimumLength, 60)
    }

    func testAWindowThatEndsAtOrBeforeItsStartIsInvalid() {
        assertInvalid(DailyWindow(start: 600, end: 600), .tooShort)
        assertInvalid(DailyWindow(start: 1260, end: 600), .tooShort)
        assertInvalid(DailyWindow(start: 1439, end: 1), .tooShort)
    }

    func testAWindowMustLieInsideOneDay() {
        XCTAssertNoThrow(try DailyWindow(start: 0, end: 1440).validate())
        XCTAssertNoThrow(try DailyWindow(start: 1380, end: 1440).validate())
        assertInvalid(DailyWindow(start: -1, end: 600), .outsideTheDay)
        assertInvalid(DailyWindow(start: 600, end: 1441), .outsideTheDay)
        assertInvalid(DailyWindow(start: 1440, end: 1440), .outsideTheDay)
        assertInvalid(DailyWindow(start: 0, end: 0), .outsideTheDay)
        assertInvalid(DailyWindow(start: Int.min, end: Int.max), .outsideTheDay)
        assertInvalid(DailyWindow(start: Int.max, end: Int.min), .outsideTheDay)
    }

    func testAWindowFromANewerShapeIsInvalid() {
        var window = DailyWindow()
        window.v = 3
        assertInvalid(window, .unsupportedVersion(3))
        window.v = 1
        XCTAssertNoThrow(try window.validate(), "version 1 has the same three fields")
        window.v = 0
        assertInvalid(window, .unsupportedVersion(0))
    }

    func testAnInvalidWindowIsReplacedByTheDefaultAsAWholeAndAValidOneIsKept() {
        XCTAssertEqual(DailyWindow(start: 480, end: 720).normalized, DailyWindow(start: 480, end: 720))
        XCTAssertEqual(DailyWindow(start: 900, end: 100).normalized, DailyWindow())
        XCTAssertEqual(DailyWindow(start: 900, end: 5000).normalized, DailyWindow(), "the valid start is not kept")
        XCTAssertEqual(DailyWindow(start: Int.min, end: Int.max).normalized, DailyWindow())
        XCTAssertTrue(DailyWindow().isValid)
        XCTAssertFalse(DailyWindow(start: 5, end: 6).isValid)
    }

    private func assertInvalid(
        _ window: DailyWindow, _ expected: DailyWindow.Invalid, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try window.validate(), file: file, line: line) { error in
            XCTAssertEqual(error as? DailyWindow.Invalid, expected, file: file, line: line)
        }
    }
}
