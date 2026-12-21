import XCTest
@testable import LiftCore

/// A program file is checked before it is used: logs address exercises by position, so a
/// file that is not the whole program must be refused, never half-read.
final class ProgramValidationTests: XCTestCase {
    func testTheBundledFilesPassTheirOwnChecks() throws {
        for variant in Variant.allCases {
            XCTAssertNoThrow(try Program(json: Program.bundledJSON(variant), expecting: variant))
        }
    }

    func testAFileOfTheOtherVariantIsRefused() throws {
        XCTAssertThrowsError(try Program(json: Program.bundledJSON(.scaled), expecting: .full)) { error in
            XCTAssertEqual(error as? ProgramError, .invalid("the file holds the scaled variant, expected full"))
        }
    }

    func testTextThatIsNotAProgramIsUnreadable() {
        for text in ["", "null", "[]", "{}", "not json", #"{"schemaVersion":1,"variant":"huge","title":"x","weeks":[]}"#, #"{"schemaVersion":"1","variant":"full","title":"Full","weeks":[]}"#] {
            XCTAssertThrowsError(try Program(json: Data(text.utf8), expecting: .full), text) { error in
                guard case .unreadable = error as? ProgramError else { return XCTFail("\(text): \(error)") }
            }
        }
    }

    func testAnUnknownSchemaVersionIsRefused() throws {
        try assertInvalid("schema version 2, this build reads 1") { $0["schemaVersion"] = .number(2) }
    }

    func testAnEmptyTitleIsRefused() throws {
        try assertInvalid("the variant has no title") { $0["title"] = .string("") }
    }

    func testAMissingWeekIsRefused() throws {
        try assertInvalid("15 weeks, expected 16") { $0["weeks"] = .array(Array($0["weeks"].array.dropLast())) }
    }

    func testAnExtraWeekIsRefused() throws {
        try assertInvalid("17 weeks, expected 16") { $0["weeks"] = .array($0["weeks"].array + [$0["weeks"][0]]) }
    }

    func testAWeekWithADayMissingIsRefused() throws {
        try assertInvalid("week 2 has 2 days, expected 3") { program in
            program.changeWeek(1) { $0["days"] = .array(Array($0["days"].array.dropLast())) }
        }
    }

    func testADayWithNoExercisesIsRefused() throws {
        try assertInvalid("week 1 day 2 has no exercises") { program in
            program.changeDay(week: 0, day: 1) { $0["exercises"] = .array([]) }
        }
    }

    func testADroppedExerciseIsRefusedByTheTotalCount() throws {
        try assertInvalid("464 exercises, expected 465") { program in
            program.changeDay(week: 3, day: 0) { $0["exercises"] = .array(Array($0["exercises"].array.dropLast())) }
        }
    }

    func testAnExtraExerciseIsRefusedByTheTotalCount() throws {
        try assertInvalid("466 exercises, expected 465") { program in
            program.changeDay(week: 3, day: 0) { $0["exercises"] = .array($0["exercises"].array + [$0["exercises"][0]]) }
        }
    }

    func testAnExerciseOfAnUnknownKindIsUnreadable() throws {
        var program = try bundled()
        program.changeExercise(week: 0, day: 0, index: 0) { $0["kind"] = .string("superset") }
        XCTAssertThrowsError(try Program(json: JSONEncoder().encode(program), expecting: .full)) { error in
            guard case .unreadable = error as? ProgramError else { return XCTFail("\(error)") }
        }
    }

    func testAnExerciseMissingWhatItsKindNeedsIsRefused() throws {
        let full = try Fixtures.program(.full)
        func first(_ kind: ExerciseKind) throws -> (week: Int, day: Int, index: Int, name: String) {
            for key in full.dayKeys {
                if let index = full.day(key)?.exercises.firstIndex(where: { $0.kind == kind }), let name = full.day(key)?.exercises[index].name {
                    return (key.week, key.day, index, name)
                }
            }
            throw XCTSkip("no \(kind) exercise")
        }
        let breaks: [(ExerciseKind, String, (inout JSON) -> Void)] = [
            (.text, "no name", { $0["name"] = .string("") }),
            (.text, "a text exercise with sets", { $0["sets"] = .array([.object(["reps": .string("5")])]) }),
            (.run, "a run with no count", { $0["count"] = .null }),
            (.run, "a run with no count", { $0["count"] = .number(0) }),
            (.total, "a rep total with no target", { $0["target"] = .null }),
            // A target of 0 would be a total that is done before any rep.
            (.total, "a rep total with no target", { $0["target"] = .number(0) }),
            (.total, "a rep total with no target", { $0["target"] = .number(-1) }),
            (.setsAndReps, "no planned sets", { $0["sets"] = .array([]) }),
            (.setsAndReps, "a fixed weight that is not a number", { $0["sets"] = .array([.object(["reps": .string("5"), "fixedWeight": .string("heavy")])]) }),
            (.percent, "a percent exercise with no max", { $0["max"] = .null }),
            (.percent, "a set with no percent", { $0["sets"] = .array([.object(["reps": .string("5")])]) }),
            (.percent, "a set with no percent", { $0["sets"] = .array([.object(["reps": .string("5"), "percent": .number(0)])]) }),
            (.percent, "a percent range that does not rise", { $0["sets"] = .array([.object(["reps": .string("5"), "percent": .number(70), "percentHigh": .number(60)])]) }),
            (.percent, "max factor 0.0", { $0["maxFactor"] = .number(0) }),
            (.percent, "bodyweight percent -10.0", { $0["bodyweightPercent"] = .number(-10) }),
        ]
        for (kind, problem, change) in breaks {
            let place = try first(kind)
            let name = problem == "no name" ? "" : place.name
            try assertInvalid("week \(place.week + 1) day \(place.day + 1) exercise \(place.index + 1) (\(name)): \(problem)") { program in
                program.changeExercise(week: place.week, day: place.day, index: place.index, change)
            }
        }
    }

    func testAnInjurySwapWithNoSetsIsRefused() throws {
        let full = try Fixtures.program(.full)
        let key = try XCTUnwrap(full.dayKeys.first { !(full.day($0)?.swaps.isEmpty ?? true) })
        try assertInvalid("week \(key.week + 1) day \(key.day + 1) injury swap 1 has no name or no sets") { program in
            program.changeDay(week: key.week, day: key.day) { day in
                var swaps = day["swaps"].array
                swaps[0]["sets"] = .number(0)
                day["swaps"] = .array(swaps)
            }
        }
    }

    private func bundled() throws -> JSON {
        try JSONDecoder().decode(JSON.self, from: Program.bundledJSON(.full))
    }

    /// Changes the bundled full program and expects it to be refused for exactly `reason`.
    private func assertInvalid(_ reason: String, line: UInt = #line, _ change: (inout JSON) -> Void) throws {
        var program = try bundled()
        change(&program)
        XCTAssertThrowsError(try Program(json: JSONEncoder().encode(program), expecting: .full), reason, line: line) { error in
            XCTAssertEqual(error as? ProgramError, .invalid(reason), line: line)
        }
    }
}

private extension JSON {
    mutating func changeItem(_ key: String, at index: Int, _ change: (inout JSON) -> Void) {
        var items = self[key].array
        guard items.indices.contains(index) else { return }
        change(&items[index])
        self[key] = .array(items)
    }

    mutating func changeWeek(_ week: Int, _ change: (inout JSON) -> Void) {
        changeItem("weeks", at: week, change)
    }

    mutating func changeDay(week: Int, day: Int, _ change: (inout JSON) -> Void) {
        changeWeek(week) { $0.changeItem("days", at: day, change) }
    }

    mutating func changeExercise(week: Int, day: Int, index: Int, _ change: (inout JSON) -> Void) {
        changeDay(week: week, day: day) { $0.changeItem("exercises", at: index, change) }
    }
}
