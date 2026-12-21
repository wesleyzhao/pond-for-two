import XCTest
@testable import LiftCore

/// The app saves only the records a change reports. After a restart the log comes back from what
/// was saved and the timer from the phone, and the two must still fit together.
final class LiftRestartTests: XCTestCase {
    private let today = "2026-12-21"
    private let now = Date(timeIntervalSince1970: 1_797_872_400)
    private let day = DayKey(week: 0, day: 0)

    /// A stand-in for the app: it keeps the running session and, apart from it, what was saved.
    private struct Host {
        private(set) var session: LiftSession
        private(set) var savedDays: [DayKey: LiftDay]
        private(set) var savedSettings: LiftSettings

        init(_ book: LiftBook) {
            session = LiftSession(book: book)
            savedDays = book.days
            savedSettings = book.settings
        }

        /// Makes a change and saves what it reports, and nothing else.
        @discardableResult
        mutating func make(_ change: (inout LiftSession) throws -> LiftEffect) rethrows -> LiftEffect {
            let effect = try change(&session)
            for day in effect.changedDays { savedDays[day] = session.book.days[day] }
            if effect.settingsChanged { savedSettings = session.book.settings }
            return effect
        }

        /// The session as it is after the app was closed and opened again.
        var restarted: LiftSession {
            LiftSession(book: LiftBook(program: session.book.program, settings: savedSettings, days: savedDays), timer: session.timer)
        }
    }

    /// What a screen shows of a day.
    private struct Shown: Equatable {
        var date: String
        var note: String
        var timerLog: [TimerEntry]
        var names: [String]
        var rows: [[SetLog]]
        var progress: LiftProgress
        var nextSet: SetRef?
    }

    private func shown(_ session: LiftSession) -> Shown {
        let items = session.book.exercises(on: day)
        let stored = session.book.days[day] ?? LiftDay()
        return Shown(
            date: stored.date, note: stored.note, timerLog: stored.timerLog,
            names: items.map { session.book.displayName(of: $0, on: day) },
            rows: items.map { session.book.sets(of: $0, on: day) },
            progress: session.book.progress(on: day), nextSet: session.nextSet(on: day)
        )
    }

    /// A host whose day already has a date, so that starting a timer has no date to fill in.
    private func host() throws -> Host {
        Host(LiftBook(program: try Fixtures.program(.full), days: [day: LiftDay(date: "2026-12-20")]))
    }

    private func repTotal(in session: LiftSession) throws -> DayExercise {
        try XCTUnwrap(session.book.exercises(on: day).first { $0.exercise.kind == .total })
    }

    func testARepTotalTimedBeforeARestartIsTickedWhenItsTimerIsFinishedAfter() throws {
        var host = try host()
        let ids = IDs()
        let total = try repTotal(in: host.session)
        let effect = try host.make { try $0.startSet(SetRef(day: day, exercise: total.key, set: SetLog.unsavedID), now: now, today: today, newID: ids.next) }
        XCTAssertEqual(effect, LiftEffect(changedDays: [day]), "the open row was given the id the timer points at, so the day must be saved")

        var after = host.restarted
        XCTAssertEqual(after.book.sets(of: total, on: day), [SetLog(id: "n1")], "the row is there under its id after the restart")
        XCTAssertEqual(after.timer.currentSet, SetRef(day: day, exercise: total.key, set: "n1"))
        let finished = try after.finishTimedSet(now: now.addingTimeInterval(60), today: today, newID: ids.next)
        XCTAssertEqual(finished.changedDays, [day])
        XCTAssertEqual(after.book.sets(of: total, on: day).map(\.done), [true])
        guard case .rest(let rest) = after.timer else { return XCTFail("the rest starts when the timed set is finished") }
        XCTAssertEqual(rest.set, SetRef(day: day, exercise: total.key, set: "n1"))
        XCTAssertEqual(after.book.days[day]?.timerLog.map(\.kind), [.set])
        XCTAssertEqual(after.book.days[day]?.timerLog.first?.duration, 60_000)
    }

    func testAPlannedSetTimedBeforeARestartIsTickedThoughNothingWasSaved() throws {
        var host = try host()
        let ids = IDs()
        let set = SetRef(day: day, exercise: "p3", set: SetLog.plannedID(exercise: "p3", planIndex: 0))
        XCTAssertEqual(try host.make { try $0.startSet(set, now: now, today: today, newID: ids.next) }, LiftEffect())
        XCTAssertEqual(host.savedDays[day]?.exercises, [:], "a planned set's id comes from the plan, so there is nothing to save")

        var after = host.restarted
        try after.finishTimedSet(now: now.addingTimeInterval(45), today: today, newID: ids.next)
        XCTAssertEqual(after.book.days[day]?.exercises["p3"]?.sets.first?.done, true)
        XCTAssertEqual(after.timer.currentSet, set)
    }

    func testStartingATimerOnARepTotalRowThatHasItsIdIsNotAChange() throws {
        var host = try host()
        let ids = IDs()
        let total = try repTotal(in: host.session)
        try host.make { try $0.edit(.reps, of: SetRef(day: day, exercise: total.key, set: SetLog.unsavedID), to: "40", newID: ids.next) }
        let effect = try host.make { try $0.startSet(SetRef(day: day, exercise: total.key, set: "n1"), now: now, today: today, newID: ids.next) }
        XCTAssertEqual(effect, LiftEffect(), "the row was saved with its id when the reps were typed")
        host.make { $0.cancelTimer(); return LiftEffect() }
        XCTAssertEqual(try host.make { try $0.startNextSet(on: day, now: now, today: today, newID: ids.next) }, LiftEffect())
    }

    func testStartingTheNextSetOnARepTotalSavesItsRowToo() throws {
        var host = try host()
        let ids = IDs()
        let total = try repTotal(in: host.session)
        for item in host.session.book.exercises(on: day) where item.exercise.kind.hasSets && item.key != total.key {
            for row in host.session.book.sets(of: item, on: day) {
                try host.make { try $0.tick(SetRef(day: day, exercise: item.key, set: row.id), now: now, today: today, newID: ids.next) }
            }
        }
        host.make { $0.cancelTimer(); return LiftEffect() }
        XCTAssertEqual(host.session.nextSet(on: day), SetRef(day: day, exercise: total.key, set: SetLog.unsavedID))
        let effect = try host.make { try $0.startNextSet(on: day, now: now, today: today, newID: ids.next) }
        XCTAssertEqual(effect.changedDays, [day])
        XCTAssertEqual(host.restarted.timer.currentSet.map { host.restarted.book.sets(of: total, on: day).map(\.id).contains($0.set) }, true)
    }

    func testAfterEveryChangeARestartShowsWhatWasOnScreen() throws {
        var host = try host()
        let ids = IDs()
        let total = try repTotal(in: host.session)
        var clock = now
        var step = 0

        func make(_ change: (inout LiftSession) throws -> LiftEffect, line: UInt = #line) throws {
            clock = clock.addingTimeInterval(30)
            step += 1
            try host.make(change)
            let after = host.restarted
            XCTAssertEqual(shown(after), shown(host.session), "step \(step)", line: line)
            if case .set(let timed) = after.timer {
                let rows = after.book.exercise(timed.set.exercise, on: day).map { after.book.sets(of: $0, on: day) } ?? []
                XCTAssertTrue(rows.contains { $0.id == timed.set.set }, "step \(step): the set being timed is gone after a restart", line: line)
            }
        }
        func row(_ index: Int, of key: String, in session: LiftSession) throws -> SetRef {
            let item = try XCTUnwrap(session.book.exercise(key, on: day))
            return SetRef(day: day, exercise: key, set: session.book.sets(of: item, on: day)[index].id)
        }

        try make { try $0.startSet(try row(0, of: "p3", in: $0), now: clock, today: today, newID: ids.next) }
        try make { try $0.finishTimedSet(now: clock, today: today, newID: ids.next) }
        // With the rest ended first, nothing but the row's new id makes the next start a change.
        try make { $0.endRest(now: clock) }
        try make { try $0.startSet(try row(0, of: total.key, in: $0), now: clock, today: today, newID: ids.next) }
        try make { try $0.edit(.reps, of: try row(0, of: total.key, in: $0), to: "40", newID: ids.next) }
        try make { try $0.finishTimedSet(now: clock, today: today, newID: ids.next) }
        try make { try $0.addSet(to: total.key, on: day, newID: ids.next) }
        try make { try $0.startSet(try row(1, of: total.key, in: $0), now: clock, today: today, newID: ids.next) }
        try make { try $0.finishTimedSet(now: clock, today: today, newID: ids.next) }
        try make { $0.endRest(now: clock) }
        try make { try $0.startNextSet(on: day, now: clock, today: today, newID: ids.next) }
        try make { $0.cancelTimer(); return LiftEffect() }
        try make { try $0.addExercise(named: "Face Pulls", sets: 2, reps: "12", on: day, newID: ids.next) }
        let added = try XCTUnwrap(host.session.book.days[day]?.added.first)
        try make { try $0.startSet(try row(0, of: added.key, in: $0), now: clock, today: today, newID: ids.next) }
        try make { try $0.finishTimedSet(now: clock, today: today, newID: ids.next) }
        try make { $0.setRestGoal(seconds: 90) }
        try make { try $0.startSet(try row(1, of: "p3", in: $0), now: clock, today: today, newID: ids.next) }
        try make { try $0.removeSet(try row(1, of: "p3", in: $0), newID: ids.next) }

        XCTAssertEqual(host.restarted.book.sets(of: try repTotal(in: host.restarted), on: day).map(\.done), [true, true])
        XCTAssertEqual(host.restarted.book.settings.restSeconds, 90)
    }
}
