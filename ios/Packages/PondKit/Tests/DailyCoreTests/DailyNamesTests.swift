import XCTest
import PondCore
import DailyCore

final class DailyNamesTests: XCTestCase {
    func testTheIdAndCollectionNamesAreTheOnesStoredDataUses() {
        XCTAssertEqual(Daily.miniAppID, "daily")
        XCTAssertEqual(Daily.postsCollection, "daily.posts")
        XCTAssertEqual(Daily.settingsCollection, "daily.settings")
        XCTAssertEqual(Daily.windowKey, "window")
        XCTAssertEqual(Daily.notesCollection, "daily.notes")
    }

    func testADayAndItsKeyConvertBothWays() {
        for stamp in [day(2026, 12, 20), day(2027, 1, 1), day(2028, 2, 29), day(2026, 3, 8)] {
            XCTAssertEqual(Daily.day(fromKey: Daily.key(for: stamp)), stamp)
        }
        XCTAssertEqual(Daily.key(for: day(2027, 1, 5)), "2027-01-05")
    }

    func testAKeyForADayThatDoesNotExistIsRefused() {
        XCTAssertNil(Daily.day(fromKey: "2026-02-30"))
        XCTAssertNil(Daily.day(fromKey: "2027-02-29"), "2027 is not a leap year")
        XCTAssertNil(Daily.day(fromKey: "2100-02-29"), "2100 is not a leap year")
        XCTAssertNil(Daily.day(fromKey: "2026-13-01"))
        XCTAssertNil(Daily.day(fromKey: "2026-00-10"))
        XCTAssertNil(Daily.day(fromKey: "2026-04-31"))
        XCTAssertNil(Daily.day(fromKey: "2026-04-00"))
        XCTAssertNil(Daily.day(fromKey: "0000-01-01"))
        XCTAssertNotNil(Daily.day(fromKey: "2000-02-29"), "2000 is a leap year")
    }

    func testAKeyThatIsNotExactlyADayIsRefused() {
        let hostile = [
            "", "2026-12-2", "2026-1-20", "2026-12-200", "2026-12-20T10:00:00Z", " 2026-12-20", "2026-12-20 ",
            "2026/12/20", "20261220", "2026-12-2O", "-026-12-20", "+026-12-20", "2026--2-20", "2026-12-20\n",
            "٢٠٢٦-١٢-٢٠", "２０２６-12-20", "2026-12-20\u{0}", "window", "../../etc/passwd",
            String(repeating: "9", count: 100_000),
        ]
        for key in hostile {
            XCTAssertNil(Daily.day(fromKey: key), "accepted \(key.prefix(40).debugDescription)")
        }
    }
}
