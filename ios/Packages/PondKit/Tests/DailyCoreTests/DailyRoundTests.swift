import XCTest
import PondCore
@testable import DailyCore

final class DailyRoundTests: XCTestCase {
    private let schedule = Fixture.schedule()

    func testARoundOpensAtItsDaysMomentAndClosesAtTheNextDays() {
        let round = schedule.round(on: day(2026, 12, 20))
        XCTAssertEqual(round.day, day(2026, 12, 20))
        XCTAssertEqual(round.opensAt, schedule.moment(on: day(2026, 12, 20)))
        XCTAssertEqual(round.closesAt, schedule.moment(on: day(2026, 12, 21)))
        XCTAssertEqual(
            schedule.moment(on: day(2026, 12, 20)),
            DailyMoment.instant(space: Fixture.space, day: day(2026, 12, 20), window: DailyWindow(), zone: Fixture.losAngeles)
        )
    }

    func testARoundIsOpenFromItsFirstInstantUpToButNotIncludingItsLast() {
        let round = schedule.round(on: day(2026, 12, 20))
        XCTAssertFalse(round.isOpen(at: round.opensAt - 0.001))
        XCTAssertTrue(round.isOpen(at: round.opensAt))
        XCTAssertTrue(round.isOpen(at: round.closesAt - 0.001))
        XCTAssertFalse(round.isOpen(at: round.closesAt))
    }

    func testAtTheMomentTodaysRoundIsOpenAndTheInstantBeforeItYesterdaysStillIs() {
        let moment = schedule.moment(on: day(2026, 12, 20))
        XCTAssertEqual(schedule.openRound(at: moment).day, day(2026, 12, 20))
        XCTAssertEqual(schedule.openRound(at: moment + 3600).day, day(2026, 12, 20))
        let before = schedule.openRound(at: moment - 1)
        XCTAssertEqual(before.day, day(2026, 12, 19))
        XCTAssertEqual(before.closesAt, moment, "yesterday's round closes when today's opens")
    }

    func testAfterMidnightAndBeforeTheMomentTheOpenRoundIsStillYesterdays() {
        // 00:30 on New Year's Day in Los Angeles: the round of 31 December is still open.
        let afterMidnight = Fixture.utc(2027, 1, 1, 8, 30)
        XCTAssertEqual(schedule.day(at: afterMidnight), day(2027, 1, 1))
        let round = schedule.openRound(at: afterMidnight)
        XCTAssertEqual(round.day, day(2026, 12, 31))
        XCTAssertEqual(round.closesAt, schedule.moment(on: day(2027, 1, 1)))
    }

    func testExactlyOneRoundIsOpenAtEveryInstantAndEachClosesWhenTheNextOpens() {
        let midnightChanges = [Fixture.zone("America/Havana"), Fixture.zone("Africa/Cairo"), Fixture.zone("America/Santiago")]
        for zone in [Fixture.losAngeles, Fixture.lordHowe, Fixture.kiritimati, Fixture.london] + midnightChanges {
            for window in [DailyWindow(), DailyWindow(start: 0, end: 1440), DailyWindow(start: 0, end: 240)] {
                let schedule = Fixture.schedule(window: window, zone: zone)
                var stamp = day(2026, 1, 1)
                while stamp < day(2027, 2, 1) {
                    let round = schedule.round(on: stamp)
                    XCTAssertLessThan(round.opensAt, round.closesAt, "\(zone.identifier) \(stamp)")
                    XCTAssertEqual(round.closesAt, schedule.round(on: stamp.adding(days: 1)).opensAt)
                    stamp = stamp.adding(days: 1)
                }
                var instant = Fixture.utc(2026, 2, 1, 0, 0, 7)
                while instant < Fixture.utc(2027, 1, 15) {
                    let round = schedule.openRound(at: instant)
                    XCTAssertTrue(round.isOpen(at: instant), "\(zone.identifier) \(instant)")
                    instant += 37 * 60 + 11
                }
            }
        }
    }

    func testADayThatDoesNotExistGetsAMomentAndARoundWithoutATrap() {
        for odd in Fixture.daysThatDoNotExist {
            let round = schedule.round(on: odd)
            XCTAssertEqual(round.day, odd)
            XCTAssertEqual(round.opensAt, schedule.moment(on: odd))
            XCTAssertLessThanOrEqual(round.opensAt, round.closesAt, "\(odd.year) \(odd.month) \(odd.day)")
            XCTAssertTrue((1...9999).contains(schedule.day(at: round.opensAt).year))
        }
        XCTAssertEqual(schedule.day(at: schedule.moment(on: day(.max, 1, 1))), day(9999, 1, 1))
        XCTAssertEqual(schedule.day(at: schedule.moment(on: day(2026, .max, 1))), day(2026, 12, 1))
        XCTAssertEqual(schedule.day(at: schedule.moment(on: day(2026, 2, 30))), day(2026, 3, 2), "the nearest day there is")
    }

    func testAnInstantOutsideTheCalendarHasNoOpenRoundAndDoesNotTrap() {
        for instant in [Date(timeIntervalSince1970: 1e18), Date(timeIntervalSince1970: -1e18), Date(timeIntervalSince1970: .infinity)] {
            let round = schedule.openRound(at: instant)
            XCTAssertFalse(round.isOpen(at: instant))
            XCTAssertLessThanOrEqual(round.opensAt, round.closesAt)
        }
        XCTAssertEqual(schedule.openRound(at: Date(timeIntervalSince1970: 1e18)).day, day(9999, 12, 31))
        XCTAssertEqual(schedule.openRound(at: Date(timeIntervalSince1970: -1e18)).day, day(1, 1, 1))
    }

    func testTheDayIsTheSpacesDayWhereverThePhoneIs() {
        // 20 December, 18:00 in Los Angeles is already the 21st in Kolkata and on Kiritimati.
        let instant = Fixture.utc(2026, 12, 21, 2)
        XCTAssertEqual(Fixture.schedule(zone: Fixture.losAngeles).day(at: instant), day(2026, 12, 20))
        XCTAssertEqual(Fixture.schedule(zone: Fixture.kolkata).day(at: instant), day(2026, 12, 21))
        XCTAssertEqual(Fixture.schedule(zone: Fixture.kiritimati).day(at: instant), day(2026, 12, 21))
    }

    func testARoundThatSpansAClockChangeIsAnHourShorterOrLongerOnTheClockNotInItsDays() {
        // A window of one hour keeps both moments close to 12:00, so the length is easy to bound.
        let noon = Fixture.schedule(window: DailyWindow(start: 720, end: 780))
        let springForward = noon.round(on: day(2026, 3, 7))
        let fallBack = noon.round(on: day(2026, 10, 31))
        let ordinary = noon.round(on: day(2026, 6, 10))
        let length = { (round: DailyRound) in round.closesAt.timeIntervalSince(round.opensAt) / 3600 }
        XCTAssertTrue((22.0...24.0).contains(length(springForward)), "\(length(springForward))")
        XCTAssertTrue((24.0...26.0).contains(length(fallBack)), "\(length(fallBack))")
        XCTAssertTrue((23.0...25.0).contains(length(ordinary)), "\(length(ordinary))")
        XCTAssertEqual(Fixture.wallClock(at: springForward.closesAt, in: Fixture.losAngeles).day, day(2026, 3, 8))
        XCTAssertEqual(Fixture.wallClock(at: fallBack.closesAt, in: Fixture.losAngeles).day, day(2026, 11, 1))
    }

    func testNoRoundIsLongerThanTheStatedLongestDuration() {
        let widest = Fixture.schedule(window: DailyWindow(start: 0, end: 1440))
        var longest: TimeInterval = 0
        var stamp = day(2026, 1, 1)
        while stamp < day(2031, 1, 1) {
            let round = widest.round(on: stamp)
            longest = max(longest, round.closesAt.timeIntervalSince(round.opensAt))
            stamp = stamp.adding(days: 1)
        }
        XCTAssertLessThanOrEqual(longest, TimeInterval(DailyRound.longestDuration))
        XCTAssertGreaterThan(longest, 40 * 3600, "five years of the widest window come close to the bound")
        XCTAssertEqual(DailyRound.longestDuration, 180_000)
    }

    func testAPhotoWithinFiveMinutesOfTheMomentIsOnTime() {
        let round = schedule.round(on: day(2026, 12, 20))
        XCTAssertEqual(DailyRound.onTimeGrace, 300)
        XCTAssertEqual(round.onTimeUntil, round.opensAt + 300)
        XCTAssertEqual(round.lateBy(takenAt: round.opensAt), 0)
        XCTAssertEqual(round.lateBy(takenAt: round.opensAt + 299), 0)
        XCTAssertEqual(round.lateBy(takenAt: round.opensAt + 300), 0, "exactly five minutes is on time")
        XCTAssertEqual(round.lateBy(takenAt: round.opensAt + 300.9), 0, "fractions of a second do not make a post late")
    }

    func testALaterPhotoStoresTheWholeSecondsSinceTheMoment() {
        let round = schedule.round(on: day(2026, 12, 20))
        XCTAssertEqual(round.lateBy(takenAt: round.opensAt + 301), 301)
        XCTAssertEqual(round.lateBy(takenAt: round.opensAt + 7200.7), 7200)
        XCTAssertEqual(round.lateBy(takenAt: round.closesAt - 1), Int(round.closesAt.timeIntervalSince(round.opensAt)) - 1)
    }

    func testAPhotoStampedBeforeTheMomentOrWithNonsenseDoesNotTrap() {
        let round = schedule.round(on: day(2026, 12, 20))
        XCTAssertEqual(round.lateBy(takenAt: round.opensAt - 30), 0, "a phone whose clock runs behind")
        XCTAssertEqual(round.lateBy(takenAt: Date(timeIntervalSince1970: -1e300)), 0)
        XCTAssertEqual(round.lateBy(takenAt: Date(timeIntervalSince1970: 1e300)), .max)
        XCTAssertEqual(round.lateBy(takenAt: Date(timeIntervalSince1970: .nan)), 0)
    }
}
