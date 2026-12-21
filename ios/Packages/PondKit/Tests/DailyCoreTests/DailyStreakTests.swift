import XCTest
import PondCore
@testable import DailyCore

final class DailyStreakTests: XCTestCase {
    private let both = DailySide.revealed(Fixture.post())

    /// Days on which both posted, plus days only one did.
    private func history(both: [DayStamp], mineOnly: [DayStamp] = [], theirsOnly: [DayStamp] = []) -> [DailyDay] {
        both.map { DailyDay(day: $0, mine: self.both, theirs: self.both) }
            + mineOnly.map { DailyDay(day: $0, mine: self.both, theirs: .missing) }
            + theirsOnly.map { DailyDay(day: $0, mine: .missing, theirs: .sealed) }
    }

    private func run(from first: DayStamp, count: Int) -> [DayStamp] {
        (0..<count).map { first.adding(days: $0) }
    }

    func testNoHistoryIsNoStreak() {
        XCTAssertEqual(DailyHistory.streak(in: [], openDay: day(2026, 12, 20)), 0)
    }

    func testDaysInARowEndingWithTheOpenRoundAllCount() {
        let days = history(both: run(from: day(2026, 12, 18), count: 3))
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(2026, 12, 20)), 3)
    }

    func testAnOpenRoundNotYetCompleteNeitherCountsNorBreaksTheStreak() {
        let through19th = run(from: day(2026, 12, 17), count: 3)
        XCTAssertEqual(DailyHistory.streak(in: history(both: through19th), openDay: day(2026, 12, 20)), 3, "nobody posted yet today")
        XCTAssertEqual(
            DailyHistory.streak(in: history(both: through19th, mineOnly: [day(2026, 12, 20)]), openDay: day(2026, 12, 20)), 3,
            "I posted, my partner still can"
        )
        XCTAssertEqual(
            DailyHistory.streak(in: history(both: through19th, theirsOnly: [day(2026, 12, 20)]), openDay: day(2026, 12, 20)), 3
        )
    }

    func testAClosedRoundEitherOfUsMissedEndsTheStreak() {
        let before = run(from: day(2026, 12, 10), count: 9)
        XCTAssertEqual(DailyHistory.streak(in: history(both: before), openDay: day(2026, 12, 20)), 0, "the 19th was missed by both")
        XCTAssertEqual(
            DailyHistory.streak(in: history(both: before, mineOnly: [day(2026, 12, 19)]), openDay: day(2026, 12, 20)), 0,
            "the 19th was missed by my partner"
        )
        XCTAssertEqual(
            DailyHistory.streak(in: history(both: before, theirsOnly: [day(2026, 12, 19)]), openDay: day(2026, 12, 20)), 0,
            "the 19th was missed by me"
        )
    }

    func testAfterAMissedDayTheNextCompleteDayStartsAgainAtOne() {
        let days = history(both: run(from: day(2026, 12, 10), count: 8) + [day(2026, 12, 19), day(2026, 12, 20)])
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(2026, 12, 20)), 2, "the 18th was missed")
        XCTAssertEqual(DailyHistory.streak(in: history(both: [day(2026, 12, 20)]), openDay: day(2026, 12, 20)), 1)
    }

    func testTheStreakRunsAcrossAYearBoundary() {
        let days = history(both: run(from: day(2026, 12, 29), count: 5))
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(2027, 1, 2)), 5)
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(2027, 1, 3)), 5, "the 3rd is still open")
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(2027, 1, 4)), 0, "the 3rd closed without both")
    }

    func testTheStreakRunsAcrossALeapDayAndBreaksIfTheLeapDayWasMissed() {
        let through = history(both: run(from: day(2028, 2, 27), count: 4))
        XCTAssertEqual(DailyHistory.streak(in: through, openDay: day(2028, 3, 1)), 4)
        let withoutLeapDay = history(both: [day(2028, 2, 27), day(2028, 2, 28), day(2028, 3, 1)])
        XCTAssertEqual(DailyHistory.streak(in: withoutLeapDay, openDay: day(2028, 3, 1)), 1)
        let notLeap = history(both: [day(2027, 2, 27), day(2027, 2, 28), day(2027, 3, 1)])
        XCTAssertEqual(DailyHistory.streak(in: notLeap, openDay: day(2027, 3, 1)), 3, "2027 has no 29 February to miss")
    }

    func testTheStreakRunsAcrossTheDaysClocksChange() {
        // 8 March and 1 November 2026 are 23 and 25 hours long in Los Angeles; a day is a day.
        let spring = history(both: run(from: day(2026, 3, 6), count: 5))
        XCTAssertEqual(DailyHistory.streak(in: spring, openDay: day(2026, 3, 10)), 5)
        let autumn = history(both: run(from: day(2026, 10, 30), count: 5))
        XCTAssertEqual(DailyHistory.streak(in: autumn, openDay: day(2026, 11, 3)), 5)
    }

    func testTheStreakFollowsRoundsNotMidnightsOnADayClocksChange() {
        // Just after midnight on 9 March the open round is still the 8th's.
        let schedule = Fixture.schedule()
        let afterMidnight = Fixture.utc(2026, 3, 9, 7, 30)
        let openDay = schedule.openRound(at: afterMidnight).day
        XCTAssertEqual(schedule.day(at: afterMidnight), day(2026, 3, 9))
        XCTAssertEqual(openDay, day(2026, 3, 8))
        let days = history(both: [day(2026, 3, 6), day(2026, 3, 7)], mineOnly: [day(2026, 3, 8)])
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: openDay), 2, "my partner can still post for the 8th")
        let afterTheMoment = schedule.openRound(at: schedule.moment(on: day(2026, 3, 9))).day
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: afterTheMoment), 0, "the 8th closed incomplete")
    }

    func testAnOpenDayThatDoesNotExistGivesAStreakWithoutATrap() {
        let days = history(both: run(from: day(9999, 12, 29), count: 3) + run(from: day(1, 1, 1), count: 2))
        for odd in Fixture.daysThatDoNotExist {
            XCTAssertEqual(DailyHistory.streak(in: [], openDay: odd), 0)
            XCTAssertGreaterThanOrEqual(DailyHistory.streak(in: days, openDay: odd), 0)
        }
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(9999, 12, 31)), 3, "the last day there is")
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(1, 1, 2)), 2, "counting back stops at the first day there is")
    }

    func testADayThatDoesNotExistIsNotCountedAsTheRealDayItWouldRunOnInto() {
        // 30 February would run on into 2 March; it must not stand in for it.
        let days = history(both: [day(2026, 3, 1), day(2026, 2, 30)])
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(2026, 3, 2)), 1)
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(2026, 3, 3)), 0)
    }

    func testASealedPostCountsAsPosted() {
        let days = [DailyDay(day: day(2026, 12, 20), mine: both, theirs: .sealed)]
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(2026, 12, 20)), 1)
    }

    func testDaysAfterTheOpenRoundAndRepeatedDaysDoNotInflateTheStreak() {
        let ahead = history(both: run(from: day(2026, 12, 19), count: 6))
        XCTAssertEqual(DailyHistory.streak(in: ahead, openDay: day(2026, 12, 20)), 2)
        let repeated = history(both: [day(2026, 12, 20), day(2026, 12, 20), day(2026, 12, 19), day(2026, 12, 19)])
        XCTAssertEqual(DailyHistory.streak(in: repeated, openDay: day(2026, 12, 20)), 2)
    }

    func testTheOrderOfTheDaysDoesNotMatter() {
        let days = history(both: run(from: day(2026, 12, 1), count: 20))
        XCTAssertEqual(DailyHistory.streak(in: days.reversed(), openDay: day(2026, 12, 20)), 20)
        XCTAssertEqual(DailyHistory.streak(in: days.shuffledDeterministically(), openDay: day(2026, 12, 20)), 20)
    }

    func testAStreakLongerThanAYearIsCounted() {
        let days = history(both: run(from: day(2025, 1, 1), count: 800))
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(2025, 1, 1).adding(days: 799)), 800)
    }

    func testTheStreakOfAssembledHistoryMatchesTheRecords() {
        let keys = run(from: day(2026, 12, 15), count: 6).map(Daily.key(for:))
        let mine = keys.map { DailyPostEntry(key: $0, post: Fixture.post()) }
        let theirs = keys.dropFirst(2).map { DailyPostEntry(key: $0, post: Fixture.post()) }
        let days = DailyHistory.days(mine: mine, theirs: theirs, through: day(2026, 12, 20))
        XCTAssertEqual(DailyHistory.streak(in: days, openDay: day(2026, 12, 20)), 4)
    }
}

private extension Array {
    /// A fixed reordering, so the test does not depend on a random source.
    func shuffledDeterministically() -> [Element] {
        var generator = SeededRandom(seed: 7)
        return shuffled(using: &generator)
    }
}
