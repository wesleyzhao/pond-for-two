import XCTest
@testable import LiftCore

/// Target weights and target text for every planned set that can have a weight, under ten
/// settings, against the page's `target`.
final class ParityTargetTests: XCTestCase {
    func testTargetTextOfEveryPlannedSetMatchesThePage() throws {
        try forEachPerson { program, expected in
            let texts = try self.places(expected, in: program).map { LiftSettings().target(for: $0.exercise, set: $0.set).text }
            XCTAssertEqual(texts, expected["text"].strings)
        }
    }

    func testTargetWeightsMatchThePageUnderEverySettings() throws {
        var compared = 0
        try forEachPerson { program, expected in
            let places = try self.places(expected, in: program)
            XCTAssertEqual(expected["bySettings"].array.count, 10)
            for byTheseSettings in expected["bySettings"].array {
                let settings = try byTheseSettings["settings"].decoded(as: WebSettings.self).settings
                let targets = places.map { settings.target(for: $0.exercise, set: $0.set) }
                let weights = targets.map { $0.weight.map(JSNumber.text) }
                XCTAssertEqual(weights, byTheseSettings["weight"].array.map(\.string), "\(settings)")
                XCTAssertEqual(targets.map(\.weightText), byTheseSettings["weightText"].strings, "\(settings)")
                compared += weights.count
            }
        }
        XCTAssertGreaterThan(compared, 2000)
    }

    func testTargetTextOfAnAddedExerciseMatchesThePage() throws {
        let cases = try Fixtures.parity.get()["targets"]["addedText"].array
        XCTAssertFalse(cases.isEmpty)
        for expected in cases {
            let reps = try XCTUnwrap(expected[0].string)
            let added = AddedExercise(id: "x", name: "Added", reps: [reps]).exercise
            let target = LiftSettings().target(for: added, set: added.plannedSet(at: 0))
            XCTAssertEqual(target.text, expected[1].string, "reps \"\(reps)\"")
            XCTAssertNil(target.weight)
        }
    }

    func testARowWithNoPlannedSetHasNoTarget() throws {
        let expected = try Fixtures.parity.get()["targets"]["noPlan"]
        let added = AddedExercise(id: "x", name: "Added", reps: ["8"]).exercise
        let target = LiftSettings().target(for: added, set: nil)
        XCTAssertEqual(target, Target.none)
        XCTAssertTrue(expected["w"].isNull)
        XCTAssertEqual(target.text, expected["txt"].string)
        XCTAssertEqual(target.weightText, expected["wt"].string)
    }

    func testWhereTwoRulesGiveAWeightTheOneThePageTakesWins() throws {
        // No exercise of the program has two rules at once, so the page was asked about exercises made by hand.
        let cases = try Fixtures.parity.get()["targets"]["twoRules"].array
        XCTAssertEqual(cases.count, 7)
        var compared = 0
        for expected in cases {
            let exercise = try exercise(fromThePages: expected["exercise"])
            for byTheseSettings in expected["bySettings"].array {
                let settings = try byTheseSettings["settings"].decoded(as: WebSettings.self).settings
                let target = settings.target(for: exercise, set: exercise.plannedSet(at: 0))
                let place = "\(expected["exercise"]) under \(settings)"
                XCTAssertEqual(target.weight.map(JSNumber.text), byTheseSettings["weight"].string, place)
                XCTAssertEqual(target.weightText, byTheseSettings["weightText"].string, place)
                XCTAssertEqual(target.text, byTheseSettings["text"].string, place)
                compared += 1
            }
        }
        XCTAssertEqual(compared, 42)
    }

    /// An exercise in the page's own shape (`k`, `max`, `f`, `bw`, sets of `r`, `p`, `p2`, `w`), as LiftCore holds it.
    private func exercise(fromThePages page: JSON) throws -> Exercise {
        func number(_ value: JSON) -> Double? {
            if case .number(let number) = value { return number }
            return nil
        }
        return Exercise(
            kind: try XCTUnwrap(ExerciseKind(rawValue: page["k"].string ?? "")),
            name: try XCTUnwrap(page["n"].string),
            max: page["max"].string.flatMap(MaxLift.init(rawValue:)),
            maxFactor: number(page["f"]) ?? 1,
            bodyweightPercent: number(page["bw"]),
            sets: try page["sets"].array.map {
                PlannedSet(reps: try XCTUnwrap($0["r"].string), percent: number($0["p"]), percentHigh: number($0["p2"]), fixedWeight: $0["w"].string)
            }
        )
    }

    private func forEachPerson(_ check: (Program, JSON) throws -> Void) throws {
        for person in ["w", "e"] {
            try check(Fixtures.program(ofWebPerson: person), Fixtures.parity.get()["targets"][person])
        }
    }

    /// The planned sets the fixture lists, as [week, day, exercise, planned set].
    private func places(_ expected: JSON, in program: Program) throws -> [(exercise: Exercise, set: PlannedSet)] {
        try expected["at"].array.map { at in
            let day = try XCTUnwrap(program.day(DayKey(week: at[0].int ?? -1, day: at[1].int ?? -1)))
            let exercise = day.exercises[try XCTUnwrap(at[2].int)]
            return (exercise, try XCTUnwrap(exercise.plannedSet(at: at[3].int)))
        }
    }
}
