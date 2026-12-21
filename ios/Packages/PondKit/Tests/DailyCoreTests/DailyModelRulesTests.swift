import Foundation
import XCTest
import PondCore
@testable import DailyCore

/// The rules a review found unguarded: stale captures, first looks spent unseen, hurrying,
/// window changes, a full space, the camera's files, and the guards of the model's writes.
@MainActor
final class DailyModelRulesTests: XCTestCase {
    private func openRound(_ couple: RippleCouple, after seconds: TimeInterval = 30) async throws -> DayStamp {
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        await couple.move(to: couple.schedule.moment(on: first).addingTimeInterval(seconds))
        return first
    }

    private func seen(_ model: DailyModel) {
        model.setActive(true)
        model.setInFront(true)
    }

    // MARK: A capture from a closed round

    func testACaptureTakenForARoundThatHasClosedIsNeverPostedIntoIt() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        couple.mine.captured(Data([1]))
        couple.mine.captured(Data([2]))
        couple.mine.setCaption("Kept words")
        XCTAssertFalse(couple.mine.captureIsStale)

        let next = first.adding(days: 1)
        await couple.move(to: couple.schedule.moment(on: next).addingTimeInterval(600))
        XCTAssertTrue(couple.mine.captureIsStale, "the pair was taken in yesterday's round, which has closed")
        XCTAssertFalse(couple.mine.post())
        await couple.settle()
        XCTAssertNil(couple.world.phone(0).records.get(Daily.posts, key: Daily.key(for: first)), "nothing is posted into the closed round")
        XCTAssertNil(couple.world.phone(0).records.get(Daily.posts, key: Daily.key(for: next)))
        XCTAssertEqual(couple.mine.capture.step, .back, "the camera starts again")
        XCTAssertEqual(couple.mine.capture.caption, "Kept words", "what was typed stays")
        XCTAssertEqual(couple.mine.board?.shown?.phase, .due(partner: .nothing))
        XCTAssertTrue(couple.mine.words.staleCapture(first).contains("has closed"))
    }

    // MARK: First looks

    func testAPairThatArrivesWhileRippleIsNotSeenKeepsItsFirstLook() async throws {
        let couple = RippleCouple()
        _ = try await openRound(couple)
        couple.mine.setActive(true)
        couple.mine.setInFront(false)
        couple.post(couple.mine)
        couple.post(couple.theirs)
        await couple.settle()
        let shown = try XCTUnwrap(couple.mine.board?.shown)
        XCTAssertFalse(couple.mine.markSeen(shown.day), "another mini app is in front")
        XCTAssertEqual(couple.mine.summary.line, "Both in. Have a look.")

        couple.mine.setActive(false)
        couple.mine.setInFront(true)
        XCTAssertFalse(couple.mine.markSeen(shown.day), "the app is not in front")

        couple.mine.setActive(true)
        XCTAssertTrue(couple.couldBeSeen(couple.mine))
        XCTAssertTrue(couple.mine.markSeen(shown.day))
        XCTAssertEqual(couple.mine.summary.line, "You both posted")
    }

    func testAStoppedModelRemembersNothingAsSeen() async throws {
        let couple = RippleCouple()
        _ = try await openRound(couple)
        seen(couple.mine)
        couple.post(couple.mine)
        couple.post(couple.theirs)
        await couple.settle()
        let shown = try XCTUnwrap(couple.mine.board?.shown)
        await couple.mine.stop()
        XCTAssertFalse(couple.mine.markSeen(shown.day))
        let again = couple.relaunched(0)
        await again.start()
        XCTAssertTrue(again.isFirstLook(shown))
    }

    // MARK: Hurrying

    func testTheWaitingScreenHurriesTheSyncOnlyWhileItIsSeen() async throws {
        let couple = RippleCouple()
        _ = try await openRound(couple)
        let records = couple.world.phone(0).records
        couple.post(couple.mine)
        await couple.settle()
        guard case .waiting? = couple.mine.board?.shown?.phase else { return XCTFail("waiting for Miles") }
        XCTAssertFalse(records.isHurrying, "nobody is looking")

        seen(couple.mine)
        XCTAssertTrue(records.isHurrying, "experience 7.1: hurry while the waiting screen is up")
        couple.mine.setInFront(false)
        XCTAssertFalse(records.isHurrying, "another mini app came to the front")
        couple.mine.setInFront(true)
        XCTAssertTrue(records.isHurrying)

        couple.post(couple.theirs)
        await couple.settle()
        XCTAssertFalse(records.isHurrying, "both posted: nothing to wait for")
    }

    func testNothingRunsAfterStop() async throws {
        let couple = RippleCouple()
        _ = try await openRound(couple)
        let records = couple.world.phone(0).records
        await couple.mine.stop()
        // Another seat's screen hurries; the stopped model must not relax it.
        records.hurry()
        couple.mine.setActive(true)
        XCTAssertFalse(couple.mine.isActive, "a stopped model starts no timer")
        couple.mine.setActive(false)
        couple.mine.setInFront(true)
        couple.mine.tick()
        XCTAssertTrue(records.isHurrying)
        XCTAssertFalse(couple.mine.isActive)
    }

    // MARK: The window

    func testAChangeOfWindowNeverMovesARoundThatHasOpened() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple, after: 60)
        let opened = couple.schedule.round(on: first).opensAt
        couple.post(couple.mine)
        await couple.settle()
        XCTAssertTrue(couple.mine.setWindow(DailyWindow(start: 480, end: 720)))
        await couple.settle()

        for model in [couple.mine, couple.theirs] {
            let schedule = try XCTUnwrap(model.schedule)
            XCTAssertEqual(schedule.moment(on: first), opened, "today's moment stays where it was")
            XCTAssertEqual(model.board?.shown?.day, first)
            let next = first.adding(days: 1)
            XCTAssertEqual(
                schedule.moment(on: next),
                DailyMoment.instant(space: couple.world.space, day: next, window: DailyWindow(start: 480, end: 720), zone: couple.zone),
                "tomorrow's, more than an hour away, moves"
            )
        }
        guard case .waiting? = couple.mine.board?.shown?.phase else { return XCTFail("Juno still waits in today's round") }
        XCTAssertEqual(couple.theirs.summary.line, "Juno posted. Your turn.")
    }

    func testAMomentWithinTheHourKeepsItsTimeAndTheChangeStartsTheDayAfter() {
        let schedule = Fixture.schedule()
        let sunday = day(2026, 12, 20)
        let monday = sunday.adding(days: 1)
        let tuesday = monday.adding(days: 1)
        let now = schedule.moment(on: monday).addingTimeInterval(-30 * 60)
        let wanted = DailyWindow(start: 480, end: 720)
        let fixed = schedule.daysToFix(at: now, from: sunday, changingTo: wanted)
        XCTAssertEqual(Set(fixed.keys), [sunday, monday], "Sunday has opened and Monday's moment is within the hour")
        let changed = DailySchedule(space: Fixture.space, window: wanted, zone: Fixture.losAngeles, fixed: fixed)
        XCTAssertEqual(changed.moment(on: sunday), schedule.moment(on: sunday))
        XCTAssertEqual(changed.moment(on: monday), schedule.moment(on: monday))
        XCTAssertEqual(changed.minute(on: tuesday), DailyMoment.minute(space: Fixture.space, day: tuesday, window: wanted))
        XCTAssertEqual(schedule.fixing(fixed).fixing([monday: 1]).fixedMinute(on: monday), fixed[monday], "a fixed day keeps its minute")
        XCTAssertEqual(schedule.fixing(fixed).daysToFix(at: now, from: sunday, changingTo: wanted), [:], "nothing is written twice")
    }

    func testADayTheNewWindowWouldOpenWithinTheHourKeepsItsTime() throws {
        // A window just after midnight: at 23:50 tomorrow's moment would come within the hour
        // under it, though under the old window it is hours away.
        let schedule = Fixture.schedule()
        let wanted = DailyWindow(start: 0, end: 60)
        var today = day(2026, 12, 20)
        while DailyMoment.minute(space: Fixture.space, day: today.adding(days: 1), window: wanted) >= 45 {
            today = today.adding(days: 1)
        }
        let tomorrow = today.adding(days: 1)
        let now = WallClock.instant(day: today, minute: 23 * 60 + 50, in: Fixture.losAngeles)
        XCTAssertGreaterThan(schedule.moment(on: tomorrow), now.addingTimeInterval(3600))
        let fixed = schedule.daysToFix(at: now, from: today, changingTo: wanted)
        XCTAssertEqual(fixed[tomorrow], schedule.minute(on: tomorrow), "tomorrow keeps the time it had")
        XCTAssertNil(schedule.daysToFix(at: now, from: today)[tomorrow], "without a change nothing is near")
    }

    func testOnThePhoneTooAChangeKeepsTheTimeOfADayItWouldBringWithinTheHour() async throws {
        let couple = RippleCouple()
        await couple.open()
        let wanted = DailyWindow(start: 0, end: 60)
        var today = try XCTUnwrap(couple.mine.firstDay)
        while DailyMoment.minute(space: couple.world.space, day: today.adding(days: 1), window: wanted) >= 45 {
            today = today.adding(days: 1)
        }
        let tomorrow = today.adding(days: 1)
        await couple.move(to: WallClock.instant(day: today, minute: 23 * 60 + 50, in: couple.zone))
        let before = try XCTUnwrap(couple.mine.schedule).moment(on: tomorrow)
        XCTAssertTrue(couple.mine.setWindow(wanted))
        await couple.settle()
        for model in [couple.mine, couple.theirs] {
            XCTAssertEqual(try XCTUnwrap(model.schedule).moment(on: tomorrow), before, "tomorrow does not jump to just after midnight")
            XCTAssertEqual(
                try XCTUnwrap(model.schedule).minute(on: tomorrow.adding(days: 1)),
                DailyMoment.minute(space: couple.world.space, day: tomorrow.adding(days: 1), window: wanted)
            )
        }
    }

    func testAChangeThatArrivesLateNeverMovesARoundThatOpenedMeanwhile() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let next = first.adding(days: 1)
        let opens = couple.schedule.moment(on: next)
        await couple.move(to: opens.addingTimeInterval(-3 * 3600))
        couple.world.phone(1).isOffline = true
        XCTAssertTrue(couple.theirs.setWindow(DailyWindow(start: 1320, end: 1440)), "made offline, hours before the moment")
        // Juno's phone sees the round open; Miles's, still offline, sees it open at 22:00 or
        // later under the window it changed, and writes that down too.
        await couple.move(to: opens.addingTimeInterval(600))
        XCTAssertEqual(couple.mine.board?.shown?.phase, .due(partner: .nothing))
        await couple.move(to: WallClock.instant(day: next, minute: 23 * 60 + 59, in: couple.zone))
        couple.world.phone(1).isOffline = false
        await couple.settle()
        await couple.settle()
        for model in [couple.mine, couple.theirs] {
            XCTAssertEqual(try XCTUnwrap(model.schedule).moment(on: next), opens, "the round Juno saw open keeps its moment")
            XCTAssertEqual(model.board?.shown?.day, next)
        }
        XCTAssertTrue(couple.world.phone(1).records.failures(in: Daily.moments).isEmpty, "the time the server kept is simply taken")
    }

    func testAPostTakenOfflineUnderAChangedWindowGoesIntoTheRoundBothAgreeOn() async throws {
        // Miles changes the window offline three hours before the moment, so his phone still
        // shows yesterday's round as open; he posts ten minutes after the real moment.
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let today = first.adding(days: 1)
        let opens = couple.schedule.moment(on: today)
        await couple.move(to: opens.addingTimeInterval(-3 * 3600))
        couple.world.phone(1).isOffline = true
        let later = DailyWindow(start: 1380, end: 1440)
        XCTAssertTrue(couple.theirs.setWindow(later))
        await couple.move(to: opens.addingTimeInterval(10 * 60))
        XCTAssertEqual(couple.theirs.board?.shown?.day, first, "offline, Miles's phone guesses yesterday's round")
        XCTAssertTrue(couple.post(couple.theirs))
        guard case .sending? = couple.theirs.board?.shown?.phase else { return XCTFail("on its way") }

        couple.world.phone(1).isOffline = false
        await couple.settle()
        await couple.settle()
        await couple.settle()
        let records = couple.world.phone(1).records
        XCTAssertNil(records.get(Daily.posts, key: Daily.key(for: first)), "nothing lands in yesterday's closed round")
        let placed = try XCTUnwrap(records.get(Daily.posts, key: Daily.key(for: today)))
        XCTAssertFalse(placed.isPending)
        XCTAssertEqual(placed.value?.lateBy, 10 * 60, "ten minutes after the moment both agree on")
        for model in [couple.mine, couple.theirs] {
            XCTAssertEqual(try XCTUnwrap(model.schedule).moment(on: today), opens)
            XCTAssertEqual(model.board?.shown?.day, today)
        }
        XCTAssertEqual(couple.mine.summary.line, "Miles posted. Your turn.")
        XCTAssertNil(couple.mine.round(on: first)?.phase.theirs, "yesterday is not marked as Miles's")
        guard case .missed(partner: .nothing)? = couple.mine.round(on: first)?.phase else {
            return XCTFail("yesterday nobody posted: \(String(describing: couple.mine.round(on: first)?.phase))")
        }
    }

    func testOfTwoPostsHeldOfflineForOneAgreedDayTheFirstIsKeptAndTheSecondIsSaidNotSent() async throws {
        // Offline under a changed window, Miles's phone guesses yesterday's round ten minutes
        // after the real moment, then today's round once its own guess of the moment passes:
        // two posts, which both belong to today's round as both phones agree on it.
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let today = first.adding(days: 1)
        let opens = couple.schedule.moment(on: today)
        await couple.move(to: opens.addingTimeInterval(-3 * 3600))
        couple.world.phone(1).isOffline = true
        XCTAssertTrue(couple.theirs.setWindow(DailyWindow(start: 1380, end: 1440)))
        await couple.move(to: opens.addingTimeInterval(10 * 60))
        XCTAssertEqual(couple.theirs.board?.shown?.day, first)
        XCTAssertTrue(couple.post(couple.theirs, caption: "first"))
        let guessed = try XCTUnwrap(couple.theirs.schedule).moment(on: today)
        XCTAssertGreaterThan(guessed, opens.addingTimeInterval(10 * 60))
        await couple.move(to: guessed.addingTimeInterval(60))
        XCTAssertEqual(couple.theirs.board?.shown?.day, today, "offline, the phone now guesses today's round")
        XCTAssertTrue(couple.post(couple.theirs, caption: "second"))
        XCTAssertEqual(couple.theirs.round(on: today)?.secondNotSent, false, "nothing is said before the posts are placed")

        couple.world.phone(1).isOffline = false
        await couple.settle()
        await couple.settle()
        await couple.settle()
        let records = couple.world.phone(1).records
        XCTAssertNil(records.get(Daily.posts, key: Daily.key(for: first)))
        let kept = try XCTUnwrap(records.get(Daily.posts, key: Daily.key(for: today)))
        XCTAssertFalse(kept.isPending)
        XCTAssertEqual(kept.value?.caption, "first", "the first post taken is the one the day keeps")
        XCTAssertEqual(kept.value?.lateBy, 10 * 60)
        XCTAssertTrue(records.failures(in: Daily.posts).isEmpty, "the second is never sent over it")
        XCTAssertEqual(couple.theirs.round(on: today)?.secondNotSent, true, "the day says the second was not sent")
        XCTAssertEqual(couple.theirs.round(on: first)?.secondNotSent, false)
        XCTAssertEqual(couple.mine.round(on: today)?.secondNotSent, false, "only on the phone that took it")

        // Said again after a relaunch: the phone keeps it.
        let again = couple.relaunched(1)
        await again.start()
        await again.load()
        XCTAssertEqual(again.round(on: today)?.secondNotSent, true)
    }

    func testAPostHeldForADayThatAlreadyHasYourRecordIsNotSentOverIt() async throws {
        // Miles's post of today is already among his records (written by an earlier build,
        // say) when one held offline turns out to belong to today too.
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let today = first.adding(days: 1)
        let opens = couple.schedule.moment(on: today)
        await couple.move(to: opens.addingTimeInterval(-3 * 3600))
        couple.world.phone(1).isOffline = true
        XCTAssertTrue(couple.theirs.setWindow(DailyWindow(start: 1380, end: 1440)))
        await couple.move(to: opens.addingTimeInterval(10 * 60))
        XCTAssertTrue(couple.post(couple.theirs, caption: "held"))
        let records = couple.world.phone(1).records
        XCTAssertTrue(records.put(Fixture.post(takenAt: opens.addingTimeInterval(60), caption: "already"), in: Daily.posts, key: Daily.key(for: today)))

        couple.world.phone(1).isOffline = false
        await couple.settle()
        await couple.settle()
        let kept = try XCTUnwrap(records.get(Daily.posts, key: Daily.key(for: today)))
        XCTAssertEqual(kept.value?.caption, "already")
        XCTAssertTrue(records.failures(in: Daily.posts).isEmpty, "the held one is never sent over it")
        XCTAssertEqual(couple.theirs.round(on: today)?.secondNotSent, true)
    }

    func testTwoChangesOnOneDayNeverMoveADayThatHasOpened() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let second = first.adding(days: 1)
        await couple.move(to: couple.schedule.moment(on: second).addingTimeInterval(60))
        couple.post(couple.mine)
        await couple.settle()
        let firstMoment = try XCTUnwrap(couple.mine.schedule).moment(on: first)
        let secondMoment = try XCTUnwrap(couple.mine.schedule).moment(on: second)

        XCTAssertTrue(couple.theirs.setWindow(DailyWindow(start: 1380, end: 1440)))
        await couple.settle()
        XCTAssertTrue(couple.theirs.setWindow(DailyWindow(start: 1320, end: 1440)))
        await couple.settle()

        let third = second.adding(days: 1)
        for model in [couple.mine, couple.theirs] {
            let schedule = try XCTUnwrap(model.schedule)
            XCTAssertEqual(schedule.moment(on: first), firstMoment, "a day long gone keeps its moment")
            XCTAssertEqual(schedule.moment(on: second), secondMoment, "the open round, posted in, keeps its moment")
            XCTAssertEqual(model.board?.shown?.day, second, "the root stays on today's round")
            XCTAssertEqual(schedule.minute(on: third), DailyMoment.minute(space: couple.world.space, day: third, window: DailyWindow(start: 1320, end: 1440)))
        }
        guard case .waiting? = couple.mine.board?.shown?.phase else { return XCTFail("Juno still waits in today's round") }
    }

    func testBothPartnersChangingTheWindowAtOnceAgreeAndMoveNoOpenedDay() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let opened = try XCTUnwrap(couple.mine.schedule).moment(on: first)
        couple.world.phone(0).isOffline = true
        couple.world.phone(1).isOffline = true
        XCTAssertTrue(couple.mine.setWindow(DailyWindow(start: 480, end: 720)))
        XCTAssertTrue(couple.theirs.setWindow(DailyWindow(start: 1320, end: 1440)))
        couple.world.phone(0).isOffline = false
        couple.world.phone(1).isOffline = false
        await couple.settle()
        await couple.settle()

        let mine = try XCTUnwrap(couple.mine.schedule)
        let theirs = try XCTUnwrap(couple.theirs.schedule)
        XCTAssertTrue(mine.window.hasSameTimes(as: theirs.window), "one window won, the same on both")
        for offset in 0..<10 {
            let day = first.adding(days: offset)
            XCTAssertEqual(mine.moment(on: day), theirs.moment(on: day), "both phones agree on \(day)")
        }
        XCTAssertEqual(mine.moment(on: first), opened)
        XCTAssertTrue(couple.world.phone(0).records.failures(in: Daily.moments).isEmpty)
        XCTAssertTrue(couple.world.phone(1).records.failures(in: Daily.moments).isEmpty)
    }

    private struct NotAMinute: Codable, Sendable {
        var minute: String
    }

    func testMalformedFixedMomentsAreIgnoredOneByOne() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        let records = couple.world.phone(1).records
        let words = RecordCollection<NotAMinute>(Daily.momentsCollection, rule: .once)
        records.put(NotAMinute(minute: "noon"), in: words, key: Daily.key(for: first))
        records.put(DailyFixedMoment(minute: 5000), in: Daily.moments, key: Daily.key(for: first.adding(days: 1)))
        records.put(DailyFixedMoment(minute: 700), in: Daily.moments, key: "someday")
        await couple.settle()
        // The day before the third day, a well-formed record for it.
        await couple.move(to: couple.schedule.moment(on: first.adding(days: 1)).addingTimeInterval(-2 * 3600))
        records.put(DailyFixedMoment(minute: 700), in: Daily.moments, key: Daily.key(for: first.adding(days: 2)))
        await couple.settle()

        let schedule = try XCTUnwrap(couple.mine.schedule)
        XCTAssertEqual(schedule.fixed, [first.adding(days: 2): 700], "only the well-formed one counts")
        XCTAssertEqual(schedule.moment(on: first), couple.schedule.moment(on: first), "a malformed one leaves the window's moment")
        XCTAssertEqual(schedule.moment(on: first.adding(days: 1)), couple.schedule.moment(on: first.adding(days: 1)))
        XCTAssertEqual(schedule.minute(on: first.adding(days: 2)), 700)
        XCTAssertFalse(couple.mine.needsUpdate)
        let ignored = [first, first.adding(days: 1)].map(Daily.key(for:))
        XCTAssertTrue(
            couple.world.phone(0).records.mine(Daily.moments).allSatisfy { !ignored.contains($0.key) } && couple.world.phone(0).records.failures(in: Daily.moments).isEmpty,
            "a day with a record this build ignores is not written again and again"
        )
    }

    func testANewerRecordUnderAKeyThatIsNotADayAsksForNothing() async throws {
        let couple = RippleCouple()
        await couple.open()
        let newer = RecordCollection<DailyFixedMoment>(Daily.momentsCollection, rule: .once, version: 99)
        couple.world.phone(1).records.put(DailyFixedMoment(minute: 700), in: newer, key: "not-a-day")
        await couple.settle()
        XCTAssertFalse(couple.mine.needsUpdate)
        XCTAssertFalse(couple.theirs.needsUpdate)
        XCTAssertNotNil(couple.mine.board)
    }

    private struct NotAStart: Codable, Sendable {
        var day: Int
    }

    func testAStartRecordThisBuildCannotReadStillLetsTheRoundsOpen() async throws {
        let couple = RippleCouple()
        let garbage = RecordCollection<NotAStart>(Daily.startCollection, rule: .once)
        couple.world.phone(1).records.put(NotAStart(day: 7), in: garbage, key: Daily.startKey)
        await couple.world.settle()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        for day in [first, first.adding(days: 1)] {
            await couple.move(to: couple.schedule.moment(on: day).addingTimeInterval(60))
            for model in [couple.mine, couple.theirs] {
                XCTAssertEqual(model.board?.shown?.day, day)
                XCTAssertEqual(model.board?.shown?.phase, .due(partner: .nothing), "the round of \(day) opens")
            }
        }
    }

    func testAFixedMomentFromAClockThatRanAheadIsIgnoredForGood() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let ahead = first.adding(days: 10)
        couple.world.phone(1).records.put(DailyFixedMoment(minute: 700), in: Daily.moments, key: Daily.key(for: ahead))
        await couple.settle()
        XCTAssertNil(try XCTUnwrap(couple.mine.schedule).fixedMinute(on: ahead), "ten days ahead: not read")
        XCTAssertTrue(couple.mine.setWindow(DailyWindow(start: 480, end: 720)))
        await couple.move(to: WallClock.instant(day: ahead.adding(days: -1), minute: 60, in: couple.zone))
        let schedule = try XCTUnwrap(couple.mine.schedule)
        XCTAssertNil(schedule.fixedMinute(on: ahead), "written long before its day began: still not read")
        XCTAssertEqual(schedule.minute(on: ahead), DailyMoment.minute(space: couple.world.space, day: ahead, window: DailyWindow(start: 480, end: 720)))
        XCTAssertEqual(try XCTUnwrap(couple.theirs.schedule).moment(on: ahead), schedule.moment(on: ahead))
    }

    func testAPhoneWhoseClockRunsBehindStillReadsTheMomentTheServerHolds() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let tomorrow = first.adding(days: 1)
        couple.world.phone(1).records.put(DailyFixedMoment(minute: 700), in: Daily.moments, key: Daily.key(for: tomorrow))
        await couple.settle()
        XCTAssertEqual(try XCTUnwrap(couple.mine.schedule).fixedMinute(on: tomorrow), 700)

        // Juno's phone again, its clock a day and a half behind: tomorrow is two days ahead of it.
        couple.world.phone(0).relaunch()
        let behind = DailyModel(RippleCouple.context(couple.world.phone(0), world: couple.world, zone: couple.zone, behind: 36 * 3600), firstWeekday: 1)
        await behind.start()
        await behind.load()
        await couple.world.settle()
        behind.tick()
        let schedule = try XCTUnwrap(behind.schedule)
        XCTAssertEqual(schedule.fixedMinute(on: tomorrow), 700, "the moment Miles's phone shows, not one of its own")
        XCTAssertEqual(schedule.moment(on: tomorrow), try XCTUnwrap(couple.theirs.schedule).moment(on: tomorrow))
    }

    func testAClockThatRanAheadSpendsNoKeysOfDaysToCome() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        // One launch of Miles's phone with its clock three days ahead, online throughout: by
        // the server's time it is the first day, so it fixes nothing after the second.
        let ahead = DailyModel(
            RippleCouple.context(couple.world.phone(1), world: couple.world, zone: couple.zone, behind: -3 * 86_400), firstWeekday: 1
        )
        await ahead.start()
        await ahead.load()
        for _ in 0..<3 {
            await couple.world.settle()
            ahead.tick()
        }
        await ahead.stop()
        let server = couple.world.phone(0).records
        for day in [first.adding(days: 2), first.adding(days: 3)] {
            XCTAssertTrue(server.all(Daily.moments).filter { Daily.moment(fromKey: $0.key)?.day == day }.isEmpty, "no key of \(day) spent")
        }

        // The third day's round opens at the window's moment; Juno posts in it.
        let third = first.adding(days: 3)
        let opens = couple.schedule.moment(on: third)
        await couple.move(to: opens.addingTimeInterval(60))
        XCTAssertTrue(couple.post(couple.mine))
        await couple.settle()
        XCTAssertNotNil(server.get(Daily.moments, key: Daily.key(for: third)), "fixed under the day's own key")
        XCTAssertEqual(couple.mine.fixedMoments[third], DailyMoment.minute(space: couple.world.space, day: third, window: DailyWindow()))

        // A change of window now never moves the round that opened.
        XCTAssertTrue(couple.theirs.setWindow(DailyWindow(start: 1380, end: 1440)))
        await couple.settle()
        for model in [couple.mine, couple.theirs] {
            XCTAssertEqual(try XCTUnwrap(model.schedule).moment(on: third), opens)
            XCTAssertEqual(model.board?.shown?.day, third, "the board stays on the third day")
        }
        guard case .waiting? = couple.mine.board?.shown?.phase else { return XCTFail("Juno still waits in the third day's round") }
    }

    /// The phone `badClock` once runs with its clock three days ahead and stays online while
    /// it does. Later, its clock right, it stays online; the partner goes offline twenty
    /// hours before the third day's moment and changes the window there. The phone online
    /// fixes the day as its moment comes and posts in the round; the offline phone, by its own
    /// window, fixes the day later and reconnects. The day stays where the online phone fixed
    /// it: the launch with the clock ahead spent none of the third day's keys.
    private func clockAheadThenOnline(badClock: Int) async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let ahead = DailyModel(
            RippleCouple.context(couple.world.phone(badClock), world: couple.world, zone: couple.zone, behind: -3 * 86_400), firstWeekday: 1
        )
        await ahead.start()
        await ahead.load()
        for _ in 0..<3 {
            await couple.world.settle()
            ahead.tick()
        }
        await ahead.stop()
        let third = first.adding(days: 3)
        let opens = couple.schedule.moment(on: third)

        let online = badClock == 0 ? couple.mine : couple.theirs
        let away = badClock == 0 ? couple.theirs : couple.mine
        await couple.move(to: opens.addingTimeInterval(-20 * 3600))
        couple.world.phone(1 - badClock).isOffline = true
        XCTAssertTrue(away.setWindow(DailyWindow(start: 1380, end: 1440)))
        let later = try XCTUnwrap(away.schedule).moment(on: third)
        XCTAssertGreaterThan(later, opens.addingTimeInterval(20 * 60), "offline, the new window puts the moment later")

        await couple.move(to: opens.addingTimeInterval(-30 * 60))
        XCTAssertNotNil(online.fixedMoments[third], "the phone online fixes the day as its moment comes")
        await couple.move(to: opens.addingTimeInterval(10 * 60))
        XCTAssertTrue(couple.post(online))
        await couple.move(to: later.addingTimeInterval(5 * 60))

        couple.world.phone(1 - badClock).isOffline = false
        await couple.settle()
        await couple.settle()
        for model in [couple.mine, couple.theirs] {
            XCTAssertEqual(try XCTUnwrap(model.schedule).moment(on: third), opens, "the day stays where the phone online fixed it")
        }
        guard case .waiting? = online.round(on: third)?.phase else {
            return XCTFail("the posted round has not moved: \(String(describing: online.round(on: third)?.phase))")
        }
    }

    func testAClockThatRanAheadOnJunosPhoneLeavesItAbleToFixTheDayLater() async throws {
        try await clockAheadThenOnline(badClock: 0)
    }

    func testAClockThatRanAheadOnMilessPhoneLeavesItAbleToFixTheDayLater() async throws {
        try await clockAheadThenOnline(badClock: 1)
    }

    /// Installed with nothing pulled: nothing is fixed before the first sync, and from it on
    /// today's moment is fixed as it comes within the hour.
    func testRightAfterInstallAPhoneFixesTodayFromItsFirstSync() async throws {
        let zone = Fixture.losAngeles
        let probe = RippleCouple(zone: zone)
        let today = WallClock.day(at: probe.world.clock.now, in: zone).adding(days: 1)
        let couple = RippleCouple(zone: zone, start: probe.schedule.moment(on: today).addingTimeInterval(-20 * 60))
        await couple.mine.start()
        couple.mine.setActive(false)
        await couple.mine.load()
        couple.mine.tick()
        XCTAssertEqual(couple.mine.firstDay, today)
        XCTAssertTrue(couple.world.phone(0).records.all(Daily.moments).isEmpty, "before the first sync the window decides")
        await couple.settle()
        await couple.settle()
        XCTAssertEqual(couple.world.phone(0).records.get(Daily.moments, key: Daily.key(for: today))?.isPending, false)
        XCTAssertEqual(couple.mine.fixedMoments[today], couple.schedule.minute(on: today))
    }

    /// Installed at ten to midnight: from the first sync on, a change of window keeps the time
    /// of tomorrow's moment that the new window would bring within the hour.
    func testRightAfterInstallAPhoneKeepsTomorrowsTimeAcrossAChangeOfWindow() async throws {
        let zone = Fixture.losAngeles
        let probe = RippleCouple(zone: zone)
        let wanted = DailyWindow(start: 0, end: 60)
        var today = WallClock.day(at: probe.world.clock.now, in: zone).adding(days: 1)
        while DailyMoment.minute(space: probe.world.space, day: today.adding(days: 1), window: wanted) >= 45 {
            today = today.adding(days: 1)
        }
        let tomorrow = today.adding(days: 1)
        let couple = RippleCouple(zone: zone, start: WallClock.instant(day: today, minute: 23 * 60 + 50, in: zone))
        await couple.mine.start()
        couple.mine.setActive(false)
        await couple.mine.load()
        await couple.settle()
        let before = try XCTUnwrap(couple.mine.schedule).moment(on: tomorrow)
        XCTAssertTrue(couple.mine.setWindow(wanted))
        await couple.settle()
        XCTAssertEqual(couple.world.phone(0).records.get(Daily.moments, key: Daily.key(for: tomorrow))?.isPending, false)
        XCTAssertEqual(try XCTUnwrap(couple.mine.schedule).moment(on: tomorrow), before, "tomorrow does not jump to just after midnight")
    }

    /// An older build on Miles's phone, its clock three days ahead, once wrote the third day's
    /// key too early. The phone `offline` goes offline twenty hours before that day's moment and changes the
    /// window there; the other phone fixes the day under its own key and posts in the round.
    /// The offline phone fixes the day under its own key by its own window, later, and
    /// reconnects. The day stays where the phone that stayed online fixed it.
    private func lateMemberKey(offline: Int) async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let third = first.adding(days: 3)
        couple.world.phone(1).records.put(DailyFixedMoment(minute: 700), in: Daily.moments, key: Daily.key(for: third))
        await couple.world.settle()
        let opens = couple.schedule.moment(on: third)
        XCTAssertNotNil(couple.world.phone(0).records.get(Daily.moments, key: Daily.key(for: third)))

        let away = offline == 0 ? couple.mine : couple.theirs
        let online = offline == 0 ? couple.theirs : couple.mine
        await couple.move(to: opens.addingTimeInterval(-20 * 3600))
        couple.world.phone(offline).isOffline = true
        XCTAssertTrue(away.setWindow(DailyWindow(start: 1380, end: 1440)))
        let later = try XCTUnwrap(away.schedule).moment(on: third)
        XCTAssertGreaterThan(later, opens.addingTimeInterval(20 * 60), "offline, the new window puts the moment later")

        // The phone online fixes the day as its moment comes, and posts ten minutes after it.
        await couple.move(to: opens.addingTimeInterval(-30 * 60))
        XCTAssertNotNil(online.fixedMoments[third])
        await couple.move(to: opens.addingTimeInterval(10 * 60))
        XCTAssertTrue(couple.post(online))
        await couple.move(to: later.addingTimeInterval(5 * 60))
        XCTAssertNotNil(away.fixedMoments[third], "offline, the phone fixed the day by its own window")

        couple.world.phone(offline).isOffline = false
        await couple.settle()
        await couple.settle()
        let server = couple.world.phone(1 - offline).records
        for phone in [0, 1] {
            XCTAssertNotNil(server.get(Daily.moments, key: Daily.momentKey(for: third, by: couple.world.phone(phone).me)), "both own keys reached the server")
        }
        for model in [couple.mine, couple.theirs] {
            XCTAssertEqual(try XCTUnwrap(model.schedule).moment(on: third), opens, "the key that arrived first keeps the day")
        }
        guard case .waiting? = online.round(on: third)?.phase else {
            return XCTFail("the posted round has not moved: \(String(describing: online.round(on: third)?.phase))")
        }
    }

    func testAMemberKeyThatArrivesLateNeverTakesOverADayJunoOffline() async throws {
        try await lateMemberKey(offline: 0)
    }

    func testAMemberKeyThatArrivesLateNeverTakesOverADayMilesOffline() async throws {
        try await lateMemberKey(offline: 1)
    }

    func testNoMemberKeyIsWrittenWhileTheDaysOwnRecordIsOnItsWay() {
        let day = day(2026, 12, 20)
        let zone = Fixture.losAngeles
        let juno = MemberID("a-juno")
        // On its way, written by a clock that would make it too early to count.
        let early = WallClock.instant(day: day.adding(days: -3), minute: 600, in: zone)
        let pending = DailyMomentRecords.Read(key: Daily.key(for: day), value: DailyFixedMoment(minute: 600), writtenAt: early, isPending: true)
        let known = DailyMomentRecords([pending], members: [juno], zone: zone)
        XCTAssertFalse(known.decided.contains(day))
        XCTAssertNil(known.keyToWrite(for: day, me: juno), "whether the day's record counts is known only once the server has it")
        let stamped = DailyMomentRecords.Read(key: Daily.key(for: day), value: DailyFixedMoment(minute: 600), writtenAt: early, isPending: false)
        XCTAssertEqual(DailyMomentRecords([stamped], members: [juno], zone: zone).keyToWrite(for: day, me: juno), Daily.momentKey(for: day, by: juno))
    }

    func testOnlyTheSpacesMembersHaveKeysOfTheirOwn() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let day = first.adding(days: 1)
        let records = couple.world.phone(1).records
        let stranger = MemberID("not-a-member")
        // Written the day before: each would count if its key were accepted.
        await couple.move(to: WallClock.instant(day: first, minute: 23 * 60, in: couple.zone))
        records.put(DailyFixedMoment(minute: 600), in: Daily.moments, key: Daily.momentKey(for: day, by: stranger))
        records.put(DailyFixedMoment(minute: 610), in: Daily.moments, key: Daily.key(for: day) + ".")
        records.put(DailyFixedMoment(minute: 620), in: Daily.moments, key: Daily.key(for: day) + "." + couple.world.phone(1).me.rawValue + ".x")
        await couple.settle()
        XCTAssertNil(try XCTUnwrap(couple.mine.schedule).fixedMinute(on: day), "none of them is a member's key")
        XCTAssertNil(Daily.moment(fromKey: Daily.key(for: day) + "."))
        XCTAssertNil(Daily.moment(fromKey: Daily.key(for: day) + ".a.b"))
        XCTAssertEqual(Daily.moment(fromKey: Daily.key(for: day) + ".a")?.member, MemberID("a"))
    }

    func testWrittenAtTheSameTimeTheDaysOwnKeyComesFirst() {
        let day = day(2026, 12, 20)
        let zone = Fixture.losAngeles
        let at = WallClock.instant(day: day.adding(days: -1), minute: 600, in: zone)
        let juno = MemberID("a-juno")
        let reads = [
            DailyMomentRecords.Read(key: Daily.momentKey(for: day, by: juno), value: DailyFixedMoment(minute: 610), writtenAt: at, isPending: false),
            DailyMomentRecords.Read(key: Daily.key(for: day), value: DailyFixedMoment(minute: 600), writtenAt: at, isPending: false),
        ]
        XCTAssertEqual(DailyMomentRecords(reads, members: [juno], zone: zone).fixed[day], 600)
        let earlier = DailyMomentRecords.Read(key: Daily.momentKey(for: day, by: juno), value: DailyFixedMoment(minute: 610), writtenAt: at.addingTimeInterval(-1), isPending: false)
        XCTAssertEqual(DailyMomentRecords([reads[1], earlier], members: [juno], zone: zone).fixed[day], 610, "the earlier stamp decides, whatever the key")
        let pending = DailyMomentRecords.Read(key: Daily.momentKey(for: day, by: juno), value: DailyFixedMoment(minute: 610), writtenAt: at.addingTimeInterval(-60), isPending: true)
        XCTAssertEqual(DailyMomentRecords([pending], members: [juno], zone: zone).fixed[day], 610, "on its way, it decides while nothing on the server does")
        XCTAssertEqual(DailyMomentRecords([pending, reads[1]], members: [juno], zone: zone).fixed[day], 600, "and gives way to one on the server")
    }

    func testBothPhonesFixingADayUnderTheirOwnKeysAtOnceAgree() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let day = first.adding(days: 3)
        // The day's own key holds a record written days too early: it decides nothing.
        couple.world.phone(1).records.put(DailyFixedMoment(minute: 700), in: Daily.moments, key: Daily.key(for: day))
        await couple.settle()
        // Both phones reach the hour before the moment in the same sync and write at once.
        await couple.move(to: couple.schedule.moment(on: day).addingTimeInterval(-30 * 60))
        await couple.settle()
        let records = couple.world.phone(0).records
        for phone in [0, 1] {
            XCTAssertNotNil(records.get(Daily.moments, key: Daily.momentKey(for: day, by: couple.world.phone(phone).me)), "phone \(phone) wrote its own key")
        }
        let mine = try XCTUnwrap(couple.mine.schedule)
        let theirs = try XCTUnwrap(couple.theirs.schedule)
        XCTAssertNotNil(mine.fixedMinute(on: day))
        XCTAssertEqual(mine.fixedMinute(on: day), theirs.fixedMinute(on: day))

        // Two different minutes under the two members' keys: both phones read the same one,
        // the first by member id.
        let other = first.adding(days: 5)
        couple.world.phone(0).records.put(DailyFixedMoment(minute: 600), in: Daily.moments, key: Daily.key(for: other))
        await couple.settle()
        await couple.move(to: WallClock.instant(day: other.adding(days: -1), minute: 60, in: couple.zone))
        let ids = [couple.world.phone(0).me, couple.world.phone(1).me]
        couple.world.phone(0).records.put(DailyFixedMoment(minute: 610), in: Daily.moments, key: Daily.momentKey(for: other, by: ids[0]))
        couple.world.phone(1).records.put(DailyFixedMoment(minute: 620), in: Daily.moments, key: Daily.momentKey(for: other, by: ids[1]))
        await couple.settle()
        let expected = ids[0] < ids[1] ? 610 : 620
        XCTAssertEqual(try XCTUnwrap(couple.mine.schedule).fixedMinute(on: other), expected)
        XCTAssertEqual(try XCTUnwrap(couple.theirs.schedule).fixedMinute(on: other), expected)
    }

    func testAFixedMomentCountsOnlyNearItsDay() {
        let zone = Fixture.losAngeles
        let sunday = day(2026, 12, 20)
        let saturdayMorning = WallClock.instant(day: sunday.adding(days: -1), minute: 9 * 60, in: zone)
        XCTAssertTrue(DailyFixedMoment.counts(for: sunday, writtenAt: saturdayMorning, in: zone))
        XCTAssertFalse(DailyFixedMoment.counts(for: sunday.adding(days: 1), writtenAt: saturdayMorning, in: zone), "written two days ahead")
        let fridayNight = WallClock.instant(day: sunday.adding(days: -2), minute: 23 * 60, in: zone)
        XCTAssertFalse(DailyFixedMoment.counts(for: sunday, writtenAt: fridayNight, in: zone), "written before Saturday began")
        let schedule = Fixture.schedule()
        for minute in stride(from: 0, to: 1440, by: 30) {
            let now = WallClock.instant(day: sunday, minute: minute, in: zone)
            let last = schedule.daysToFix(at: now, from: sunday.adding(days: -3)).keys.max()
            XCTAssertLessThanOrEqual(last ?? sunday, sunday.adding(days: 1), "never more than a day ahead")
        }
        XCTAssertNil(schedule.daysToFix(at: saturdayMorning.addingTimeInterval(86_400 * 2), from: sunday, taken: [sunday])[sunday])
    }

    func testTimesWrittenByANewerBuildShowNoMomentAndAskForAnUpdate() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        let newer = RecordCollection<DailyFixedMoment>(Daily.momentsCollection, rule: .once, version: 2)
        couple.world.phone(1).records.put(DailyFixedMoment(minute: 700), in: newer, key: Daily.key(for: first))
        await couple.settle()
        XCTAssertTrue(couple.mine.needsUpdate)
        XCTAssertNil(couple.mine.schedule, "this build cannot know the moments: it shows none")
        XCTAssertNil(couple.mine.board)
        XCTAssertEqual(couple.mine.notifications(from: couple.world.clock.now), [])
        XCTAssertEqual(couple.mine.summary.line, DailyWords.needsUpdateLine)
        couple.mine.captured(Data([1]))
        couple.mine.captured(Data([2]))
        XCTAssertFalse(couple.mine.post(), "nothing is posted against moments it cannot read")
        XCTAssertFalse(couple.mine.setWindow(DailyWindow(start: 480, end: 720)))

        await couple.move(to: couple.schedule.moment(on: first.adding(days: 2)).addingTimeInterval(60))
        XCTAssertFalse(couple.mine.needsUpdate, "two days on, the day it decides is gone: nothing is locked for good")
        XCTAssertNotNil(couple.mine.board)
    }

    func testAWindowWrittenByANewerBuildAsksForAnUpdate() async throws {
        let couple = RippleCouple()
        await couple.open()
        let newer = RecordCollection<DailyWindow>(Daily.settingsCollection, version: DailyWindow.version + 1)
        couple.world.phone(1).records.put(DailyWindow(start: 480, end: 720), in: newer, key: Daily.windowKey)
        await couple.settle()
        XCTAssertTrue(couple.mine.needsUpdate)
        XCTAssertNil(couple.mine.board, "no moment is shown rather than the default window's")
    }

    func testALongHistoryOfChangesNeverReTimesADay() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple, after: 600)
        let windows = [DailyWindow(start: 480, end: 720), DailyWindow(start: 1260, end: 1440), DailyWindow(start: 0, end: 120), DailyWindow()]
        var seenAt: [DayStamp: Date] = [:]
        var day = first
        for index in 0..<70 {
            let schedule = try XCTUnwrap(couple.mine.schedule)
            await couple.move(to: schedule.moment(on: day).addingTimeInterval(600))
            seenAt[day] = try XCTUnwrap(couple.mine.schedule).moment(on: day)
            let model = index.isMultiple(of: 2) ? couple.mine : couple.theirs
            XCTAssertTrue(model.setWindow(windows[index % windows.count]))
            await couple.settle()
            day = try XCTUnwrap(couple.mine.schedule).openRound(at: couple.world.clock.now).day.adding(days: 1)
        }
        XCTAssertGreaterThanOrEqual(seenAt.count, 60)
        for model in [couple.mine, couple.theirs] {
            let schedule = try XCTUnwrap(model.schedule)
            for (day, moment) in seenAt {
                XCTAssertEqual(schedule.moment(on: day), moment, "\(day) keeps the moment it opened at")
            }
        }
    }

    func testAWindowIsWrittenAsVersionTwoAndVersionOneStillReads() throws {
        XCTAssertEqual(try Fixture.json(DailyWindow()), #"{"end":1260,"start":600,"v":2}"#)
        let older = try Fixture.decode(DailyWindow.self, #"{"end":720,"start":480,"v":1}"#)
        XCTAssertTrue(older.isValid)
        XCTAssertTrue(older.normalized.hasSameTimes(as: DailyWindow(start: 480, end: 720)))
        XCTAssertEqual(try Fixture.json(DailyFixedMoment(minute: 812)), #"{"minute":812}"#)
    }

    // MARK: A full space

    func testAPostRefusedBecauseTheSpaceIsFullSaysSoAndOffersNoTryAgain() async throws {
        let couple = RippleCouple()
        _ = try await openRound(couple)
        var limits = couple.world.server.limits
        limits.mediaBytesPerSpace = 2
        couple.world.server.limits = limits
        couple.post(couple.mine, caption: "Kept")
        await couple.settle()
        let shown = try XCTUnwrap(couple.mine.board?.shown)
        guard case let .sending(post, .spaceFull, _) = shown.phase else {
            return XCTFail("a quota refusal is its own state: \(shown.phase)")
        }
        XCTAssertEqual(post.caption, "Kept")
        XCTAssertEqual(couple.mine.summary.line, "This space is full")
        XCTAssertEqual(couple.mine.words.heading(for: shown, at: couple.world.clock.now).title, "This space is full")
        XCTAssertNil(couple.mine.words.lineUnderPair(for: shown.phase, streak: 3, isToday: true))
        let photo = await couple.mine.photo(post.back)
        XCTAssertEqual(photo, Data([1, 2, 3, 4]), "the photos stay on the phone")
    }

    func testAPostRefusedForAFullSpaceGoesQuietlyOnceThereIsRoom() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        var limits = couple.world.server.limits
        let room = limits.mediaBytesPerSpace
        limits.mediaBytesPerSpace = 2
        couple.world.server.limits = limits
        couple.post(couple.mine, caption: "Kept")
        await couple.settle()
        guard case .sending(_, .spaceFull, _)? = couple.mine.board?.shown?.phase else { return XCTFail("refused for a full space") }

        limits.mediaBytesPerSpace = room
        couple.world.server.limits = limits
        await couple.move(to: couple.world.clock.now.addingTimeInterval(DailyModel.spaceFullRetry / 2))
        guard case .sending(_, .spaceFull, _)? = couple.mine.board?.shown?.phase else { return XCTFail("not sent again at once") }
        await couple.move(to: couple.world.clock.now.addingTimeInterval(DailyModel.spaceFullRetry))
        await couple.settle()
        let record = try XCTUnwrap(couple.world.phone(0).records.get(Daily.posts, key: Daily.key(for: first)))
        XCTAssertFalse(record.isPending, "sent again, with no tap, once there was room")
        XCTAssertTrue(couple.world.phone(0).records.failures(in: Daily.posts).isEmpty)
        guard case .waiting? = couple.mine.board?.shown?.phase else { return XCTFail("delivered: \(String(describing: couple.mine.board?.shown?.phase))") }
    }

    func testAPostRefusedForAFullSpaceIsForgottenWhenItsRoundCloses() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        var limits = couple.world.server.limits
        limits.mediaBytesPerSpace = 2
        couple.world.server.limits = limits
        couple.post(couple.mine)
        await couple.settle()
        let post = try XCTUnwrap(couple.mine.board?.shown?.phase.mine)

        await couple.move(to: couple.schedule.moment(on: first.adding(days: 1)).addingTimeInterval(60))
        XCTAssertTrue(couple.world.phone(0).records.failures(in: Daily.posts).isEmpty, "the refusal is let go")
        let photo = await couple.mine.photo(post.back)
        XCTAssertNil(photo, "and the photos with it")
        XCTAssertFalse(couple.mine.ledger.spaceFull.contains(first), "the day no longer reads as a full space")
        XCTAssertNil(couple.mine.round(on: first)?.phase.mine)
        for model in [couple.mine, couple.relaunched(0)] {
            await model.start()
            let view = try XCTUnwrap(model.round(on: first))
            XCTAssertTrue(view.couldNotSend)
            let heading = model.words.heading(for: view, at: couple.world.clock.now)
            XCTAssertEqual(heading.title, "Your photo wasn't sent")
            XCTAssertEqual(heading.subtitle, DailyWords.spaceWasFullLine, "one quiet line says why")
        }
        XCTAssertFalse(try XCTUnwrap(couple.theirs.round(on: first)).couldNotSend, "only on the phone whose post it was")
    }

    func testOnlyTheMembersOwnFullSpaceRefusalIsSentAgainOrLetGo() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        var limits = couple.world.server.limits
        limits.mediaBytesPerSpace = 2
        couple.world.server.limits = limits
        couple.post(couple.mine)
        await couple.settle()
        // Another member's seat on the same phone, over the same records.
        let other = DailyModel(RippleCouple.context(couple.world.phone(0), world: couple.world, zone: couple.zone, me: couple.world.phone(1).me), firstWeekday: 1)
        await other.start()
        await couple.world.advance(by: couple.schedule.moment(on: first.adding(days: 1)).timeIntervalSince(couple.world.clock.now) + 60)
        other.tick()
        XCTAssertEqual(couple.world.phone(0).records.failures(in: Daily.posts).count, 1, "the other seat leaves Juno's refusal alone")
        couple.mine.tick()
        XCTAssertTrue(couple.mine.round(on: first)?.couldNotSend ?? false)
    }

    // MARK: The camera's files

    func testTypingACaptionWritesNoPhotoAndAKilledAppGetsThePairBack() async throws {
        let couple = RippleCouple()
        _ = try await openRound(couple)
        couple.mine.captured(Data([1, 1]))
        couple.mine.captured(Data([2, 2]))
        couple.mine.setCaption("Des")
        couple.mine.setCaption("Desk")
        let folder = couple.world.phone(0).store.miniApp(MiniAppID(Daily.miniAppID))
        let me = couple.world.phone(0).me.rawValue
        let written = try XCTUnwrap(folder.load(Store.Document<DailyCapture>(name: "capture-\(me)")))
        XCTAssertNil(written.back, "the file written on every keystroke holds no photo")
        XCTAssertNil(written.front)
        XCTAssertEqual(written.caption, "Desk")

        let again = couple.relaunched(0)
        await again.start()
        XCTAssertEqual(again.capture.step, .review)
        XCTAssertEqual(again.capture.back, Data([1, 1]))
        XCTAssertEqual(again.capture.front, Data([2, 2]))
        XCTAssertEqual(again.capture.caption, "Desk")
    }

    func testACaptureWhosePhotoIsMissingStartsAgain() {
        var capture = DailyCapture()
        let back = UUID()
        let front = UUID()
        capture.captured(Data([1]), id: back, at: Date(timeIntervalSince1970: 0))
        capture.captured(Data([2]), id: front, at: Date(timeIntervalSince1970: 1))
        capture.caption = "Kept"
        let restored = capture.withoutPhotos.restoring(back: DailyCapture.Photo(id: back, data: Data([1])), front: nil)
        XCTAssertEqual(restored.step, .back)
        XCTAssertNil(restored.back)
        XCTAssertNil(restored.backID)
        XCTAssertEqual(restored.caption, "Kept")
        XCTAssertEqual(
            capture.withoutPhotos.restoring(back: DailyCapture.Photo(id: back, data: Data([1])), front: DailyCapture.Photo(id: front, data: Data([2]))),
            capture
        )
    }

    func testAPhotoFromAnEarlierTakeIsNeverPairedWithANewTime() async throws {
        // Killed after a retake and a new back photo, before that photo reached the disk: the
        // file still holds the earlier take's back photo, under the earlier id.
        var capture = DailyCapture()
        capture.captured(Data([1]), id: UUID(), at: Date(timeIntervalSince1970: 0))
        let earlier = DailyCapture.Photo(id: try XCTUnwrap(capture.backID), data: Data([1]))
        capture.retake()
        capture.captured(Data([3]), id: UUID(), at: Date(timeIntervalSince1970: 100))
        let restored = capture.withoutPhotos.restoring(back: earlier, front: nil)
        XCTAssertEqual(restored.step, .back, "the earlier photo is not this take's")
        XCTAssertNil(restored.back)
        XCTAssertNil(restored.takenAt)

        // And on the phone, each photo's file names the id the step names.
        let couple = RippleCouple()
        _ = try await openRound(couple)
        couple.mine.captured(Data([1, 1]))
        couple.mine.retake()
        couple.mine.captured(Data([3, 3]))
        let again = couple.relaunched(0)
        await again.start()
        XCTAssertEqual(again.capture.step, .front)
        XCTAssertEqual(again.capture.back, Data([3, 3]))
        XCTAssertEqual(again.capture.backID, couple.mine.capture.backID)
    }

    func testAFailedBackPhotoIsNotSaidOnceTheBackPhotoIsTaken() async throws {
        let couple = RippleCouple()
        _ = try await openRound(couple)
        couple.mine.photoCouldNotBeTaken()
        XCTAssertTrue(couple.mine.lastPhotoFailed)
        couple.mine.captured(Data([1]))
        XCTAssertEqual(couple.mine.capture.step, .front)
        XCTAssertFalse(couple.mine.lastPhotoFailed, "the failure was the back photo's, and that one is taken")
    }

    func testPostingFixesTheMomentOfTheRoundItIsFor() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        // The clock moves past the moment with no tick on this phone: nothing fixed it yet.
        await couple.world.advance(by: couple.schedule.moment(on: first).timeIntervalSince(couple.world.clock.now) + 120)
        XCTAssertNil(couple.world.phone(0).records.get(Daily.moments, key: Daily.key(for: first)))
        couple.mine.captured(Data([1]))
        couple.mine.captured(Data([2]))
        XCTAssertTrue(couple.mine.post())
        XCTAssertEqual(
            couple.world.phone(0).records.get(Daily.moments, key: Daily.key(for: first))?.value?.minute,
            couple.schedule.minute(on: first),
            "the moment the post is judged against is written down with it"
        )
    }

    func testAPhotoThatFailedIsSaidUntilThePhotoIsTaken() async throws {
        let couple = RippleCouple()
        _ = try await openRound(couple)
        couple.mine.captured(Data([1]))
        XCTAssertFalse(couple.mine.lastPhotoFailed)
        couple.mine.photoCouldNotBeTaken()
        XCTAssertTrue(couple.mine.lastPhotoFailed, "the front photo did not work")
        XCTAssertEqual(couple.mine.capture.step, .front, "the back photo is kept")
        couple.mine.captured(Data([2]))
        XCTAssertFalse(couple.mine.lastPhotoFailed)

        couple.mine.retake()
        couple.mine.captured(Data([1]))
        couple.mine.photoCouldNotBeTaken()
        couple.mine.retake()
        XCTAssertFalse(couple.mine.lastPhotoFailed, "starting over clears it")
        couple.mine.captured(Data([1]))
        XCTAssertFalse(couple.mine.lastPhotoFailed, "and the next front photo starts with a clean slate")
    }

    // MARK: Refused posts

    func testARefusedPostWhoseFailureIsDismissedElsewhereLeavesNoPhotosBehind() async throws {
        let couple = RippleCouple()
        _ = try await openRound(couple)
        var limits = couple.world.server.limits
        limits.mediaBytes = 2
        couple.world.server.limits = limits
        couple.post(couple.mine)
        await couple.settle()
        guard case let .sending(post, .notSent, _)? = couple.mine.board?.shown?.phase else { return XCTFail("not sent") }
        let records = couple.world.phone(0).records
        for failure in records.failures(in: Daily.posts) { records.dismiss(failure) }
        couple.mine.tick()
        let photo = await couple.mine.photo(post.back)
        XCTAssertNil(photo, "nothing will send these photos again")
        XCTAssertEqual(couple.mine.board?.shown?.phase, .due(partner: .nothing))
    }

    func testOnlyARefusalIsShownAsNotSentNotALostRace() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        // Juno's iPad posts first; her phone, offline, posts the same round.
        let pad = couple.world.secondPhone(for: 0)
        let padModel = DailyModel(RippleCouple.context(pad, world: couple.world, zone: couple.zone), firstWeekday: 1)
        await padModel.start()
        couple.world.phone(0).isOffline = true
        couple.post(couple.mine, caption: "Phone")
        couple.post(padModel, caption: "iPad")
        await couple.world.settle()
        couple.world.phone(0).isOffline = false
        await couple.settle()
        let stored = couple.world.phone(0).records.get(Daily.posts, key: Daily.key(for: first))?.value
        XCTAssertEqual(stored?.caption, "iPad")
        guard case let .waiting(mine)? = couple.mine.board?.shown?.phase else {
            return XCTFail("the iPad's post won: no \"not sent\" on the phone, \(String(describing: couple.mine.board?.shown?.phase))")
        }
        XCTAssertEqual(mine.caption, "iPad")
    }

    // MARK: Guards of the writes

    func testASecondPairForARoundAlreadyPostedIsNotPosted() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        couple.post(couple.mine, caption: "First")
        await couple.settle()
        let before = try XCTUnwrap(couple.world.phone(0).records.get(Daily.posts, key: Daily.key(for: first))?.value)
        XCTAssertFalse(couple.post(couple.mine, caption: "Second"))
        await couple.settle()
        XCTAssertEqual(couple.world.phone(0).records.get(Daily.posts, key: Daily.key(for: first))?.value, before)
        XCTAssertEqual(couple.mine.capture.step, .back, "the camera is emptied")
    }

    func testAHeartNeedsThePairRevealed() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        couple.post(couple.mine)
        await couple.settle()
        couple.mine.toggleHeart(on: first)
        await couple.settle()
        XCTAssertTrue(couple.world.phone(0).records.all(Daily.notes).isEmpty, "no heart on a photo that cannot be seen")
        XCTAssertFalse(couple.theirs.partnerHearted(first))
    }

    func testTryAgainNeedsThePostToBeMissing() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        couple.world.phone(0).isOffline = true
        couple.post(couple.mine)
        XCTAssertFalse(couple.mine.retrySend(first), "the post is in the outbox already")
        XCTAssertEqual(couple.world.phone(0).records.pendingCount, 1)
    }

    // MARK: Words and reading

    func testAFutureDaySaysItHasNotHappenedYet() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        let later = first.adding(days: 3)
        let view = try XCTUnwrap(couple.mine.round(on: later))
        XCTAssertEqual(view.phase, .notARound)
        let heading = couple.mine.words.heading(for: view, at: couple.world.clock.now)
        XCTAssertEqual(heading.title, "Not yet")
        XCTAssertFalse(heading.subtitle.contains("before your first"))
    }

    func testRoundsOfManyDaysAreTheRoundsOfEachDay() async throws {
        let couple = RippleCouple()
        let first = try await openRound(couple)
        couple.post(couple.mine)
        await couple.settle()
        let days = (-3...3).map { first.adding(days: $0) }
        let all = couple.mine.rounds(on: days)
        for day in days {
            XCTAssertEqual(all[day], couple.mine.round(on: day))
        }
    }
}

extension RippleCouple {
    func couldBeSeen(_ model: DailyModel) -> Bool { model.isSeen }
}
