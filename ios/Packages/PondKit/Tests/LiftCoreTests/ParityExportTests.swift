import XCTest
@testable import LiftCore

/// The CSV export, "is this day logged" and the way a length of time is written, against the page.
final class ParityExportTests: XCTestCase {
    func testTheCSVIsThePagesExceptForTheWeekOfColumn() throws {
        let cases = try Fixtures.parity.get()["csv"].array
        XCTAssertEqual(cases.count, 4)
        for fixture in cases {
            // The fixture leaves "Week of" empty: the page fills it from a calendar fixed in the
            // sheet, which PLAN P3 drops. With no start date set, Paddle leaves it empty too.
            XCTAssertEqual(try Fixtures.book(fixture).csv(), fixture["csv"].string, fixture["name"].string ?? "?")
        }
    }

    func testTheWebAppsSampleLogExportsTheSameCSVAfterBeingImported() throws {
        // Set ids change on import and the timer log follows them, so set and rest times still land on their rows.
        let fixture = try XCTUnwrap(Fixtures.parity.get()["csv"].array.first { $0["name"].string == "the sample day with maxes" })
        let imported = try LiftImport.rows(Fixtures.data("web-rows.json"), against: Fixtures.program(.full), now: Fixtures.importTime, newID: IDs().next)
        var book = try Fixtures.book(fixture)
        book.days = imported.days.mapValues(\.value)
        XCTAssertEqual(book.csv(), fixture["csv"].string)
    }

    func testADayCountsAsLoggedWhenThePageSaysSo() throws {
        let cases = try Fixtures.parity.get()["logged"].array
        XCTAssertEqual(cases.count, 7)
        let day = DayKey(week: 0, day: 2)
        for fixture in cases {
            let book = try Fixtures.book(fixture, who: "w")
            XCTAssertEqual(book.isLogged(day), fixture["logged"].bool, fixture["name"].string ?? "?")
        }
    }

    func testALengthOfTimeIsWrittenAsOnThePage() throws {
        let cases = try Fixtures.parity.get()["durations"].array
        XCTAssertEqual(cases.count, 18)
        for expected in cases {
            XCTAssertEqual(LiftCSV.duration(try XCTUnwrap(expected[0].int)), expected[1].string, "\(expected[0])")
        }
    }
}
