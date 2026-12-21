import XCTest
import PondCore

final class KeysTests: XCTestCase {
    func testWhichDayItIsDependsOnTheClockTheDateIsReadOn() throws {
        // 2026-12-20 07:30 UTC: still the 19th in Los Angeles, already the 20th in Tokyo.
        let instant = Date(timeIntervalSince1970: 1_797_751_800)
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let losAngeles = try XCTUnwrap(TimeZone(secondsFromGMT: -8 * 3600))
        let tokyo = try XCTUnwrap(TimeZone(secondsFromGMT: 9 * 3600))
        XCTAssertEqual(DayStamp(instant, in: utc), DayStamp(year: 2026, month: 12, day: 20))
        XCTAssertEqual(DayStamp(instant, in: losAngeles), DayStamp(year: 2026, month: 12, day: 19))
        XCTAssertEqual(DayStamp(instant, in: tokyo), DayStamp(year: 2026, month: 12, day: 20))
    }

    func testTheDayTurnsExactlyAtLocalMidnight() throws {
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 5 * 3600 + 1800))
        // 2026-12-31 18:30:00 UTC is midnight of January 1st at +05:30.
        let midnight = Date(timeIntervalSince1970: 1_798_741_800)
        XCTAssertEqual(DayStamp(midnight.addingTimeInterval(-1), in: zone), DayStamp(year: 2026, month: 12, day: 31))
        XCTAssertEqual(DayStamp(midnight, in: zone), DayStamp(year: 2027, month: 1, day: 1))
    }
}
