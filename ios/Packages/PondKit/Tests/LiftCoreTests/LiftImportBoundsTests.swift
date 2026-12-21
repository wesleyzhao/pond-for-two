import XCTest
@testable import LiftCore

/// Times, counts and names the web app could not have written are refused (PLAN P10).
final class LiftImportBoundsTests: XCTestCase {
    /// The latest time the web API accepts: thirty days after the moment of the import.
    private let latest = LiftClock.milliseconds(Fixtures.importTime) + 30 * 24 * 60 * 60 * 1000

    private func importBackup(_ text: String) throws -> ImportedLog {
        try LiftImport.backup(Data(text.utf8), against: Fixtures.program(.full), now: Fixtures.importTime, newID: IDs().next)
    }

    /// A backup holding one day, given as the JSON text of the day.
    private func importDay(_ day: String, key: String = "w0d0") throws -> ImportedLog {
        try importBackup(#"{"app":"sfs","v":1,"sessions":{"\#(key)":\#(day)}}"#)
    }

    private func importRow(_ id: String, _ document: String, changedAt: Int) throws -> ImportedLog {
        let rows = JSON.object(["docs": .array([.object(["id": .string(id), "j": .string(document), "u": .number(Double(changedAt))])])])
        return try LiftImport.rows(JSONEncoder().encode(rows), against: Fixtures.program(.full), now: Fixtures.importTime, newID: IDs().next)
    }

    private func assertInvalid(_ message: String, line: UInt = #line, _ run: () throws -> ImportedLog) {
        XCTAssertThrowsError(try run(), line: line) { XCTAssertEqual($0 as? LiftImportError, .invalid(message), line: line) }
    }

    // MARK: Change times

    func testAChangeTimeThirtyDaysAheadIsKeptAndOneMillisecondMoreIsRefused() throws {
        // Newest edit wins, so a change time far ahead would beat every edit made afterwards.
        let day = DayKey(week: 0, day: 0)
        XCTAssertEqual(try importDay(#"{"u":\#(latest)}"#).days[day]?.changedAt, latest)
        XCTAssertEqual(try importRow("w0d0", "{}", changedAt: latest).days[day]?.changedAt, latest)
        assertInvalid("w0d0: a change time more than 30 days ahead") { try self.importDay(#"{"u":\#(self.latest + 1)}"#) }
        assertInvalid("w0d0: a change time more than 30 days ahead") { try self.importDay(#"{"u":9223372036854775807}"#) }
        assertInvalid("w0d0: a change time more than 30 days ahead") { try self.importRow("w0d0", "{}", changedAt: self.latest + 1) }
    }

    func testTheSettingsChangeTimeIsHeldToTheSameLimit() throws {
        func settings(_ changedAt: Int) -> String { #"{"app":"sfs","v":1,"settings":{"u":\#(changedAt)},"sessions":{}}"# }
        XCTAssertEqual(try importBackup(settings(latest)).settings?.changedAt, latest)
        XCTAssertEqual(try importRow("settings", "{}", changedAt: latest).settings?.changedAt, latest)
        assertInvalid("settings: a change time more than 30 days ahead") { try self.importBackup(settings(self.latest + 1)) }
        assertInvalid("settings: a change time more than 30 days ahead") { try self.importRow("settings", "{}", changedAt: self.latest + 1) }
    }

    func testTheLimitMovesWithTheMomentOfTheImport() throws {
        let day = #"{"app":"sfs","v":1,"sessions":{"w0d0":{"u":\#(latest + 1)}}}"#
        let later = Fixtures.importTime.addingTimeInterval(0.001)
        XCTAssertNoThrow(try LiftImport.backup(Data(day.utf8), against: Fixtures.program(.full), now: later, newID: IDs().next))
        XCTAssertNoThrow(try LiftImport.backup(Data(day.utf8), against: Fixtures.program(.full), now: .distantFuture, newID: IDs().next))
        XCTAssertNoThrow(try LiftImport.backup(Data(day.utf8), against: Fixtures.program(.full), now: Date(timeIntervalSince1970: 1e300), newID: IDs().next),
                         "an import moment too far away to count must not stop the app")
    }

    // MARK: Timer entries

    func testATimerEntryWithTimesTheWebAppCouldNotHaveStoredIsRefused() {
        func entry(_ start: String, _ end: String) -> String { #"{"log":[{"t":"set","a":\#(start),"b":\#(end),"ex":"p1","sid":"s1"}]}"# }
        assertInvalid("w0d0 log.[0]: a start time more than 30 days ahead") { try self.importDay(entry("9223372036854775807", "-9223372036854775808")) }
        assertInvalid("w0d0 log.[0]: a start time before 1970") { try self.importDay(entry("-1", "5")) }
        assertInvalid("w0d0 log.[0]: an end time before 1970") { try self.importDay(entry("0", "-9223372036854775808")) }
        assertInvalid("w0d0 log.[0]: an end time more than 30 days ahead") { try self.importDay(entry("0", "\(self.latest + 1)")) }
        assertInvalid("w0d0 log.[0]: an end time more than 30 days ahead") { try self.importDay(entry("0", "9223372036854775807")) }
        XCTAssertNoThrow(try importDay(entry("0", "\(latest)")))
        XCTAssertNoThrow(try importDay(entry("\(latest)", "\(latest)")))
    }

    func testATimerEntryThatEndsBeforeItStartsIsRefused() throws {
        let first = #"{"t":"set","a":2,"b":5,"ex":"p1","sid":"s1"}"#
        assertInvalid("w0d0 log.[1]: it ends before it starts") { try self.importDay(#"{"log":[\#(first),{"t":"break","a":5,"b":2,"ex":"p1","sid":"s1"}]}"#) }
        let log = try importDay(#"{"log":[\#(first),{"t":"break","a":5,"b":5,"ex":"p1","sid":"s1"}]}"#)
        XCTAssertEqual(log.days[DayKey(week: 0, day: 0)]?.value.timerLog.map(\.duration), [3, 0], "a rest of no time at all is a rest")
    }

    func testATimerEntryForAnExerciseTheDayDoesNotHaveIsRefused() {
        // The first day has exercises p0 to p7.
        func entries(_ exercises: [String]) -> String {
            #"{"log":[\#(exercises.map { #"{"t":"set","a":1,"b":2,"ex":"\#($0)","sid":"s1"}"# }.joined(separator: ","))]}"#
        }
        XCTAssertThrowsError(try importDay(entries(["p7", "p999", "p8", "q1", "P1", "p-1", " p1"]))) { error in
            XCTAssertEqual(error as? LiftImportError, .positionsNotInProgram(first: ["w0d0 log.[1] p999", "w0d0 log.[2] p8", "w0d0 log.[3] q1", "w0d0 log.[4] P1", "w0d0 log.[5] p-1"], count: 6))
        }
        XCTAssertNoThrow(try importDay(entries(["p0", "p7"])))
    }

    func testATimerEntryForAnAddedExerciseThatWasRemovedComesOver() throws {
        // Removing an added exercise leaves its timed sets in the log, on the page and in Paddle.
        let day = #"{"log":[{"t":"set","a":1,"b":2,"ex":"agone","sid":"s1","lab":"Face Pulls · set 1"},{"t":"break","a":2,"b":3,"sid":"s1"}]}"#
        let log = try XCTUnwrap(importDay(day).days[DayKey(week: 0, day: 0)]?.value.timerLog)
        XCTAssertEqual(log.map(\.exercise), ["agone", ""], "an entry that names no exercise points at no position")
    }

    func testEveryTimerEntryLiftCoreWritesCanBeImported() throws {
        // What a session logs on a phone whose clock runs forward must pass the import's own checks.
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full)))
        let ids = IDs(), day = DayKey(week: 0, day: 0), start = Fixtures.importTime
        let first = SetRef(day: day, exercise: "p1", set: "p1.s0"), second = SetRef(day: day, exercise: "p1", set: "p1.s1")
        try session.startSet(first, now: start, today: "2026-12-20", newID: ids.next)
        try session.finishTimedSet(now: start.addingTimeInterval(30), today: "2026-12-20", newID: ids.next)
        try session.tick(second, now: start.addingTimeInterval(120), today: "2026-12-20", newID: ids.next)
        let stored = String(decoding: try JSONEncoder().encode(try XCTUnwrap(session.book.days[day])), as: UTF8.self)
        XCTAssertEqual(try importDay(stored).days[day]?.value.timerLog.map(\.duration), [30_000, 90_000])
    }

    // MARK: Counts and names

    func testARunCountAboveTheMostIsRefused() throws {
        let day = DayKey(week: 0, day: 2)
        XCTAssertEqual(try importDay(#"{"ex":{"p9":{"c":999}}}"#, key: "w0d2").days[day]?.value.exercises["p9"]?.runCount, LiftLimits.mostRunCount)
        assertInvalid("w0d2 p9: a run count above 999") { try self.importDay(#"{"ex":{"p9":{"c":1000}}}"#, key: "w0d2") }
        assertInvalid("w0d2 p9: a run count above 999") { try self.importDay(#"{"ex":{"p9":{"c":9223372036854775807}}}"#, key: "w0d2") }
    }

    func testAnImportedRunCanStillBeCountedUp() throws {
        let day = DayKey(week: 0, day: 2)
        let imported = try importDay(#"{"ex":{"p9":{"c":999}}}"#, key: "w0d2")
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full), days: imported.days.mapValues(\.value)))
        try session.countRun("p9", by: 1, on: day, today: "2026-12-20")
        XCTAssertEqual(session.book.days[day]?.exercises["p9"]?.runCount, 999)
    }

    func testADayNameLongerThanARenameKeepsIsRefused() throws {
        func named(_ name: String) -> String { #"{"ex":{"p1":{"nm":"\#(name)"}}}"# }
        let longest = String(repeating: "é", count: LiftLimits.renameLength)
        XCTAssertEqual(try importDay(named(longest)).days[DayKey(week: 0, day: 0)]?.value.exercises["p1"]?.dayName, longest)
        assertInvalid("w0d0 p1: a name longer than 60 characters") { try self.importDay(named(longest + "x")) }
        assertInvalid("w0d0 p1: a name longer than 60 characters") { try self.importDay(named(String(repeating: "n", count: 5000))) }
    }

    // MARK: Added exercises

    func testAnAddedExercisePlannedWithMoreSetsThanThePageMakesIsRefused() throws {
        func added(sets: Int) -> String {
            let rows = Array(repeating: #"{"r":"8"}"#, count: sets).joined(separator: ",")
            return #"{"add":[{"id":"x1","for":"","e":{"k":"sr","n":"Face Pulls","sets":[\#(rows)]}},{"id":"x2","for":"","e":{"k":"sr","n":"Curls","sets":[]}}]}"#
        }
        let kept = try importDay(added(sets: LiftLimits.addedExerciseMostSets)).days[DayKey(week: 0, day: 0)]?.value.added
        XCTAssertEqual(kept?.map(\.reps.count), [20, 0], "twenty planned sets and none are both what the page can make")
        assertInvalid("w0d0 add.[0]: an added exercise planned with more than 20 sets") { try self.importDay(added(sets: 21)) }
        assertInvalid("w0d0 add.[0]: an added exercise planned with more than 20 sets") { try self.importDay(added(sets: 20_000)) }
    }

    func testAnAddedExerciseMayHoldMoreRowsThanItWasPlannedWith() throws {
        // The page caps the plan at twenty sets, not the rows a person adds to it afterwards.
        let rows = (0..<25).map { #"{"id":"s\#($0)","pi":\#(min($0, 19)),"w":"20","r":"8","done":true}"# }.joined(separator: ",")
        let plan = Array(repeating: #"{"r":"8"}"#, count: 20).joined(separator: ",")
        let day = #"{"add":[{"id":"x1","for":"","e":{"k":"sr","n":"Face Pulls","sets":[\#(plan)]}}],"ex":{"ax1":{"sets":[\#(rows)]}}}"#
        XCTAssertEqual(try importDay(day).days[DayKey(week: 0, day: 0)]?.value.exercises["ax1"]?.sets.count, 25)
    }

    func testAnAddedExerciseWithNoNameIsRefused() throws {
        func added(named name: String) -> String { #"{"add":[{"id":"x0","for":"","e":{"k":"sr","n":"Curls","sets":[]}},{"id":"x1","for":"","e":{"k":"sr","n":"\#(name)","sets":[{"r":"8"}]}}]}"# }
        XCTAssertEqual(try importDay(added(named: "深蹲")).days[DayKey(week: 0, day: 0)]?.value.added.last?.name, "深蹲")
        let long = String(repeating: "n", count: 200)
        XCTAssertEqual(try importDay(added(named: long)).days[DayKey(week: 0, day: 0)]?.value.added.last?.name, long, "the page does not shorten the name of an added exercise")
        for blank in ["", " ", "\\t \\n", "\u{00A0}"] {
            assertInvalid("w0d0 add.[1]: an added exercise with no name") { try self.importDay(added(named: blank)) }
        }
    }
}
