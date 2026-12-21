import XCTest
@testable import LiftCore

/// What a change reports back, and what is refused. (What each change does to the log is
/// checked step by step against the web page in ParityScenarioTests.)
final class LiftSessionTests: XCTestCase {
    private let today = "2026-12-21"
    private let now = Date(timeIntervalSince1970: 1_797_872_400)
    private let day = DayKey(week: 0, day: 0)
    private let ids = IDs()

    private func session() throws -> LiftSession {
        LiftSession(book: LiftBook(program: try Fixtures.program(.full)))
    }

    private func set(_ exercise: String, _ index: Int, on day: DayKey? = nil) -> SetRef {
        SetRef(day: day ?? self.day, exercise: exercise, set: SetLog.plannedID(exercise: exercise, planIndex: index))
    }

    private func assertRefused(_ expected: LiftRefusal, in session: LiftSession, line: UInt = #line, _ change: (inout LiftSession) throws -> Void) {
        var changed = session
        XCTAssertThrowsError(try change(&changed), line: line) { XCTAssertEqual($0 as? LiftRefusal, expected, line: line) }
        XCTAssertEqual(changed, session, "a refused change must leave everything as it was", line: line)
    }

    // MARK: What a change reports

    func testTickingReportsItsDayAndThatTheDateWasSet() throws {
        var session = try session()
        XCTAssertEqual(try session.tick(set("p3", 0), now: now, today: today, newID: ids.next), LiftEffect(changedDays: [day], settingsChanged: false, dateSetToToday: true))
        XCTAssertEqual(try session.tick(set("p3", 1), now: now, today: "2026-12-22", newID: ids.next), LiftEffect(changedDays: [day]))
        XCTAssertEqual(session.book.days[day]?.date, today, "a date already set is kept")
    }

    func testSavingASetOnOneDayWhileTimingAnotherReportsBothDays() throws {
        var session = try session()
        let other = DayKey(week: 0, day: 1)
        try session.startSet(set("p3", 0), now: now, today: today, newID: ids.next)
        let effect = try session.tick(set("p1", 0, on: other), now: now.addingTimeInterval(30), today: today, newID: ids.next)
        XCTAssertEqual(effect.changedDays, [day, other])
        XCTAssertEqual(session.book.days[day]?.timerLog.first?.note, "ended when Bench Press · set 1 was saved")
        XCTAssertEqual(session.book.days[day]?.exercises["p3"]?.sets.first?.done, false, "the set that was being timed is not ticked")
    }

    func testATimedSetEndedByTheSetWithTheSameIdOnAnotherDayKeepsItsOwnDayLabelAndNote() throws {
        // PLAN P4: "p1.s0" is a set of every day whose second exercise has sets. Squat Jumps on
        // day 1, Bench Press on day 2: the same exercise key and set id, and another set.
        var session = try session()
        let other = DayKey(week: 0, day: 1)
        try session.startSet(set("p1", 0), now: now, today: today, newID: ids.next)
        let effect = try session.tick(set("p1", 0, on: other), now: now.addingTimeInterval(60), today: today, newID: ids.next)
        XCTAssertEqual(effect.changedDays, [day, other])
        let start = LiftClock.milliseconds(now)
        XCTAssertEqual(session.book.days[day]?.timerLog, [
            TimerEntry(kind: .set, start: start, end: start + 60_000, exercise: "p1", setID: "p1.s0", label: "Squat Jumps · set 1", note: "ended when Bench Press · set 1 was saved"),
        ])
        XCTAssertEqual(session.book.days[other]?.timerLog, [], "the entry belongs to the day of the set that was timed")
        XCTAssertEqual(session.book.days[day]?.exercises["p1"]?.sets.first?.done, false, "the set that was being timed is not ticked")
        XCTAssertEqual(session.book.days[other]?.exercises["p1"]?.sets.first?.done, true)
        XCTAssertEqual(session.timer.currentSet, set("p1", 0, on: other))
    }

    func testEndingARestReportsTheDayItIsLoggedOnAndNothingWhenNoRestRuns() throws {
        var session = try session()
        XCTAssertEqual(session.endRest(now: now), LiftEffect())
        try session.tick(set("p3", 0), now: now, today: today, newID: ids.next)
        XCTAssertEqual(session.endRest(now: now.addingTimeInterval(90)), LiftEffect(changedDays: [day]))
        XCTAssertEqual(session.endRest(now: now.addingTimeInterval(91)), LiftEffect(), "a rest ends once")
        XCTAssertEqual(session.book.days[day]?.timerLog.count, 1)
    }

    func testARestLongerThanTheCapEndsWithoutALogEntryOrAChange() throws {
        var session = try session()
        try session.tick(set("p3", 0), now: now, today: today, newID: ids.next)
        XCTAssertEqual(session.endRest(now: now.addingTimeInterval(1800.001)), LiftEffect())
        XCTAssertEqual(session.book.days[day]?.timerLog, [])
        XCTAssertEqual(session.timer, .idle(lastSet: set("p3", 0)))
    }

    func testTheRestGoalIsASettingNeverNegativeAndNeverOverAnHour() throws {
        var session = try session()
        XCTAssertEqual(session.setRestGoal(seconds: 180), LiftEffect(changedDays: [], settingsChanged: true, dateSetToToday: false))
        XCTAssertEqual(session.book.settings.restSeconds, 180)
        session.setRestGoal(seconds: -5)
        XCTAssertEqual(session.book.settings.restSeconds, 0)
        session.setRestGoal(seconds: LiftLimits.longestRest)
        XCTAssertEqual(session.book.settings.restSeconds, 3600)
        session.setRestGoal(seconds: LiftLimits.longestRest + 1)
        XCTAssertEqual(session.book.settings.restSeconds, 3600)
        session.setRestGoal(seconds: .max)
        XCTAssertEqual(session.book.settings.restSeconds, 3600)
    }

    func testRemovingASetStopsTheTimerOnlyWhenItIsTheSetBeingTimed() throws {
        // PLAN P4: ids come from the plan position, so "p3.s0" is a set of every day whose fourth exercise has sets.
        var session = try session()
        let other = DayKey(week: 1, day: 0)
        try session.startSet(set("p3", 0), now: now, today: today, newID: ids.next)
        let running = session.timer
        XCTAssertEqual(running.currentSet, set("p3", 0))
        try session.removeSet(set("p3", 0, on: other), newID: ids.next)
        XCTAssertEqual(session.timer, running, "the set with the same id on another day is another set")
        XCTAssertEqual(session.book.sets(of: try XCTUnwrap(session.book.exercise("p3", on: other)), on: other).first?.id, "p3.s1")
        try session.removeSet(set("p3", 1), newID: ids.next)
        XCTAssertEqual(session.timer, running, "another set of the same exercise")
        try session.removeSet(set("p3", 0), newID: ids.next)
        XCTAssertEqual(session.timer, .idle(lastSet: nil))
        XCTAssertEqual(session.book.days[day]?.timerLog, [], "a removed set is not logged")
    }

    func testARenameFromAWeekOnChangesSettingsAndTheDayOnlyWhenItHadItsOwnName() throws {
        var session = try session()
        XCTAssertEqual(try session.rename("p3", on: day, fromThisWeekOnTo: "Box Squat"), LiftEffect(settingsChanged: true))
        XCTAssertEqual(try session.rename("p3", on: day, forThisDayTo: "Pin Squat", newID: ids.next), LiftEffect(changedDays: [day]))
        XCTAssertEqual(try session.rename("p3", on: day, fromThisWeekOnTo: "Pause Squat"), LiftEffect(changedDays: [day], settingsChanged: true, dateSetToToday: false))
        XCTAssertNil(session.book.days[day]?.exercises["p3"]?.dayName)
        let item = try XCTUnwrap(session.book.exercise("p3", on: day))
        XCTAssertEqual(session.book.displayName(of: item, on: day), "Pause Squat")
    }

    func testUseOriginalNameOnAnExerciseThatShowsItsOwnNameChangesNothing() throws {
        var session = try session()
        let before = session
        XCTAssertEqual(try session.useOriginalName(of: "p3", on: day), LiftEffect())
        XCTAssertEqual(session, before)
    }

    func testUseOriginalNameTakesBackTheDayNameFirstThenTheWeekName() throws {
        var session = try session()
        try session.rename("p3", on: day, fromThisWeekOnTo: "Box Squat")
        try session.rename("p3", on: day, forThisDayTo: "Pin Squat", newID: ids.next)
        let item = try XCTUnwrap(session.book.exercise("p3", on: day))
        XCTAssertEqual(try session.useOriginalName(of: "p3", on: day), LiftEffect(changedDays: [day]))
        XCTAssertEqual(session.book.displayName(of: item, on: day), "Box Squat")
        XCTAssertEqual(try session.useOriginalName(of: "p3", on: day), LiftEffect(settingsChanged: true))
        XCTAssertEqual(session.book.displayName(of: item, on: day), "Squat")
    }

    func testTypingTheProgramNameForOneDayKeepsTheOriginalWhileAWeekRenameApplies() throws {
        var session = try session()
        try session.rename("p3", on: day, fromThisWeekOnTo: "Box Squat")
        try session.rename("p3", on: day, forThisDayTo: "Squat", newID: ids.next)
        let item = try XCTUnwrap(session.book.exercise("p3", on: day))
        XCTAssertEqual(session.book.dayName(of: item, on: day), "Squat")
        XCTAssertEqual(session.book.displayName(of: item, on: DayKey(week: 1, day: 0)), "Box Squat")
    }

    // MARK: Added sets

    func testAnAddedSetFollowsThePlannedSetOfTheRowBeforeIt() throws {
        var session = try session()
        for index in [6, 5, 4, 3] {
            try session.removeSet(set("p3", index), newID: ids.next)
        }
        try session.addSet(to: "p3", on: day, newID: ids.next)
        XCTAssertEqual(session.book.days[day]?.exercises["p3"]?.sets.map(\.planIndex), [0, 1, 2, 2], "not the plan's last set, which was removed")
    }

    func testAnAddedSetOnAnExerciseWithNoRowsLeftFollowsThePlansLastSet() throws {
        var session = try session()
        for index in 0..<4 {
            try session.removeSet(set("p1", index), newID: ids.next)
        }
        try session.addSet(to: "p1", on: day, newID: ids.next)
        XCTAssertEqual(session.book.days[day]?.exercises["p1"]?.sets, [SetLog(id: "n1", planIndex: 3)])
        try session.addExercise(named: "Stretch", sets: -1, reps: "", on: day, newID: ids.next)
        let added = try XCTUnwrap(session.book.days[day]?.added.first)
        try session.addSet(to: added.key, on: day, newID: ids.next)
        XCTAssertEqual(session.book.days[day]?.exercises[added.key]?.sets, [SetLog(id: "n3", planIndex: nil)], "an exercise added with no sets has no plan to follow")
    }

    // MARK: Added exercises

    func testAnAddedExerciseHasBetweenNoneAndTwentySetsAndThreeWhenNotSaid() throws {
        var session = try session()
        for (sets, expected) in [(nil, 3), (0, 3), (1, 1), (20, 20), (21, 20), (Int.max, 20), (-1, 0), (Int.min, 0)] as [(Int?, Int)] {
            try session.addExercise(named: "Carries", sets: sets, reps: "40 yd", on: day, newID: ids.next)
            XCTAssertEqual(session.book.days[day]?.added.last?.reps.count, expected, "\(String(describing: sets))")
        }
    }

    func testAnInjurySwapIsAddedWithItsSetsRepsAndReason() throws {
        var session = try session()
        let swap = try XCTUnwrap(session.book.program.day(day)?.swaps.first)
        try session.addSwap(at: 0, on: day, newID: ids.next)
        XCTAssertEqual(session.book.days[day]?.added, [AddedExercise(id: "n1", reason: swap.reason, name: swap.name, reps: Array(repeating: swap.reps, count: swap.sets))])
        XCTAssertFalse(swap.reason.isEmpty)
    }

    func testRemovingAnAddedExerciseTakesItsLogWithIt() throws {
        var session = try session()
        try session.addExercise(named: "Face Pulls", sets: 2, reps: "12", on: day, newID: ids.next)
        let added = try XCTUnwrap(session.book.days[day]?.added.first)
        try session.tick(set(added.key, 0), now: now, today: today, newID: ids.next)
        try session.removeExercise(added.key, on: day)
        XCTAssertEqual(session.book.days[day]?.added, [])
        XCTAssertNil(session.book.days[day]?.exercises[added.key])
    }

    func testFinishingATimedSetWhoseExerciseWasRemovedJustStopsTheTimer() throws {
        var session = try session()
        try session.addExercise(named: "Face Pulls", sets: 2, reps: "12", on: day, newID: ids.next)
        let added = try XCTUnwrap(session.book.days[day]?.added.first)
        try session.startSet(set(added.key, 0), now: now, today: today, newID: ids.next)
        try session.removeExercise(added.key, on: day)
        XCTAssertEqual(try session.finishTimedSet(now: now.addingTimeInterval(30), today: today, newID: ids.next), LiftEffect())
        XCTAssertEqual(session.timer, .idle(lastSet: nil))
        XCTAssertEqual(session.book.days[day]?.timerLog, [])
    }

    func testRemovingTheSetBeingTimedStopsTheTimerAndRemovingAnotherDoesNot() throws {
        var session = try session()
        try session.startSet(set("p3", 1), now: now, today: today, newID: ids.next)
        try session.removeSet(set("p3", 0), newID: ids.next)
        XCTAssertEqual(session.timer.currentSet, set("p3", 1))
        try session.removeSet(set("p3", 1), newID: ids.next)
        XCTAssertEqual(session.timer, .idle(lastSet: nil))
    }

    // MARK: Refusals

    func testADayOutsideTheProgramIsRefusedEverywhere() throws {
        let session = try session()
        let nowhere = DayKey(week: 16, day: 0)
        let ref = SetRef(day: nowhere, exercise: "p3", set: "p3.s0")
        assertRefused(.unknownDay(nowhere), in: session) { try $0.tick(ref, now: self.now, today: self.today, newID: self.ids.next) }
        assertRefused(.unknownDay(nowhere), in: session) { try $0.startSet(ref, now: self.now, today: self.today, newID: self.ids.next) }
        assertRefused(.unknownDay(nowhere), in: session) { try $0.edit(.weight, of: ref, to: "100", newID: self.ids.next) }
        assertRefused(.unknownDay(nowhere), in: session) { try $0.addSet(to: "p3", on: nowhere, newID: self.ids.next) }
        assertRefused(.unknownDay(nowhere), in: session) { try $0.addExercise(named: "Carries", sets: 3, reps: "", on: nowhere, newID: self.ids.next) }
        assertRefused(.unknownDay(nowhere), in: session) { try $0.addSwap(at: 0, on: nowhere, newID: self.ids.next) }
        assertRefused(.unknownDay(nowhere), in: session) { try $0.setDate("2026-12-21", on: nowhere) }
        assertRefused(.unknownDay(nowhere), in: session) { try $0.setNote("hello", on: nowhere) }
        assertRefused(.unknownDay(nowhere), in: session) { try $0.toggleDone("p0", on: nowhere, today: self.today) }
        assertRefused(.unknownDay(nowhere), in: session) { try $0.rename("p3", on: nowhere, fromThisWeekOnTo: "Box Squat") }
        assertRefused(.nothingLeftToTime, in: session) { try $0.startNextSet(on: nowhere, now: self.now, today: self.today, newID: self.ids.next) }
        XCTAssertNil(session.nextSet(on: nowhere))
    }

    func testAnExerciseOrSetTheDayDoesNotHaveIsRefused() throws {
        let session = try session()
        let noSet = SetRef(day: day, exercise: "p3", set: "p3.s7")
        assertRefused(.unknownExercise("p8"), in: session) { try $0.tick(self.set("p8", 0), now: self.now, today: self.today, newID: self.ids.next) }
        assertRefused(.unknownExercise("aGone"), in: session) { try $0.removeExercise("aGone", on: self.day) }
        assertRefused(.unknownExercise(""), in: session) { try $0.setNote("x", onExercise: "", on: self.day, newID: self.ids.next) }
        assertRefused(.unknownSet(noSet), in: session) { try $0.tick(noSet, now: self.now, today: self.today, newID: self.ids.next) }
        assertRefused(.unknownSet(noSet), in: session) { try $0.startSet(noSet, now: self.now, today: self.today, newID: self.ids.next) }
        assertRefused(.unknownSet(noSet), in: session) { try $0.removeSet(noSet, newID: self.ids.next) }
        assertRefused(.unknownSet(noSet), in: session) { try $0.untick(noSet, newID: self.ids.next) }
    }

    func testAChangeMeantForAnotherKindOfExerciseIsRefused() throws {
        let session = try session()
        let runDay = DayKey(week: 0, day: 2)
        assertRefused(.wrongKind(.percent), in: session) { try $0.toggleDone("p3", on: self.day, today: self.today) }
        assertRefused(.wrongKind(.text), in: session) { try $0.countRun("p0", by: 1, on: self.day, today: self.today) }
        assertRefused(.wrongKind(.text), in: session) { try $0.addSet(to: "p0", on: self.day, newID: self.ids.next) }
        assertRefused(.wrongKind(.run), in: session) { try $0.addSet(to: "p9", on: runDay, newID: self.ids.next) }
        assertRefused(.notAnAddedExercise("p3"), in: session) { try $0.removeExercise("p3", on: self.day) }
    }

    func testNamesDatesAndPositionsThatCannotBeRightAreRefused() throws {
        var session = try session()
        try session.addExercise(named: "Face Pulls", sets: 2, reps: "12", on: day, newID: ids.next)
        let added = try XCTUnwrap(session.book.days[day]?.added.first)
        assertRefused(.emptyName, in: session) { try $0.addExercise(named: " \n\t", sets: 3, reps: "5", on: self.day, newID: self.ids.next) }
        assertRefused(.emptyName, in: session) { try $0.rename("p3", on: self.day, forThisDayTo: "   ", newID: self.ids.next) }
        assertRefused(.emptyName, in: session) { try $0.rename("p3", on: self.day, fromThisWeekOnTo: "") }
        assertRefused(.addedExerciseHasNoWeeks(added.key), in: session) { try $0.rename(added.key, on: self.day, fromThisWeekOnTo: "Band Pull Aparts") }
        assertRefused(.notADate("21/12/2026"), in: session) { try $0.setDate("21/12/2026", on: self.day) }
        assertRefused(.notADate("2026-02-30"), in: session) { try $0.setDate("2026-02-30", on: self.day) }
        assertRefused(.outOfRange(-1), in: session) { try $0.addSwap(at: -1, on: self.day, newID: self.ids.next) }
        assertRefused(.outOfRange(99), in: session) { try $0.addSwap(at: 99, on: self.day, newID: self.ids.next) }
        assertRefused(.outOfRange(0), in: session) { try $0.removeTimerEntry(at: 0, on: self.day) }
        assertRefused(.outOfRange(0), in: session) { try $0.removeTimerEntry(at: 0, on: DayKey(week: 3, day: 0)) }
    }

    func testTheTimerButtonsAreRefusedWhenThereIsNothingForThemToDo() throws {
        var session = try session()
        assertRefused(.noSetIsBeingTimed, in: session) { try $0.finishTimedSet(now: self.now, today: self.today, newID: self.ids.next) }
        try session.tick(set("p3", 0), now: now, today: today, newID: ids.next)
        assertRefused(.noSetIsBeingTimed, in: session) { try $0.finishTimedSet(now: self.now, today: self.today, newID: self.ids.next) }
        assertRefused(.setAlreadySaved, in: session) { try $0.startSet(self.set("p3", 0), now: self.now, today: self.today, newID: self.ids.next) }
        try session.startSet(set("p3", 1), now: now, today: today, newID: ids.next)
        assertRefused(.anotherSetIsBeingTimed(label: "Squat · set 2"), in: session) { try $0.startSet(self.set("p3", 2), now: self.now, today: self.today, newID: self.ids.next) }
        XCTAssertFalse(session.dropStaleTimer(now: now.addingTimeInterval(60)))
    }

    func testClearingTheDateIsAllowed() throws {
        var session = try session()
        try session.setDate("2028-02-29", on: day)
        XCTAssertEqual(session.book.days[day]?.date, "2028-02-29")
        try session.setDate("", on: day)
        XCTAssertEqual(session.book.days[day]?.date, "")
    }
}
