import XCTest
import DailyCore

final class DailyLatenessTests: XCTestCase {
    private let round = Fixture.schedule().round(on: day(2026, 12, 20))

    func testASpanUnderAnHourIsWholeMinutesAndFromAnHourOnWholeHours() {
        XCTAssertEqual(DailySpan(seconds: 0), .minutes(0))
        XCTAssertEqual(DailySpan(seconds: 59), .minutes(0))
        XCTAssertEqual(DailySpan(seconds: 60), .minutes(1))
        XCTAssertEqual(DailySpan(seconds: 14 * 60 + 59), .minutes(14))
        XCTAssertEqual(DailySpan(seconds: 3599), .minutes(59))
        XCTAssertEqual(DailySpan(seconds: 3600), .hours(1))
        XCTAssertEqual(DailySpan(seconds: 7199), .hours(1))
        XCTAssertEqual(DailySpan(seconds: 7200), .hours(2))
    }

    func testANegativeOrAbsurdSpanDoesNotTrap() {
        XCTAssertEqual(DailySpan(seconds: -500), .minutes(0))
        XCTAssertEqual(DailySpan(seconds: .min), .minutes(0))
        XCTAssertEqual(DailySpan(seconds: .max), .hours(Int.max / 3600))
        let now = Fixture.utc(2026, 12, 20, 12)
        XCTAssertEqual(DailySpan(from: now, to: now - 60), .minutes(0), "a partner's clock that runs ahead")
        XCTAssertEqual(DailySpan(from: Date(timeIntervalSince1970: -1e300), to: now), .hours(Int.max / 3600))
        XCTAssertEqual(DailySpan(from: Date(timeIntervalSince1970: .nan), to: now), .minutes(0))
    }

    func testTheSpanBetweenTwoInstantsIsRoundedDown() {
        let posted = Fixture.utc(2026, 12, 20, 22, 36)
        XCTAssertEqual(DailySpan(from: posted, to: posted + 14 * 60 + 30.5), .minutes(14))
        XCTAssertEqual(DailySpan(from: posted, to: posted + 3 * 3600 + 1800), .hours(3))
        XCTAssertEqual(DailySpan(from: posted, to: posted + 119.5), .minutes(1), "half a second short of two minutes")
        XCTAssertEqual(DailySpan(from: posted, to: posted + 3599.5), .minutes(59), "half a second short of an hour")
    }

    func testStoredSecondsBecomeOnTimeOrLateBySoLong() {
        XCTAssertEqual(DailyLateness(lateBy: 0), .onTime)
        XCTAssertEqual(DailyLateness(lateBy: 300), .onTime)
        XCTAssertEqual(DailyLateness(lateBy: -40), .onTime)
        XCTAssertEqual(DailyLateness(lateBy: 301), .late(.minutes(5)))
        XCTAssertEqual(DailyLateness(lateBy: 3599), .late(.minutes(59)))
        XCTAssertEqual(DailyLateness(lateBy: 2 * 3600 + 5), .late(.hours(2)))
        XCTAssertEqual(DailyLateness(lateBy: .max), .late(.hours(50)), "never later than the longest round")
        XCTAssertEqual(Fixture.post(lateBy: 7200).lateness, .late(.hours(2)))
        XCTAssertEqual(Fixture.post().lateness, .onTime)
    }

    func testAnOpenRoundCountsDownTheFiveMinutesAndThenSaysHowLongAgoTheMomentWas() {
        XCTAssertEqual(round.countdown(at: round.opensAt), .onTime(secondsLeft: 300))
        XCTAssertEqual(round.countdown(at: round.opensAt + 198), .onTime(secondsLeft: 102), "1:42 left to be on time")
        XCTAssertEqual(round.countdown(at: round.opensAt + 300), .onTime(secondsLeft: 0))
        XCTAssertEqual(round.countdown(at: round.opensAt + 301), .late(.minutes(5)))
        XCTAssertEqual(round.countdown(at: round.opensAt + 3 * 3600 + 20), .late(.hours(3)))
    }

    func testTheCountdownTurnsLateExactlyWhenAPostTakenNowWouldBeStoredLate() {
        for offset in stride(from: 295.0, through: 305.0, by: 0.25) {
            let now = round.opensAt + offset
            let isLate = round.lateBy(takenAt: now) > 0
            if case .late = round.countdown(at: now) {
                XCTAssertTrue(isLate, "\(offset)")
            } else {
                XCTAssertFalse(isLate, "\(offset)")
            }
        }
    }

    func testBeforeTheMomentTheCountdownShowsTheFullGrace() {
        XCTAssertEqual(round.countdown(at: round.opensAt - 3600), .onTime(secondsLeft: 300))
        XCTAssertEqual(round.countdown(at: Date(timeIntervalSince1970: -1e300)), .onTime(secondsLeft: 300))
    }
}
