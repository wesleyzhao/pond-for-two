import XCTest
@testable import LiftCore

/// The timer as a value: what it points at, when its rest is over, when it is forgotten.
final class LiftTimerTests: XCTestCase {
    private let ref = SetRef(day: DayKey(week: 0, day: 0), exercise: "p3", set: "p3.s0")
    private let start = 1_797_872_400_000

    private var timed: TimedSet { TimedSet(start: start, set: ref, label: "Squat · set 1") }

    func testTheRestGoalIsTheStartOfTheRestPlusTheGoal() {
        XCTAssertEqual(LiftTimer.rest(timed).restGoal(restSeconds: 120), Date(timeIntervalSince1970: 1_797_872_520))
        XCTAssertEqual(LiftTimer.rest(timed).restGoal(restSeconds: 1), Date(timeIntervalSince1970: 1_797_872_401))
    }

    func testThereIsNoRestGoalUnlessARestIsRunning() {
        XCTAssertNil(LiftTimer.idle(lastSet: nil).restGoal(restSeconds: 120))
        XCTAssertNil(LiftTimer.idle(lastSet: ref).restGoal(restSeconds: 120))
        XCTAssertNil(LiftTimer.set(timed).restGoal(restSeconds: 120))
    }

    func testAGoalOfZeroOrLessMeansNoNotification() {
        XCTAssertNil(LiftTimer.rest(timed).restGoal(restSeconds: 0))
        XCTAssertNil(LiftTimer.rest(timed).restGoal(restSeconds: -60))
    }

    func testTheRestGoalFollowsTheSessionFromTickToNextSet() throws {
        var session = LiftSession(book: LiftBook(program: try Fixtures.program(.full), settings: LiftSettings(restSeconds: 90)))
        let ids = IDs()
        let now = LiftClock.date(start)
        XCTAssertNil(session.timer.restGoal(restSeconds: session.book.settings.restSeconds))
        try session.tick(ref, now: now, today: "2026-12-21", newID: ids.next)
        XCTAssertEqual(session.timer.restGoal(restSeconds: session.book.settings.restSeconds), now.addingTimeInterval(90))
        session.setRestGoal(seconds: 180)
        XCTAssertEqual(session.timer.restGoal(restSeconds: session.book.settings.restSeconds), now.addingTimeInterval(180), "changing the goal moves the instant of a rest already running")
        try session.startNextSet(on: ref.day, now: now.addingTimeInterval(60), today: "2026-12-21", newID: ids.next)
        XCTAssertNil(session.timer.restGoal(restSeconds: session.book.settings.restSeconds), "starting the next set ends the rest")
        try session.finishTimedSet(now: now.addingTimeInterval(100), today: "2026-12-21", newID: ids.next)
        XCTAssertEqual(session.timer.restGoal(restSeconds: session.book.settings.restSeconds), now.addingTimeInterval(280))
        session.endRest(now: now.addingTimeInterval(130))
        XCTAssertNil(session.timer.restGoal(restSeconds: session.book.settings.restSeconds))
    }

    func testATimerIsStaleOnlyAfterMoreThanThreeHours() {
        let threeHours = Double(LiftLimits.staleTimer) / 1000
        let began = LiftClock.date(start)
        for timer in [LiftTimer.set(timed), LiftTimer.rest(timed)] {
            XCTAssertFalse(timer.isStale(now: began))
            XCTAssertFalse(timer.isStale(now: began.addingTimeInterval(threeHours)))
            XCTAssertTrue(timer.isStale(now: began.addingTimeInterval(threeHours + 0.001)))
            XCTAssertFalse(timer.isStale(now: began.addingTimeInterval(-60)), "a clock set back does not make a timer stale")
        }
        XCTAssertFalse(LiftTimer.idle(lastSet: ref).isStale(now: began.addingTimeInterval(1_000_000)))
    }

    func testTheTimerKnowsTheSetItIsOn() {
        XCTAssertNil(LiftTimer.idle(lastSet: nil).currentSet)
        XCTAssertEqual(LiftTimer.idle(lastSet: ref).currentSet, ref)
        XCTAssertEqual(LiftTimer.set(timed).currentSet, ref)
        XCTAssertEqual(LiftTimer.rest(timed).currentSet, ref)
    }

    func testTheTimerSurvivesBeingStored() throws {
        for timer in [LiftTimer.idle(lastSet: nil), .idle(lastSet: ref), .set(timed), .rest(timed)] {
            XCTAssertEqual(try JSONDecoder().decode(LiftTimer.self, from: JSONEncoder().encode(timer)), timer)
        }
    }

    func testASetIsStoredWithItsDayAsText() throws {
        let ref = SetRef(day: DayKey(week: 3, day: 1), exercise: "p2", set: "p2.s0")
        let stored = try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(ref))
        XCTAssertEqual(stored["day"], .string("w3d1"))
        XCTAssertEqual(try stored.decoded(as: SetRef.self), ref)
        XCTAssertThrowsError(try JSON.object(["day": .string("w3"), "exercise": .string("p2"), "set": .string("x")]).decoded(as: SetRef.self))
    }

    func testInstantsAreKeptAsWholeMilliseconds() {
        XCTAssertEqual(LiftClock.milliseconds(Date(timeIntervalSince1970: 1_797_872_400.1234)), 1_797_872_400_123)
        XCTAssertEqual(LiftClock.milliseconds(Date(timeIntervalSince1970: 0.0006)), 1)
        XCTAssertEqual(LiftClock.milliseconds(LiftClock.date(start)), start)
        XCTAssertEqual(LiftClock.date(1500), Date(timeIntervalSince1970: 1.5))
    }
}
