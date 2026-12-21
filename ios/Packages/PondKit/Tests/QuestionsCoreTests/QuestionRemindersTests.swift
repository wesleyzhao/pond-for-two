import XCTest
import PondCore
@testable import QuestionsCore

final class QuestionRemindersTests: XCTestCase {
    private func zone(_ identifier: String) throws -> TimeZone {
        try XCTUnwrap(TimeZone(identifier: identifier))
    }

    /// An instant given in UTC, so no test depends on the zone of the machine it runs on.
    private func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) throws -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return try XCTUnwrap(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
    }

    /// The plan made at `now` for a reminder at `minute` (08:00 unless given) in the zone named.
    private func plan(
        at now: Date, minute: Int = 480, in identifier: String, answered: Set<DayStamp> = []
    ) throws -> [QuestionReminder] {
        QuestionReminders.upcoming(now: now, reminderMinute: minute, zone: try zone(identifier), answeredDays: answered)
    }

    /// The reminder expected for a day, firing at the given instant.
    private func reminder(_ year: Int, _ month: Int, _ day: Int, firesAt fireAt: Date) -> QuestionReminder {
        let stamp = DayStamp(year: year, month: month, day: day)
        return QuestionReminder(id: "questions.reminder.\(stamp)", fireAt: fireAt, day: stamp)
    }

    // MARK: The plan

    func testFourteenDaysArePlannedStartingTodayAtTheChosenTime() throws {
        // 06:00 in Berlin on December 20, 2026 (UTC+1). The reminder is at 08:00.
        let plan = try plan(at: try utc(2026, 12, 20, 5), in: "Europe/Berlin")
        XCTAssertEqual(plan.count, 14)
        XCTAssertEqual(plan.first, reminder(2026, 12, 20, firesAt: try utc(2026, 12, 20, 7)))
        XCTAssertEqual(plan.last, reminder(2027, 1, 2, firesAt: try utc(2027, 1, 2, 7)))
        XCTAssertEqual(plan.first?.id, "questions.reminder.2026-12-20")
    }

    func testThePlanCrossesTheYearEndWithoutAGapOrARepeat() throws {
        let plan = try plan(at: try utc(2026, 12, 25, 5), in: "Europe/Berlin")
        XCTAssertEqual(plan.map(\.id), [
            "questions.reminder.2026-12-25", "questions.reminder.2026-12-26", "questions.reminder.2026-12-27",
            "questions.reminder.2026-12-28", "questions.reminder.2026-12-29", "questions.reminder.2026-12-30",
            "questions.reminder.2026-12-31", "questions.reminder.2027-01-01", "questions.reminder.2027-01-02",
            "questions.reminder.2027-01-03", "questions.reminder.2027-01-04", "questions.reminder.2027-01-05",
            "questions.reminder.2027-01-06", "questions.reminder.2027-01-07",
        ])
        for (earlier, later) in zip(plan, plan.dropFirst()) {
            XCTAssertEqual(later.fireAt.timeIntervalSince(earlier.fireAt), 86_400)
        }
    }

    func testTodayIsLeftOutOnceItsTimeHasPassed() throws {
        let justBefore = try plan(at: try utc(2026, 12, 20, 6, 59), in: "Europe/Berlin")
        XCTAssertEqual(justBefore.first?.day, DayStamp(year: 2026, month: 12, day: 20))
        // At 08:00 exactly the reminder has fired; planning again must not plan it again.
        for now in [try utc(2026, 12, 20, 7), try utc(2026, 12, 20, 15)] {
            let plan = try plan(at: now, in: "Europe/Berlin")
            XCTAssertEqual(plan.count, 13)
            XCTAssertEqual(plan.first?.day, DayStamp(year: 2026, month: 12, day: 21))
        }
    }

    func testDaysIAlreadyAnsweredGetNoReminder() throws {
        let answered: Set<DayStamp> = [
            DayStamp(year: 2026, month: 12, day: 20), DayStamp(year: 2026, month: 12, day: 23),
            DayStamp(year: 2025, month: 1, day: 1),
        ]
        let plan = try plan(at: try utc(2026, 12, 20, 5), in: "Europe/Berlin", answered: answered)
        XCTAssertEqual(plan.count, 12)
        XCTAssertTrue(answered.isDisjoint(with: plan.map(\.day)))
        XCTAssertEqual(plan.first?.day, DayStamp(year: 2026, month: 12, day: 21))
    }

    func testThePlanIsSoonestFirstWithOneReminderPerDay() throws {
        let plan = try plan(at: try utc(2027, 2, 20, 12), minute: 1, in: "Asia/Tokyo")
        XCTAssertEqual(plan.map(\.fireAt), plan.map(\.fireAt).sorted())
        XCTAssertEqual(Set(plan.map(\.id)).count, plan.count)
        XCTAssertEqual(plan.map(\.id), plan.map { QuestionReminders.id(for: $0.day) })
    }

    func testAReminderTimeThatIsNotAMinuteOfTheDayPlansNothing() throws {
        for minute in [-1, 1440, Int.max, Int.min] {
            XCTAssertEqual(try plan(at: try utc(2026, 12, 20), minute: minute, in: "Europe/Berlin"), [])
        }
    }

    func testMidnightAndTheLastMinuteOfTheDayAreBothOnTheirOwnDay() throws {
        let now = try utc(2026, 12, 19, 12)
        let atMidnight = QuestionReminders.upcoming(now: now, reminderMinute: 0, zone: .gmt, answeredDays: [])
        XCTAssertEqual(atMidnight.first, reminder(2026, 12, 20, firesAt: try utc(2026, 12, 20)))
        let atLastMinute = QuestionReminders.upcoming(now: now, reminderMinute: 1439, zone: .gmt, answeredDays: [])
        XCTAssertEqual(atLastMinute.first, reminder(2026, 12, 19, firesAt: try utc(2026, 12, 19, 23, 59)))
    }

    // MARK: Time zones

    func testTodayIsTheSpacesDayNotTheUTCDay() throws {
        // 23:30 UTC on December 31 is already 08:30 on January 1 in Tokyo: today's 08:00 has passed.
        let now = try utc(2026, 12, 31, 23, 30)
        let tokyo = try plan(at: now, in: "Asia/Tokyo")
        XCTAssertEqual(tokyo.first, reminder(2027, 1, 2, firesAt: try utc(2027, 1, 1, 23)))
        XCTAssertEqual(tokyo.count, 13, "the 14 days start on January 1 there, and its time has passed")
        XCTAssertEqual(tokyo.last?.day, DayStamp(year: 2027, month: 1, day: 14))
        // In Los Angeles it is still 15:30 on December 31, and 08:00 there has passed too.
        XCTAssertEqual(try plan(at: now, in: "America/Los_Angeles").first, reminder(2027, 1, 1, firesAt: try utc(2027, 1, 1, 16)))
    }

    func testAnEveningReminderStillComesWhenUTCIsAlreadyOnTheNextDay() throws {
        // 01:00 UTC on January 1 is 17:00 on December 31 in Los Angeles. The reminder at 20:00
        // is three hours away and belongs to December 31, the space's today.
        let plan = try plan(at: try utc(2027, 1, 1, 1), minute: 1_200, in: "America/Los_Angeles")
        XCTAssertEqual(plan.count, 14)
        XCTAssertEqual(plan.first, reminder(2026, 12, 31, firesAt: try utc(2027, 1, 1, 4)))
        XCTAssertEqual(plan.last, reminder(2027, 1, 13, firesAt: try utc(2027, 1, 14, 4)))
    }

    func testTwoPhonesInDifferentCitiesPlanTheSameInstants() throws {
        // The zone is the space's and is an argument. The phone's own zone must not matter.
        let now = try utc(2027, 3, 10, 3)
        let phoneZone = NSTimeZone.default
        defer { NSTimeZone.default = phoneZone }

        var plans: [[QuestionReminder]] = []
        for city in ["Asia/Tokyo", "Pacific/Honolulu", "Europe/Berlin"] {
            NSTimeZone.default = try zone(city)
            plans.append(try plan(at: now, in: "America/New_York"))
        }
        XCTAssertEqual(plans[0].first?.fireAt, try utc(2027, 3, 10, 13))
        XCTAssertEqual(plans[1], plans[0])
        XCTAssertEqual(plans[2], plans[0])
    }

    // MARK: Daylight saving

    func testAcrossTheSpringChangeTheReminderStaysAtEightOnTheClock() throws {
        // New York moves its clocks forward on March 14, 2027: UTC-5 becomes UTC-4.
        let plan = try plan(at: try utc(2027, 3, 12, 6), in: "America/New_York")
        XCTAssertEqual(Array(plan.prefix(4).map(\.fireAt)), [
            try utc(2027, 3, 12, 13), try utc(2027, 3, 13, 13), try utc(2027, 3, 14, 12), try utc(2027, 3, 15, 12),
        ])
        XCTAssertEqual(plan.count, 14)
        XCTAssertEqual(plan[2].fireAt.timeIntervalSince(plan[1].fireAt), 23 * 3_600, "the day of the change is 23 hours long")
    }

    func testAcrossTheAutumnChangeTheReminderStaysAtEightOnTheClock() throws {
        // New York moves its clocks back on November 7, 2027: UTC-4 becomes UTC-5.
        let plan = try plan(at: try utc(2027, 11, 5, 6), in: "America/New_York")
        XCTAssertEqual(Array(plan.prefix(4).map(\.fireAt)), [
            try utc(2027, 11, 5, 12), try utc(2027, 11, 6, 12), try utc(2027, 11, 7, 13), try utc(2027, 11, 8, 13),
        ])
        XCTAssertEqual(plan[2].fireAt.timeIntervalSince(plan[1].fireAt), 25 * 3_600, "the day of the change is 25 hours long")
    }

    func testAReminderInsideTheSkippedHourFiresRightAfterTheJump() throws {
        // 02:30 does not exist in New York on March 14, 2027: the clock goes from 01:59 to 03:00.
        let plan = try plan(at: try utc(2027, 3, 13, 12), minute: 150, in: "America/New_York")
        XCTAssertEqual(plan[0], reminder(2027, 3, 14, firesAt: try utc(2027, 3, 14, 7)))
        XCTAssertEqual(plan[1].fireAt, try utc(2027, 3, 15, 6, 30), "back to 02:30 the next day")
    }

    func testAReminderInsideTheRepeatedHourFiresTheFirstTimeOnly() throws {
        // 01:30 happens twice in New York on November 7, 2027: at 05:30 and at 06:30 UTC.
        let plan = try plan(at: try utc(2027, 11, 6, 12), minute: 90, in: "America/New_York")
        XCTAssertEqual(plan[0], reminder(2027, 11, 7, firesAt: try utc(2027, 11, 7, 5, 30)))
        XCTAssertEqual(plan[1].day, DayStamp(year: 2027, month: 11, day: 8))
        // Between the two 01:30s the first has fired and is not planned again.
        let between = try self.plan(at: try utc(2027, 11, 7, 6), minute: 90, in: "America/New_York")
        XCTAssertEqual(between.first?.day, DayStamp(year: 2027, month: 11, day: 8))
    }

    func testWhereMidnightItselfIsSkippedAMidnightReminderStillFiresThatDay() throws {
        // Havana moves its clocks forward at midnight: March 14, 2027 begins at 01:00.
        let plan = try plan(at: try utc(2027, 3, 13, 12), minute: 0, in: "America/Havana")
        XCTAssertEqual(plan[0], reminder(2027, 3, 14, firesAt: try utc(2027, 3, 14, 5)))
    }

    func testADayTheZoneSkippedGetsNoReminder() throws {
        // Samoa had no December 30 in 2011. 20:00 UTC on December 27 is 10:00 that day in Apia.
        let plan = try plan(at: try utc(2011, 12, 27, 20), in: "Pacific/Apia")
        XCTAssertEqual(plan.count, 12, "today's time has passed and one day does not happen")
        XCTAssertEqual(Array(plan.prefix(3).map(\.day)), [
            DayStamp(year: 2011, month: 12, day: 28), DayStamp(year: 2011, month: 12, day: 29), DayStamp(year: 2011, month: 12, day: 31),
        ])
        XCTAssertEqual(plan[2].fireAt.timeIntervalSince(plan[1].fireAt), 86_400)
    }

    func testAZoneWithoutDaylightSavingAndAHalfHourOffsetIsExact() throws {
        // Kolkata is UTC+5:30 all year. 23:00 UTC on June 30 is 04:30 there on July 1, and
        // 08:00 there is 02:30 UTC.
        let plan = try plan(at: try utc(2027, 6, 30, 23), in: "Asia/Kolkata")
        XCTAssertEqual(plan[0], reminder(2027, 7, 1, firesAt: try utc(2027, 7, 1, 2, 30)))
    }
}
