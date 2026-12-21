import XCTest
@testable import LiftCore

/// A day's record is stored in lean §7.3's JSON shape, which is also the web app's.
final class LiftDayTests: XCTestCase {
    private let day = LiftDay(
        date: "2026-12-21", note: "kept it light",
        exercises: [
            "p3": ExerciseLog(note: "belt on", dayName: "Box Squat", sets: [
                SetLog(id: "p3.s0", planIndex: 0, weight: "150", reps: "8", done: true, note: "easy"), SetLog(id: "9C1F", planIndex: 0),
            ]),
            "p9": ExerciseLog(runCount: 12),
            "p0": ExerciseLog(done: true),
        ],
        added: [AddedExercise(id: "A1", reason: "knee", name: "Leg Press", reps: ["10", "10"])],
        timerLog: [
            TimerEntry(kind: .set, start: 1000, end: 46_000, exercise: "p3", setID: "p3.s0", label: "Box Squat · set 1"),
            TimerEntry(kind: .rest, start: 46_000, end: 166_000, exercise: "p3", setID: "p3.s0", label: "Box Squat · set 1", note: "long"),
        ]
    )

    func testADayIsStoredUnderTheWebAppsKeys() throws {
        let stored = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(day))
        XCTAssertEqual(stored["v"], .number(1))
        XCTAssertEqual(stored["date"], .string("2026-12-21"))
        XCTAssertEqual(stored["note"], .string("kept it light"))
        XCTAssertEqual(stored["ex"]["p3"]["nm"], .string("Box Squat"))
        XCTAssertEqual(stored["ex"]["p3"]["sets"][0], .object([
            "id": .string("p3.s0"), "pi": .number(0), "w": .string("150"), "r": .string("8"), "done": .bool(true), "note": .string("easy"),
        ]))
        XCTAssertEqual(stored["ex"]["p9"]["c"], .number(12))
        XCTAssertEqual(stored["ex"]["p0"]["done"], .bool(true))
        XCTAssertEqual(stored["add"][0], .object([
            "id": .string("A1"), "for": .string("knee"),
            "e": .object(["k": .string("sr"), "n": .string("Leg Press"), "sets": .array([.object(["r": .string("10")]), .object(["r": .string("10")])])]),
        ]))
        XCTAssertEqual(stored["log"][1], .object([
            "t": .string("break"), "a": .number(46_000), "b": .number(166_000), "ex": .string("p3"), "sid": .string("p3.s0"),
            "lab": .string("Box Squat · set 1"), "note": .string("long"),
        ]))
        XCTAssertEqual(stored.object.keys.sorted(), ["add", "date", "ex", "log", "note", "v"])
    }

    func testAStoredDayReadsBackTheSame() throws {
        XCTAssertEqual(try JSONDecoder().decode(LiftDay.self, from: JSONEncoder().encode(day)), day)
    }

    func testAStoredDayWithFieldsMissingReadsAsEmpty() throws {
        XCTAssertEqual(try JSON.object([:]).decoded(as: LiftDay.self), LiftDay())
        let sparse = try JSONDecoder().decode(LiftDay.self, from: Data(#"{"ex":{"p1":{"sets":[{"id":"a"}]},"p2":{"nm":""}},"log":[{"t":"set","a":1,"b":2}]}"#.utf8))
        XCTAssertEqual(sparse.exercises["p1"], ExerciseLog(sets: [SetLog(id: "a")]))
        XCTAssertNil(sparse.exercises["p2"]?.dayName, "an empty day name is no name")
        XCTAssertEqual(sparse.timerLog, [TimerEntry(kind: .set, start: 1, end: 2, exercise: "", setID: "", label: "")])
    }

    func testAnAddedExerciseIsLoggedAsSetsAndRepsWithItsRepsAsThePlan() {
        let exercise = AddedExercise(id: "A1", name: "Leg Press", reps: ["10", ""]).exercise
        XCTAssertEqual(exercise.kind, .setsAndReps)
        XCTAssertEqual(exercise.name, "Leg Press")
        XCTAssertEqual(exercise.sets, [PlannedSet(reps: "10"), PlannedSet(reps: "")])
        XCTAssertEqual(AddedExercise(id: "A1", name: "Leg Press", reps: []).key, "aA1")
    }

    func testATimerEntryKnowsHowLongItLasted() {
        XCTAssertEqual(day.timerLog.map(\.duration), [45_000, 120_000])
    }

    func testDayKeysAreReadStrictly() {
        XCTAssertEqual(DayKey("w0d0"), DayKey(week: 0, day: 0))
        XCTAssertEqual(DayKey("w15d2"), DayKey(week: 15, day: 2))
        XCTAssertEqual(DayKey(week: 3, day: 1).text, "w3d1")
        for text in ["", "w", "wd", "w1", "d1", "w1d", "wd1", "w01d1", "w1d01", "W1D1", "w1d1 ", " w1d1", "w-1d1", "w1d-1", "w1.0d1", "w١d١", "w1d1d1", "settings", "w99999999999999999999d0"] {
            XCTAssertNil(DayKey(text), "\"\(text)\"")
        }
    }

    func testDayKeysSortInTheOrderTrained() {
        let keys = [DayKey(week: 10, day: 0), DayKey(week: 2, day: 2), DayKey(week: 2, day: 0), DayKey(week: 0, day: 1)]
        XCTAssertEqual(keys.sorted().map(\.text), ["w0d1", "w2d0", "w2d2", "w10d0"])
    }
}
