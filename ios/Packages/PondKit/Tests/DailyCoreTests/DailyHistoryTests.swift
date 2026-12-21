import XCTest
import PondCore
import DailyCore

final class DailyHistoryTests: XCTestCase {
    private let openDay = day(2026, 12, 20)

    private func entry(_ key: String, _ post: DailyPost? = Fixture.post()) -> DailyPostEntry {
        DailyPostEntry(key: key, post: post)
    }

    private func days(mine: [DailyPostEntry], theirs: [DailyPostEntry], through: DayStamp? = nil) -> [DailyDay] {
        DailyHistory.days(mine: mine, theirs: theirs, through: through ?? openDay)
    }

    func testNoPostsGiveNoDays() {
        XCTAssertEqual(days(mine: [], theirs: []), [])
    }

    func testDaysComeNewestFirstWhateverOrderTheRecordsArriveIn() {
        let history = days(
            mine: [entry("2026-12-18"), entry("2026-12-20"), entry("2026-11-30")],
            theirs: [entry("2026-12-19"), entry("2026-12-01"), entry("2026-12-18")]
        )
        XCTAssertEqual(
            history.map(\.day),
            [day(2026, 12, 20), day(2026, 12, 19), day(2026, 12, 18), day(2026, 12, 1), day(2026, 11, 30)]
        )
    }

    func testADayKnowsWhoPosted() {
        let mine = Fixture.post()
        let theirs = Fixture.post(lateBy: 4000)
        let theDayBefore = Fixture.post()
        let history = days(
            mine: [entry("2026-12-20", mine), entry("2026-12-19", theDayBefore)],
            theirs: [entry("2026-12-20", theirs), entry("2026-12-18", nil)]
        )
        XCTAssertEqual(history.map(\.status), [.both, .mineOnly, .theirsOnly])
        XCTAssertEqual(history.map(\.mine), [.revealed(mine), .revealed(theDayBefore), .missing])
        XCTAssertEqual(history.map(\.theirs), [.revealed(theirs), .missing, .sealed])
        XCTAssertEqual(history.map(\.id), history.map(\.day))
    }

    func testAMissedDayKeepsThePartnersPhotoSealedEvenIfItsContentArrived() {
        let history = days(mine: [], theirs: [entry("2026-12-19", Fixture.post(caption: "you should not read this"))])
        XCTAssertEqual(history, [DailyDay(day: day(2026, 12, 19), mine: .missing, theirs: .sealed)])
        XCTAssertEqual(history.map(\.theirs.post), [nil])
        XCTAssertEqual(history.map(\.theirs.hasPosted), [true])
    }

    func testAPartnersSealedPostNextToMineStillMakesTheDayComplete() {
        let history = days(mine: [entry("2026-12-19")], theirs: [entry("2026-12-19", nil)])
        XCTAssertEqual(history.map(\.status), [.both])
        XCTAssertEqual(history.map(\.theirs), [.sealed], "posted, not yet delivered to this phone")
    }

    func testRecordsWhoseKeyIsNotADayAreLeftOut() {
        let history = days(
            mine: [entry("window"), entry("2026-02-30"), entry("2026-12-19T10:00:00Z"), entry(""), entry("2026-12-18")],
            theirs: [entry("2026-12-1"), entry("../2026-12-17"), entry("9999-99-99")]
        )
        XCTAssertEqual(history.map(\.day), [day(2026, 12, 18)])
    }

    func testRecordsForDaysAfterTheOpenRoundAreLeftOut() {
        let history = days(mine: [entry("2026-12-20"), entry("2026-12-21")], theirs: [entry("2027-06-01"), entry("9999-12-31")])
        XCTAssertEqual(history.map(\.day), [day(2026, 12, 20)])
    }

    func testTwoRecordsForOneDayCountOnceAndTheEarlierReadableOneWins() {
        let first = Fixture.post(takenAt: Fixture.utc(2026, 12, 19, 20))
        let second = Fixture.post(takenAt: Fixture.utc(2026, 12, 19, 23))
        for order in [[entry("2026-12-19", second), entry("2026-12-19", first)], [entry("2026-12-19", first), entry("2026-12-19", second)]] {
            let history = days(mine: order, theirs: [])
            XCTAssertEqual(history.map(\.mine), [.revealed(first)], "one day, with the earlier photo")
        }
        let sealedAndReadable = days(mine: [entry("2026-12-19")], theirs: [entry("2026-12-19", nil), entry("2026-12-19", first), entry("2026-12-19", nil)])
        XCTAssertEqual(sealedAndReadable.map(\.theirs), [.revealed(first)], "a readable record wins over a sealed one")
    }

    func testOfTwoPhotosTakenAtTheSameInstantTheSameOneWinsWhateverOrderTheyArriveIn() {
        let at = Fixture.utc(2026, 12, 19, 20)
        let low = Fixture.uuid("00000000-0000-4000-8000-000000000001")
        let high = Fixture.uuid("ffffffff-ffff-4fff-8fff-ffffffffffff")
        var newerShape = Fixture.post(back: low, front: high, takenAt: at)
        newerShape.v = 2
        // Each pair differs in one field only; the first of the pair is the one to keep.
        let pairs = [
            (Fixture.post(back: low, front: high, takenAt: at), newerShape),
            (Fixture.post(back: low, front: high, takenAt: at), Fixture.post(back: high, front: low, takenAt: at)),
            (Fixture.post(back: low, front: low, takenAt: at), Fixture.post(back: low, front: high, takenAt: at)),
            (Fixture.post(back: low, front: high, takenAt: at), Fixture.post(back: low, front: high, takenAt: at, lateBy: 900)),
            (Fixture.post(back: low, front: high, takenAt: at), Fixture.post(back: low, front: high, takenAt: at, caption: "x")),
        ]
        for (kept, dropped) in pairs {
            for order in [[kept, dropped], [dropped, kept]] {
                let history = days(mine: order.map { entry("2026-12-19", $0) }, theirs: [])
                XCTAssertEqual(history.map(\.mine), [.revealed(kept)])
            }
        }
    }

    func testWhichOfSeveralRecordsForOneDayWinsNeverDependsOnTheirOrder() {
        let at = Fixture.utc(2026, 12, 19, 20)
        let earliest = Fixture.post(back: Fixture.frontID, takenAt: at)
        let sameInstant = Fixture.post(back: Fixture.backID, takenAt: at)
        let later = Fixture.post(takenAt: at + 60)
        let noTime = Fixture.post(takenAt: Date(timeIntervalSince1970: .nan))
        let records = [entry("2026-12-19", earliest), entry("2026-12-19", sameInstant), entry("2026-12-19", later),
                       entry("2026-12-19", noTime), entry("2026-12-19", nil)]
        // Compared by media id: Foundation cannot print a date that is not a number, so a
        // failure that showed whole posts would end the test run instead of failing.
        // Every rotation and its reverse: each record comes first, last and in between.
        for shift in records.indices {
            let rotated = Array(records[shift...] + records[..<shift])
            for order in [rotated, rotated.reversed()] {
                let kept = days(mine: order, theirs: []).map(\.mine.post?.back)
                XCTAssertEqual(kept, [sameInstant.back], "the smaller back id of the two earliest")
            }
        }
        for order in [[noTime, later], [later, noTime]] {
            let kept = days(mine: order.map { entry("2026-12-19", $0) }, theirs: []).map(\.mine.post?.back)
            XCTAssertEqual(kept, [later.back], "a time that is not a number loses to a real one")
        }
    }

    func testPostsThatBreakTheRulesStillCountAndAreShownNormalized() {
        let hostile = Fixture.post(lateBy: .max, caption: String(repeating: "x", count: 5000))
        let history = days(mine: [entry("2026-12-19")], theirs: [entry("2026-12-19", hostile)])
        XCTAssertEqual(history.map(\.status), [.both])
        XCTAssertEqual(history.map(\.theirs.post), [hostile.normalized])
        XCTAssertEqual(history.map(\.theirs.post?.caption?.count), [140])
    }

    func testDaysAreOrderedAcrossAYearBoundaryAndALeapDay() {
        let newYear = days(
            mine: [entry("2026-12-31"), entry("2027-01-01"), entry("2026-12-30")], theirs: [entry("2027-01-02")],
            through: day(2027, 1, 2)
        )
        XCTAssertEqual(newYear.map(\.day), [day(2027, 1, 2), day(2027, 1, 1), day(2026, 12, 31), day(2026, 12, 30)])
        let leap = days(
            mine: [entry("2028-02-28"), entry("2028-03-01"), entry("2028-02-29")], theirs: [entry("2028-02-29")],
            through: day(2028, 3, 1)
        )
        XCTAssertEqual(leap.map(\.day), [day(2028, 3, 1), day(2028, 2, 29), day(2028, 2, 28)])
        XCTAssertEqual(leap.map(\.status), [.mineOnly, .both, .mineOnly])
    }

    func testAPostMadeInTheNextRoundsFirstMinutesBelongsToThatNextDay() {
        // I posted on the 19th. My partner missed that round and posted two minutes after the
        // moment of the 20th, into the round that had just opened.
        let schedule = Fixture.schedule()
        let nextMoment = schedule.moment(on: day(2026, 12, 20))
        let takenAt = nextMoment + 120
        let round = schedule.openRound(at: takenAt)
        let theirs = Fixture.post(takenAt: takenAt, lateBy: round.lateBy(takenAt: takenAt))
        let history = days(mine: [entry("2026-12-19")], theirs: [entry(Daily.key(for: round.day), theirs)])

        XCTAssertEqual(round.day, day(2026, 12, 20))
        XCTAssertEqual(theirs.lateness, .onTime)
        XCTAssertEqual(history.map(\.status), [.theirsOnly, .mineOnly], "the 19th stays incomplete")
        XCTAssertEqual(DailyHistory.streak(in: history, openDay: day(2026, 12, 20)), 0)
    }

    func testAPostKeyedToItsDayCountsForThatDayHoweverLateItWasTaken() {
        // Taken a minute after the round closed, on a phone that still thought it open.
        let schedule = Fixture.schedule()
        let closed = schedule.round(on: day(2026, 12, 19))
        let theirs = Fixture.post(takenAt: closed.closesAt + 60, lateBy: closed.lateBy(takenAt: closed.closesAt + 60))
        let history = days(mine: [entry("2026-12-19")], theirs: [entry("2026-12-19", theirs)])
        XCTAssertEqual(history.map(\.status), [.both])
    }
}
