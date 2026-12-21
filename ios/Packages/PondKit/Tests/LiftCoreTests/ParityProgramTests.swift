import XCTest
@testable import LiftCore

/// The bundled program reads the way the web page reads its own: every exercise of both variants.
final class ParityProgramTests: XCTestCase {
    func testEveryDayHasThePageTitle() throws {
        try forEachDay { day, expected, _, place in
            XCTAssertEqual(day.title, expected["title"].string, place)
        }
    }

    func testEveryExerciseShowsThePagePlanText() throws {
        try forEachDay { day, expected, _, place in
            XCTAssertEqual(day.exercises.map(\.planText), expected["exercises"].array.map { $0[0].string ?? "?" }, place)
        }
    }

    func testEveryExerciseHasThePageSupersetPartners() throws {
        try forEachDay { day, expected, _, place in
            let items = day.exercises.enumerated().map { DayExercise(key: DayExercise.programKey($0.offset), exercise: $0.element, added: nil) }
            for (index, exercise) in expected["exercises"].array.enumerated() {
                let partners = DayExercise.supersetPartners(of: index, in: items).map { items[$0].exercise.name }
                XCTAssertEqual(partners, exercise[1].strings, "\(place) exercise \(index)")
            }
        }
    }

    func testEveryExerciseStartsWithThePageRows() throws {
        var checked = 0
        try forEachDay { day, expected, _, place in
            for (index, exercise) in expected["exercises"].array.enumerated() {
                let key = DayExercise.programKey(index)
                let rows = SetLog.initial(for: day.exercises[index], key: key)
                if exercise[2].isNull {
                    XCTAssertEqual(rows, [SetLog(id: SetLog.unsavedID)], "\(place) \(key): one open row for a rep total")
                } else {
                    XCTAssertEqual(rows.map(\.planIndex), (0..<(exercise[2].int ?? -1)).map { $0 }, "\(place) \(key)")
                    XCTAssertTrue(rows.allSatisfy { !$0.hasData })
                }
                checked += 1
            }
        }
        XCTAssertEqual(checked, 2 * Program.exerciseCount)
    }

    func testSupersetPartnersOfAPositionOutsideTheDayAreNone() throws {
        let day = try XCTUnwrap(Fixtures.program(.full).day(DayKey(week: 0, day: 0)))
        let items = day.exercises.enumerated().map { DayExercise(key: DayExercise.programKey($0.offset), exercise: $0.element, added: nil) }
        XCTAssertEqual(DayExercise.supersetPartners(of: -1, in: items), [])
        XCTAssertEqual(DayExercise.supersetPartners(of: items.count, in: items), [])
        XCTAssertEqual(DayExercise.supersetPartners(of: 0, in: []), [])
    }

    private func forEachDay(_ check: (Program.Day, JSON, Variant, String) throws -> Void) throws {
        for person in ["w", "e"] {
            let program = try Fixtures.program(ofWebPerson: person)
            let days = try Fixtures.parity.get()["program"][person].array
            XCTAssertEqual(days.count, program.dayKeys.count)
            for (key, expected) in zip(program.dayKeys, days) {
                let day = try XCTUnwrap(program.day(key))
                XCTAssertEqual(day.exercises.count, expected["exercises"].array.count, "\(person) \(key.text)")
                try check(day, expected, program.variant, "\(person) \(key.text)")
            }
        }
    }
}
