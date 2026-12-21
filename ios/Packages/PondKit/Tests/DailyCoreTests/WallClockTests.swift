import XCTest
import PondCore
@testable import DailyCore

final class WallClockTests: XCTestCase {
    private let zones = [
        Fixture.losAngeles, Fixture.london, Fixture.kolkata, Fixture.lordHowe, Fixture.kiritimati, Fixture.utc,
        Fixture.zone("America/St_Johns"), Fixture.zone("Asia/Kathmandu"), Fixture.zone("Pacific/Auckland"),
        // Zones whose clocks change at midnight, so a skipped or repeated time sits on a day's edge.
        Fixture.zone("America/Havana"), Fixture.zone("Africa/Cairo"), Fixture.zone("America/Santiago"),
    ]

    func testAnOrdinaryWallClockTimeIsTheInstantFoundationsCalendarGives() {
        XCTAssertEqual(
            WallClock.instant(day: day(2026, 12, 20), minute: 10 * 60, in: Fixture.losAngeles),
            Fixture.utc(2026, 12, 20, 18)
        )
        XCTAssertEqual(
            WallClock.instant(day: day(2026, 7, 4), minute: 10 * 60, in: Fixture.losAngeles),
            Fixture.utc(2026, 7, 4, 17)
        )
        XCTAssertEqual(
            WallClock.instant(day: day(2026, 12, 20), minute: 0, in: Fixture.kolkata),
            Fixture.utc(2026, 12, 19, 18, 30)
        )
        XCTAssertEqual(
            WallClock.instant(day: day(2027, 1, 1), minute: 0, in: Fixture.kiritimati),
            Fixture.utc(2026, 12, 31, 10)
        )
    }

    /// Every quarter hour of two years, in twelve zones: the instant reads back on Foundation's
    /// calendar as the wall-clock time asked for, except inside a skipped stretch, where it
    /// reads back later by the length of the jump.
    func testEveryQuarterHourOfTwoYearsReadsBackAsAskedOrLaterByTheJump() {
        for zone in zones {
            var skipped = 0
            var stamp = day(2026, 1, 1)
            while stamp < day(2028, 1, 1) {
                for minute in stride(from: 0, to: 1440, by: 15) {
                    let instant = WallClock.instant(day: stamp, minute: minute, in: zone)
                    let shown = Fixture.wallClock(at: instant, in: zone)
                    if shown.day == stamp && shown.minute == minute { continue }
                    skipped += 1
                    let jump = zone.secondsFromGMT(for: instant) - zone.secondsFromGMT(for: instant - 86_400)
                    XCTAssertGreaterThan(jump, 0, "\(zone.identifier) \(stamp) \(minute)")
                    XCTAssertEqual(
                        shown.day.dayNumber * 1440 + shown.minute, stamp.dayNumber * 1440 + minute + jump / 60,
                        "\(zone.identifier) \(stamp) \(minute)"
                    )
                }
                stamp = stamp.adding(days: 1)
            }
            let hasDaylightSaving = zone.nextDaylightSavingTimeTransition(after: Fixture.utc(2026, 1, 1)) != nil
            XCTAssertEqual(skipped > 0, hasDaylightSaving, zone.identifier)
            XCTAssertLessThanOrEqual(skipped, 8, "\(zone.identifier): at most an hour a year is skipped")
        }
    }

    func testAWallClockTimeTheClockSkipsLandsAsFarAfterTheJumpAsItWasIntoTheSkippedStretch() {
        // Los Angeles, 8 March 2026: 02:00 PST jumps to 03:00 PDT at 10:00 UTC.
        let springForward = day(2026, 3, 8)
        XCTAssertEqual(
            WallClock.instant(day: springForward, minute: 119, in: Fixture.losAngeles), Fixture.utc(2026, 3, 8, 9, 59)
        )
        XCTAssertEqual(
            WallClock.instant(day: springForward, minute: 120, in: Fixture.losAngeles), Fixture.utc(2026, 3, 8, 10, 0),
            "02:00 does not exist and reads as 03:00 PDT"
        )
        XCTAssertEqual(
            WallClock.instant(day: springForward, minute: 150, in: Fixture.losAngeles), Fixture.utc(2026, 3, 8, 10, 30),
            "02:30 does not exist and reads as 03:30 PDT"
        )
        XCTAssertEqual(
            WallClock.instant(day: springForward, minute: 180, in: Fixture.losAngeles), Fixture.utc(2026, 3, 8, 10, 0),
            "03:00 PDT itself"
        )
        // Lord Howe Island, 4 October 2026: 02:00 jumps to 02:30, a half-hour change.
        XCTAssertEqual(
            WallClock.instant(day: day(2026, 10, 4), minute: 135, in: Fixture.lordHowe), Fixture.utc(2026, 10, 3, 15, 45),
            "02:15 does not exist and reads as 02:45 in the new offset of +11:00"
        )
    }

    func testAWallClockTimeTheClockShowsTwiceMeansTheFirstShowing() {
        // Los Angeles, 1 November 2026: 02:00 PDT falls back to 01:00 PST at 09:00 UTC.
        let fallBack = day(2026, 11, 1)
        XCTAssertEqual(
            WallClock.instant(day: fallBack, minute: 90, in: Fixture.losAngeles), Fixture.utc(2026, 11, 1, 8, 30),
            "the first 01:30, still PDT"
        )
        XCTAssertEqual(
            WallClock.instant(day: fallBack, minute: 60, in: Fixture.losAngeles), Fixture.utc(2026, 11, 1, 8, 0)
        )
        XCTAssertEqual(
            WallClock.instant(day: fallBack, minute: 120, in: Fixture.losAngeles), Fixture.utc(2026, 11, 1, 10, 0),
            "02:00 PST, after the repeat"
        )
        XCTAssertEqual(
            WallClock.instant(day: fallBack, minute: 59, in: Fixture.losAngeles), Fixture.utc(2026, 11, 1, 7, 59)
        )
    }

    func testTheDayAtAnInstantIsTheDayOnTheZonesClock() {
        let instant = Fixture.utc(2026, 12, 31, 23, 30)
        XCTAssertEqual(WallClock.day(at: instant, in: Fixture.utc), day(2026, 12, 31))
        XCTAssertEqual(WallClock.day(at: instant, in: Fixture.losAngeles), day(2026, 12, 31))
        XCTAssertEqual(WallClock.day(at: instant, in: Fixture.kolkata), day(2027, 1, 1))
        XCTAssertEqual(WallClock.day(at: instant, in: Fixture.kiritimati), day(2027, 1, 1))
        XCTAssertEqual(WallClock.day(at: Fixture.utc(1969, 12, 31, 23, 59, 59), in: Fixture.utc), day(1969, 12, 31))
    }

    func testTheDayAtAnInstantAgreesWithPondCoresDayStampHalfHourByHalfHourAcrossClockChanges() {
        for zone in zones {
            var instant = Fixture.utc(2026, 1, 1)
            while instant < Fixture.utc(2027, 1, 2) {
                XCTAssertEqual(WallClock.day(at: instant, in: zone), DayStamp(instant, in: zone), "\(zone.identifier) \(instant)")
                instant += 1800
            }
        }
    }

    func testAnInstantFarOutsideAnyCalendarGivesTheEdgeOfTheRangeInsteadOfATrap() {
        XCTAssertEqual(WallClock.day(at: Date(timeIntervalSince1970: 1e300), in: Fixture.utc), day(9999, 12, 31))
        XCTAssertEqual(WallClock.day(at: Date(timeIntervalSince1970: -1e300), in: Fixture.utc), day(1, 1, 1))
        XCTAssertEqual(WallClock.day(at: Date(timeIntervalSince1970: .infinity), in: Fixture.utc), day(9999, 12, 31))
        XCTAssertEqual(WallClock.day(at: Date(timeIntervalSince1970: .nan), in: Fixture.utc), day(1970, 1, 1))
    }

    func testSaturatingConversionNeverTraps() {
        XCTAssertEqual(Int(saturating: 12.9), 12)
        XCTAssertEqual(Int(saturating: -12.9), -12)
        XCTAssertEqual(Int(saturating: .nan), 0)
        XCTAssertEqual(Int(saturating: .infinity), .max)
        XCTAssertEqual(Int(saturating: -.infinity), .min)
        XCTAssertEqual(Int(saturating: 1e300), .max)
        XCTAssertEqual(Int(saturating: Double(Int.max)), .max)
    }
}
