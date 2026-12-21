import XCTest
import PondCore
@testable import DailyCore

/// Rounds where a zone's clock skips the end of a day, or a whole day, so that a day's moment
/// lands on the next calendar day.
final class DailySkippedMidnightTests: XCTestCase {
    /// Greenland's capital. Since 2024 its clock jumps from 23:00 on the last Saturday of
    /// March straight to 00:00 on Sunday; in 2026 that Saturday is 28 March.
    private let nuuk = Fixture.zone("America/Nuuk")
    /// Samoa moved across the date line at the end of 2011: 29 December was followed by the 31st.
    private let apia = Fixture.zone("Pacific/Apia")

    private let lastHour = DailyWindow(start: 1380, end: 1440)
    private let wholeDay = DailyWindow(start: 0, end: 1440)

    private let friday = day(2026, 3, 27)
    private let saturday = day(2026, 3, 28)
    private let sunday = day(2026, 3, 29)

    /// A couple whose window is the hour Nuuk skips. Saturday's moment is 23:53 on a clock
    /// that never shows it, which lands at 00:53 on Sunday: 01:53 UTC.
    private var lateCouple: DailySchedule {
        DailySchedule(space: "nuuk-0", window: lastHour, zone: nuuk)
    }

    /// Skips the test on a machine whose zone database does not have Greenland's 2024 rule.
    private func requireNuukSkipsTheLastHourOfSaturday() throws {
        let before = nuuk.secondsFromGMT(for: Fixture.utc(2026, 3, 29, 0, 59, 59))
        let after = nuuk.secondsFromGMT(for: Fixture.utc(2026, 3, 29, 1))
        try XCTSkipUnless(before == -7200 && after == -3600, "this machine's zone database lacks Greenland's 2024 rule")
    }

    func testAMomentInASkippedLastHourLandsOnTheNextCalendarDay() throws {
        try requireNuukSkipsTheLastHourOfSaturday()
        let moment = lateCouple.moment(on: saturday)
        XCTAssertEqual(moment, Fixture.utc(2026, 3, 29, 1, 53))
        XCTAssertEqual(lateCouple.day(at: moment), sunday, "Saturday's moment comes on Sunday's calendar day")
        XCTAssertEqual(Fixture.wallClock(at: moment, in: nuuk).minute, 53)
    }

    func testUntilThatMomentComesTheRoundBeforeItIsStillTheOpenOne() throws {
        try requireNuukSkipsTheLastHourOfSaturday()
        let moment = lateCouple.moment(on: saturday)
        // Sunday 00:34 on Nuuk's clock: neither Sunday's moment nor Saturday's has come.
        let before = Fixture.utc(2026, 3, 29, 1, 34)
        let open = lateCouple.openRound(at: before)
        XCTAssertEqual(open.day, friday)
        XCTAssertTrue(open.isOpen(at: before))
        XCTAssertEqual(open.closesAt, moment)
        XCTAssertTrue(lateCouple.isBeforeTodaysMoment(before))
        XCTAssertEqual(
            DailyToday.state(of: open, at: before, mine: nil, mineIsInOutbox: false, partnerPosted: false, theirs: nil),
            .open(partnerPosted: false), "the open round is never waiting"
        )

        XCTAssertEqual(lateCouple.openRound(at: moment - 1).day, friday)
        let afterwards = lateCouple.openRound(at: moment)
        XCTAssertEqual(afterwards.day, saturday)
        XCTAssertTrue(afterwards.isOpen(at: moment))
        XCTAssertEqual(afterwards.closesAt, lateCouple.moment(on: sunday))
    }

    func testAPlanMadeAfterMidnightStillHoldsTheMomentThatLandsLate() throws {
        try requireNuukSkipsTheLastHourOfSaturday()
        let planned = DailyNotificationPlan.plan(now: Fixture.utc(2026, 3, 29, 1, 34), schedule: lateCouple, postedDays: [])
        XCTAssertEqual(planned.first?.id, "daily.moment.2026-03-28")
        XCTAssertEqual(planned.first?.fireAt, Fixture.utc(2026, 3, 29, 1, 53))
        XCTAssertEqual(planned.filter { $0.kind == .moment }.count, 14)
    }

    func testADayWhoseMomentIsOvertakenByTheNextDaysHasARoundThatNeverOpens() {
        // In this space the dropped 30 December's moment lands on the 31st after the 31st's own.
        let schedule = DailySchedule(space: "space-1", window: DailyWindow(), zone: apia)
        let dropped = schedule.moment(on: day(2011, 12, 30))
        let next = schedule.moment(on: day(2011, 12, 31))
        XCTAssertGreaterThan(dropped, next, "the fixture: the two moments come in the wrong order")

        let before = schedule.round(on: day(2011, 12, 29))
        XCTAssertEqual(before.closesAt, next, "the round before closes at the earlier of the two")
        let overtaken = schedule.round(on: day(2011, 12, 30))
        XCTAssertEqual(overtaken.opensAt, dropped)
        XCTAssertEqual(overtaken.closesAt, dropped, "no length")
        XCTAssertFalse(overtaken.isOpen(at: dropped))
        let after = schedule.round(on: day(2011, 12, 31))
        XCTAssertEqual(after.opensAt, next)
        XCTAssertEqual(after.closesAt, schedule.moment(on: day(2012, 1, 1)))

        XCTAssertEqual(schedule.openRound(at: next - 1).day, day(2011, 12, 29))
        XCTAssertEqual(schedule.openRound(at: next).day, day(2011, 12, 31))
        XCTAssertEqual(schedule.openRound(at: dropped).day, day(2011, 12, 31))
    }

    func testTheSameHappensInNuukWhenSundaysMomentComesBeforeSaturdaysLateOne() throws {
        try requireNuukSkipsTheLastHourOfSaturday()
        // Saturday's minute is 23:44, which lands at 00:44 on Sunday; Sunday's own is 00:06.
        let schedule = DailySchedule(space: "space-295", window: wholeDay, zone: nuuk)
        let late = schedule.moment(on: saturday)
        let early = schedule.moment(on: sunday)
        XCTAssertEqual(late, Fixture.utc(2026, 3, 29, 1, 44))
        XCTAssertEqual(early, Fixture.utc(2026, 3, 29, 1, 6))

        XCTAssertEqual(schedule.round(on: friday).closesAt, early)
        XCTAssertEqual(schedule.round(on: saturday).closesAt, schedule.round(on: saturday).opensAt)
        XCTAssertEqual(schedule.openRound(at: early - 1).day, friday)
        XCTAssertEqual(schedule.openRound(at: early).day, sunday)
        XCTAssertEqual(schedule.openRound(at: late).day, sunday)
    }

    func testARoundThatNeverOpensGetsNoNotification() {
        let schedule = DailySchedule(space: "space-1", window: DailyWindow(), zone: apia)
        let now = schedule.moment(on: day(2011, 12, 29)) + 60
        let planned = DailyNotificationPlan.plan(now: now, schedule: schedule, postedDays: [])
        XCTAssertFalse(planned.contains { $0.day == day(2011, 12, 30) })
        XCTAssertTrue(planned.contains { $0.id == "daily.moment.2011-12-31" })
        XCTAssertEqual(planned.filter { $0.kind == .moment }.count, 13, "one of the fourteen coming days has no round")
        XCTAssertEqual(Set(planned.map(\.id)).count, planned.count)
    }

    func testADroppedDayWhoseMomentComesFirstGetsAShortRoundOfItsOwn() {
        let schedule = DailySchedule(space: "space-0", window: DailyWindow(), zone: apia)
        let dropped = schedule.moment(on: day(2011, 12, 30))
        let next = schedule.moment(on: day(2011, 12, 31))
        XCTAssertLessThan(dropped, next, "the fixture: the two moments come in order")
        XCTAssertEqual(schedule.day(at: dropped), day(2011, 12, 31), "Samoa's calendar has no 30th")
        XCTAssertEqual(schedule.round(on: day(2011, 12, 29)).closesAt, dropped)
        XCTAssertEqual(schedule.openRound(at: dropped), DailyRound(day: day(2011, 12, 30), opensAt: dropped, closesAt: next))
        XCTAssertEqual(schedule.openRound(at: next).day, day(2011, 12, 31))
    }

    func testExactlyOneRoundIsOpenAtEveryInstantAroundASkippedEndOfDay() {
        let stretches: [(zone: TimeZone, from: Date, to: Date)] = [
            (nuuk, Fixture.utc(2026, 3, 27), Fixture.utc(2026, 3, 31)),
            (Fixture.zone("America/Scoresbysund"), Fixture.utc(2026, 3, 27), Fixture.utc(2026, 3, 31)),
            (apia, Fixture.utc(2011, 12, 28), Fixture.utc(2012, 1, 2)),
        ]
        let windows = [DailyWindow(), lastHour, DailyWindow(start: 1200, end: 1440), wholeDay]
        let spaces = (0..<40).map { "space-\($0)" } + ["space-295", "space-568", "nuuk-0"]
        for (zone, from, to) in stretches {
            for window in windows {
                for space in spaces {
                    let schedule = DailySchedule(space: space, window: window, zone: zone)
                    // Every round that can be open in the stretch, with days to spare on both sides.
                    let firstDay = schedule.day(at: from).adding(days: -3)
                    let rounds = (0..<12).map { schedule.round(on: firstDay.adding(days: $0)) }
                    var instants = rounds.flatMap { [$0.opensAt - 1, $0.opensAt, $0.closesAt - 1, $0.closesAt] }
                        .filter { from <= $0 && $0 < to }
                    instants += stride(from: from.timeIntervalSince1970, to: to.timeIntervalSince1970, by: 23 * 60 + 7)
                        .map(Date.init(timeIntervalSince1970:))
                    for instant in instants {
                        XCTAssertEqual(
                            rounds.filter { $0.isOpen(at: instant) }, [schedule.openRound(at: instant)],
                            "\(zone.identifier) \(window.start)-\(window.end) \(space) \(instant)"
                        )
                    }
                }
            }
        }
    }
}
