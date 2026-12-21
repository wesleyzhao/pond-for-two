import XCTest
@testable import LiftCore

final class ProgramTests: XCTestCase {
    func testBothBundledVariantsHoldSixteenWeeksOfThreeDaysAnd465Exercises() throws {
        for variant in Variant.allCases {
            let program = try Program.bundled(variant)
            XCTAssertEqual(program.variant, variant)
            XCTAssertEqual(program.weeks.count, 16)
            XCTAssertTrue(program.weeks.allSatisfy { $0.days.count == 3 })
            XCTAssertEqual(program.dayKeys.count, 48)
            XCTAssertEqual(program.weeks.flatMap(\.days).flatMap(\.exercises).count, 465)
        }
    }

    func testBundledCountsMatchTheSourceProgram() throws {
        for variant in Variant.allCases {
            let expected = try Fixtures.rules.get()["variants"][variant.rawValue]
            let days = try Fixtures.program(variant).weeks.flatMap(\.days)
            let exercises = days.flatMap(\.exercises)
            XCTAssertEqual(exercises.count, expected["exercises"].int)
            XCTAssertEqual(exercises.reduce(0) { $0 + $1.sets.count }, expected["plannedSets"].int)
            XCTAssertEqual(days.reduce(0) { $0 + $1.swaps.count }, expected["injurySwaps"].int)
            for kind in ExerciseKind.allCases {
                XCTAssertEqual(exercises.filter { $0.kind == kind }.count, expected["kinds"][kind.rawValue].int, "\(variant) \(kind)")
            }
            XCTAssertEqual(expected["kinds"].object.count, ExerciseKind.allCases.count, "the source has a kind the app does not know")
        }
    }

    func testBundledTitlesAreNeutral() throws {
        XCTAssertEqual(try Fixtures.program(.full).title, "Full")
        XCTAssertEqual(try Fixtures.program(.scaled).title, "Scaled")
    }

    func testADaysTitleIsItsFirstThreePercentLiftsInOrder() throws {
        // No bundled day has more than three percent lifts, so the bundle cannot tell "the first
        // three" from "all of them". These days are made by hand.
        func exercise(_ kind: String, _ name: String) -> JSON {
            var exercise = JSON.object(["kind": .string(kind), "name": .string(name), "raw": .string(name)])
            if kind == "pct" {
                exercise["max"] = .string("squat")
                exercise["sets"] = .array([.object(["reps": .string("5"), "percent": .number(70)])])
            }
            return exercise
        }
        func title(_ exercises: [JSON]) throws -> String {
            try JSON.object(["notes": .array([]), "exercises": .array(exercises), "swaps": .array([])]).decoded(as: Program.Day.self).title
        }
        let four = [
            exercise("text", "Warm-Up"), exercise("pct", "Cleans"), exercise("sr", "Squat Jumps"),
            exercise("pct", "Squat"), exercise("pct", "Front Squat"), exercise("pct", "Deadlift"),
        ]
        XCTAssertEqual(try title(four), "Cleans, Squat, Front Squat")
        XCTAssertEqual(try title([exercise("pct", "Squat")]), "Squat")
        XCTAssertEqual(try title([exercise("sr", "Dips"), exercise("text", "Warm-Up")]), "")
    }

    func testADayIsFoundByKeyAndADayOutsideTheProgramIsNot() throws {
        let program = try Fixtures.program(.full)
        XCTAssertNotNil(program.day(DayKey(week: 0, day: 0)))
        XCTAssertNotNil(program.day(DayKey(week: 15, day: 2)))
        XCTAssertNil(program.day(DayKey(week: 16, day: 0)))
        XCTAssertNil(program.day(DayKey(week: 0, day: 3)))
        XCTAssertNil(program.day(DayKey(week: -1, day: 0)))
        XCTAssertEqual(program.dayKeys.first, DayKey(week: 0, day: 0))
        XCTAssertEqual(program.dayKeys.last, DayKey(week: 15, day: 2))
        XCTAssertEqual(program.dayKeys, program.dayKeys.sorted())
    }

    func testAMaxFallsBackOnlyFromCleanPullToClean() throws {
        for max in try Fixtures.rules.get()["maxes"].array {
            let lift = try XCTUnwrap(MaxLift(rawValue: max["key"].string ?? ""))
            XCTAssertEqual(lift.fallback?.rawValue, max["fallbackMax"].string)
        }
        XCTAssertEqual(try Fixtures.rules.get()["maxes"].array.count, MaxLift.allCases.count)
    }
}
