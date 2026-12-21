import XCTest
@testable import LiftCore

/// 23 sessions played step by step on the page and on `LiftSession`. After every step the whole
/// log, the timer, the rest goal, the next set and the names shown must be the same.
final class ParityScenarioTests: XCTestCase {
    func testEveryStepLeavesTheLogThePageLeaves() throws {
        try forEachStep { player, _, expected, place in
            let days = Recorded.days(player.session.book.days)
            let pages = try expected["days"].decoded(as: [String: LiftDay].self)
            XCTAssertEqual(days.keys.sorted(), pages.keys.sorted(), place)
            for (key, day) in days {
                XCTAssertEqual(day, pages[key], "\(place) \(key)")
            }
        }
    }

    func testEveryStepLeavesTheTimerAndRestGoalThePageLeaves() throws {
        try forEachStep { player, _, expected, place in
            XCTAssertEqual(Recorded.timer(player.session), expected["timer"], place)
            XCTAssertEqual(player.session.book.settings.restSeconds, expected["rest"].int, place)
        }
    }

    func testTheNextSetToTimeIsThePages() throws {
        try forEachStep { player, _, expected, place in
            let next = player.session.nextSet(on: player.view).map { Recorded.place(of: $0, in: player.session.book) }
            XCTAssertEqual(next, expected["next"].string, place)
        }
    }

    func testNamesShownAfterRenamesAreThePages() throws {
        var probed = 0
        try forEachStep { player, _, expected, place in
            for (dayText, names) in expected["names"].object {
                let day = try XCTUnwrap(DayKey(dayText))
                let book = player.session.book
                XCTAssertEqual(book.exercises(on: day).map { book.displayName(of: $0, on: day) }, names.strings, "\(place) \(dayText)")
                probed += 1
            }
        }
        XCTAssertGreaterThan(probed, 30)
    }

    func testTheDateIsSetToTodayExactlyWhenThePageSaysSo() throws {
        var said = 0
        try forEachStep { _, outcome, expected, place in
            XCTAssertEqual(outcome.effect.dateSetToToday, expected["toast"].string == "Date set to today", place)
            if outcome.effect.dateSetToToday { said += 1 }
        }
        XCTAssertGreaterThan(said, 10)
    }

    func testTimingIsRefusedExactlyWhenThePageRefuses() throws {
        var refused: Set<String> = []
        try forEachStep { _, outcome, expected, place in
            let toast = expected["toast"].string ?? ""
            switch outcome.refusal {
            case .anotherSetIsBeingTimed(let label):
                XCTAssertEqual("Finish or stop \(label) first", toast, place)
                refused.insert("another")
            case .setAlreadySaved:
                XCTAssertEqual("That set is already saved", toast, place)
                refused.insert("saved")
            default:
                XCTAssertFalse(toast.hasPrefix("Finish or stop") || toast == "That set is already saved", place)
            }
        }
        XCTAssertEqual(refused, ["another", "saved"])
    }

    func testARefusedStepChangesNothing() throws {
        for fixture in try Fixtures.parity.get()["scenarios"].array {
            var player = try ScenarioPlayer(fixture)
            for step in fixture["steps"].array {
                let before = player.session
                let outcome = try player.play(step["do"], now: LiftClock.date(try XCTUnwrap(step["at"].int)), today: try XCTUnwrap(step["today"].string))
                // Finishing a timed set whose exercise is gone stops the timer; that is not a refusal.
                if outcome.refusal != nil { XCTAssertEqual(player.session, before, "\(fixture["name"].string ?? "?"): \(step["do"])") }
            }
        }
    }

    private func forEachStep(_ check: (ScenarioPlayer, ScenarioPlayer.Outcome, JSON, String) throws -> Void) throws {
        let scenarios = try Fixtures.parity.get()["scenarios"].array
        XCTAssertEqual(scenarios.count, 23)
        var steps = 0
        for fixture in scenarios {
            var player = try ScenarioPlayer(fixture)
            for (number, step) in fixture["steps"].array.enumerated() {
                let now = LiftClock.date(try XCTUnwrap(step["at"].int))
                let outcome = try player.play(step["do"], now: now, today: try XCTUnwrap(step["today"].string))
                XCTAssertEqual([player.view.week, player.view.day], step["view"].array.compactMap(\.int))
                try check(player, outcome, step, "\(fixture["name"].string ?? "?"), step \(number + 1) \(step["do"])")
                steps += 1
            }
        }
        XCTAssertGreaterThan(steps, 120)
    }
}
