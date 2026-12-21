import Foundation
import XCTest
@testable import LiftCore

/// How far along a day and a week are.
final class ProgressTests: XCTestCase {
    private let today = "2026-12-21"
    private let now = Date(timeIntervalSince1970: 1_797_872_400)

    private func session() throws -> LiftSession {
        LiftSession(book: LiftBook(program: try Fixtures.program(.full)))
    }

    /// Does everything a day asks for, except the exercises under `skipping`.
    private func finish(_ day: DayKey, in session: inout LiftSession, skipping: Set<String> = []) throws {
        let ids = IDs()
        for item in session.book.exercises(on: day) where !skipping.contains(item.key) {
            switch item.exercise.kind {
            case .text:
                if session.book.days[day]?.exercises[item.key]?.done != true { try session.toggleDone(item.key, on: day, today: today) }
            case .run:
                try session.countRun(item.key, by: item.exercise.count ?? 0, on: day, today: today)
            case .total:
                let row = try XCTUnwrap(session.book.sets(of: item, on: day).first)
                let ref = SetRef(day: day, exercise: item.key, set: row.id)
                try session.edit(.reps, of: ref, to: "\(item.exercise.target ?? 0)", newID: ids.next)
                let stored = try XCTUnwrap(session.book.sets(of: item, on: day).first)
                try session.tick(SetRef(day: day, exercise: item.key, set: stored.id), now: now, today: today, newID: ids.next)
            case .setsAndReps, .percent:
                for row in session.book.sets(of: item, on: day) where !row.done {
                    try session.tick(SetRef(day: day, exercise: item.key, set: row.id), now: now, today: today, newID: ids.next)
                }
            }
        }
    }

    func testTheTypeAndFoundationsProgressCanBothBeNamedInOneFile() throws {
        // Every screen imports Foundation, which has a Progress of its own. Were LiftCore's type
        // called Progress too, neither line below could name its type without a module in front.
        let ofDay: LiftProgress = try session().book.progress(on: DayKey(week: 0, day: 0))
        let ofFoundation: Progress = Progress(totalUnitCount: 3)
        XCTAssertEqual(ofDay, .untouched)
        XCTAssertEqual(ofFoundation.totalUnitCount, 3)
    }

    func testADayWithNothingStoredIsUntouched() throws {
        let book = try session().book
        XCTAssertEqual(book.progress(on: DayKey(week: 0, day: 0)), .untouched)
        XCTAssertFalse(book.isLogged(DayKey(week: 0, day: 0)))
    }

    func testTypingWithoutTickingLeavesADayUntouched() throws {
        var session = try session()
        let day = DayKey(week: 0, day: 0)
        try session.edit(.weight, of: SetRef(day: day, exercise: "p3", set: "p3.s0"), to: "150", newID: IDs().next)
        try session.setNote("felt fine", on: day)
        try session.setDate(today, on: day)
        XCTAssertEqual(session.book.progress(on: day), .untouched)
    }

    func testOneTickedSetMakesADayPartlyDone() throws {
        var session = try session()
        let day = DayKey(week: 0, day: 0)
        try session.tick(SetRef(day: day, exercise: "p3", set: "p3.s0"), now: now, today: today, newID: IDs().next)
        XCTAssertEqual(session.book.progress(on: day), .partly)
        XCTAssertTrue(session.book.isLogged(day))
    }

    func testADayIsDoneWhenEveryExerciseIsFinished() throws {
        for day in [DayKey(week: 0, day: 0), DayKey(week: 0, day: 2), DayKey(week: 15, day: 1)] {
            var session = try session()
            try finish(day, in: &session)
            XCTAssertEqual(session.book.progress(on: day), .done, day.text)
        }
    }

    func testEachKindOfExerciseLeftUndoneKeepsADayPartlyDone() throws {
        let program = try Fixtures.program(.full)
        var kindsSeen: Set<ExerciseKind> = []
        for day in program.dayKeys.prefix(6) {
            for item in LiftBook(program: program).exercises(on: day) where !kindsSeen.contains(item.exercise.kind) {
                kindsSeen.insert(item.exercise.kind)
                var session = try session()
                try finish(day, in: &session, skipping: [item.key])
                XCTAssertEqual(session.book.progress(on: day), .partly, "\(day.text) without \(item.exercise.name)")
            }
        }
        XCTAssertEqual(kindsSeen, Set(ExerciseKind.allCases))
    }

    func testARunOneShortOfItsCountIsNotFinished() throws {
        var session = try session()
        let day = DayKey(week: 0, day: 2)
        try finish(day, in: &session)
        let run = try XCTUnwrap(session.book.exercises(on: day).first { $0.exercise.kind == .run })
        try session.countRun(run.key, by: -1, on: day, today: today)
        XCTAssertEqual(session.book.progress(on: day), .partly)
        try session.countRun(run.key, by: 2, on: day, today: today)
        XCTAssertEqual(session.book.progress(on: day), .done, "more than the count is still finished")
    }

    func testARepTotalIsFinishedByTickedRepsOnly() throws {
        var session = try session()
        let day = DayKey(week: 0, day: 0)
        try finish(day, in: &session)
        let total = try XCTUnwrap(session.book.exercises(on: day).first { $0.exercise.kind == .total })
        let row = try XCTUnwrap(session.book.sets(of: total, on: day).first)
        try session.untick(SetRef(day: day, exercise: total.key, set: row.id), newID: IDs().next)
        XCTAssertEqual(session.book.progress(on: day), .partly, "reps typed but not ticked do not count")
    }

    func testAnAddedExerciseCountsTowardTheDay() throws {
        var session = try session()
        let day = DayKey(week: 0, day: 0)
        try finish(day, in: &session)
        let ids = IDs()
        try session.addExercise(named: "Face Pulls", sets: 2, reps: "12", on: day, newID: ids.next)
        XCTAssertEqual(session.book.progress(on: day), .partly)
        try finish(day, in: &session)
        XCTAssertEqual(session.book.progress(on: day), .done)
    }

    func testAnExerciseWhoseRowsWereAllRemovedAsksForNothing() throws {
        var session = try session()
        let day = DayKey(week: 0, day: 0)
        let ids = IDs()
        let item = try XCTUnwrap(session.book.exercise("p1", on: day))
        for row in session.book.sets(of: item, on: day) {
            try session.removeSet(SetRef(day: day, exercise: "p1", set: row.id), newID: ids.next)
        }
        try finish(day, in: &session)
        XCTAssertEqual(session.book.sets(of: item, on: day), [])
        XCTAssertEqual(session.book.progress(on: day), .done)
    }

    func testAWeekIsDoneOnlyWhenAllThreeDaysAre() throws {
        var session = try session()
        XCTAssertEqual(session.book.progress(ofWeek: 0), .untouched)
        try finish(DayKey(week: 0, day: 0), in: &session)
        XCTAssertEqual(session.book.progress(ofWeek: 0), .partly)
        try finish(DayKey(week: 0, day: 1), in: &session)
        try finish(DayKey(week: 0, day: 2), in: &session)
        XCTAssertEqual(session.book.progress(ofWeek: 0), .done)
        XCTAssertEqual(session.book.progress(ofWeek: 1), .untouched)
    }

    func testAWeekOrDayOutsideTheProgramIsUntouched() throws {
        var book = try session().book
        XCTAssertEqual(book.progress(ofWeek: 16), .untouched)
        XCTAssertEqual(book.progress(ofWeek: -1), .untouched)
        book.days[DayKey(week: 40, day: 0)] = LiftDay(exercises: ["p0": ExerciseLog(done: true)])
        XCTAssertEqual(book.exercises(on: DayKey(week: 40, day: 0)), [])
        XCTAssertEqual(book.progress(on: DayKey(week: 40, day: 0)), .untouched, "a stray record does not make a day the program lacks")
        XCTAssertEqual(book.progress(ofWeek: 40), .untouched)
    }
}
