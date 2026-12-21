import Foundation
import XCTest
import PondCore
@testable import DailyCore

/// The pure rules behind Ripple's screens: phases, the root's board, the numbers, the camera's
/// steps and the words, each from values written out by hand.
final class DailyScreenTests: XCTestCase {
    private let schedule = Fixture.schedule()
    private let sunday = day(2026, 12, 20)

    private var round: DailyRound { schedule.round(on: sunday) }

    private func entry(_ day: DayStamp, _ post: DailyPost?) -> DailyPostEntry {
        DailyPostEntry(key: Daily.key(for: day), post: post)
    }

    // MARK: Phase

    func testEachPhaseOfARound() {
        let open = round.opensAt.addingTimeInterval(60)
        let closed = round.closesAt.addingTimeInterval(1)
        let mine = Fixture.post(takenAt: open)
        let theirs = Fixture.post(takenAt: open)
        let at = open.addingTimeInterval(-10)
        XCTAssertEqual(DailyPhase.of(round, at: open, mine: nil, delivery: nil, theirs: .missing), .due(partner: .nothing))
        XCTAssertEqual(DailyPhase.of(round, at: open, mine: nil, delivery: nil, theirs: .sealed, partnerPostedAt: at), .due(partner: .posted(at: at)))
        XCTAssertEqual(DailyPhase.of(round, at: open, mine: nil, delivery: nil, theirs: .revealed(theirs)), .due(partner: .posted(at: nil)),
                       "a revealed post without one of yours shows nothing of it")
        XCTAssertEqual(DailyPhase.of(round, at: open, mine: mine, delivery: .sending, theirs: .sealed), .sending(mine: mine, delivery: .sending, partner: .posted(at: nil)))
        XCTAssertEqual(DailyPhase.of(round, at: closed, mine: mine, delivery: .waitingForNetwork, theirs: .missing),
                       .sending(mine: mine, delivery: .waitingForNetwork, partner: .nothing), "a late send waits whatever the time")
        XCTAssertEqual(DailyPhase.of(round, at: open, mine: mine, delivery: nil, theirs: .missing), .waiting(mine: mine))
        XCTAssertEqual(DailyPhase.of(round, at: open, mine: mine, delivery: nil, theirs: .revealed(theirs)), .together(mine: mine, theirs: theirs))
        XCTAssertEqual(DailyPhase.of(round, at: closed, mine: mine, delivery: nil, theirs: .missing), .onlyMine(mine: mine))
        XCTAssertEqual(DailyPhase.of(round, at: closed, mine: mine, delivery: nil, theirs: .sealed), .waiting(mine: mine),
                       "a sealed post next to a delivered one unlocks at the next sync")
        XCTAssertEqual(DailyPhase.of(round, at: closed, mine: nil, delivery: nil, theirs: .sealed), .missed(partner: .posted(at: nil)))
        XCTAssertEqual(DailyPhase.of(round, at: closed, mine: nil, delivery: nil, theirs: .missing), .missed(partner: .nothing))
        XCTAssertEqual(DailyPhase.of(round, at: round.opensAt.addingTimeInterval(-1), mine: nil, delivery: nil, theirs: .missing), .notARound)
        let empty = DailyRound(day: sunday, opensAt: round.opensAt, closesAt: round.opensAt)
        XCTAssertEqual(DailyPhase.of(empty, at: round.opensAt, mine: nil, delivery: nil, theirs: .missing), .notARound,
                       "a round that never opens is nobody's miss")
    }

    func testAPhaseShowsPostsInTheirNormalizedForm() {
        let messy = Fixture.post(lateBy: 12, caption: "  hi  ")
        let phase = DailyPhase.of(round, at: round.opensAt, mine: messy, delivery: nil, theirs: .missing)
        XCTAssertEqual(phase.mine?.caption, "hi")
        XCTAssertEqual(phase.mine?.lateBy, 0)
    }

    // MARK: Board

    func testBeforeTheFirstRoundTheBoardHasNoPairAndNoGaps() {
        let now = schedule.moment(on: sunday).addingTimeInterval(-3600)
        let board = DailyBoard.make(now: now, schedule: schedule, ledger: DailyLedger(), firstDay: sunday)
        XCTAssertEqual(board.lead, .firstRoundAhead)
        XCTAssertNil(board.shown)
        XCTAssertEqual(board.week.map(\.day.day), Array(14...20), "the seven days that end with Sunday the 20th")
        XCTAssertEqual(board.week.last?.mark, .ahead, "today's moment is still ahead")
    }

    func testWithoutARecordTheNextRoundIsTheFirst() {
        let now = schedule.moment(on: sunday).addingTimeInterval(60)
        XCTAssertEqual(DailyBoard.firstDay(nil, now: now, schedule: schedule, ledger: DailyLedger()), day(2026, 12, 21))
        let earlier = DailyLedger(theirs: [entry(day(2026, 12, 3), nil)])
        XCTAssertEqual(DailyBoard.firstDay(sunday, now: now, schedule: schedule, ledger: earlier), day(2026, 12, 3),
                       "a post before the recorded start moves it back")
    }

    func testTheBoardShowsTodayOrYesterdaysOpenRound() {
        let first = day(2026, 12, 1)
        let afterMoment = schedule.moment(on: sunday).addingTimeInterval(60)
        let today = DailyBoard.make(now: afterMoment, schedule: schedule, ledger: DailyLedger(), firstDay: first)
        XCTAssertEqual(today.lead, .today)
        XCTAssertEqual(today.shown?.day, sunday)
        XCTAssertEqual(today.week.last?.mark, .underway)

        // Just after midnight on Monday: Sunday's round is still open.
        let monday = WallClock.instant(day: day(2026, 12, 21), minute: 5, in: Fixture.losAngeles)
        let early = DailyBoard.make(now: monday, schedule: schedule, ledger: DailyLedger(), firstDay: first)
        XCTAssertEqual(early.lead, .beforeTodaysMoment)
        XCTAssertEqual(early.shown?.day, sunday)
        XCTAssertEqual(early.shown?.phase, .due(partner: .nothing))
        XCTAssertEqual(early.today, day(2026, 12, 21))
        XCTAssertEqual(early.week.map(\.day.day), Array(15...21), "today, Monday, is last")
        XCTAssertEqual(early.week.map(\.mark)[5], .underway, "Sunday's round is open, nobody posted")
        XCTAssertEqual(early.week.map(\.mark)[6], .ahead, "Monday's has not opened")
        XCTAssertEqual(early.week.map(\.mark)[0..<5].allSatisfy { $0 == .neither }, true, "the days before, nobody posted")
    }

    func testTheRunCountsDeliveredPostsOnlySoTodayCountsOnceYoursArrives() {
        let now = schedule.moment(on: sunday).addingTimeInterval(60)
        let saturday = day(2026, 12, 19)
        var ledger = DailyLedger(
            mine: [entry(saturday, Fixture.post()), entry(sunday, Fixture.post())],
            pending: [sunday],
            theirs: [entry(saturday, Fixture.post()), entry(sunday, Fixture.post())]
        )
        let sending = DailyBoard.make(now: now, schedule: schedule, ledger: ledger, firstDay: saturday)
        XCTAssertEqual(sending.streak, 1)
        guard case .sending(_, .sending, .posted)? = sending.shown?.phase else { return XCTFail("sending, partner posted") }
        XCTAssertEqual(sending.week.first { $0.day == sunday }?.mark, .both, "the strip shows what is on the phone")

        ledger.isOffline = true
        guard case .sending(_, .waitingForNetwork, _)? = DailyBoard.make(now: now, schedule: schedule, ledger: ledger, firstDay: saturday).shown?.phase
        else { return XCTFail("offline") }

        ledger.pending = []
        let delivered = DailyBoard.make(now: now, schedule: schedule, ledger: ledger, firstDay: saturday)
        XCTAssertEqual(delivered.streak, 2)
        guard case .together? = delivered.shown?.phase else { return XCTFail("together") }
    }

    func testARefusedPostIsNotSentAndCountsForNothingElse() {
        let now = schedule.moment(on: sunday).addingTimeInterval(60)
        let refused = Fixture.post()
        let ledger = DailyLedger(notSent: [sunday: refused], theirs: [entry(sunday, nil)])
        let board = DailyBoard.make(now: now, schedule: schedule, ledger: ledger, firstDay: sunday)
        XCTAssertEqual(board.shown?.phase, .sending(mine: refused, delivery: .notSent, partner: .posted(at: nil)))
        XCTAssertEqual(board.week.first { $0.day == sunday }?.mark, .both, "its photo is still on the phone, so the cell shows it")
        XCTAssertEqual(board.streak, 0, "it counts for nothing else")

        let alone = DailyBoard.make(now: now, schedule: schedule, ledger: DailyLedger(notSent: [sunday: refused], spaceFull: [sunday]), firstDay: sunday)
        XCTAssertEqual(alone.shown?.phase, .sending(mine: refused, delivery: .spaceFull, partner: .nothing))
        XCTAssertEqual(alone.week.last?.mark, .mineOnly, "a post parked for a full space is yours alone, not an empty day")
    }

    func testOnADayYouMissedThePartnersOnTimeShowsOnlyWhenTheirArrivalProvesIt() {
        let words = DailyWords(partner: "Miles", zone: Fixture.losAngeles)
        let missed = DailyPhase.missed(partner: .posted(at: nil))
        func view(_ at: Date?) -> DailyRoundView { DailyRoundView(round: round, phase: missed, partnerPostedAt: at) }
        XCTAssertEqual(words.timings(for: view(round.opensAt.addingTimeInterval(4 * 60))).theirs, .onTime,
                       "it reached the server within the five minutes, so it was taken in them")
        XCTAssertEqual(words.timings(for: view(round.onTimeUntil)).theirs, .onTime)
        XCTAssertEqual(words.timings(for: view(round.onTimeUntil.addingTimeInterval(1))).theirs, .hidden,
                       "a later arrival does not say how late the photo was: that is in the sealed body")
        XCTAssertEqual(words.timings(for: view(nil)).theirs, .hidden)
        XCTAssertEqual(words.timings(for: view(round.opensAt)).mine, .hidden, "you did not post")
        let nobody = DailyRoundView(round: round, phase: .missed(partner: .nothing), partnerPostedAt: round.opensAt)
        XCTAssertEqual(words.timings(for: nobody).theirs, .hidden)
        let due = DailyRoundView(round: round, phase: .due(partner: .posted(at: round.opensAt)), partnerPostedAt: round.opensAt)
        XCTAssertEqual(words.timings(for: due).theirs, .hidden, "while yours can still come, nothing is said under theirs")
    }

    func testAPastDayBeforeTheFirstIsNotARoundAndAMissedDayIsMissed() {
        let now = schedule.moment(on: sunday).addingTimeInterval(60)
        let before = DailyBoard.roundView(day(2026, 12, 3), at: now, schedule: schedule, ledger: DailyLedger(), firstDay: day(2026, 12, 10))
        XCTAssertEqual(before.phase, .notARound)
        let missed = DailyBoard.roundView(day(2026, 12, 12), at: now, schedule: schedule, ledger: DailyLedger(), firstDay: day(2026, 12, 10))
        XCTAssertEqual(missed.phase, .missed(partner: .nothing))
    }

    func testAPostOfYoursThisBuildCannotReadCountsAsPostedAndSaysSo() {
        let now = schedule.moment(on: sunday).addingTimeInterval(60)
        let ledger = DailyLedger(mine: [entry(sunday, nil)])
        let view = DailyBoard.roundView(sunday, at: now, schedule: schedule, ledger: ledger, firstDay: sunday)
        XCTAssertEqual(view.phase, .onlyMine(mine: DailyBoard.unreadable))
        XCTAssertEqual(DailyWords(partner: "Miles", zone: Fixture.losAngeles).halves(for: view, at: now).mine, .needsUpdate)
    }

    // MARK: Numbers

    func testTheLongestRunAndTheDaysTogether() {
        let both: [DayStamp] = [day(2026, 11, 29), day(2026, 11, 30), day(2026, 12, 1), day(2026, 12, 5), day(2026, 12, 19), day(2026, 12, 20)]
        let days = both.map { DailyDay(day: $0, mine: .revealed(Fixture.post()), theirs: .sealed) }
            + [DailyDay(day: day(2026, 12, 6), mine: .revealed(Fixture.post()), theirs: .missing)]
        let stats = DailyStats(days: days, openDay: sunday)
        XCTAssertEqual(stats, DailyStats(streak: 2, longestRun: 3, bothPosted: 6))
        XCTAssertEqual(DailyStats.together(in: DailyMonthID(year: 2026, month: 12)!, days: days, openDay: sunday), 4)
        XCTAssertEqual(DailyStats(days: [], openDay: sunday), DailyStats(streak: 0, longestRun: 0, bothPosted: 0))
    }

    func testTheHistoryGridMarksDaysBeforeTheFirstAndTheOpenRound() throws {
        let december = try XCTUnwrap(DailyMonthID(year: 2026, month: 12))
        let days = [DailyDay(day: day(2026, 12, 12), mine: .revealed(Fixture.post()), theirs: .sealed)]
        let month = DailyMonth(december, days: days, openDay: sunday, firstDay: day(2026, 12, 10), calendar: Fixture.gregorian(in: Fixture.utc))
        let marks = Dictionary(uniqueKeysWithValues: month.weeks.flatMap { $0 }.compactMap { $0 }.map { ($0.day.day, $0.mark) })
        XCTAssertEqual(marks[9], .notARound)
        XCTAssertEqual(marks[10], .neither)
        XCTAssertEqual(marks[12], .both)
        XCTAssertEqual(marks[20], .underway)
        XCTAssertEqual(marks[21], .ahead)
        XCTAssertTrue(DailyMonth.Mark.notARound.isNumberOnly)
        XCTAssertFalse(DailyMonth.Mark.neither.isNumberOnly)
    }

    // MARK: Camera

    func testTheCameraTakesTheBackThenTheFrontThenReviews() {
        var capture = DailyCapture()
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        capture.captured(Data([1]), at: at)
        XCTAssertEqual(capture.step, .front)
        capture.captured(Data([2]), at: at.addingTimeInterval(1))
        XCTAssertEqual(capture.step, .review)
        XCTAssertEqual(capture.takenAt, at, "the post's time is the back photo's")
        capture.captured(Data([3]), at: at)
        XCTAssertEqual(capture.front, Data([2]), "a third photo changes nothing")
        XCTAssertTrue(capture.isReady)
        capture.retake()
        XCTAssertEqual(capture.step, .back)
        XCTAssertNil(capture.back)
        XCTAssertFalse(capture.isReady)
    }

    func testAPostOnItsWayNamesItsTwoUploadsInLowerCase() throws {
        let back = Fixture.uuid("ABCDEF01-2345-4678-89AB-CDEF01234567")
        let post = Fixture.post(back: back, front: Fixture.frontID)
        let leaving = DailyOutgoing(day: sunday, post: post, back: Data([1]), front: Data([2]), contentType: "image/jpeg")
        XCTAssertEqual(leaving.attachments.map(\.id), ["abcdef01-2345-4678-89ab-cdef01234567", "22222222-2222-4222-8222-222222222222"])
        let json = try Fixture.json(post)
        XCTAssertTrue(json.contains("\"back\":\"abcdef01-2345-4678-89ab-cdef01234567\""), json)
        XCTAssertEqual(try Fixture.decode(DailyPost.self, json).back, back, "and reads back as the same id")
        let value = try JSONValue(encoding: post)
        XCTAssertTrue(value.mentions(leaving.attachments[0].id), "the records layer finds the photo in the value")
    }

    func testTheStartIsTheNextRoundsDay() {
        let before = schedule.moment(on: sunday).addingTimeInterval(-60)
        let after = schedule.moment(on: sunday).addingTimeInterval(60)
        XCTAssertEqual(DailyStart.next(at: before, schedule: schedule).firstDay, sunday)
        XCTAssertEqual(DailyStart.next(at: after, schedule: schedule).firstDay, day(2026, 12, 21))
        XCTAssertEqual(try Fixture.json(DailyStart(day: sunday)), #"{"day":"2026-12-20"}"#)
    }
}
