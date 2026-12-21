import XCTest
import PondCore
@testable import QuestionsCore

final class DayKeyTests: XCTestCase {
    func testADayIsKeyedAsYearMonthDayWithLeadingZeros() {
        XCTAssertEqual(Questions.key(for: DayStamp(year: 2026, month: 12, day: 20)), "2026-12-20")
        XCTAssertEqual(Questions.key(for: DayStamp(year: 2027, month: 1, day: 5)), "2027-01-05")
    }

    func testAKeyReadsBackAsItsDay() {
        for day in [DayStamp(year: 2026, month: 12, day: 31), DayStamp(year: 2027, month: 1, day: 1), DayStamp(year: 2028, month: 2, day: 29)] {
            XCTAssertEqual(Questions.day(fromKey: Questions.key(for: day)), day)
        }
    }

    func testOnlyADayThatExistsInAFourDigitYearHasAKey() {
        for day in [DayStamp(year: 2026, month: 12, day: 31), DayStamp(year: 2028, month: 2, day: 29), DayStamp(year: 1, month: 1, day: 1), DayStamp(year: 9_999, month: 12, day: 31)] {
            XCTAssertTrue(Questions.hasKey(day), "\(day)")
        }
        let without = [
            DayStamp(year: 2027, month: 2, day: 29), DayStamp(year: 2026, month: 2, day: 30), DayStamp(year: 2026, month: 13, day: 1),
            DayStamp(year: 0, month: 12, day: 31), DayStamp(year: -1, month: 1, day: 1), DayStamp(year: 10_000, month: 1, day: 1),
        ]
        for day in without {
            XCTAssertFalse(Questions.hasKey(day), "\(day)")
            // Whatever is written for such a day never reads back as it.
            XCTAssertNotEqual(Questions.day(fromKey: Questions.key(for: day)), day, "\(day)")
        }
    }

    func testAKeyForADayThatDoesNotExistIsRefused() {
        for key in ["2027-02-29", "2026-02-30", "2026-04-31", "2026-13-01", "2026-00-10", "2026-01-00", "2026-01-32", "0000-01-01"] {
            XCTAssertNil(Questions.day(fromKey: key), key)
        }
    }

    func testAKeyThatIsNotExactlyADayIsRefused() {
        let hostile = [
            "", "today", "2026-12-2", "2026-1-20", "26-12-20", "2026-12-200", "2026/12/20", "2026-12-20T00:00:00Z",
            " 2026-12-20", "2026-12-20 ", "2026-12-2０", "２０２６-12-20", "+026-12-20", "-026-12-20", "2026-1a-20",
            "20261220", "2026-12-20\n", String(repeating: "9", count: 10_000),
            // Right in every place but one separator: the first, then the second.
            "2026x12-20", "2026 12-20", "2026012-20", "2026-12/20", "2026-12 20", "2026-12020", "2026-12x20",
        ]
        for key in hostile {
            XCTAssertNil(Questions.day(fromKey: key), key.prefix(30).description)
        }
    }
}
