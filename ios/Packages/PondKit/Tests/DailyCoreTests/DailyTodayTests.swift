import XCTest
import PondCore
import DailyCore

final class DailyTodayTests: XCTestCase {
    private let schedule = Fixture.schedule()
    private var round: DailyRound { schedule.round(on: day(2026, 12, 20)) }
    private var duringRound: Date { round.opensAt + 600 }

    private func state(
        at now: Date? = nil, mine: DailyPost? = nil, inOutbox: Bool = false, partnerPosted: Bool = false,
        theirs: DailyPost? = nil
    ) -> DailyToday {
        DailyToday.state(
            of: round, at: now ?? duringRound, mine: mine, mineIsInOutbox: inOutbox, partnerPosted: partnerPosted,
            theirs: theirs
        )
    }

    func testAnOpenRoundWithoutMyPostIsTimeToPost() {
        XCTAssertEqual(state(), .open(partnerPosted: false))
        XCTAssertEqual(state(partnerPosted: true), .open(partnerPosted: true))
    }

    func testTheRoundIsOpenFromItsFirstInstantToItsLast() {
        XCTAssertEqual(state(at: round.opensAt), .open(partnerPosted: false))
        XCTAssertEqual(state(at: round.closesAt - 0.5), .open(partnerPosted: false))
    }

    func testMyPostInTheOutboxIsSendingWhateverThePartnerDid() {
        let mine = Fixture.post()
        XCTAssertEqual(state(mine: mine, inOutbox: true), .sending)
        XCTAssertEqual(state(mine: mine, inOutbox: true, partnerPosted: true), .sending)
        XCTAssertEqual(state(mine: mine, inOutbox: true, partnerPosted: true, theirs: Fixture.post()), .sending)
    }

    func testMyStoredPostIsPostedAndThePartnersComesWithItOnceRevealed() {
        let mine = Fixture.post()
        let theirs = Fixture.post(lateBy: 7200, caption: "sorry, meeting")
        XCTAssertEqual(state(mine: mine), .posted(mine: mine, theirs: nil))
        XCTAssertEqual(state(mine: mine, partnerPosted: true), .posted(mine: mine, theirs: nil), "posted, not yet arrived")
        XCTAssertEqual(state(mine: mine, partnerPosted: true, theirs: theirs), .posted(mine: mine, theirs: theirs))
    }

    func testThePartnersPostIsNeverPassedOnBeforeIHavePosted() {
        let leaked = Fixture.post()
        XCTAssertEqual(state(theirs: leaked), .open(partnerPosted: true))
        XCTAssertEqual(state(at: round.closesAt + 1, theirs: leaked), .missed(partnerPosted: true))
        XCTAssertEqual(state(at: round.opensAt - 1, theirs: leaked), .waiting(until: round.opensAt))
    }

    func testTheOutboxFlagWithoutAPostMeansNothing() {
        XCTAssertEqual(state(inOutbox: true), .open(partnerPosted: false))
    }

    func testBeforeTheMomentTheRoundIsWaitingUntilIt() {
        XCTAssertEqual(state(at: round.opensAt - 1), .waiting(until: round.opensAt))
        XCTAssertEqual(state(at: round.opensAt - 86_400, partnerPosted: true), .waiting(until: round.opensAt))
    }

    func testAClosedRoundINeverPostedInIsMissed() {
        XCTAssertEqual(state(at: round.closesAt), .missed(partnerPosted: false))
        XCTAssertEqual(state(at: round.closesAt + 86_400 * 30, partnerPosted: true), .missed(partnerPosted: true))
    }

    func testAPostStaysPostedAfterTheRoundCloses() {
        let mine = Fixture.post()
        XCTAssertEqual(state(at: round.closesAt + 3600, mine: mine), .posted(mine: mine, theirs: nil))
        XCTAssertEqual(state(at: round.closesAt + 3600, mine: mine, inOutbox: true), .sending, "taken in time, delivered late")
    }

    func testAPostMadeOnAPhoneWhoseClockRunsBehindIsStillShown() {
        let mine = Fixture.post()
        XCTAssertEqual(state(at: round.opensAt - 20, mine: mine), .posted(mine: mine, theirs: nil))
    }

    func testPostsThatBreakTheRulesAreShownInTheirNormalizedForm() {
        let mine = Fixture.post(lateBy: -5, caption: "  hi  ")
        let theirs = Fixture.post(lateBy: .max, caption: String(repeating: "x", count: 9000))
        guard case let .posted(shownMine, shownTheirs) = state(mine: mine, theirs: theirs) else {
            return XCTFail("expected posted")
        }
        XCTAssertEqual(shownMine, mine.normalized)
        XCTAssertEqual(shownMine.caption, "hi")
        XCTAssertEqual(shownTheirs?.lateBy, DailyRound.longestDuration)
        XCTAssertEqual(shownTheirs?.caption?.count, 140)
    }

    func testTheOpenRoundGoesFromOpenToSendingToPostedOverADay() {
        // The walk the Today screen makes with the open round on 20 December.
        let moment = schedule.moment(on: day(2026, 12, 20))
        let mine = Fixture.post(takenAt: moment + 120)
        func today(at now: Date, mine: DailyPost? = nil, inOutbox: Bool = false, theirs: DailyPost? = nil) -> (DayStamp, DailyToday) {
            let open = schedule.openRound(at: now)
            let state = DailyToday.state(
                of: open, at: now, mine: mine, mineIsInOutbox: inOutbox, partnerPosted: theirs != nil, theirs: theirs
            )
            return (open.day, state)
        }
        XCTAssertEqual(today(at: moment - 60).0, day(2026, 12, 19), "before the moment yesterday's round is the open one")
        XCTAssertTrue(schedule.isBeforeTodaysMoment(moment - 60))
        XCTAssertFalse(schedule.isBeforeTodaysMoment(moment))
        XCTAssertEqual(today(at: moment).0, day(2026, 12, 20))
        XCTAssertEqual(today(at: moment).1, .open(partnerPosted: false))
        XCTAssertEqual(today(at: moment + 130, mine: mine, inOutbox: true).1, .sending)
        XCTAssertEqual(today(at: moment + 140, mine: mine).1, .posted(mine: mine, theirs: nil))
        let theirs = Fixture.post(takenAt: moment + 4000, lateBy: 4000)
        XCTAssertEqual(today(at: moment + 4100, mine: mine, theirs: theirs).1, .posted(mine: mine, theirs: theirs))
    }

    func testTodaysRoundAskedAboutBeforeItsMomentIsWaiting() {
        let moment = schedule.moment(on: day(2026, 12, 20))
        let todays = schedule.round(on: schedule.day(at: moment - 3600))
        XCTAssertEqual(
            DailyToday.state(of: todays, at: moment - 3600, mine: nil, mineIsInOutbox: false, partnerPosted: false, theirs: nil),
            .waiting(until: moment)
        )
    }
}
