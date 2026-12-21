import XCTest
import PondCore
@testable import DailyCore

final class DailyMonthTests: XCTestCase {
    private let post = DailySide.revealed(Fixture.post())

    private func calendar(firstWeekday: Int, identifier: Calendar.Identifier = .gregorian) -> Calendar {
        var calendar = Calendar(identifier: identifier)
        calendar.timeZone = Fixture.losAngeles
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private func month(
        _ year: Int, _ month: Int, days: [DailyDay] = [], openDay: DayStamp = day(2030, 1, 1), firstWeekday: Int = 1
    ) throws -> DailyMonth {
        let id = try XCTUnwrap(DailyMonthID(year: year, month: month))
        return DailyMonth(id, days: days, openDay: openDay, calendar: calendar(firstWeekday: firstWeekday))
    }

    /// The grid as text, one row per week: the day of the month, or ".." for a blank.
    private func picture(_ month: DailyMonth) -> [String] {
        month.weeks.map { week in
            week.map { cell in cell.map { String(format: "%2d", $0.day.day) } ?? ".." }.joined(separator: " ")
        }
    }

    func testAMonthIsLaidOutInWeeksStartingOnSundayWithBlanksAtBothEnds() throws {
        XCTAssertEqual(picture(try month(2026, 12)), [
            ".. ..  1  2  3  4  5",
            " 6  7  8  9 10 11 12",
            "13 14 15 16 17 18 19",
            "20 21 22 23 24 25 26",
            "27 28 29 30 31 .. ..",
        ])
    }

    func testTheSameMonthStartsItsRowsOnMondayWhenTheCalendarSaysSo() throws {
        XCTAssertEqual(picture(try month(2026, 12, firstWeekday: 2)), [
            "..  1  2  3  4  5  6",
            " 7  8  9 10 11 12 13",
            "14 15 16 17 18 19 20",
            "21 22 23 24 25 26 27",
            "28 29 30 31 .. .. ..",
        ])
    }

    func testAFebruaryThatFillsFourWeeksExactlyHasFourRowsAndNoBlanks() throws {
        let february = try month(2026, 2)
        XCTAssertEqual(february.weeks.count, 4)
        XCTAssertFalse(february.weeks.joined().contains { $0 == nil })
        XCTAssertEqual(picture(february).first, " 1  2  3  4  5  6  7")
        XCTAssertEqual(picture(february).last, "22 23 24 25 26 27 28")
    }

    func testAMonthThatStartsOnTheLastWeekdayNeedsSixRows() throws {
        let august = try month(2026, 8)
        XCTAssertEqual(august.weeks.count, 6)
        XCTAssertEqual(picture(august).first, ".. .. .. .. .. ..  1")
        XCTAssertEqual(picture(august).last, "30 31 .. .. .. .. ..")
    }

    func testALeapFebruaryHasTwentyNineDaysAndAnOrdinaryOneTwentyEight() throws {
        XCTAssertEqual(try month(2028, 2).weeks.joined().compactMap { $0 }.last?.day, day(2028, 2, 29))
        XCTAssertEqual(try month(2027, 2).weeks.joined().compactMap { $0 }.last?.day, day(2027, 2, 28))
        XCTAssertEqual(try month(2100, 2).weeks.joined().compactMap { $0 }.count, 28)
        XCTAssertEqual(try month(2000, 2).weeks.joined().compactMap { $0 }.count, 29)
    }

    /// Every month of seven years, for each first weekday: the grid has the days Foundation's
    /// calendar says the month has, in order, each under its own weekday.
    func testEveryMonthMatchesFoundationsCalendarForEveryFirstWeekday() throws {
        let oracle = Fixture.gregorian(in: Fixture.utc)
        for firstWeekday in 1...7 {
            var id = try XCTUnwrap(DailyMonthID(year: 2024, month: 1))
            while id.year < 2031 {
                let grid = DailyMonth(id, days: [], openDay: day(2040, 1, 1), calendar: calendar(firstWeekday: firstWeekday))
                let noon = Fixture.utc(id.year, id.month, 1, 12)
                let length = try XCTUnwrap(oracle.range(of: .day, in: .month, for: noon)).count
                let cells = grid.weeks.joined().compactMap { $0 }
                XCTAssertEqual(cells.map(\.day.day), Array(1...length), "\(id)")
                XCTAssertTrue(cells.allSatisfy { $0.day.year == id.year && $0.day.month == id.month })
                XCTAssertTrue((4...6).contains(grid.weeks.count))
                for week in grid.weeks {
                    XCTAssertEqual(week.count, 7)
                    for (column, cell) in week.enumerated() {
                        guard let cell else { continue }
                        XCTAssertEqual(cell.day.weekday, (firstWeekday - 1 + column) % 7 + 1, "\(id) \(cell.day)")
                    }
                }
                XCTAssertNotNil(grid.weeks.first?.last ?? nil, "the first row holds at least one day")
                XCTAssertNotNil(grid.weeks.last?.first ?? nil, "the last row holds at least one day")
                id = id.next
            }
        }
    }

    func testOnlyTheFirstWeekdayIsReadFromTheCalendar() throws {
        let id = try XCTUnwrap(DailyMonthID(year: 2026, month: 12))
        let gregorian = DailyMonth(id, days: [], openDay: day(2026, 12, 20), calendar: calendar(firstWeekday: 2))
        for identifier in [Calendar.Identifier.buddhist, .hebrew, .islamicUmmAlQura, .japanese] {
            let other = DailyMonth(id, days: [], openDay: day(2026, 12, 20), calendar: calendar(firstWeekday: 2, identifier: identifier))
            XCTAssertEqual(other, gregorian, "\(identifier)")
        }
    }

    func testAFirstWeekdayOutsideOneToSevenIsWrappedInsteadOfTrapping() throws {
        let id = try XCTUnwrap(DailyMonthID(year: 2026, month: 12))
        func grid(_ firstWeekday: Int) -> DailyMonth {
            DailyMonth(id, days: [], openDay: day(2026, 12, 20), firstWeekday: firstWeekday)
        }
        XCTAssertEqual(grid(1), try month(2026, 12, openDay: day(2026, 12, 20), firstWeekday: 1))
        XCTAssertEqual(grid(8), grid(1))
        XCTAssertEqual(grid(0), grid(7))
        XCTAssertEqual(grid(-5), grid(2))
        XCTAssertEqual(grid(.max).weeks.joined().compactMap { $0 }.count, 31)
        XCTAssertEqual(grid(.min).weeks.joined().compactMap { $0 }.count, 31)
    }

    func testEachDayIsMarkedWithWhoPosted() throws {
        let days = [
            DailyDay(day: day(2026, 12, 20), mine: post, theirs: .missing),
            DailyDay(day: day(2026, 12, 19), mine: post, theirs: post),
            DailyDay(day: day(2026, 12, 18), mine: .missing, theirs: .sealed),
            DailyDay(day: day(2026, 11, 30), mine: post, theirs: post),
        ]
        let december = try month(2026, 12, days: days, openDay: day(2026, 12, 20))
        let marks = Dictionary(uniqueKeysWithValues: december.weeks.joined().compactMap { $0 }.map { ($0.day.day, $0.mark) })
        XCTAssertEqual(marks[19], .both)
        XCTAssertEqual(marks[20], .mineOnly, "the open round, where my partner can still post")
        XCTAssertEqual(marks[18], .theirsOnly)
        XCTAssertEqual(marks[17], .neither)
        XCTAssertEqual(marks[1], .neither)
        XCTAssertEqual(marks[21], .ahead)
        XCTAssertEqual(marks[31], .ahead)
        XCTAssertEqual(marks.values.filter { $0 == .both }.count, 1, "November's day is not in December's grid")
    }

    func testAMonthEntirelyAfterTheOpenRoundIsAllAhead() throws {
        let january = try month(2027, 1, openDay: day(2026, 12, 20))
        XCTAssertTrue(january.weeks.joined().compactMap { $0 }.allSatisfy { $0.mark == .ahead })
    }

    func testADayListedAfterTheOpenRoundIsStillAheadAndARepeatedDayKeepsItsFirstEntry() throws {
        let days = [
            DailyDay(day: day(2026, 12, 25), mine: post, theirs: post),
            DailyDay(day: day(2026, 12, 10), mine: post, theirs: post),
            DailyDay(day: day(2026, 12, 10), mine: .missing, theirs: .missing),
        ]
        let december = try month(2026, 12, days: days, openDay: day(2026, 12, 20))
        let cells = december.weeks.joined().compactMap { $0 }
        XCTAssertEqual(cells.first { $0.day.day == 25 }?.mark, .ahead)
        XCTAssertEqual(cells.first { $0.day.day == 10 }?.mark, .both)
        XCTAssertEqual(cells.map(\.id), cells.map(\.day))
    }

    func testMonthsPageAcrossAYearBoundary() throws {
        let december = try XCTUnwrap(DailyMonthID(year: 2026, month: 12))
        let january = try XCTUnwrap(DailyMonthID(year: 2027, month: 1))
        XCTAssertEqual(december.next, january)
        XCTAssertEqual(january.previous, december)
        XCTAssertEqual(january.next.previous, january)
        XCTAssertLessThan(december, january)
        XCTAssertEqual(DailyMonthID(containing: day(2027, 1, 31)), january)
        XCTAssertEqual(DailyMonthID(containing: day(2028, 2, 29)), DailyMonthID(year: 2028, month: 2))
    }

    func testNumbersThatAreNotAMonthAreRefusedOrPulledToTheNearestOne() throws {
        XCTAssertNil(DailyMonthID(year: 2026, month: 0))
        XCTAssertNil(DailyMonthID(year: 2026, month: 13))
        XCTAssertNil(DailyMonthID(year: 0, month: 1))
        XCTAssertNil(DailyMonthID(year: 10_000, month: 1))
        XCTAssertNil(DailyMonthID(year: .max, month: .min))
        XCTAssertEqual(DailyMonthID(containing: day(2026, 99, 1)), DailyMonthID(year: 2026, month: 12))
        XCTAssertEqual(DailyMonthID(containing: day(.min, .min, 1)), DailyMonthID(year: 1, month: 1))
        let first = try XCTUnwrap(DailyMonthID(year: 1, month: 1))
        let last = try XCTUnwrap(DailyMonthID(year: 9999, month: 12))
        XCTAssertEqual(first.previous, first)
        XCTAssertEqual(last.next, last)
        XCTAssertEqual(try month(9999, 12).weeks.joined().compactMap { $0 }.count, 31)
        XCTAssertEqual(try month(1, 1).weeks.joined().compactMap { $0 }.count, 31)
    }
}
