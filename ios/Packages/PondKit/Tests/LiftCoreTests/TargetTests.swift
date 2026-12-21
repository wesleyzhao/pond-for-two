import XCTest
@testable import LiftCore

/// Which rule gives a set its target weight when more than one applies.
///
/// No exercise of the bundled program carries two rules at once, so these are made by hand.
/// (That the web page takes the same rule is checked in ParityTargetTests.)
final class TargetTests: XCTestCase {
    private let settings = LiftSettings(maxes: ["squat": "300"], bodyweight: "200", round: "5", unit: "lb")

    private func squat(bodyweightPercent: Double? = nil, sets: [PlannedSet]) -> Exercise {
        Exercise(kind: .percent, name: "Squat", max: .squat, bodyweightPercent: bodyweightPercent, sets: sets)
    }

    func testAPercentSetIsThatPercentOfTheMax() {
        let exercise = squat(sets: [PlannedSet(reps: "5", percent: 70)])
        XCTAssertEqual(settings.target(for: exercise, set: exercise.sets[0]).weight, 210)
    }

    func testABodyweightPercentReplacesThePercentOfTheMax() {
        let exercise = squat(bodyweightPercent: 50, sets: [PlannedSet(reps: "5", percent: 70, percentHigh: 80)])
        let target = settings.target(for: exercise, set: exercise.sets[0])
        XCTAssertEqual(target.weight, 100, "half of a bodyweight of 200, not 70% of a max of 300")
        XCTAssertEqual(target.weightText, "100–240 lb", "as on the page, the top of the range still comes from the max")
        XCTAssertEqual(target.text, "5 reps · 70–80%")
    }

    func testThePercentOfTheMaxStandsWhileNoBodyweightIsSet() {
        let exercise = squat(bodyweightPercent: 50, sets: [PlannedSet(reps: "5", percent: 70)])
        for bodyweight in ["", "0", "-180", "heavy"] {
            var settings = settings
            settings.bodyweight = bodyweight
            XCTAssertEqual(settings.target(for: exercise, set: exercise.sets[0]).weight, 210, "bodyweight \"\(bodyweight)\"")
        }
    }

    func testABodyweightPercentGivesATargetWhenNoMaxIsSet() {
        let exercise = squat(bodyweightPercent: 50, sets: [PlannedSet(reps: "5", percent: 70)])
        var settings = settings
        settings.maxes = [:]
        XCTAssertEqual(settings.target(for: exercise, set: exercise.sets[0]).weightText, "100 lb")
    }

    func testAWeightFixedByThePlanReplacesThePercentOfTheMax() {
        let exercise = squat(sets: [PlannedSet(reps: "5", percent: 70, fixedWeight: "45")])
        let target = settings.target(for: exercise, set: exercise.sets[0])
        XCTAssertEqual(target.weight, 45)
        XCTAssertEqual(target.text, "5 reps · 70%", "the percent is still shown in words")
    }

    func testAWeightFixedByThePlanReplacesTheBodyweightPercentToo() {
        let exercise = squat(bodyweightPercent: 50, sets: [PlannedSet(reps: "5", percent: 70, fixedWeight: "45")])
        XCTAssertEqual(settings.target(for: exercise, set: exercise.sets[0]).weight, 45)
        let plain = Exercise(kind: .setsAndReps, name: "Weighted Dips", bodyweightPercent: 50, sets: [PlannedSet(reps: "8", fixedWeight: "45")])
        XCTAssertEqual(settings.target(for: plain, set: plain.sets[0]).weight, 45)
    }

    func testAFixedWeightIsUsedAsWrittenAndNotRoundedToTheStep() {
        let exercise = squat(sets: [PlannedSet(reps: "5", percent: 70, fixedWeight: "42.5")])
        XCTAssertEqual(settings.target(for: exercise, set: exercise.sets[0]).weightText, "42.5 lb")
    }
}
