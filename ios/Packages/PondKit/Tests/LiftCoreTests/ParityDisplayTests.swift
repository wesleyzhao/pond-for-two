import XCTest
@testable import LiftCore

/// The name an exercise is shown under, against the page's `dispName`, `dayName` and `weekName`,
/// with renames in every shape the page has ever stored.
final class ParityDisplayTests: XCTestCase {
    func testShownNamesMatchThePage() throws {
        let cases = try Fixtures.parity.get()["display"].array
        XCTAssertEqual(cases.count, 7)
        for fixture in cases {
            let name = fixture["name"].string ?? "?"
            let book = try Fixtures.book(fixture)
            for (dayText, expected) in fixture["shown"].object {
                let day = try XCTUnwrap(DayKey(dayText))
                let items = book.exercises(on: day)
                XCTAssertEqual(items.count, expected.array.count, "\(name) \(dayText)")
                for (index, item) in items.enumerated() where index < expected.array.count {
                    let place = "\(name) \(dayText) \(item.key)"
                    XCTAssertEqual(book.displayName(of: item, on: day), expected[index][0].string, place)
                    XCTAssertEqual(book.dayName(of: item, on: day) != nil, expected[index][1].bool, place)
                    XCTAssertEqual(book.weekName(of: item, on: day) != nil, expected[index][2].bool, place)
                    let partners = DayExercise.supersetPartners(of: index, in: items).map { book.displayName(of: items[$0], on: day) }
                    XCTAssertEqual(partners, expected[index][3].strings, place)
                }
            }
        }
    }
}
