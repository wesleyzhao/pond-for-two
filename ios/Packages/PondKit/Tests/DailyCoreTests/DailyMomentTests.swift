import XCTest
import PondCore
@testable import DailyCore

final class DailyMomentTests: XCTestCase {
    private let window = DailyWindow()
    /// The default window written out, 10:00 up to 21:00, so that a changed default is seen.
    private static let defaultWindow = 600..<1260

    /// The minutes of `count` consecutive days from 1 January 2026.
    private func minutes(_ count: Int, space: String = Fixture.space, window: DailyWindow = DailyWindow()) -> [Int] {
        let first = day(2026, 1, 1)
        return (0..<count).map { DailyMoment.minute(space: space, day: first.adding(days: $0), window: window) }
    }

    func testTwoPhonesWithTheSameSpaceDayWindowAndZoneGetTheSameInstant() {
        let onePhone = DailyMoment.instant(space: Fixture.space, day: day(2026, 12, 20), window: window, zone: Fixture.losAngeles)
        let otherPhone = DailyMoment.instant(space: Fixture.space, day: day(2026, 12, 20), window: window, zone: Fixture.losAngeles)
        XCTAssertEqual(onePhone, otherPhone)
    }

    /// These values pin the algorithm named "daily.moment.v1"; they were also reproduced by a
    /// separate implementation of the same hash and generator. If this test fails, two builds
    /// would nudge a couple at different times: change the seed's name, do not edit the numbers.
    func testTheMinuteForAKnownSpaceAndDayIsPinned() {
        XCTAssertEqual(DailyMoment.minute(space: Fixture.space, day: day(2026, 12, 20), window: window), 875)
        XCTAssertEqual(DailyMoment.minute(space: Fixture.space, day: day(2026, 12, 21), window: window), 700)
        XCTAssertEqual(DailyMoment.minute(space: Fixture.space, day: day(2027, 1, 1), window: window), 723)
        XCTAssertEqual(DailyMoment.minute(space: "another-space", day: day(2026, 12, 20), window: window), 780)
        XCTAssertEqual(
            DailyMoment.minute(space: Fixture.space, day: day(2026, 12, 20), window: DailyWindow(start: 0, end: 1440)), 601
        )
        XCTAssertEqual(
            DailyMoment.instant(space: Fixture.space, day: day(2026, 12, 20), window: window, zone: Fixture.losAngeles),
            Fixture.utc(2026, 12, 20, 22, 35)
        )
    }

    func testTheMomentIsAWholeMinuteInsideTheWindowOnTheSpacesClockEveryDayOfTwoYears() {
        for zone in [Fixture.losAngeles, Fixture.london, Fixture.kolkata, Fixture.lordHowe, Fixture.kiritimati] {
            var stamp = day(2026, 1, 1)
            while stamp < day(2028, 1, 1) {
                let instant = DailyMoment.instant(space: Fixture.space, day: stamp, window: window, zone: zone)
                XCTAssertEqual(instant.timeIntervalSince1970.truncatingRemainder(dividingBy: 60), 0)
                let shown = Fixture.wallClock(at: instant, in: zone)
                XCTAssertEqual(shown.day, stamp, zone.identifier)
                XCTAssertEqual(shown.minute, DailyMoment.minute(space: Fixture.space, day: stamp, window: window))
                XCTAssertTrue((600..<1260).contains(shown.minute), "\(zone.identifier) \(stamp): \(shown.minute)")
                stamp = stamp.adding(days: 1)
            }
        }
    }

    func testTheMinuteStaysInsideWindowsOfEveryShape() {
        for window in [DailyWindow(start: 0, end: 60), DailyWindow(start: 1380, end: 1440), DailyWindow(start: 0, end: 1440)] {
            let drawn = minutes(4000, window: window)
            XCTAssertGreaterThanOrEqual(drawn.min() ?? -1, window.start)
            XCTAssertLessThan(drawn.max() ?? .max, window.end)
        }
        let narrow = Set(minutes(4000, window: DailyWindow(start: 0, end: 60)))
        XCTAssertEqual(narrow, Set(0..<60), "every minute of a one-hour window comes up, the first and the last too")
    }

    func testAnInvalidWindowGivesTheDefaultWindowsMoment() {
        for broken in [DailyWindow(start: 900, end: 100), DailyWindow(start: 600, end: 600), DailyWindow(start: -5, end: 99_999)] {
            XCTAssertEqual(minutes(60, window: broken), minutes(60, window: DailyWindow()))
        }
    }

    func testADifferentSpaceOrDayGivesADifferentMinuteMostOfTheTime() {
        let mine = minutes(1000)
        let theirs = minutes(1000, space: "0b8e7f0c-1111-4222-8333-444455556666")
        let sameDay = zip(mine, theirs).filter { $0 == $1 }.count
        XCTAssertLessThan(sameDay, 12, "two spaces agree on a day about once in 660 days")
    }

    /// Chi-square over the 660 minutes of the default window, 66,000 days, 100 expected per
    /// minute. With 659 degrees of freedom the statistic has mean 659 and standard deviation
    /// about 36; 810 is more than four standard deviations out.
    func testEveryMinuteOfTheWindowIsEquallyLikely() {
        var counts = [Int](repeating: 0, count: 660)
        var outside = 0
        for minute in minutes(66_000) {
            // Counted, not indexed blindly: a minute outside the window must fail this test,
            // not end the whole run with an index out of range.
            if Self.defaultWindow.contains(minute) { counts[minute - 600] += 1 } else { outside += 1 }
        }
        XCTAssertEqual(outside, 0, "minutes outside 10:00 to 21:00")
        let expected = 100.0
        let chiSquare = counts.reduce(0.0) { $0 + pow(Double($1) - expected, 2) / expected }
        XCTAssertLessThan(chiSquare, 810)
        XCTAssertGreaterThan(chiSquare, 510, "a spread this even would itself be a pattern")
        XCTAssertGreaterThan(counts.min() ?? 0, 55)
        XCTAssertLessThan(counts.max() ?? .max, 150)
    }

    /// The same check by hour, for each of three spaces: 11 hours, 10 degrees of freedom,
    /// where 29.6 is the 99.9th percentile.
    func testEveryHourOfTheWindowIsEquallyLikelyForEachSpace() {
        for space in [Fixture.space, "a", "space-with-a-longer-name-0001"] {
            var counts = [Int](repeating: 0, count: 11)
            var outside = 0
            for minute in minutes(11_000, space: space) {
                if Self.defaultWindow.contains(minute) { counts[(minute - 600) / 60] += 1 } else { outside += 1 }
            }
            XCTAssertEqual(outside, 0, "minutes outside 10:00 to 21:00 for \(space)")
            let chiSquare = counts.reduce(0.0) { $0 + pow(Double($1) - 1000, 2) / 1000 }
            XCTAssertLessThan(chiSquare, 29.6, space)
        }
    }

    func testOneDaysMinuteSaysNothingAboutTheNextDays() {
        let drawn = minutes(20_000).map(Double.init)
        let mean = drawn.reduce(0, +) / Double(drawn.count)
        let variance = drawn.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }
        for lag in [1, 2, 7, 30, 365] {
            let covariance = zip(drawn, drawn.dropFirst(lag)).reduce(0.0) { $0 + ($1.0 - mean) * ($1.1 - mean) }
            let correlation = covariance / variance
            XCTAssertLessThan(abs(correlation), 4 / Double(drawn.count).squareRoot(), "lag \(lag)")
        }
    }

    func testThereIsNoVisiblePatternFromDayToDay() {
        let drawn = minutes(20_000)
        let pairs = Array(zip(drawn, drawn.dropFirst()))
        let sameMinute = pairs.filter { $0 == $1 }.count
        XCTAssertLessThan(sameMinute, 60, "the same minute two days running happens about once in 660 days, 30 times here")
        let later = pairs.filter { $1 > $0 }.count
        XCTAssertLessThan(abs(later - pairs.count / 2), 300, "tomorrow is later than today about half the time")

        // The step from one day to the next, taken around the window, is spread over all
        // eleven hours too.
        var steps = [Int](repeating: 0, count: 11)
        for (today, tomorrow) in pairs { steps[((tomorrow - today + 660) % 660) / 60] += 1 }
        let expected = Double(pairs.count) / 11
        let chiSquare = steps.reduce(0.0) { $0 + pow(Double($1) - expected, 2) / expected }
        XCTAssertLessThan(chiSquare, 29.6)
    }

    func testOnTheDayClocksGoForwardAMinuteInsideTheSkippedHourLandsInTheHourAfterIt() {
        // Los Angeles, 8 March 2026: 02:00 jumps to 03:00. The window covers the jump.
        let night = DailyWindow(start: 0, end: 240)
        var sawSkipped = false
        for index in 0..<400 {
            let space = "space-\(index)"
            let minute = DailyMoment.minute(space: space, day: day(2026, 3, 8), window: night)
            let instant = DailyMoment.instant(space: space, day: day(2026, 3, 8), window: night, zone: Fixture.losAngeles)
            let shown = Fixture.wallClock(at: instant, in: Fixture.losAngeles)
            XCTAssertEqual(shown.day, day(2026, 3, 8))
            if (120..<180).contains(minute) {
                sawSkipped = true
                XCTAssertEqual(shown.minute, minute + 60, "02:\(minute - 120) does not exist that day")
            } else {
                XCTAssertEqual(shown.minute, minute)
            }
        }
        XCTAssertTrue(sawSkipped)
    }

    func testAWindowThatIsExactlyTheSkippedHourGivesAMomentInTheHourAfterTheWindow() {
        let skipped = DailyWindow(start: 120, end: 180)
        for index in 0..<100 {
            let instant = DailyMoment.instant(space: "space-\(index)", day: day(2026, 3, 8), window: skipped, zone: Fixture.losAngeles)
            XCTAssertTrue((180..<240).contains(Fixture.wallClock(at: instant, in: Fixture.losAngeles).minute))
        }
    }

    func testOnTheDayClocksGoBackAMinuteShownTwiceMeansItsFirstShowing() {
        // Los Angeles, 1 November 2026: 02:00 PDT falls back to 01:00 PST at 09:00 UTC.
        let night = DailyWindow(start: 0, end: 240)
        var sawRepeated = false
        for index in 0..<400 {
            let space = "space-\(index)"
            let minute = DailyMoment.minute(space: space, day: day(2026, 11, 1), window: night)
            let instant = DailyMoment.instant(space: space, day: day(2026, 11, 1), window: night, zone: Fixture.losAngeles)
            XCTAssertEqual(Fixture.wallClock(at: instant, in: Fixture.losAngeles).minute, minute)
            if (60..<120).contains(minute) {
                sawRepeated = true
                XCTAssertLessThan(instant, Fixture.utc(2026, 11, 1, 9), "the first 01:\(minute - 60), before the clocks go back")
            }
            let secondShowing = Fixture.utc(2026, 11, 1, 9)..<Fixture.utc(2026, 11, 1, 10)
            XCTAssertFalse(secondShowing.contains(instant), "no moment falls in the repeated hour's second showing")
        }
        XCTAssertTrue(sawRepeated)
    }
}
