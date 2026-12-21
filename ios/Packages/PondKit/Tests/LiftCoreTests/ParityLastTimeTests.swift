import XCTest
@testable import LiftCore

/// "Last time" against the page's `lastTime`, `renderLast` and `prevSetVal`.
final class ParityLastTimeTests: XCTestCase {
    func testLastTimeFindsTheSessionThePageFinds() throws {
        try forEachCase { name, book, found, expected in
            guard !expected.isNull else { return XCTAssertNil(found, name) }
            let found = try XCTUnwrap(found, name)
            XCTAssertEqual(found.day, DayKey(week: expected["w"].int ?? -1, day: expected["d"].int ?? -1), name)
            let day = try XCTUnwrap(book.days[found.day])
            let key = found.item.added.flatMap { added in day.added.firstIndex(of: added).map { "a#\($0)" } } ?? found.item.key
            XCTAssertEqual(key, expected["key"].string, name)
            XCTAssertEqual(found.date, expected["date"].string, name)
        }
    }

    func testTheSummaryAndNotesReadAsOnThePage() throws {
        try forEachCase { name, book, found, expected in
            guard let found, !expected.isNull else { return }
            XCTAssertEqual(found.summary(unit: book.settings.unit), expected["body"].string, name)
            XCTAssertEqual(found.notes, expected["notes"].string, name)
            XCTAssertEqual(expected["shown"].bool, true, "\(name): the page shows every session it finds")
        }
    }

    func testTheEarlierSetAtEachPositionIsThePages() throws {
        try forEachCase { name, _, found, expected in
            guard let found, !expected.isNull else { return }
            for (index, previous) in expected["previous"].array.enumerated() {
                let set = found.previousSet(at: index)
                XCTAssertEqual(set.map { [$0.weight, $0.reps] }, previous.isNull ? nil : previous.strings, "\(name) row \(index)")
            }
            XCTAssertNil(found.previousSet(at: -1), name)
        }
    }

    private func forEachCase(_ check: (String, LiftBook, LastTime?, JSON) throws -> Void) throws {
        let cases = try Fixtures.parity.get()["lastTime"].array
        XCTAssertEqual(cases.count, 30)
        for fixture in cases {
            let book = try Fixtures.book(fixture)
            let day = DayKey(week: try XCTUnwrap(fixture["w"].int), day: try XCTUnwrap(fixture["d"].int))
            let found = book.lastTime(before: day, named: try XCTUnwrap(fixture["lookFor"].string))
            try check(fixture["name"].string ?? "?", book, found, fixture["expect"])
        }
    }
}
