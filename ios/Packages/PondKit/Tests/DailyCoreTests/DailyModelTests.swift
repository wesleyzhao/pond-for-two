import Foundation
import XCTest
import PondCore
@testable import DailyCore

/// Two phones of one made-up space in Los Angeles, each with Ripple's model as the shell
/// would make it, over a server in memory. The phones' own clocks are in UTC, so a test that
/// passes shows that the space's zone, not the phone's, decides the days.
@MainActor
final class RippleCouple {
    let world: PondWorld
    let zone: TimeZone
    private(set) var mine: DailyModel
    private(set) var theirs: DailyModel
    var joined = true

    init(zone: TimeZone = Fixture.losAngeles, start: Date = Date(timeIntervalSince1970: 1_797_768_000)) {
        world = PondWorld(start: start)
        self.zone = zone
        mine = DailyModel(Self.context(world.phone(0), world: world, zone: zone), firstWeekday: 1)
        theirs = DailyModel(Self.context(world.phone(1), world: world, zone: zone), firstWeekday: 1)
    }

    /// `me` is the member holding the phone: its own by default, another for a seat test.
    /// - Parameter behind: how far the phone's own clock runs behind the world's.
    static func context(_ phone: PondWorld.Phone, world: PondWorld, zone: TimeZone, me: MemberID? = nil, behind: TimeInterval = 0) -> MiniAppContext {
        let clock = world.clock
        let profile = world.profile
        return MiniAppContext(
            session: Session(baseURL: URL(string: "https://pond.example.test")!, invite: Invite("world.world")!, me: me ?? phone.me),
            records: phone.records, store: phone.store.miniApp(MiniAppID(Daily.miniAppID)),
            now: { clock.now.addingTimeInterval(-behind) }, timeZone: { TimeZone(secondsFromGMT: 0)! },
            space: { profile }, spaceTimeZone: { zone }
        )
    }

    /// A model for phone `index` made again over the same disk, as after the app was killed.
    func relaunched(_ index: Int) -> DailyModel {
        world.phone(index).relaunch()
        return DailyModel(Self.context(world.phone(index), world: world, zone: zone), firstWeekday: 1)
    }

    var schedule: DailySchedule {
        DailySchedule(space: world.space, window: DailyWindow(), zone: zone)
    }

    /// Both models opened and loaded, as the shell does at launch, then synced.
    func open() async {
        for model in [mine, theirs] {
            await model.start()
            model.setActive(false)
            await model.load()
        }
        await settle()
    }

    func settle() async {
        await world.settle()
        mine.tick()
        theirs.tick()
    }

    /// Moves the clock to `instant` and syncs.
    func move(to instant: Date) async {
        await world.advance(by: max(0, instant.timeIntervalSince(world.clock.now)))
        await settle()
    }

    /// Takes the pair on `model` and posts it.
    @discardableResult
    func post(_ model: DailyModel, caption: String = "") -> Bool {
        model.captured(Data([1, 2, 3, 4]))
        model.captured(Data([5, 6, 7, 8]))
        model.setCaption(caption)
        return model.post()
    }
}

@MainActor
final class DailyModelTests: XCTestCase {
    private let sunday = day(2026, 12, 20)

    func testANewSpaceStartsAtTheNextMomentAndBothPhonesAgree() async {
        let couple = RippleCouple()
        await couple.open()
        let first = couple.schedule.openRound(at: couple.world.clock.now).day.adding(days: 1)
        XCTAssertEqual(couple.mine.firstDay, first)
        XCTAssertEqual(couple.theirs.firstDay, first)
        XCTAssertEqual(couple.world.phone(1).records.get(Daily.starts, key: Daily.startKey)?.value?.firstDay, first)
        let board = try? XCTUnwrap(couple.mine.board)
        XCTAssertEqual(board?.lead, .firstRoundAhead)
        XCTAssertNil(board?.shown)
        XCTAssertEqual(couple.mine.summary, MiniAppSummary(badge: 0, line: nil), "nothing to do before the first Ripple")
        XCTAssertTrue(board?.week.allSatisfy(\.mark.isNumberOnly) ?? false, "no day before the first is a gap")
    }

    func testTheRoundGoesFromDueToSendingToWaitingToTogether() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        let moment = couple.schedule.moment(on: first)
        await couple.move(to: moment.addingTimeInterval(60))

        XCTAssertEqual(couple.mine.board?.lead, .today)
        XCTAssertEqual(couple.mine.board?.shown?.phase, .due(partner: .nothing))
        XCTAssertEqual(couple.mine.summary, MiniAppSummary(badge: 1, line: "Time to post"))

        XCTAssertTrue(couple.post(couple.mine, caption: "  Desk lunch, again \n"))
        guard case let .sending(mine, .sending, .nothing)? = couple.mine.board?.shown?.phase else {
            return XCTFail("posting shows the photo on its way, not \(String(describing: couple.mine.board?.shown?.phase))")
        }
        XCTAssertEqual(mine.caption, "Desk lunch, again")
        XCTAssertEqual(mine.lateBy, 0, "taken a minute after the moment is on time")
        XCTAssertEqual(couple.mine.capture, DailyCapture(), "the camera is empty again")

        await couple.settle()
        guard case .waiting? = couple.mine.board?.shown?.phase else { return XCTFail("delivered and alone is waiting") }
        XCTAssertEqual(couple.mine.summary.line, "Waiting for Miles")
        XCTAssertEqual(couple.mine.summary.badge, 0)

        let partnerSide = couple.theirs.board?.shown
        guard case .due(.posted(at: _?))? = partnerSide?.phase else { return XCTFail("Miles sees that Juno posted, and when") }
        XCTAssertEqual(couple.theirs.summary, MiniAppSummary(badge: 1, line: "Juno posted. Your turn."))
        XCTAssertEqual(couple.world.phone(1).notices.map(\.notify.body), ["Juno posted today's Ripple. Post yours to see it."])

        await couple.move(to: moment.addingTimeInterval(20 * 60))
        XCTAssertTrue(couple.post(couple.theirs, caption: "Oranges are back"))
        await couple.settle()
        guard case let .together(mineThen, theirsThen)? = couple.mine.board?.shown?.phase else { return XCTFail("both posted") }
        XCTAssertEqual(theirsThen.caption, "Oranges are back")
        XCTAssertEqual(theirsThen.lateness, .late(.minutes(20)))
        XCTAssertEqual(mineThen.caption, "Desk lunch, again")
        XCTAssertEqual(couple.world.phone(0).notices.last?.notify.body, "Miles posted today's Ripple. See it now.")

        let shown = try XCTUnwrap(couple.mine.board?.shown)
        XCTAssertTrue(couple.mine.isFirstLook(shown))
        XCTAssertEqual(couple.mine.summary, MiniAppSummary(badge: 1, line: "Both in. Have a look."))
        XCTAssertFalse(couple.mine.markSeen(shown.day), "Ripple is not on screen: the first look is kept")
        XCTAssertTrue(couple.mine.isFirstLook(shown))
        couple.mine.setActive(true)
        couple.mine.setInFront(true)
        XCTAssertTrue(couple.mine.markSeen(shown.day))
        XCTAssertFalse(couple.mine.isFirstLook(shown))
        XCTAssertEqual(couple.mine.summary, MiniAppSummary(badge: 0, line: "You both posted"))
        let again = couple.relaunched(0)
        await again.start()
        XCTAssertFalse(again.isFirstLook(shown), "what was seen stays seen")
    }

    func testThePhotosAreUploadedUnderTheIdsThePostNamesAndUnlockForThePartnerOnly() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        await couple.move(to: couple.schedule.moment(on: first).addingTimeInterval(30))
        couple.post(couple.mine)
        await couple.settle()
        let post = try XCTUnwrap(couple.mine.board?.shown?.phase.mine)
        let mineAgain = await couple.mine.photo(post.back)
        XCTAssertEqual(mineAgain, Data([1, 2, 3, 4]))
        let sealed = await couple.theirs.photo(post.front)
        XCTAssertNil(sealed, "the partner cannot fetch a photo before posting")

        couple.post(couple.theirs)
        await couple.settle()
        let partnersCopy = await couple.relaunched(1).photo(post.front)
        XCTAssertEqual(partnersCopy, Data([5, 6, 7, 8]))
        let stored = try XCTUnwrap(couple.world.phone(0).records.mine(Daily.posts).first?.value)
        XCTAssertEqual(stored.back, post.back)
    }

    func testAPostMadeWithoutAConnectionWaitsAndGoesLater() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        await couple.move(to: couple.schedule.moment(on: first).addingTimeInterval(30))
        couple.world.phone(0).isOffline = true
        couple.post(couple.mine)
        await couple.world.phone(0).sync()
        couple.mine.tick()
        guard case .sending(_, .waitingForNetwork, _)? = couple.mine.board?.shown?.phase else {
            return XCTFail("without a network the post waits: \(String(describing: couple.mine.board?.shown?.phase))")
        }
        XCTAssertEqual(couple.mine.board?.streak, 0)

        couple.world.phone(0).isOffline = false
        await couple.settle()
        guard case .waiting? = couple.mine.board?.shown?.phase else { return XCTFail("delivered once online") }
    }

    func testAPostTheServerRefusesIsShownAsNotSentAndCanBeSentAgain() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        await couple.move(to: couple.schedule.moment(on: first).addingTimeInterval(30))
        var limits = couple.world.server.limits
        limits.mediaBytes = 2
        couple.world.server.limits = limits
        couple.post(couple.mine, caption: "Kept")
        await couple.settle()
        guard case let .sending(post, .notSent, _)? = couple.mine.board?.shown?.phase else {
            return XCTFail("a refused post stays on screen as not sent: \(String(describing: couple.mine.board?.shown?.phase))")
        }
        XCTAssertEqual(post.caption, "Kept")
        let photo = await couple.mine.photo(post.back)
        XCTAssertEqual(photo, Data([1, 2, 3, 4]), "its photos are still on the phone")
        XCTAssertEqual(couple.mine.summary.line, "Your photo wasn't sent")
        XCTAssertTrue(couple.theirs.board?.shown?.phase == .due(partner: .nothing), "nothing reached the partner")

        couple.world.server.limits = InMemoryRecordsServer.Limits()
        XCTAssertTrue(couple.mine.retrySend(first))
        await couple.settle()
        guard case .waiting? = couple.mine.board?.shown?.phase else { return XCTFail("sent on the second try") }
        XCTAssertTrue(couple.world.phone(0).records.failures.isEmpty)
    }

    func testALatePostSaysHowLateAndTheRoundStaysOpenUntilTheNextMoment() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        let round = couple.schedule.round(on: first)
        await couple.move(to: round.opensAt.addingTimeInterval(2 * 3600 + 120))
        let late = try XCTUnwrap(couple.mine.board?.shown)
        XCTAssertEqual(couple.mine.words.heading(for: late, at: couple.mine.now).subtitle.hasSuffix(", 2 h ago."), true)
        couple.post(couple.mine)
        await couple.settle()
        let post = try XCTUnwrap(couple.mine.board?.shown?.phase.mine)
        XCTAssertEqual(DailyWords.timing(of: post), .late("2 h late"))

        // Miles never posts; the next moment closes the round.
        await couple.move(to: round.closesAt.addingTimeInterval(1))
        XCTAssertEqual(couple.mine.round(on: first)?.phase, .onlyMine(mine: post))
        XCTAssertEqual(couple.theirs.round(on: first)?.phase, .missed(partner: .posted(at: couple.theirs.ledger.partnerPostedAt[first])))
        XCTAssertEqual(couple.mine.board?.shown?.day, first.adding(days: 1))
    }

    func testBeforeTodaysMomentYesterdaysRoundLeadsAndAPhotoTakenThenIsForYesterday() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        let next = couple.schedule.round(on: first.adding(days: 1))
        // Midnight in Los Angeles between the two moments, or just before the second.
        let beforeNext = next.opensAt.addingTimeInterval(-60)
        await couple.move(to: beforeNext)
        let board = try XCTUnwrap(couple.mine.board)
        if couple.schedule.day(at: beforeNext) == next.day {
            XCTAssertEqual(board.lead, .beforeTodaysMoment)
        }
        XCTAssertEqual(board.shown?.day, first)
        XCTAssertEqual(board.shown?.phase, .due(partner: .nothing))
        couple.post(couple.mine)
        await couple.settle()
        XCTAssertEqual(couple.world.phone(0).records.mine(Daily.posts).map(\.key), [Daily.key(for: first)])
    }

    func testTheCameraComesBackAtTheSameStepAfterTheAppWasKilled() async throws {
        let couple = RippleCouple()
        await couple.open()
        couple.mine.captured(Data([9]))
        XCTAssertEqual(couple.mine.capture.step, .front)
        let again = couple.relaunched(0)
        await again.start()
        XCTAssertEqual(again.capture.step, .front)
        XCTAssertEqual(again.capture.back, Data([9]))
        again.captured(Data([8]))
        again.setCaption("Hello")
        XCTAssertTrue(again.capture.isReady)
        again.retake()
        XCTAssertEqual(again.capture.step, .back)
        XCTAssertEqual(again.capture.caption, "Hello", "a retake keeps the caption")
        XCTAssertEqual(again.capture.retakes, 1)
        XCTAssertFalse(again.post(), "nothing to post after a retake")
    }

    func testNotesAndHeartsBelongUnderARevealedPairOnly() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        await couple.move(to: couple.schedule.moment(on: first).addingTimeInterval(30))
        couple.post(couple.mine)
        await couple.settle()
        XCTAssertFalse(couple.mine.addNote("Too early", on: first), "no notes while Miles's photo is not there")
        couple.post(couple.theirs)
        await couple.settle()

        XCTAssertTrue(couple.mine.addNote("  Is that my mug? ", on: first))
        XCTAssertFalse(couple.mine.addNote("   ", on: first))
        couple.theirs.toggleHeart(on: first)
        await couple.settle()
        XCTAssertEqual(couple.theirs.thread(on: first).lines.map(\.text), ["Is that my mug?"])
        XCTAssertTrue(couple.mine.partnerHearted(first))
        XCTAssertFalse(couple.mine.hasHearted(first))
        XCTAssertTrue(couple.theirs.hasHearted(first))
        XCTAssertEqual(couple.world.phone(1).notices.last?.notify.body, "Juno: Is that my mug?")

        couple.theirs.toggleHeart(on: first)
        await couple.settle()
        XCTAssertFalse(couple.mine.partnerHearted(first), "the heart is taken back on both phones")
    }

    func testTheWindowIsSharedAndOneThatCannotBeUsedIsRefused() async {
        let couple = RippleCouple()
        await couple.open()
        XCTAssertEqual(couple.mine.window, DailyWindow())
        XCTAssertFalse(couple.mine.setWindow(DailyWindow(start: 600, end: 630)))
        XCTAssertTrue(couple.mine.setWindow(DailyWindow(start: 480, end: 720)))
        await couple.settle()
        XCTAssertTrue(couple.theirs.window.hasSameTimes(as: DailyWindow(start: 480, end: 720)))
        XCTAssertEqual(couple.theirs.schedule, couple.mine.schedule, "and the moment moves on both")
    }

    func testALinkOpensTheRootOrOneDay() async {
        let couple = RippleCouple()
        XCTAssertTrue(couple.mine.open(DeepLink(URL(string: "pond://daily/2026-12-03")!)!))
        XCTAssertEqual(couple.mine.openedDay, day(2026, 12, 3))
        XCTAssertTrue(couple.mine.open(DeepLink(app: "daily")))
        XCTAssertNil(couple.mine.openedDay)
        XCTAssertFalse(couple.mine.open(DeepLink(app: "daily", path: ["2026-02-30"])))
        XCTAssertFalse(couple.mine.open(DeepLink(app: "daily", path: ["2026-12-03", "notes"])))
    }

    func testNotificationsBeginAtTheFirstRoundAndAPostedDayHasNoReminder() async throws {
        let couple = RippleCouple()
        await couple.open()
        let first = try XCTUnwrap(couple.mine.firstDay)
        let planned = couple.mine.notifications(from: couple.world.clock.now)
        XCTAssertEqual(planned.first?.id, "daily.moment.\(Daily.key(for: first))")
        XCTAssertEqual(planned.first?.link, DeepLink(app: "daily", path: [Daily.key(for: first)]))
        XCTAssertEqual(planned.first?.title, "Ripple")

        await couple.move(to: couple.schedule.moment(on: first).addingTimeInterval(30))
        XCTAssertTrue(couple.mine.notifications(from: couple.world.clock.now).contains { $0.id == "daily.reminder.\(Daily.key(for: first))" })
        couple.post(couple.mine)
        XCTAssertFalse(couple.mine.notifications(from: couple.world.clock.now).contains { $0.id == "daily.reminder.\(Daily.key(for: first))" })
    }

    func testAStoppedModelWritesNothing() async {
        let couple = RippleCouple()
        await couple.open()
        await couple.mine.stop()
        couple.mine.captured(Data([1]))
        XCTAssertEqual(couple.mine.capture, DailyCapture())
        XCTAssertFalse(couple.mine.setWindow(DailyWindow(start: 480, end: 720)))
        XCTAssertFalse(couple.mine.post())
        let photo = await couple.mine.photo(UUID())
        XCTAssertNil(photo)
        XCTAssertEqual(couple.world.phone(0).records.pendingCount, 0)
    }

    func testTheSpacesTimeZoneDecidesTheDayNotThePhones() async throws {
        // 05:00 UTC on 21 December is still the 20th in Los Angeles.
        let couple = RippleCouple(start: Fixture.utc(2026, 12, 21, 5))
        await couple.open()
        XCTAssertEqual(couple.mine.board?.today, sunday)
        XCTAssertEqual(couple.mine.currentMonth, DailyMonthID(year: 2026, month: 12))
    }

    func testThePartnerWhoHasNotJoinedIsNamedAsSuch() async throws {
        let world = PondWorld()
        let model = DailyModel(RippleCouple.context(world.phone(0), world: world, zone: Fixture.losAngeles), partnerHasJoined: { false })
        XCTAssertFalse(model.partnerHasJoined)
        XCTAssertEqual(model.words.aheadCard.detail, "You'll hear when it's time.")
        XCTAssertEqual(model.words.inviteCard.title, "Miles hasn't joined yet")
        XCTAssertEqual(model.invite, "world.world")
    }

    func testHistoryNumbersCountDeliveredDaysTogether() async throws {
        let couple = RippleCouple()
        await couple.open()
        var day = try XCTUnwrap(couple.mine.firstDay)
        for _ in 0..<3 {
            await couple.move(to: couple.schedule.moment(on: day).addingTimeInterval(30))
            couple.post(couple.mine)
            couple.post(couple.theirs)
            await couple.settle()
            day = day.adding(days: 1)
        }
        XCTAssertEqual(couple.mine.stats, DailyStats(streak: 3, longestRun: 3, bothPosted: 3))
        let month = try XCTUnwrap(couple.mine.month(couple.mine.currentMonth))
        XCTAssertEqual(month.weeks.flatMap { $0 }.compactMap { $0 }.filter { $0.mark == .both }.count, couple.mine.together(in: couple.mine.currentMonth))
    }
}
