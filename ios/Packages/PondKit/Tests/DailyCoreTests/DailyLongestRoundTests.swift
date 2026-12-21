import XCTest
import PondCore
@testable import DailyCore

/// `DailyRound.longestDuration` where it is tightest: Antarctica/Troll, the one zone whose
/// clocks go back two hours in a night, which makes that day 26 hours long.
final class DailyLongestRoundTests: XCTestCase {
    /// Troll station keeps UTC+2 in summer and UTC in winter. Its clocks go back from 03:00
    /// to 01:00 on the last Sunday of October: 25 October in 2026, at 01:00 UTC.
    private let troll = Fixture.zone("Antarctica/Troll")
    private let wholeDay = DailyWindow(start: 0, end: 1440)
    private let longDay = day(2026, 10, 25)

    /// Skips the test on a machine whose zone database does not have Troll's two-hour change.
    private func requireTrollGoesBackTwoHours() throws {
        let before = troll.secondsFromGMT(for: Fixture.utc(2026, 10, 25, 0, 59, 59))
        let after = troll.secondsFromGMT(for: Fixture.utc(2026, 10, 25, 1))
        try XCTSkipUnless(before == 7200 && after == 0, "this machine's zone database lacks Troll's two-hour change")
    }

    private func post(takenAt: Date, in round: DailyRound) -> DailyPost {
        DailyPost(back: Fixture.backID, front: Fixture.frontID, takenAt: takenAt, in: round, typedCaption: nil)
    }

    func testAnHonestPostInTheLastHourOfTheLongestRoundIsAccepted() throws {
        try requireTrollGoesBackTwoHours()
        // This couple's moment is 00:04 on the 26-hour Sunday and 23:55 on the Monday after.
        let schedule = DailySchedule(space: "t-3478", window: wholeDay, zone: troll)
        let round = schedule.round(on: longDay)
        XCTAssertEqual(round.opensAt, Fixture.utc(2026, 10, 24, 22, 4))
        XCTAssertEqual(round.closesAt, Fixture.utc(2026, 10, 26, 23, 55))
        let length = 49 * 3600 + 51 * 60
        XCTAssertEqual(round.closesAt.timeIntervalSince(round.opensAt), TimeInterval(length))

        for secondsBeforeTheClose in [1, 60, 1800, 3599] {
            let takenAt = round.closesAt - TimeInterval(secondsBeforeTheClose)
            XCTAssertTrue(round.isOpen(at: takenAt))
            let honest = post(takenAt: takenAt, in: round)
            XCTAssertEqual(honest.lateBy, length - secondsBeforeTheClose)
            XCTAssertNoThrow(try honest.validate(), "\(secondsBeforeTheClose) s before the round closes")
            XCTAssertEqual(honest.normalized.lateBy, honest.lateBy, "shown as late as it was, not cut short")
            XCTAssertEqual(honest.lateness, .late(.hours((length - secondsBeforeTheClose) / 3600)), "49 hours, or 48")
        }
    }

    func testTheBoundIsATwentySixHourDayPlusAWholeDayWindow() throws {
        XCTAssertEqual(DailyRound.longestDay, 26 * 3600)
        XCTAssertEqual(DailyRound.longestDuration, DailyRound.longestDay + DailyWindow.minutesInDay * 60)
        XCTAssertEqual(DailyRound.longestDuration, 180_000, "50 hours")

        try requireTrollGoesBackTwoHours()
        // The day itself: midnight to midnight on Troll's clock is 26 hours.
        let midnight = WallClock.instant(day: longDay, minute: 0, in: troll)
        let nextMidnight = WallClock.instant(day: longDay.adding(days: 1), minute: 0, in: troll)
        XCTAssertEqual(nextMidnight.timeIntervalSince(midnight), TimeInterval(DailyRound.longestDay))

        // The longest round there can be: the first minute of that day to the last minute of
        // the next. It is a minute short of the bound, and a post at its very end is valid.
        let lastMinute = WallClock.instant(day: longDay.adding(days: 1), minute: 1439, in: troll)
        let longest = DailyRound(day: longDay, opensAt: midnight, closesAt: lastMinute)
        XCTAssertEqual(lastMinute.timeIntervalSince(midnight), TimeInterval(DailyRound.longestDuration - 60))
        let atTheVeryEnd = post(takenAt: lastMinute - 0.001, in: longest)
        XCTAssertEqual(atTheVeryEnd.lateBy, DailyRound.longestDuration - 61)
        XCTAssertNoThrow(try atTheVeryEnd.validate())
    }

    func testNoRoundInTrollOutlastsTheBound() throws {
        try requireTrollGoesBackTwoHours()
        var longest: TimeInterval = 0
        for space in ["t-3478", Fixture.space, "a"] {
            let schedule = DailySchedule(space: space, window: wholeDay, zone: troll)
            var stamp = day(2026, 1, 1)
            while stamp < day(2031, 1, 1) {
                let round = schedule.round(on: stamp)
                let length = round.closesAt.timeIntervalSince(round.opensAt)
                XCTAssertLessThanOrEqual(length, TimeInterval(DailyRound.longestDuration), "\(space) \(stamp)")
                longest = max(longest, length)
                stamp = stamp.adding(days: 1)
            }
        }
        XCTAssertGreaterThan(longest, 49 * 3600, "one of these rounds is longer than an hour's change allows")
    }

    /// The bound rests on one fact about the world: no zone sets its clocks back by more than
    /// two hours at once. This reads that fact from the machine's own zone database, a day at
    /// a time over five years, so a rule that breaks it shows up here and not as a refused post.
    func testNoZoneThisMachineKnowsSetsItsClocksBackFurtherThanTheBoundAllows() {
        let allowed = DailyRound.longestDay - WallClock.secondsInDay
        let first = Fixture.utc(2026, 1, 1)
        let days = day(2031, 1, 1).dayNumber - day(2026, 1, 1).dayNumber
        var largest = 0
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            guard let zone = TimeZone(identifier: identifier) else { continue }
            var before = zone.secondsFromGMT(for: first)
            for number in 1...days {
                let after = zone.secondsFromGMT(for: first + TimeInterval(number * WallClock.secondsInDay))
                XCTAssertLessThanOrEqual(
                    before - after, allowed,
                    "\(identifier) goes back \(before - after) s around day \(number): raise DailyRound.longestDay"
                )
                largest = max(largest, before - after)
                before = after
            }
        }
        XCTAssertGreaterThan(largest, 0, "the zone database was read: some zone has a clock change")
    }
}
