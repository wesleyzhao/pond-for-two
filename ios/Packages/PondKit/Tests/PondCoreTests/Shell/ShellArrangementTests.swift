import XCTest
@testable import PondCore

/// Which mini apps are shown and in which order is a pure function of the mini apps a build
/// has and the couple's record. Links and ids are plain values.
final class ShellArrangementTests: XCTestCase {
    private let registered: [MiniAppID] = ["instaduck", "daily", "questions", "lift"]

    func testWithoutARecordEveryMiniAppIsOnInTheOrderItWasRegistered() {
        let arrangement = ShellArrangement.resolve(registered: registered, record: nil)
        XCTAssertEqual(arrangement.enabled, registered)
        XCTAssertEqual(arrangement.hidden, [])
    }

    func testTheRecordsOrderAndHiddenOnesAreFollowed() {
        let record = PondSettings.Apps(order: ["lift", "instaduck", "questions", "daily"], hidden: ["questions"])
        let arrangement = ShellArrangement.resolve(registered: registered, record: record)
        XCTAssertEqual(arrangement.enabled, ["lift", "instaduck", "daily"])
        XCTAssertEqual(arrangement.hidden, ["questions"])
    }

    func testIdsThisBuildDoesNotKnowAreIgnoredAndMiniAppsTheRecordDoesNotListComeLast() {
        let record = PondSettings.Apps(order: ["games", "daily", "daily", "instaduck"], hidden: ["games", "chess"])
        let arrangement = ShellArrangement.resolve(registered: registered, record: record)
        XCTAssertEqual(arrangement.enabled, ["daily", "instaduck", "questions", "lift"])
        XCTAssertEqual(arrangement.hidden, [])
    }

    func testTheHomeMiniAppIsOnEvenWhenTheRecordTurnsEverythingOff() {
        let record = PondSettings.Apps(order: ["daily", "instaduck"], hidden: registered)
        let arrangement = ShellArrangement.resolve(registered: registered, record: record)
        XCTAssertEqual(arrangement.home, "instaduck", "the first mini app the build registered")
        XCTAssertEqual(arrangement.order, ["daily", "instaduck", "questions", "lift"])
        XCTAssertEqual(arrangement.enabled, ["instaduck"])
        XCTAssertEqual(arrangement.hidden, ["daily", "questions", "lift"])
        XCTAssertNil(ShellArrangement.resolve(registered: [], record: record).home)
        XCTAssertEqual(ShellArrangement.resolve(registered: [], record: record), ShellArrangement.resolve(registered: [], record: nil))
    }

    func testWritingKeepsIdsAnOlderBuildDoesNotKnow() {
        let previous = PondSettings.Apps(order: ["games", "instaduck", "daily"], hidden: ["games", "chess"])
        let written = ShellArrangement.record(order: ["daily", "instaduck"], hidden: ["daily", "nonsense"], registered: registered, previous: previous)
        XCTAssertEqual(written.order, ["daily", "instaduck", "questions", "lift", "games"])
        XCTAssertEqual(written.hidden, ["daily", "games", "chess"])
        let resolved = ShellArrangement.resolve(registered: registered, record: written)
        XCTAssertEqual(resolved.enabled, ["instaduck", "questions", "lift"])
        XCTAssertEqual(resolved.hidden, ["daily"])
    }

    func testWritingNeverTurnsTheHomeMiniAppOff() {
        let written = ShellArrangement.record(order: ["daily", "instaduck", "questions", "lift"], hidden: Set(registered), registered: registered, previous: nil)
        XCTAssertEqual(written.order, ["daily", "instaduck", "questions", "lift"])
        XCTAssertEqual(written.hidden, ["daily", "questions", "lift"])
        let alone = ShellArrangement.record(order: registered, hidden: ["instaduck"], registered: registered, previous: nil)
        XCTAssertEqual(alone.hidden, [])
    }

    func testMovingRowsFollowsWhatAListsDragHandleReports() {
        let order: [MiniAppID] = ["a", "b", "c", "d"]
        func moved(_ from: [Int], _ to: Int) -> [MiniAppID] {
            ShellArrangement.moving(order, fromOffsets: IndexSet(from), toOffset: to)
        }
        // The destination is the row the moved one lands before, counted before anything moved.
        XCTAssertEqual(moved([0], 2), ["b", "a", "c", "d"], "one down")
        XCTAssertEqual(moved([0], 4), ["b", "c", "d", "a"], "to the end")
        XCTAssertEqual(moved([3], 0), ["d", "a", "b", "c"], "to the top")
        XCTAssertEqual(moved([2], 1), ["a", "c", "b", "d"], "one up")
        XCTAssertEqual(moved([1], 1), order, "dropped where it was")
        XCTAssertEqual(moved([1], 2), order, "or just under itself")
        XCTAssertEqual(moved([0, 2], 4), ["b", "d", "a", "c"], "two at once keep their order")
        XCTAssertEqual(moved([1, 3], 0), ["b", "d", "a", "c"])
        // Offsets a list could not have reported change nothing and do not trap.
        XCTAssertEqual(moved([9], 0), order)
        XCTAssertEqual(moved([], 2), order)
        XCTAssertEqual(moved([0], 99), ["b", "c", "d", "a"])
        XCTAssertEqual(moved([3], -4), ["d", "a", "b", "c"])
        XCTAssertEqual(ShellArrangement.moving([], fromOffsets: IndexSet(integer: 0), toOffset: 0), [])
    }

    func testAMiniAppsRowIsReadWithItsLine() {
        let row = MiniAppSetting(id: "daily", title: "Ripple", symbol: "camera.aperture", isOn: true, isHome: false)
        XCTAssertEqual(row.spokenLabel(line: "One photo a day, together"), "Ripple, One photo a day, together")
        XCTAssertEqual(row.spokenLabel(line: ""), "Ripple")
    }

    func testTheRecordIsStoredAsTheContractSays() throws {
        let data = try JSONEncoder().encode(PondSettings.Apps(order: ["instaduck", "daily"], hidden: ["daily"]))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String]])
        XCTAssertEqual(json, ["order": ["instaduck", "daily"], "hidden": ["daily"]])
        XCTAssertEqual(PondSettings.apps.name, "pond.settings")
        XCTAssertEqual(PondSettings.prefs.name, "pond.settings")
        let prefs = try JSONDecoder().decode(PondSettings.Prefs.self, from: Data(#"{"v":1,"zone":"America/Los_Angeles"}"#.utf8))
        XCTAssertEqual(prefs.zone, "America/Los_Angeles")
    }

    // MARK: Ids and links

    func testAMiniAppIdIsLowerCaseLettersAndDigits() {
        for id in ["instaduck", "daily", "a", "lift2"] { XCTAssertTrue(MiniAppID(id).isWellFormed, id) }
        for id in ["", "Daily", "deep end", "deep-end", "a.b", "é", String(repeating: "a", count: 33)] {
            XCTAssertFalse(MiniAppID(id).isWellFormed, id)
        }
    }

    func testALinkNamesItsMiniAppItsPathAndItsQuery() throws {
        let link = try XCTUnwrap(DeepLink(XCTUnwrap(URL(string: "pond://daily/2026-12-20/photo?from=push&x=1&x=2"))))
        XCTAssertEqual(link.app, "daily")
        XCTAssertEqual(link.path, ["2026-12-20", "photo"])
        XCTAssertEqual(link.query, ["from": "push", "x": "2"])

        let bare = try XCTUnwrap(DeepLink(XCTUnwrap(URL(string: "POND://Lift"))))
        XCTAssertEqual(bare, DeepLink(app: "lift"))

        for text in ["https://daily/2026-12-20", "pond:///nothing", "pond://deep-end/x", "mailto:someone@example.test"] {
            XCTAssertNil(DeepLink(try XCTUnwrap(URL(string: text))), text)
        }
    }
}
