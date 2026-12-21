import XCTest
@testable import LiftCore

/// Where docs/PLAN.md decides against the web page. Each test shows the page's own answer,
/// recorded by tools/lift/parity.mjs, and that Paddle does not give it.
final class DeviationTests: XCTestCase {
    private let today = "2026-12-21"
    private let now = Date(timeIntervalSince1970: 1_797_872_400)

    private func deviation(_ name: String) throws -> JSON {
        let fixture = try Fixtures.parity.get()["deviations"][name]
        XCTAssertFalse(fixture.isNull, "no deviation fixture \(name)")
        return fixture
    }

    // MARK: P4, set ids

    func testPlannedSetIdsComeFromThePlanPositionWhereThePagesAreRandom() throws {
        let page = try deviation("setIds")
        XCTAssertEqual(page["sharedBetweenTwoOpenings"].int, 0, "the page gives the same rows new ids each time they are opened")
        XCTAssertEqual(page["distinct"].int, page["rows"].int)

        let squat = try XCTUnwrap(Fixtures.program(.full).day(DayKey(week: 0, day: 0))?.exercises[3])
        let first = SetLog.initial(for: squat, key: "p3").map(\.id)
        XCTAssertEqual(first, SetLog.initial(for: squat, key: "p3").map(\.id))
        XCTAssertEqual(first, ["p3.s0", "p3.s1", "p3.s2", "p3.s3", "p3.s4", "p3.s5", "p3.s6"])
        XCTAssertEqual(first.count, page["rows"].int)
    }

    func testTwoPhonesThatOpenTheSameDayAgreeOnEverySetId() throws {
        // The page's random ids made a merge of two phones double the planned rows (SPEC defect 1).
        let day = DayKey(week: 0, day: 0)
        var phone = LiftSession(book: LiftBook(program: try Fixtures.program(.full)))
        var tablet = phone
        let phoneIDs = IDs(), tabletIDs = IDs()
        try phone.tick(SetRef(day: day, exercise: "p3", set: "p3.s0"), now: now, today: today, newID: phoneIDs.next)
        try tablet.edit(.weight, of: SetRef(day: day, exercise: "p3", set: "p3.s4"), to: "200", newID: { "other-" + tabletIDs.next() })
        let onPhone = try XCTUnwrap(phone.book.days[day]?.exercises["p3"]?.sets.map(\.id))
        let onTablet = try XCTUnwrap(tablet.book.days[day]?.exercises["p3"]?.sets.map(\.id))
        XCTAssertEqual(onPhone, onTablet)
        XCTAssertEqual(Set(onPhone + onTablet).count, 7, "merging by id keeps seven rows, not fourteen")
    }

    func testAnAddedSetGetsItsIdFromTheSourceGivenAndKeepsThePlanIndexOfTheRowBefore() throws {
        let day = DayKey(week: 0, day: 0)
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full)))
        try session.addSet(to: "p3", on: day, newID: { "6F9619FF-8B86-D011-B42D-00C04FC964FF" })
        let rows = try XCTUnwrap(session.book.days[day]?.exercises["p3"]?.sets)
        XCTAssertEqual(rows.last, SetLog(id: "6F9619FF-8B86-D011-B42D-00C04FC964FF", planIndex: 6))
        XCTAssertEqual(rows.dropLast().map(\.id), (0..<7).map { "p3.s\($0)" })
    }

    func testTheOpenRowOfARepTotalHasNoPlanPositionSoItTakesANewIdWhenStored() throws {
        let day = DayKey(week: 0, day: 0)
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full)))
        let total = try XCTUnwrap(session.book.exercises(on: day).first { $0.exercise.kind == .total })
        XCTAssertEqual(session.book.sets(of: total, on: day), [SetLog(id: SetLog.unsavedID)])
        let ids = IDs()
        try session.edit(.reps, of: SetRef(day: day, exercise: total.key, set: SetLog.unsavedID), to: "40", newID: ids.next)
        XCTAssertEqual(session.book.sets(of: total, on: day), [SetLog(id: "n1", reps: "40")])
        XCTAssertThrowsError(try session.edit(.reps, of: SetRef(day: day, exercise: total.key, set: SetLog.unsavedID), to: "50", newID: ids.next)) { error in
            XCTAssertEqual(error as? LiftRefusal, .unknownSet(SetRef(day: day, exercise: total.key, set: SetLog.unsavedID)), "once stored, the row answers to its own id only")
        }
    }

    // MARK: P5, renames

    /// Plays a rename deviation's steps and answers the names shown on each day the page was asked about.
    private func namesAfter(_ fixture: JSON) throws -> (ours: [String: [String]], pages: [String: [String]], session: LiftSession) {
        var player = try ScenarioPlayer(.object(["who": .string("e"), "view": .array([.number(2), .number(0)])]))
        for step in fixture["steps"].array {
            XCTAssertNil(try player.play(step, now: now, today: today).refusal, "\(step)")
        }
        let book = player.session.book
        var ours: [String: [String]] = [:], pages: [String: [String]] = [:]
        for (dayText, names) in fixture["pageShows"].object {
            let day = try XCTUnwrap(DayKey(dayText))
            ours[dayText] = book.exercises(on: day).map { book.displayName(of: $0, on: day) }.filter { $0.contains("Squats") }
            pages[dayText] = names.strings.filter { $0.contains("Squats") }
        }
        return (ours, pages, player.session)
    }

    func testASecondRenameFromALaterWeekDoesNotUndoTheFirst() throws {
        let (ours, pages, session) = try namesAfter(deviation("twoRenames"))
        XCTAssertEqual(pages, ["w1d0": [], "w2d0": ["Squats"], "w4d0": ["Squats"], "w5d0": ["Box Squats"], "w9d0": ["Box Squats"]],
                       "the page has one slot per exercise, so weeks 3 to 5 lose their name")
        XCTAssertEqual(ours, ["w1d0": [], "w2d0": ["Goblet Squats"], "w4d0": ["Goblet Squats"], "w5d0": ["Box Squats"], "w9d0": ["Box Squats"]])
        XCTAssertEqual(session.book.settings.names["squat"], [RenameRule(name: "Goblet Squats", fromWeek: 2), RenameRule(name: "Box Squats", fromWeek: 5)])
    }

    func testUseOriginalNameAppliesFromThisWeekOnAndLeavesEarlierWeeksAlone() throws {
        let (ours, pages, session) = try namesAfter(deviation("undoFromLaterWeek"))
        XCTAssertEqual(pages, ["w1d0": [], "w2d0": ["Squats"], "w4d0": ["Squats"], "w5d0": ["Squats"], "w9d0": ["Squats"]],
                       "the page clears the rename for every week")
        XCTAssertEqual(ours, ["w1d0": [], "w2d0": ["Goblet Squats"], "w4d0": ["Goblet Squats"], "w5d0": ["Squats"], "w9d0": ["Squats"]])
        XCTAssertEqual(session.book.settings.names["squat"], [RenameRule(name: "Goblet Squats", fromWeek: 2), RenameRule(name: "", fromWeek: 5)])
    }

    func testTypingTheOriginalNameFromALaterWeekIsTheSameAsUseOriginalName() throws {
        let typed = try namesAfter(deviation("originalTypedFromLaterWeek"))
        let undone = try namesAfter(deviation("undoFromLaterWeek"))
        XCTAssertEqual(typed.pages, undone.pages)
        XCTAssertEqual(typed.ours, undone.ours)
        XCTAssertEqual(typed.session.book.settings, undone.session.book.settings)
        XCTAssertNotEqual(typed.ours, typed.pages)
    }

    func testRenamingAgainInTheSameWeekReplacesThatWeeksRule() throws {
        let day = DayKey(week: 2, day: 0)
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.scaled), settings: LiftSettings(variant: .scaled)))
        try session.rename("p2", on: day, fromThisWeekOnTo: "Goblet Squats")
        try session.rename("p2", on: day, fromThisWeekOnTo: "Front Squats")
        XCTAssertEqual(session.book.settings.names["squat"], [RenameRule(name: "Front Squats", fromWeek: 2)])
        try session.useOriginalName(of: "p2", on: day)
        XCTAssertNil(session.book.settings.names["squat"], "nothing is left to say once the only rule is taken back")
    }

    func testARenameTheWeekAfterAnotherLeavesTheEarlierWeekItsName() throws {
        // The page's single slot is the defect P5 removes; neighboring weeks are where a list is easiest to get wrong.
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.scaled), settings: LiftSettings(variant: .scaled)))
        try session.rename(try squats(inWeek: 3), on: DayKey(week: 3, day: 0), fromThisWeekOnTo: "Goblet Squats")
        try session.rename(try squats(inWeek: 4), on: DayKey(week: 4, day: 0), fromThisWeekOnTo: "Box Squats")
        XCTAssertEqual(session.book.settings.names["squat"], [RenameRule(name: "Goblet Squats", fromWeek: 3), RenameRule(name: "Box Squats", fromWeek: 4)])
        XCTAssertEqual(try (2...5).map { try squatsName(inWeek: $0, of: session.book) }, ["Squats", "Goblet Squats", "Box Squats", "Box Squats"])
    }

    func testUseOriginalNameTheWeekAfterARenameLeavesTheRenamedWeekItsName() throws {
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.scaled), settings: LiftSettings(variant: .scaled)))
        try session.rename(try squats(inWeek: 3), on: DayKey(week: 3, day: 0), fromThisWeekOnTo: "Goblet Squats")
        try session.useOriginalName(of: try squats(inWeek: 4), on: DayKey(week: 4, day: 0))
        XCTAssertEqual(session.book.settings.names["squat"], [RenameRule(name: "Goblet Squats", fromWeek: 3), RenameRule(name: "", fromWeek: 4)])
        XCTAssertEqual(try (2...5).map { try squatsName(inWeek: $0, of: session.book) }, ["Squats", "Goblet Squats", "Squats", "Squats"])
    }

    func testAThirdRenameBetweenTwoKeepsTheOneBeforeAndReplacesTheOneAfter() throws {
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.scaled), settings: LiftSettings(variant: .scaled)))
        try session.rename(try squats(inWeek: 2), on: DayKey(week: 2, day: 0), fromThisWeekOnTo: "Goblet Squats")
        try session.rename(try squats(inWeek: 4), on: DayKey(week: 4, day: 0), fromThisWeekOnTo: "Box Squats")
        try session.rename(try squats(inWeek: 3), on: DayKey(week: 3, day: 0), fromThisWeekOnTo: "Front Squats")
        XCTAssertEqual(session.book.settings.names["squat"], [RenameRule(name: "Goblet Squats", fromWeek: 2), RenameRule(name: "Front Squats", fromWeek: 3)])
        XCTAssertEqual(try (2...5).map { try squatsName(inWeek: $0, of: session.book) }, ["Goblet Squats", "Front Squats", "Front Squats", "Front Squats"])
    }

    /// The key of "Squats" on the first day of a week of the scaled program. It sits at a different place from week to week.
    private func squats(inWeek week: Int) throws -> String {
        let exercises = try XCTUnwrap(Fixtures.program(.scaled).day(DayKey(week: week, day: 0))?.exercises)
        return DayExercise.programKey(try XCTUnwrap(exercises.firstIndex { $0.name == "Squats" }, "no Squats in week \(week + 1)"))
    }

    /// The name "Squats" is shown under on the first day of a week.
    private func squatsName(inWeek week: Int, of book: LiftBook) throws -> String {
        let day = DayKey(week: week, day: 0)
        return book.displayName(of: try XCTUnwrap(book.exercise(try squats(inWeek: week), on: day)), on: day)
    }

    func testARenameFromAnEarlierWeekReplacesLaterOnes() throws {
        let scaled = try Fixtures.program(.scaled)
        func squats(_ week: Int) throws -> String {
            let index = try XCTUnwrap(scaled.day(DayKey(week: week, day: 0))?.exercises.firstIndex { $0.name == "Squats" })
            return DayExercise.programKey(index)
        }
        var session = LiftSession(book: LiftBook(program: scaled, settings: LiftSettings(variant: .scaled)))
        try session.rename(try squats(5), on: DayKey(week: 5, day: 0), fromThisWeekOnTo: "Box Squats")
        try session.rename(try squats(2), on: DayKey(week: 2, day: 0), fromThisWeekOnTo: "Goblet Squats")
        XCTAssertEqual(session.book.settings.names["squat"], [RenameRule(name: "Goblet Squats", fromWeek: 2)], "\"from this week on\" means every later week too")
    }

    func testHistoryFollowsTheNameShownThroughARenameList() throws {
        // Weeks 3 to 5 are logged as Goblet Squats, week 6 on as Box Squats: each name has its own history.
        let scaled = try Fixtures.program(.scaled)
        let names = ["squat": [RenameRule(name: "Goblet Squats", fromWeek: 2), RenameRule(name: "Box Squats", fromWeek: 5)]]
        var session = LiftSession(book: LiftBook(program: scaled, settings: LiftSettings(variant: .scaled, names: names)))
        let ids = IDs()
        for week in [1, 3, 5] {
            let day = DayKey(week: week, day: 0)
            let item = try XCTUnwrap(session.book.exercises(on: day).first { LiftNames.renameKey($0.exercise.name) == "squat" && $0.exercise.kind.hasSets })
            let row = try XCTUnwrap(session.book.sets(of: item, on: day).first)
            try session.edit(.weight, of: SetRef(day: day, exercise: item.key, set: row.id), to: "\(100 + week)", newID: ids.next)
        }
        let book = session.book
        XCTAssertEqual(book.lastTime(before: DayKey(week: 4, day: 0), named: "Goblet Squats")?.day, DayKey(week: 3, day: 0))
        XCTAssertEqual(book.lastTime(before: DayKey(week: 7, day: 0), named: "Box Squats")?.day, DayKey(week: 5, day: 0))
        XCTAssertEqual(book.lastTime(before: DayKey(week: 7, day: 0), named: "Goblet Squats")?.day, DayKey(week: 3, day: 0))
        XCTAssertEqual(book.lastTime(before: DayKey(week: 7, day: 0), named: "Squats")?.day, DayKey(week: 1, day: 0), "the original name finds only the weeks it was shown under")
    }

    // MARK: P6, aliases

    func testBenchPressLinksToBenchWhereThePageFindsNothing() throws {
        let fixture = try deviation("benchPressToBench")
        XCTAssertTrue(fixture["pageFinds"].isNull, "the page drops the s of benchpress before it looks up the alias, so the alias never fires")
        let book = try Fixtures.book(fixture, who: "w")
        let day = DayKey(week: try XCTUnwrap(fixture["w"].int), day: try XCTUnwrap(fixture["d"].int))
        let found = try XCTUnwrap(book.lastTime(before: day, named: try XCTUnwrap(fixture["lookFor"].string)))
        XCTAssertEqual(found.day, DayKey(week: 0, day: 1))
        XCTAssertEqual(found.item.exercise.name, "Bench Press")
        XCTAssertEqual(found.summary(unit: "lb"), "135×8 · 155×5 lb")
    }

    func testGluteHamRaisesStillLinkToGluteHams() {
        XCTAssertEqual(LiftNames.historyKey("Glute Ham Raises"), LiftNames.historyKey("Glute Hams"))
        XCTAssertEqual(LiftNames.historyKey("Glute Ham Raise"), LiftNames.historyKey("Glute Ham"))
        XCTAssertEqual(LiftNames.historyKey("Bench Press"), LiftNames.historyKey("Bench"))
        XCTAssertEqual(LiftNames.historyKey("Back Squats"), LiftNames.historyKey("Squat"))
        XCTAssertNotEqual(LiftNames.historyKey("Bench Dips"), LiftNames.historyKey("Bench"))
    }

    // MARK: Names outside ASCII (SPEC defect: the page drops every letter that is not a to z)

    func testANameWithoutLatinLettersHasAHistoryOfItsOwn() throws {
        for name in try Fixtures.parity.get()["names"]["unicode"].array {
            let text = try XCTUnwrap(name[0].string)
            XCTAssertNotEqual(LiftNames.historyKey(text), name[1].string, "\(text): the page keeps only a to z and 0 to 9")
            XCTAssertFalse(LiftNames.historyKey(text).isEmpty, text)
        }
        XCTAssertNotEqual(LiftNames.historyKey("深蹲"), LiftNames.historyKey("Приседания"), "on the page both are the empty key, which finds nothing")
        XCTAssertNotEqual(LiftNames.historyKey("Café Curls"), LiftNames.historyKey("Caf Curls"), "on the page these are the same lift")

        let day = DayKey(week: 0, day: 0)
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full)))
        let ids = IDs()
        try session.addExercise(named: "深蹲", sets: 1, reps: "5", on: day, newID: ids.next)
        let added = try XCTUnwrap(session.book.exercises(on: day).last)
        try session.tick(SetRef(day: day, exercise: added.key, set: SetLog.plannedID(exercise: added.key, planIndex: 0)), now: now, today: today, newID: ids.next)
        XCTAssertEqual(session.book.lastTime(before: DayKey(week: 1, day: 0), named: "深蹲")?.day, day)
        XCTAssertNil(session.book.lastTime(before: DayKey(week: 1, day: 0), named: "Приседания"))
    }

    func testANameWithNoLettersOrDigitsFindsNoHistoryAndStillHasARenameKey() {
        XCTAssertEqual(LiftNames.historyKey("---"), "")
        XCTAssertEqual(LiftNames.renameKey("---"), "=---")
        XCTAssertEqual(LiftNames.renameKey("深蹲"), "深蹲", "the page stores this one under =深蹲; no bundled exercise is named so")
    }

    // MARK: SPEC, second check: a phone that only looked must not become the newest copy

    func testStartingATimerOnADatedDayIsNotAChangeToTheDay() throws {
        let day = DayKey(week: 0, day: 0)
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full), days: [day: LiftDay(date: "2026-12-20")]))
        let effect = try session.startSet(SetRef(day: day, exercise: "p3", set: "p3.s0"), now: now, today: today, newID: IDs().next)
        XCTAssertEqual(effect, LiftEffect(), "the page stamps the day as changed here and uploads it over newer work")
        XCTAssertEqual(session.timer.currentSet, SetRef(day: day, exercise: "p3", set: "p3.s0"))
        session.cancelTimer()
        XCTAssertEqual(try session.startNextSet(on: day, now: now, today: today, newID: IDs().next), LiftEffect())
    }

    func testStartingATimerOnAnUndatedDayChangesItBecauseItSetsTheDate() throws {
        let day = DayKey(week: 0, day: 0)
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full)))
        let effect = try session.startSet(SetRef(day: day, exercise: "p3", set: "p3.s0"), now: now, today: today, newID: IDs().next)
        XCTAssertEqual(effect, LiftEffect(changedDays: [day], settingsChanged: false, dateSetToToday: true))
        XCTAssertEqual(session.book.days[day]?.date, today)
    }

    func testStartingASetChangesTheDayOfTheRestItEnds() throws {
        let first = DayKey(week: 0, day: 0), second = DayKey(week: 0, day: 1)
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full), days: [second: LiftDay(date: "2026-12-20")]))
        let ids = IDs()
        try session.tick(SetRef(day: first, exercise: "p3", set: "p3.s0"), now: now, today: today, newID: ids.next)
        let effect = try session.startSet(SetRef(day: second, exercise: "p1", set: "p1.s0"), now: now.addingTimeInterval(60), today: today, newID: ids.next)
        XCTAssertEqual(effect.changedDays, [first], "the rest is logged on the day it belongs to; the day of the new set is untouched")
        XCTAssertEqual(session.book.days[first]?.timerLog.map(\.kind), [.rest])
    }
}
