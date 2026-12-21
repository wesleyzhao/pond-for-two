import XCTest
@testable import LiftCore

/// A stored record can hold any number: it may come from disk, from the partner's phone or from
/// an import. Whatever the number, working with the record must not stop the app.
final class StoredNumbersTests: XCTestCase {
    private let day = DayKey(week: 0, day: 0)
    private let today = "2026-12-21"
    private let now = Date(timeIntervalSince1970: 1_797_872_400)
    private let extremes = [Int.min, Int.min + 1, -1, 0, 1, Int.max - 1, Int.max]

    private func timed(from start: Int, set: Int = 0) -> TimedSet {
        TimedSet(start: start, set: SetRef(day: day, exercise: "p3", set: SetLog.plannedID(exercise: "p3", planIndex: set)), label: "Squat · set \(set + 1)")
    }

    // MARK: Arithmetic

    func testClampedArithmeticGivesTheNearestNumberThatFits() {
        XCTAssertEqual(Int.max.addingClamped(1), .max)
        XCTAssertEqual(Int.min.addingClamped(-1), .min)
        XCTAssertEqual(Int.max.addingClamped(.min), -1)
        XCTAssertEqual(Int.min.subtractingClamped(1), .min)
        XCTAssertEqual(Int.max.subtractingClamped(-1), .max)
        XCTAssertEqual(Int.max.subtractingClamped(.min), .max)
        XCTAssertEqual(Int.min.subtractingClamped(.max), .min)
        XCTAssertEqual(0.subtractingClamped(.min), .max)
        XCTAssertEqual(Int.max.multipliedClamped(by: 2), .max)
        XCTAssertEqual(Int.max.multipliedClamped(by: -2), .min)
        XCTAssertEqual(Int.min.multipliedClamped(by: -1), .max)
        XCTAssertEqual(Int.min.multipliedClamped(by: 2), .min)
    }

    func testClampedArithmeticIsPlainArithmeticWhenTheResultFits() {
        let small = [-1000, -7, -1, 0, 1, 7, 1000]
        for left in small {
            for right in small {
                XCTAssertEqual(left.addingClamped(right), left + right)
                XCTAssertEqual(left.subtractingClamped(right), left - right)
                XCTAssertEqual(left.multipliedClamped(by: right), left * right)
            }
        }
    }

    func testAnInstantTooFarFromNineteenSeventyIsTheLargestOrSmallestNumber() {
        XCTAssertEqual(LiftClock.milliseconds(Date(timeIntervalSince1970: 1e300)), .max)
        XCTAssertEqual(LiftClock.milliseconds(Date(timeIntervalSince1970: .infinity)), .max)
        XCTAssertEqual(LiftClock.milliseconds(Date(timeIntervalSince1970: -1e300)), .min)
        XCTAssertEqual(LiftClock.milliseconds(Date(timeIntervalSince1970: .nan)), .min)
        XCTAssertEqual(LiftClock.milliseconds(Date(timeIntervalSince1970: -0.0015)), -2, "an ordinary instant before 1970 still rounds")
    }

    // MARK: Timer entries

    func testATimerEntryWithAnyTimesHasALength() {
        for start in extremes {
            for end in extremes {
                let entry = TimerEntry(kind: .set, start: start, end: end, exercise: "p1", setID: "p1.s0", label: "")
                XCTAssertEqual(entry.duration >= 0, end >= start, "\(start) to \(end)")
                XCTAssertFalse(LiftCSV.duration(entry.duration).isEmpty)
            }
        }
        XCTAssertEqual(TimerEntry(kind: .set, start: 1000, end: 46_000, exercise: "", setID: "", label: "").duration, 45_000)
        XCTAssertEqual(TimerEntry(kind: .set, start: .min, end: .max, exercise: "", setID: "", label: "").duration, .max)
        XCTAssertEqual(TimerEntry(kind: .set, start: .max, end: .min, exercise: "", setID: "", label: "").duration, .min)
    }

    func testTheCSVOfADayWhoseTimerEntriesHoldTheLargestNumbersIsStillWritten() throws {
        let stored = #"{"ex":{"p1":{"sets":[{"id":"s1","pi":0,"w":"100","r":"5","done":true}]}},"log":[{"t":"set","a":9223372036854775807,"b":-9223372036854775808,"ex":"p1","sid":"s1"},{"t":"break","a":-9223372036854775808,"b":9223372036854775807,"ex":"p1","sid":"s1"}]}"#
        var book = LiftBook(program: try Fixtures.program(.full))
        book.days[day] = try JSONDecoder().decode(LiftDay.self, from: Data(stored.utf8))
        let row = try XCTUnwrap(book.csv().split(separator: "\n").last).split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(Array(row[4...12]), ["Squat Jumps", "1", "5 reps", "", "100", "5", "yes", "0:00", "2562047788015:12:56"])
    }

    // MARK: Run counts

    func testCountingARunFromAnyStoredCountStaysBetweenZeroAndTheMost() throws {
        let day = DayKey(week: 0, day: 2), run = "p9"
        for stored in extremes + [LiftLimits.mostRunCount] {
            for step in [Int.min, -1, 1, Int.max] {
                var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full), days: [day: LiftDay(exercises: [run: ExerciseLog(runCount: stored)])]))
                try session.countRun(run, by: step, on: day, today: today)
                let count = try XCTUnwrap(session.book.days[day]?.exercises[run]?.runCount)
                XCTAssertTrue((0...LiftLimits.mostRunCount).contains(count), "\(stored) by \(step) gave \(count)")
            }
        }
    }

    func testARunCountsUpToTheMostAndNoFurther() throws {
        let day = DayKey(week: 0, day: 2), run = "p9"
        let stored = try JSONDecoder().decode(LiftDay.self, from: Data(#"{"ex":{"p9":{"c":9223372036854775807}}}"#.utf8))
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full), days: [day: stored]))
        try session.countRun(run, by: 1, on: day, today: today)
        XCTAssertEqual(session.book.days[day]?.exercises[run]?.runCount, LiftLimits.mostRunCount)
        try session.countRun(run, by: -1, on: day, today: today)
        XCTAssertEqual(session.book.days[day]?.exercises[run]?.runCount, LiftLimits.mostRunCount - 1)
        try session.countRun(run, by: 5, on: day, today: today)
        XCTAssertEqual(session.book.days[day]?.exercises[run]?.runCount, LiftLimits.mostRunCount)
        XCTAssertGreaterThan(LiftLimits.mostRunCount, try Fixtures.program(.full).weeks.flatMap(\.days).flatMap(\.exercises).compactMap(\.count).max() ?? 0,
                             "the most a run counts to must be above anything the program asks for")
    }

    // MARK: The timer

    func testTheRestGoalOfAnyStoredStartAndAnyGoalIsAnInstantOrNone() {
        for start in extremes {
            for seconds in extremes {
                XCTAssertEqual(LiftTimer.rest(timed(from: start)).restGoal(restSeconds: seconds) == nil, seconds <= 0, "\(start) and \(seconds)")
            }
        }
        XCTAssertEqual(LiftTimer.rest(timed(from: 1000)).restGoal(restSeconds: .max), LiftClock.date(.max))
        XCTAssertEqual(LiftTimer.rest(timed(from: .max)).restGoal(restSeconds: 120), LiftClock.date(.max))
    }

    func testATimerWithAnyStoredStartIsStaleOrNot() {
        let instants = [Date.distantPast, Date(timeIntervalSince1970: -1e300), Date(timeIntervalSince1970: 0), now, .distantFuture, Date(timeIntervalSince1970: 1e300)]
        for start in extremes {
            for instant in instants {
                _ = LiftTimer.set(timed(from: start)).isStale(now: instant)
                _ = LiftTimer.rest(timed(from: start)).isStale(now: instant)
            }
        }
        XCTAssertTrue(LiftTimer.set(timed(from: .min)).isStale(now: now))
        XCTAssertFalse(LiftTimer.set(timed(from: .max)).isStale(now: now), "a start in the future is a clock set back, not a forgotten timer")
    }

    func testATimerRestoredWithTheSmallestStartEndsWithoutALogEntry() throws {
        let ids = IDs()
        for timer in [LiftTimer.set(timed(from: .min)), .rest(timed(from: .min))] {
            var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full)), timer: timer)
            try session.tick(timed(from: 0, set: 1).set, now: now, today: today, newID: ids.next)
            XCTAssertEqual(session.book.days[day]?.timerLog, [], "longer than the cap, so taken for a forgotten timer")
            var ended = LiftSession(book: LiftBook(program: try Fixtures.program(.full)), timer: timer)
            XCTAssertEqual(ended.endRest(now: now), LiftEffect())
            var dropped = LiftSession(book: LiftBook(program: try Fixtures.program(.full)), timer: timer)
            XCTAssertTrue(dropped.dropStaleTimer(now: now))
        }
    }

    func testATimerRestoredWithTheLargestStartIsLoggedAsNoTimeAtAll() throws {
        // The start lies after now, as when a clock was set back. The page logs such a set or rest too.
        let ids = IDs()
        for timer in [LiftTimer.set(timed(from: .max)), .rest(timed(from: .max))] {
            var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full)), timer: timer)
            try session.tick(timed(from: 0, set: 1).set, now: now, today: today, newID: ids.next)
            let entry = try XCTUnwrap(session.book.days[day]?.timerLog.first)
            XCTAssertLessThan(entry.duration, 0)
            XCTAssertEqual(LiftCSV.duration(entry.duration), "0:00")
        }
        var started = LiftSession(book: LiftBook(program: try Fixtures.program(.full)), timer: .rest(timed(from: .max)))
        try started.startSet(timed(from: 0, set: 1).set, now: now, today: today, newID: ids.next)
        XCTAssertEqual(started.book.days[day]?.timerLog.count, 1)
    }

    // MARK: Reps

    /// Reps no number can hold: JavaScript reads them as Infinity and -Infinity.
    private var repsPastAnyNumber: [String] {
        let digits = String(repeating: "9", count: 400), hex = "0x" + String(repeating: "F", count: 400)
        return [digits, "-" + digits, hex, "-" + hex]
    }

    func testRepsTooLargeToBeANumberCountAsNoReps() throws {
        let book = LiftBook(program: try Fixtures.program(.full))
        for first in repsPastAnyNumber {
            for second in repsPastAnyNumber {
                let rows = [SetLog(id: "a", reps: first, done: true), SetLog(id: "b", reps: "12", done: true), SetLog(id: "c", reps: second, done: true)]
                XCTAssertEqual(book.repsDone(in: rows), 12, "\(first.prefix(4))… and \(second.prefix(4))…")
            }
        }
    }

    func testACountOfRepsPastTheLargestNumberStopsAtAQuadrillion() throws {
        let book = LiftBook(program: try Fixtures.program(.full))
        let most = String(repeating: "9", count: 308)
        func done(_ reps: [String]) -> Int {
            book.repsDone(in: reps.enumerated().map { SetLog(id: "s\($0.offset)", reps: $0.element, done: true) })
        }
        XCTAssertEqual(done([most]), 1_000_000_000_000_000)
        XCTAssertEqual(done([most, most, most]), 1_000_000_000_000_000, "the sum passes the largest number")
        XCTAssertEqual(done(["-" + most, "-" + most, "-" + most]), -1_000_000_000_000_000)
        XCTAssertEqual(done([most, most, "-" + most, "-" + most]), 1_000_000_000_000_000, "past the largest number there is no way back")
        XCTAssertEqual(done([most, "-" + most, "7"]), 7)
        XCTAssertEqual(done(["999999999999999", "1", "1"]), 1_000_000_000_000_000)
    }

    func testTheWeekGridIsStillDrawnForADayWhoseRepTotalHoldsSuchReps() throws {
        // Everything here is done through the changes a person can make, then stored and read back,
        // so it is also what the partner's phone would be given.
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full)))
        let ids = IDs()
        for item in session.book.exercises(on: day) {
            switch item.exercise.kind {
            case .text:
                try session.toggleDone(item.key, on: day, today: today)
            case .run:
                try session.countRun(item.key, by: item.exercise.count ?? 0, on: day, today: today)
            case .setsAndReps, .percent:
                for row in session.book.sets(of: item, on: day) {
                    try session.tick(SetRef(day: day, exercise: item.key, set: row.id), now: now, today: today, newID: ids.next)
                }
            case .total:
                try session.edit(.reps, of: SetRef(day: day, exercise: item.key, set: SetLog.unsavedID), to: repsPastAnyNumber[0], newID: ids.next)
                try session.addSet(to: item.key, on: day, newID: ids.next)
                let rows = session.book.sets(of: item, on: day)
                try session.edit(.reps, of: SetRef(day: day, exercise: item.key, set: rows[1].id), to: repsPastAnyNumber[1], newID: ids.next)
                for row in rows {
                    try session.tick(SetRef(day: day, exercise: item.key, set: row.id), now: now, today: today, newID: ids.next)
                }
            }
        }
        let stored = try JSONDecoder().decode(LiftDay.self, from: JSONEncoder().encode(session.book.days[day]))
        let book = LiftBook(program: try Fixtures.program(.full), days: [day: stored])
        let total = try XCTUnwrap(book.exercises(on: day).first { $0.exercise.kind == .total })
        XCTAssertEqual(book.sets(of: total, on: day).map(\.reps), Array(repsPastAnyNumber[0...1]), "the reps are kept as typed")
        XCTAssertEqual(book.repsDone(in: book.sets(of: total, on: day)), 0)
        XCTAssertEqual(book.progress(on: day), .partly, "the rep total is the one thing not finished")
        XCTAssertEqual(book.progress(ofWeek: 0), .partly)
        XCTAssertFalse(book.csv().isEmpty)
    }

    func testAnImportedLogWithSuchRepsCanBeAsked() throws {
        let program = try Fixtures.program(.full)
        let total = try XCTUnwrap(program.day(day)?.exercises.firstIndex { $0.kind == .total })
        let backup = #"{"app":"sfs","v":1,"settings":{},"sessions":{"w0d0":{"u":5,"ex":{"p\#(total)":{"sets":[{"id":"a","pi":null,"r":"\#(repsPastAnyNumber[0])","done":true},{"id":"b","pi":null,"r":"\#(repsPastAnyNumber[1])","done":true}]}}}}}"#
        let log = try LiftImport.backup(Data(backup.utf8), against: program, now: Fixtures.importTime, newID: IDs().next)
        let book = LiftBook(program: program, days: log.days.mapValues(\.value))
        XCTAssertEqual(book.days[day]?.exercises["p\(total)"]?.sets.map(\.reps), Array(repsPastAnyNumber[0...1]), "weights and reps stay the text they are")
        XCTAssertEqual(book.progress(on: day), .partly)
        XCTAssertEqual(book.progress(ofWeek: 0), .partly)
    }

    // MARK: Settings

    func testAStoredRestGoalIsBroughtInsideWhatARestCanBe() throws {
        func rest(_ stored: String) throws -> Int {
            try JSONDecoder().decode(LiftSettings.self, from: Data(#"{"rest":\#(stored)}"#.utf8)).restSeconds
        }
        XCTAssertEqual(try rest("9223372036854775807"), LiftLimits.longestRest)
        XCTAssertEqual(try rest("3601"), 3600)
        XCTAssertEqual(try rest("3600"), 3600)
        XCTAssertEqual(try rest("90"), 90)
        XCTAssertEqual(try rest("0"), 0)
        XCTAssertEqual(try rest("-9223372036854775808"), 0)
        let stored = try JSONDecoder().decode(LiftSettings.self, from: Data(#"{"rest":9223372036854775807}"#.utf8))
        XCTAssertEqual(LiftTimer.rest(timed(from: 1000)).restGoal(restSeconds: stored.restSeconds), LiftClock.date(3_601_000))
    }

    func testEveryRestLengthOfferedIsOneARestCanBe() {
        XCTAssertEqual(LiftSettings.restOptions.map(LiftSettings.restSeconds(within:)), LiftSettings.restOptions)
    }

    // MARK: Days outside the program

    func testLastTimeBeforeADayFarOutsideTheProgramAnswersAtOnce() throws {
        var book = LiftBook(program: try Fixtures.program(.full))
        book.days[day] = LiftDay(exercises: ["p3": ExerciseLog(sets: [SetLog(id: "p3.s0", planIndex: 0, weight: "225", reps: "5", done: true)])])
        XCTAssertNil(book.lastTime(before: DayKey(week: .min, day: 0), named: "Squat"))
        XCTAssertNil(book.lastTime(before: DayKey(week: -1, day: .min), named: "Squat"))
        XCTAssertNil(book.lastTime(before: day, named: "Squat"))
        XCTAssertEqual(book.lastTime(before: DayKey(week: 1, day: 0), named: "Squat")?.day, day)
        XCTAssertEqual(book.lastTime(before: DayKey(week: Program.weekCount, day: 0), named: "Squat")?.day, day)
        XCTAssertEqual(book.lastTime(before: DayKey(week: .max, day: .max), named: "Squat")?.day, day)
    }
}
