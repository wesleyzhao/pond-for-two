import XCTest
@testable import PondCore

/// The time under a note gets longer the further back the note is.
final class StampStyleTests: XCTestCase {
    private let newYork = TimeZone(identifier: "America/New_York")!

    /// A moment given as New York wall-clock time.
    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func style(_ date: Date, now: Date) -> StampStyle {
        StampStyle(for: date, now: now, in: newYork)
    }

    func testTodayIsTheTimeAlone() {
        let now = at(2026, 12, 20, 14, 36)
        XCTAssertEqual(style(at(2026, 12, 20, 0, 1), now: now), .time)
        XCTAssertEqual(style(now, now: now), .time)
        XCTAssertEqual(style(now.addingTimeInterval(90), now: now), .time, "the other phone's clock runs a little ahead")
    }

    func testTheSixDaysBeforeTodayNameTheWeekday() {
        let now = at(2026, 12, 20, 14, 36)
        XCTAssertEqual(style(at(2026, 12, 19, 23, 59), now: now), .weekdayAndTime)
        XCTAssertEqual(style(at(2026, 12, 14, 0, 0), now: now), .weekdayAndTime)
        XCTAssertEqual(style(at(2026, 12, 13, 23, 59), now: now), .dateAndTime, "a week ago the weekday would be today's")
    }

    func testEarlierInTheYearIsTheDateAndTheTimeAndAnotherYearTheDateWithItsYear() {
        let now = at(2026, 12, 20, 14, 36)
        XCTAssertEqual(style(at(2026, 12, 3, 14, 10), now: now), .dateAndTime)
        XCTAssertEqual(style(at(2026, 1, 1, 0, 0), now: now), .dateAndTime)
        XCTAssertEqual(style(at(2025, 12, 31, 23, 59), now: now), .dateAndYear)
    }

    func testADayOfLastWeekInTheOldYearStillNamesTheWeekday() {
        XCTAssertEqual(style(at(2026, 12, 30, 9), now: at(2027, 1, 2, 9)), .weekdayAndTime)
    }

    func testTheWordsAreTheOnesTheDesignGives() {
        let now = at(2026, 12, 20, 14, 36)
        // The system puts a narrow space before AM and PM; the words are what is compared.
        func words(_ date: Date) -> String {
            StampStyle.text(for: date, now: now, in: newYork)
                .replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
        }
        XCTAssertEqual(words(at(2026, 12, 20, 14, 41)), "2:41 PM")
        XCTAssertEqual(words(at(2026, 12, 20, 8, 5)), "8:05 AM")
        XCTAssertEqual(words(at(2026, 12, 19, 14, 10)), "Sat 2:10 PM")
        XCTAssertEqual(words(at(2026, 12, 3, 14, 10)), "Dec 3, 2:10 PM")
        XCTAssertEqual(words(at(2025, 12, 3, 14, 10)), "Dec 3, 2025")
    }

    func testTheDayIsTheCouplesDayNotThePhones() {
        // 03:30 UTC on the 20th is still the 19th in New York: a note from 23:00 UTC on the 19th
        // was made "today" there, and "yesterday" for a phone that counts in UTC.
        let now = Date(timeIntervalSince1970: 1_797_737_400)
        let note = Date(timeIntervalSince1970: 1_797_721_200)
        XCTAssertEqual(StampStyle(for: note, now: now, in: newYork), .time)
        XCTAssertEqual(StampStyle(for: note, now: now, in: TimeZone(secondsFromGMT: 0)!), .weekdayAndTime)
    }
}
