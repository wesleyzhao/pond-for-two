import XCTest
@testable import InstaDuckCore
import PondCore

final class CaptionTests: XCTestCase {
    private func caption(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, in city: City = .portland) -> String {
        var b = LibraryBuilder()
        let photo = b.add(city, year, month, day, hour, minute)[0]
        return CaptionEngine.caption(for: photo, place: photo.place)
    }

    func testHolidays() {
        XCTAssertEqual(caption(2025, 1, 1), "New Year's Day in Portland")
        XCTAssertEqual(caption(2025, 2, 14), "Valentine's Day in Portland")
        XCTAssertEqual(caption(2025, 7, 4), "Fourth of July in Portland")
        XCTAssertEqual(caption(2025, 10, 31), "Halloween in Portland")
        XCTAssertEqual(caption(2025, 12, 24), "Christmas Eve in Portland")
        XCTAssertEqual(caption(2025, 12, 25), "Christmas Day in Portland")
        XCTAssertEqual(caption(2025, 12, 31), "New Year's Eve in Portland")
    }

    func testThanksgivingIsTheFourthThursdayOfNovember() {
        XCTAssertEqual(caption(2024, 11, 28), "Thanksgiving in Portland")
        XCTAssertEqual(caption(2025, 11, 27), "Thanksgiving in Portland")
        // 2029: November starts on a Thursday, so the 22nd is the fourth and the 29th the fifth.
        XCTAssertEqual(caption(2029, 11, 22), "Thanksgiving in Portland")
        XCTAssertEqual(caption(2029, 11, 29), "Thursday afternoon in Portland")
        XCTAssertEqual(caption(2025, 11, 20), "Thursday afternoon in Portland")
        XCTAssertEqual(caption(2025, 11, 28), "Friday afternoon in Portland")
    }

    func testOrdinaryDaysNameTheWeekdayAndPartOfDay() {
        XCTAssertEqual(caption(2025, 6, 14, 8), "Saturday morning in Portland")
        XCTAssertEqual(caption(2025, 6, 14, 11), "Saturday afternoon in Portland")
        XCTAssertEqual(caption(2025, 6, 14, 17), "Saturday evening in Portland")
        XCTAssertEqual(caption(2025, 6, 14, 22), "Saturday night in Portland")
        XCTAssertEqual(caption(2025, 6, 13, 12, in: .evora), "Friday afternoon in Évora")
        XCTAssertEqual(caption(2025, 6, 10, 9, in: .nowhere), "Tuesday morning")
    }

    func testSmallHoursBelongToTheNightBefore() {
        XCTAssertEqual(caption(2025, 6, 15, 1, 30), "Saturday night in Portland")
        XCTAssertEqual(caption(2026, 1, 1, 0, 30), "New Year's Eve in Portland")
        XCTAssertEqual(caption(2026, 1, 1, 5), "New Year's Day in Portland")
    }

    func testCaptionUsesTheClockWhereThePhotoWasTaken() {
        // 02:00 UTC on the 25th is still Christmas Eve, 18:00, in Portland...
        let utcMorning = instant(2025, 12, 25, 2, utc: 0)
        let portland = Photo(key: "a", baseURL: "demo://a", width: 4, height: 3, takenAt: utcMorning, utcOffset: -8 * 3600, addedAt: utcMorning)
        XCTAssertEqual(CaptionEngine.caption(for: portland, place: "Portland, OR"), "Christmas Eve in Portland")
        // ...and already Christmas morning in Seoul.
        let seoul = Photo(key: "b", baseURL: "demo://b", width: 4, height: 3, takenAt: utcMorning, utcOffset: 9 * 3600, addedAt: utcMorning)
        XCTAssertEqual(CaptionEngine.caption(for: seoul, place: "Seoul, South Korea"), "Christmas Day in Seoul")
    }

    func testPostsCarryTheirCaption() throws {
        let library = LibraryFixture.library
        let valentines = try XCTUnwrap(library.timeline.first { $0.photos[0].localDay == DayStamp(year: 2026, month: 2, day: 14) })
        XCTAssertEqual(valentines.caption, "Valentine's Day in Portland")
        XCTAssertTrue(library.timeline.allSatisfy { $0.caption?.isEmpty == false })
    }
}
