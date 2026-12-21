import XCTest
@testable import LiftCore

/// Calendar days are Gregorian, name their time zone, and do not move when clocks change.
final class LiftCalendarTests: XCTestCase {
    private func zone(_ identifier: String) throws -> TimeZone {
        try XCTUnwrap(TimeZone(identifier: identifier), "this machine has no time zone data for \(identifier)")
    }

    /// An instant given as UTC wall-clock time.
    private func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        return try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    func testTodayIsTheDayInTheTimeZoneGivenNotInUTC() throws {
        let instant = try utc(2026, 12, 21, 5, 30)
        XCTAssertEqual(LiftCalendar.dayText(for: instant, in: try zone("America/Los_Angeles")), "2026-12-20")
        XCTAssertEqual(LiftCalendar.dayText(for: instant, in: try zone("UTC")), "2026-12-21")
        XCTAssertEqual(LiftCalendar.dayText(for: instant, in: try zone("Asia/Tokyo")), "2026-12-21")
        XCTAssertEqual(LiftCalendar.dayText(for: instant, in: try zone("Pacific/Kiritimati")), "2026-12-21")
    }

    func testTodayAcrossTheYearBoundary() throws {
        let losAngeles = try zone("America/Los_Angeles")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2027, 1, 1, 7, 59), in: losAngeles), "2026-12-31")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2027, 1, 1, 8, 0), in: losAngeles), "2027-01-01")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2026, 12, 31, 13, 0), in: try zone("Pacific/Auckland")), "2027-01-01")
    }

    func testTodayOnTheNightClocksGoForward() throws {
        // In Los Angeles 2026-03-08 has 23 hours: 02:00 becomes 03:00.
        let losAngeles = try zone("America/Los_Angeles")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2026, 3, 8, 7, 59), in: losAngeles), "2026-03-07")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2026, 3, 8, 8, 0), in: losAngeles), "2026-03-08")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2026, 3, 9, 6, 59), in: losAngeles), "2026-03-08", "23:59 on the short day")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2026, 3, 9, 7, 0), in: losAngeles), "2026-03-09")
    }

    func testTodayOnTheNightClocksGoBack() throws {
        // In Los Angeles 2026-11-01 has 25 hours: 01:00 to 02:00 happens twice.
        let losAngeles = try zone("America/Los_Angeles")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2026, 11, 1, 6, 59), in: losAngeles), "2026-10-31")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2026, 11, 1, 7, 0), in: losAngeles), "2026-11-01")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2026, 11, 1, 9, 30), in: losAngeles), "2026-11-01", "the second 01:30")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2026, 11, 2, 7, 59), in: losAngeles), "2026-11-01", "23:59 on the long day")
        XCTAssertEqual(LiftCalendar.dayText(for: try utc(2026, 11, 2, 8, 0), in: losAngeles), "2026-11-02")
    }

    func testWeekOneRunsSevenDaysFromTheStartDate() {
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 0, start: "2026-12-21"), WeekDates(first: "2026-12-21", last: "2026-12-27"))
    }

    func testAWeekAcrossTheYearBoundary() {
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 1, start: "2026-12-21"), WeekDates(first: "2026-12-28", last: "2027-01-03"))
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 15, start: "2026-12-21"), WeekDates(first: "2027-04-05", last: "2027-04-11"))
    }

    func testWeeksAcrossAClockChangeAreStillSevenCalendarDays() {
        // Clocks go forward on 2026-03-08 and back on 2026-11-01 in the United States, and on
        // 2026-03-29 and 2026-10-25 in Europe. A week is counted in days, so none of them moves it.
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 0, start: "2026-03-02"), WeekDates(first: "2026-03-02", last: "2026-03-08"))
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 1, start: "2026-03-02"), WeekDates(first: "2026-03-09", last: "2026-03-15"))
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 4, start: "2026-03-02"), WeekDates(first: "2026-03-30", last: "2026-04-05"))
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 0, start: "2026-10-26"), WeekDates(first: "2026-10-26", last: "2026-11-01"))
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 1, start: "2026-10-26"), WeekDates(first: "2026-11-02", last: "2026-11-08"))
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 0, start: "2026-10-19"), WeekDates(first: "2026-10-19", last: "2026-10-25"))
    }

    func testSixteenWeeksAreOneHundredAndTwelveDaysInARowWithNoGapOrOverlap() throws {
        var expected = "2026-10-12"
        for week in 0..<Program.weekCount {
            let dates = try XCTUnwrap(LiftCalendar.dates(ofWeek: week, start: "2026-10-12"))
            XCTAssertEqual(dates.first, expected, "week \(week + 1)")
            XCTAssertEqual(LiftCalendar.adding(days: 6, to: dates.first), dates.last)
            expected = try XCTUnwrap(LiftCalendar.adding(days: 1, to: dates.last))
        }
        XCTAssertEqual(expected, "2027-02-01")
    }

    func testAWeekAcrossTheEndOfFebruaryInALeapYearAndInAPlainOne() {
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 0, start: "2028-02-26"), WeekDates(first: "2028-02-26", last: "2028-03-03"))
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 0, start: "2027-02-26"), WeekDates(first: "2027-02-26", last: "2027-03-04"))
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 0, start: "2100-02-26")?.last, "2100-03-04", "2100 is not a leap year")
    }

    func testOnlyAWeekOfTheProgramHasDates() {
        for week in [Int.min, -1, Program.weekCount, 1_000_000, Int.max / 7, Int.max / 2, Int.max] {
            XCTAssertNil(LiftCalendar.dates(ofWeek: week, start: "2026-12-21"), "week \(week)")
        }
        XCTAssertEqual(LiftCalendar.dates(ofWeek: Program.weekCount - 1, start: "2026-12-21")?.last, "2027-04-11")
    }

    func testAWeekThatWouldRunPastTheYear9999HasNoDates() {
        XCTAssertEqual(LiftCalendar.dates(ofWeek: 0, start: "9999-12-25"), WeekDates(first: "9999-12-25", last: "9999-12-31"))
        XCTAssertNil(LiftCalendar.dates(ofWeek: 0, start: "9999-12-26"), "its last day would be in the year 10000")
        XCTAssertNil(LiftCalendar.dates(ofWeek: 1, start: "9999-12-25"))
        XCTAssertNil(LiftCalendar.dates(ofWeek: Program.weekCount - 1, start: "9999-12-31"))
        XCTAssertTrue(LiftCalendar.isDate("9999-12-31"))
        XCTAssertEqual(LiftCalendar.dates(ofWeek: Program.weekCount - 1, start: "9999-09-11")?.last, "9999-12-31", "the last start whose sixteen weeks all fit")
        XCTAssertNil(LiftCalendar.dates(ofWeek: Program.weekCount - 1, start: "9999-09-12"))
    }

    func testAStartDateThatIsNotARealDateGivesNoDates() {
        let notDates = ["", " ", "today", "2026-02-30", "2027-02-29", "2026-13-01", "2026-00-10", "2026-12-00", "2026-12-32", "2026-2-3", "20261221",
                        "2026/12/21", "2026-12-21T00:00", " 2026-12-21", "2026-12-21 ", "-026-12-21", "2026-12--1", "٢٠٢٦-١٢-٢١", "２０２６-12-21", "2026-12-21-01"]
        for text in notDates {
            XCTAssertNil(LiftCalendar.dates(ofWeek: 0, start: text), "\"\(text)\"")
            XCTAssertFalse(LiftCalendar.isDate(text), "\"\(text)\"")
        }
        XCTAssertTrue(LiftCalendar.isDate("2028-02-29"))
        XCTAssertTrue(LiftCalendar.isDate("2026-12-21"))
    }

    func testTheCSVShowsTheWeeksFirstDateOnceAStartDateIsSet() throws {
        // PLAN P3. The page's "Week of" came from labels fixed in the sheet ("May 6"); Paddle's comes from the person's own start date.
        var book = LiftBook(program: try Fixtures.program(.full), settings: LiftSettings(start: "2026-12-21"))
        book.days[DayKey(week: 1, day: 0)] = LiftDay(date: "2026-12-29", note: "easy week")
        XCTAssertEqual(book.csv().split(separator: "\n").last.map(String.init), "2,2026-12-28,1,2026-12-29,Day note,,,,,,,,,,easy week")
        book.settings.start = "not a date"
        XCTAssertEqual(book.csv().split(separator: "\n").last.map(String.init), "2,,1,2026-12-29,Day note,,,,,,,,,,easy week")
    }
}
