import XCTest
@testable import LiftCore

/// How names are compared, against the page's `canon` and `rkey` for every name in both
/// programs and a few awkward ones.
final class ParityNamesTests: XCTestCase {
    func testRenameKeysOfPlainNamesMatchThePage() throws {
        let names = try Fixtures.parity.get()["names"]["ascii"].array
        XCTAssertGreaterThan(names.count, 100)
        for name in names {
            XCTAssertEqual(LiftNames.renameKey(name[0].string ?? ""), name[2].string, name[0].string ?? "")
        }
    }

    func testHistoryKeysOfPlainNamesMatchThePageExceptWhereAnAliasEndsInS() throws {
        var different: [String] = []
        for name in try Fixtures.parity.get()["names"]["ascii"].array {
            let text = try XCTUnwrap(name[0].string)
            if LiftNames.historyKey(text) != name[1].string { different.append(text) }
        }
        // PLAN P6. The page drops the "s" of "benchpress" before it looks for the alias, so its
        // "benchpress" entry can never match. The only names that differ are spellings of that one.
        XCTAssertFalse(different.isEmpty)
        for text in different {
            XCTAssertEqual(LiftNames.normalized(text), "benchpress", text)
            XCTAssertEqual(LiftNames.historyKey(text), "bench", text)
        }
    }

    func testTheAliasTableIsTheSourceProgramsTable() throws {
        let expected = try Fixtures.rules.get()["historyAliases"].object.mapValues { $0.string ?? "?" }
        XCTAssertEqual(LiftNames.historyAliases, expected)
    }

    func testEveryAliasIsReachedFromItsPluralAndItsSingular() {
        for (spelling, lift) in LiftNames.historyAliases {
            XCTAssertEqual(LiftNames.historyKey(spelling), lift, spelling)
            XCTAssertEqual(LiftNames.historyKey(spelling + "s"), lift, spelling + "s")
            XCTAssertEqual(LiftNames.historyKey(lift), lift, "the lift an alias points at keeps its own key")
        }
    }

    func testATypedNameIsTidiedTheWayThePageTidiesIt() {
        XCTAssertEqual(LiftNames.tidied("  Low   Box\tSquat \n"), "Low Box Squat")
        XCTAssertEqual(LiftNames.tidied(" \t\n "), "")
        XCTAssertEqual(LiftNames.tidied(""), "")
        XCTAssertEqual(LiftNames.tidied(String(repeating: "x", count: 70)).count, LiftLimits.renameLength)
    }
}
