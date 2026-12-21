import XCTest
import PondCore
@testable import DailyCore

final class DailyNotificationPlanTests: XCTestCase {
    private let schedule = Fixture.schedule()
    private let sunday = day(2026, 12, 20)

    private func plan(at now: Date, posted: Set<DayStamp> = [], schedule: DailySchedule? = nil) -> [DailyNotification] {
        DailyNotificationPlan.plan(now: now, schedule: schedule ?? self.schedule, postedDays: posted)
    }

    private func moments(_ plan: [DailyNotification]) -> [DailyNotification] { plan.filter { $0.kind == .moment } }
    private func reminders(_ plan: [DailyNotification]) -> [DailyNotification] { plan.filter { $0.kind == .reminder } }

    func testTheNextFourteenMomentsArePlannedOneADayAtEachDaysMoment() {
        let now = schedule.moment(on: sunday) - 3600
        let planned = moments(plan(at: now))
        XCTAssertEqual(DailyNotificationPlan.momentsAhead, 14)
        XCTAssertEqual(planned.map(\.day), (0..<14).map { sunday.adding(days: $0) })
        for notification in planned {
            XCTAssertEqual(notification.fireAt, schedule.moment(on: notification.day))
        }
        XCTAssertEqual(planned.first?.id, "daily.moment.2026-12-20")
        XCTAssertEqual(planned.last?.id, "daily.moment.2027-01-02", "the plan runs across the year boundary")
    }

    func testAtTheMomentItselfTodaysMomentIsNoLongerPlannedAndTomorrowsIsFirst() {
        let atTheMoment = moments(plan(at: schedule.moment(on: sunday)))
        XCTAssertEqual(atTheMoment.first?.day, day(2026, 12, 21))
        XCTAssertEqual(atTheMoment.count, 14)
        let justBefore = moments(plan(at: schedule.moment(on: sunday) - 0.5))
        XCTAssertEqual(justBefore.first?.day, sunday)
    }

    func testAReminderComesTwoHoursAfterEachMomentForDaysNotYetPosted() {
        let now = schedule.moment(on: sunday) + 60
        let planned = reminders(plan(at: now))
        XCTAssertEqual(DailyNotificationPlan.reminderDelay, 7200)
        XCTAssertEqual(planned.map(\.day), (0...14).map { sunday.adding(days: $0) }, "the open round and the fourteen after it")
        for notification in planned {
            XCTAssertEqual(notification.fireAt, schedule.moment(on: notification.day) + 7200)
            XCTAssertEqual(notification.id, "daily.reminder.\(notification.day)")
        }
    }

    func testPostingRemovesThatDaysReminderAndNoOther() {
        let now = schedule.moment(on: sunday) + 60
        let planned = plan(at: now, posted: [sunday])
        XCTAssertFalse(planned.contains { $0.id == "daily.reminder.2026-12-20" })
        XCTAssertTrue(planned.contains { $0.id == "daily.reminder.2026-12-21" })
        XCTAssertEqual(moments(planned).count, 14, "moments do not depend on posting")
    }

    func testAReminderWhoseTimeHasPassedIsNotPlanned() {
        let moment = schedule.moment(on: sunday)
        XCTAssertTrue(plan(at: moment + 7199).contains { $0.id == "daily.reminder.2026-12-20" })
        XCTAssertFalse(plan(at: moment + 7200).contains { $0.id == "daily.reminder.2026-12-20" }, "it fires now; it is not planned again")
        XCTAssertFalse(plan(at: moment + 9000).contains { $0.id == "daily.reminder.2026-12-20" })
    }

    func testBeforeTodaysMomentYesterdaysReminderIsGoneAndTodaysIsPlanned() {
        let now = schedule.moment(on: sunday) - 3600
        let planned = reminders(plan(at: now))
        XCTAssertEqual(planned.first?.day, sunday)
        XCTAssertFalse(planned.contains { $0.day == day(2026, 12, 19) })
    }

    func testNothingIsPlannedInThePastAndThePlanIsSoonestFirst() {
        var now = Fixture.utc(2026, 12, 18, 3, 17)
        while now < Fixture.utc(2026, 12, 22) {
            let planned = plan(at: now, posted: [day(2026, 12, 19)])
            XCTAssertTrue(planned.allSatisfy { $0.fireAt > now })
            XCTAssertEqual(planned.map(\.fireAt), planned.map(\.fireAt).sorted())
            XCTAssertEqual(Set(planned.map(\.id)).count, planned.count, "ids are unique within a plan")
            XCTAssertLessThanOrEqual(planned.count, 29)
            now += 41 * 60
        }
    }

    func testPlanningAgainGivesTheSameIdsSoASecondPlanReplacesTheFirst() {
        let morning = plan(at: schedule.moment(on: sunday) - 7200)
        let again = plan(at: schedule.moment(on: sunday) - 7200)
        XCTAssertEqual(morning, again)
        let later = plan(at: schedule.moment(on: sunday) - 600)
        let shared = Set(morning.map(\.id)).intersection(later.map(\.id))
        XCTAssertEqual(shared.count, morning.count, "ten minutes later the same notifications are wanted")
        for notification in later {
            XCTAssertEqual(notification.fireAt, morning.first { $0.id == notification.id }?.fireAt)
        }
    }

    func testAReminderIsNeverPlannedAtOrAfterTheRoundCloses() {
        // With a window as wide as the day, a late moment can be followed by an early one
        // less than two hours later; that round gets no reminder.
        let widest = Fixture.schedule(window: DailyWindow(start: 0, end: 1440))
        var shortRounds = 0
        var stamp = day(2026, 1, 1)
        while stamp < day(2030, 1, 1) {
            let round = widest.round(on: stamp)
            let planned = plan(at: round.opensAt, schedule: widest)
            let reminder = planned.first { $0.kind == .reminder && $0.day == stamp }
            if round.closesAt.timeIntervalSince(round.opensAt) <= 7200 {
                shortRounds += 1
                XCTAssertNil(reminder, "\(stamp)")
            } else {
                XCTAssertEqual(reminder?.fireAt, round.opensAt + 7200, "\(stamp)")
            }
            for notification in planned where notification.kind == .reminder {
                XCTAssertLessThan(notification.fireAt, widest.round(on: notification.day).closesAt)
            }
            stamp = stamp.adding(days: 1)
        }
        XCTAssertGreaterThan(shortRounds, 0, "four years of the widest window include such a round")
    }

    func testARoundOfExactlyTwoHoursGetsNoReminderBecauseItWouldFireAsTheRoundCloses() {
        // In this space the moment of 10 September is 23:56 and the next day's is 01:56.
        let schedule = Fixture.schedule(window: DailyWindow(start: 0, end: 1440), space: "exact-31")
        let round = schedule.round(on: day(2026, 9, 10))
        XCTAssertEqual(round.closesAt.timeIntervalSince(round.opensAt), 7200, "the fixture: a round as long as the delay")
        let planned = plan(at: round.opensAt, schedule: schedule)
        XCTAssertFalse(planned.contains { $0.id == "daily.reminder.2026-09-10" })
        XCTAssertTrue(planned.contains { $0.id == "daily.reminder.2026-09-11" })
        XCTAssertEqual(planned.first?.id, "daily.moment.2026-09-11")
    }

    func testOnADayClocksChangeTheReminderIsStillTwoHoursOfRealTimeAfterTheMoment() {
        let night = Fixture.schedule(window: DailyWindow(start: 60, end: 120))
        for changeDay in [day(2026, 3, 8), day(2026, 11, 1)] {
            let moment = night.moment(on: changeDay)
            let planned = plan(at: moment - 60, schedule: night)
            XCTAssertEqual(planned.first { $0.id == "daily.moment.\(changeDay)" }?.fireAt, moment)
            XCTAssertEqual(planned.first { $0.id == "daily.reminder.\(changeDay)" }?.fireAt, moment + 7200)
        }
    }

    func testPostedDaysThatAreNotPlannedChangeNothing() {
        let now = schedule.moment(on: sunday) + 60
        let odd: Set<DayStamp> = [day(1999, 1, 1), day(2099, 12, 31), day(2026, 2, 30), day(.max, 0, -1)]
        XCTAssertEqual(plan(at: now, posted: odd), plan(at: now))
    }

    func testPartnersInDifferentCitiesPlanTheSameInstants() {
        // The plan depends on the space's zone, which both phones share, and on nothing about
        // the phone. A space in London plans different instants than one in Los Angeles.
        let now = Fixture.utc(2026, 12, 20, 12)
        XCTAssertEqual(plan(at: now, schedule: Fixture.schedule()), plan(at: now, schedule: Fixture.schedule()))
        XCTAssertNotEqual(
            plan(at: now, schedule: Fixture.schedule(zone: Fixture.london)).map(\.fireAt),
            plan(at: now, schedule: Fixture.schedule()).map(\.fireAt)
        )
    }

    func testAnInvalidWindowPlansTheDefaultWindowsMoments() {
        let now = Fixture.utc(2026, 12, 20, 12)
        let broken = Fixture.schedule(window: DailyWindow(start: 900, end: 30))
        XCTAssertEqual(plan(at: now, schedule: broken), plan(at: now))
    }

    func testAtTheEndOfTheCalendarThePlanStopsWithoutRepeatingADay() {
        let now = schedule.moment(on: day(9999, 12, 25)) + 60
        let planned = plan(at: now)
        XCTAssertEqual(Set(planned.map(\.id)).count, planned.count)
        XCTAssertEqual(moments(planned).map(\.day), (26...30).map { day(9999, 12, $0) }, "the last day's round has no next moment to close at")
        XCTAssertEqual(plan(at: Date(timeIntervalSince1970: 1e18)), [])
    }
}
