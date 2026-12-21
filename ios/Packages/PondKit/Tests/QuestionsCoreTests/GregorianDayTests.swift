import XCTest
import PondCore
@testable import QuestionsCore

final class GregorianDayTests: XCTestCase {
    func testAddingDaysCrossesMonthAndYearEnds() {
        XCTAssertEqual(GregorianDay.day(DayStamp(year: 2026, month: 12, day: 31), adding: 1), DayStamp(year: 2027, month: 1, day: 1))
        XCTAssertEqual(GregorianDay.day(DayStamp(year: 2027, month: 1, day: 1), adding: -1), DayStamp(year: 2026, month: 12, day: 31))
        XCTAssertEqual(GregorianDay.day(DayStamp(year: 2026, month: 12, day: 25), adding: 13), DayStamp(year: 2027, month: 1, day: 7))
        XCTAssertEqual(GregorianDay.day(DayStamp(year: 2026, month: 12, day: 20), adding: 0), DayStamp(year: 2026, month: 12, day: 20))
    }

    func testAddingDaysKnowsLeapYears() {
        XCTAssertEqual(GregorianDay.day(DayStamp(year: 2028, month: 2, day: 28), adding: 1), DayStamp(year: 2028, month: 2, day: 29))
        XCTAssertEqual(GregorianDay.day(DayStamp(year: 2027, month: 2, day: 28), adding: 1), DayStamp(year: 2027, month: 3, day: 1))
        XCTAssertEqual(GregorianDay.day(DayStamp(year: 2027, month: 12, day: 31), adding: 366), DayStamp(year: 2028, month: 12, day: 31))
    }

    func testNoDayExistsBeforeYearOne() {
        for year in [0, -1, -2026] {
            XCTAssertFalse(GregorianDay.exists(DayStamp(year: year, month: 1, day: 1)), "\(year)")
            XCTAssertNil(GregorianDay.day(DayStamp(year: year, month: 6, day: 15), adding: 1), "\(year)")
        }
        XCTAssertTrue(GregorianDay.exists(DayStamp(year: 1, month: 1, day: 1)))
        XCTAssertNil(Questions.day(fromKey: "0000-06-15"))
        XCTAssertEqual(Questions.day(fromKey: "0001-01-01"), DayStamp(year: 1, month: 1, day: 1))
    }

    func testADayAZoneSkippedHasNoInstant() throws {
        // Samoa moved across the date line at the end of December 29, 2011: the next day
        // there was December 31. December 30 exists on the calendar and never happened in Apia.
        let apia = try XCTUnwrap(TimeZone(identifier: "Pacific/Apia"))
        let skipped = DayStamp(year: 2011, month: 12, day: 30)
        XCTAssertTrue(GregorianDay.exists(skipped))
        for minute in [0, 480, 1_439] {
            XCTAssertNil(GregorianDay.instant(on: skipped, minute: minute, in: apia), "\(minute)")
        }
        let before = try XCTUnwrap(GregorianDay.instant(on: DayStamp(year: 2011, month: 12, day: 29), minute: 480, in: apia))
        let after = try XCTUnwrap(GregorianDay.instant(on: DayStamp(year: 2011, month: 12, day: 31), minute: 480, in: apia))
        XCTAssertEqual(after.timeIntervalSince(before), 86_400, "08:00 on the 31st is one day after 08:00 on the 29th")
    }

    func testADayThatDoesNotExistHasNoNeighborsAndNoInstants() throws {
        let never = DayStamp(year: 2027, month: 2, day: 30)
        XCTAssertFalse(GregorianDay.exists(never))
        XCTAssertNil(GregorianDay.day(never, adding: 1))
        XCTAssertNil(GregorianDay.instant(on: never, minute: 480, in: try XCTUnwrap(TimeZone(identifier: "Europe/Berlin"))))
    }
}
