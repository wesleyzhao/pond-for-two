import XCTest
import PondCore
@testable import DailyCore

final class CivilDayTests: XCTestCase {
    func testDayNumbersCountFromTheFirstOfJanuary1970() {
        XCTAssertEqual(day(1970, 1, 1).dayNumber, 0)
        XCTAssertEqual(day(1970, 1, 2).dayNumber, 1)
        XCTAssertEqual(day(1969, 12, 31).dayNumber, -1)
        XCTAssertEqual(day(2000, 3, 1).dayNumber, 11_017)
        XCTAssertEqual(day(1, 1, 1).dayNumber, DayStamp.firstDayNumber)
        XCTAssertEqual(day(9999, 12, 31).dayNumber, DayStamp.lastDayNumber)
    }

    func testEveryDayOfACenturyFollowsThePreviousOneAsFoundationsCalendarSaysItDoes() {
        let calendar = Fixture.gregorian(in: Fixture.utc)
        var stamp = day(1999, 12, 30)
        var instant = Fixture.utc(1999, 12, 30, 12)
        for _ in 0..<(102 * 366) {
            XCTAssertEqual(stamp, DayStamp(instant, in: Fixture.utc))
            XCTAssertEqual(DayStamp(dayNumber: stamp.dayNumber), stamp)
            XCTAssertEqual(stamp.weekday, calendar.component(.weekday, from: instant))
            XCTAssertTrue(stamp.isRealDay)
            stamp = stamp.adding(days: 1)
            instant += 86_400
        }
        XCTAssertGreaterThan(stamp, day(2101, 12, 31))
    }

    func testAddingDaysCrossesMonthYearAndLeapDayBoundaries() {
        XCTAssertEqual(day(2026, 12, 31).adding(days: 1), day(2027, 1, 1))
        XCTAssertEqual(day(2027, 1, 1).adding(days: -1), day(2026, 12, 31))
        XCTAssertEqual(day(2028, 2, 28).adding(days: 1), day(2028, 2, 29))
        XCTAssertEqual(day(2028, 2, 29).adding(days: 1), day(2028, 3, 1))
        XCTAssertEqual(day(2027, 2, 28).adding(days: 1), day(2027, 3, 1))
        XCTAssertEqual(day(2026, 3, 8).adding(days: 0), day(2026, 3, 8))
        XCTAssertEqual(day(2026, 1, 31).adding(days: 366), day(2027, 2, 1))
    }

    func testNumbersThatAreNotADayAreToldApart() {
        XCTAssertFalse(day(2026, 2, 29).isRealDay)
        XCTAssertFalse(day(2026, 0, 1).isRealDay)
        XCTAssertFalse(day(2026, 13, 1).isRealDay)
        XCTAssertFalse(day(2026, 6, 0).isRealDay)
        XCTAssertFalse(day(2026, 6, 31).isRealDay)
        XCTAssertFalse(day(2026, 6, -1).isRealDay)
        XCTAssertFalse(day(0, 1, 1).isRealDay)
        XCTAssertFalse(day(10_000, 1, 1).isRealDay)
        XCTAssertFalse(day(Int.max, 1, 1).isRealDay)
        XCTAssertFalse(day(Int.min, 1, 1).isRealDay)
        XCTAssertFalse(day(2026, Int.max, 1).isRealDay)
        XCTAssertFalse(day(2026, 6, Int.max).isRealDay)
        XCTAssertTrue(day(2028, 2, 29).isRealDay)
    }

    func testNumbersThatAreNotADayCountAsTheNearestDayThereIs() {
        XCTAssertEqual(day(2026, 2, 30).dayNumber, day(2026, 3, 2).dayNumber, "February runs on into March")
        XCTAssertEqual(day(2026, 6, .max).dayNumber, day(2026, 7, 1).dayNumber, "a day number counts as 31 at most")
        XCTAssertEqual(day(2026, 6, .min).dayNumber, day(2026, 6, 1).dayNumber)
        XCTAssertEqual(day(2026, .max, 1).dayNumber, day(2026, 12, 1).dayNumber)
        XCTAssertEqual(day(2026, .min, 1).dayNumber, day(2026, 1, 1).dayNumber)
        XCTAssertEqual(day(.max, 1, 1).dayNumber, day(9999, 1, 1).dayNumber)
        XCTAssertEqual(day(.min, 1, 1).dayNumber, day(1, 1, 1).dayNumber)
        XCTAssertEqual(day(.max, .max, .max).dayNumber, DayStamp.lastDayNumber)
        XCTAssertEqual(day(.min, .min, .min).dayNumber, DayStamp.firstDayNumber)
        XCTAssertEqual(day(.max, 1, 1).weekday, day(9999, 1, 1).weekday)
    }

    func testDayArithmeticStaysInsideTheYearsAKeyCanNameAndNeverTraps() {
        XCTAssertEqual(day(9999, 12, 31).adding(days: 1), day(9999, 12, 31))
        XCTAssertEqual(day(1, 1, 1).adding(days: -1), day(1, 1, 1))
        XCTAssertEqual(day(2026, 12, 20).adding(days: .max), day(9999, 12, 31))
        XCTAssertEqual(day(2026, 12, 20).adding(days: .min), day(1, 1, 1))
        XCTAssertEqual(day(.max, .max, .max).adding(days: .max), day(9999, 12, 31))
        XCTAssertEqual(day(.min, .min, .min).adding(days: .min), day(1, 1, 1))
        XCTAssertEqual(day(.max, 1, 1).adding(days: -1), day(9998, 12, 31))
        XCTAssertEqual(DayStamp(dayNumber: .max), day(9999, 12, 31))
        XCTAssertEqual(DayStamp(dayNumber: .min), day(1, 1, 1))
        XCTAssertEqual(DayStamp(dayNumber: DayStamp.firstDayNumber), day(1, 1, 1))
        XCTAssertEqual(DayStamp(dayNumber: DayStamp.lastDayNumber), day(9999, 12, 31))
    }

    func testWeekdaysAreNumberedFromSunday() {
        XCTAssertEqual(day(2026, 12, 20).weekday, 1, "a Sunday")
        XCTAssertEqual(day(2026, 12, 21).weekday, 2)
        XCTAssertEqual(day(2026, 12, 26).weekday, 7, "a Saturday")
        XCTAssertEqual(day(1970, 1, 1).weekday, 5, "a Thursday")
        XCTAssertEqual(day(1969, 12, 28).weekday, 1, "a Sunday before 1970")
    }
}
