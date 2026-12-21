import XCTest
@testable import LiftCore

/// PLAN P5: renames are a list of (from week, name), and the list decides the name week by week.
final class RenameRuleTests: XCTestCase {
    func testTheRuleWithTheLatestWeekAtOrBeforeTheWeekOnScreenApplies() {
        let rules = [RenameRule(name: "Box Squats", fromWeek: 5), RenameRule(name: "Goblet Squats", fromWeek: 2), RenameRule(name: "", fromWeek: 9)]
        XCTAssertEqual((0...10).map { RenameRule.name(in: rules, atWeek: $0) },
                       ["", "", "Goblet Squats", "Goblet Squats", "Goblet Squats", "Box Squats", "Box Squats", "Box Squats", "Box Squats", "", ""])
        XCTAssertEqual(RenameRule.name(in: [], atWeek: 3), "")
    }

    func testOfTwoRulesForTheSameWeekTheLaterInTheListApplies() {
        // Two phones can each add a rule for the same week before they sync; the list keeps both and the later one shows.
        let rules = [RenameRule(name: "Goblet Squats", fromWeek: 2), RenameRule(name: "Front Squats", fromWeek: 2)]
        XCTAssertEqual(RenameRule.name(in: rules, atWeek: 2), "Front Squats")
        XCTAssertEqual(RenameRule.name(in: rules.reversed(), atWeek: 4), "Goblet Squats")
    }
}
