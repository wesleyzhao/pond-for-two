import XCTest
@testable import InstaDuckCore
import PondCore

/// What the photo feed keeps and shows when the phone gets into a space, loses its invite or
/// changes hands. The space layer alone is tried in PondCoreTests (SpaceModelTests,
/// SessionRefusalTests); these go through the shell with the photo feed registered.
@MainActor
final class InstaDuckLaunchTests: PhoneTestCase {
    private let replacement = Invite("demo.replacement")!

    /// Does something with no connection and waits until the phone has given up sending it.
    private func commentInATunnel(_ model: Phone) async {
        backend.isDown = true
        let refused = backend.refused
        model.addComment("from the tunnel", on: backend.photos[0])
        await eventually("the comment to be queued") { model.social.pending.count == 1 }
        // The write and the pull that follows it.
        await eventually("the failed attempt") { self.backend.refused == refused + 2 }
        backend.isDown = false
    }

    // MARK: An invite the server no longer accepts

    func testAReplacedInviteAsksForTheNewCodeAndKeepsWhatWasOnThePhone() async throws {
        let model = await ready()
        await commentInATunnel(model)

        backend.invite = replacement
        await model.fetchUpdates()
        XCTAssertEqual(model.phase, .welcome, "the new code can be typed here")
        XCTAssertTrue(model.inviteStoppedWorking)
        XCTAssertNil(store.load(.session))
        XCTAssertNotNil(store.miniApp(InstaDuck.id).load(.manifest), "the photos are still cached")
        XCTAssertEqual(store.miniApp(InstaDuck.id).load(.socialState(of: me))?.pending.count, 1, "the comment is still waiting")
        XCTAssertEqual(backend.written, [])

        // Every later launch ends on the same screen, not on a retry that cannot work.
        let relaunched = Phone(environment: environment())
        await relaunched.start()
        XCTAssertEqual(relaunched.phase, .welcome)
        XCTAssertTrue(relaunched.inviteStoppedWorking)

        try await relaunched.join(inviteText: replacement.description)
        guard case .choosingMember = relaunched.phase else { return XCTFail("phase is \(relaunched.phase)") }
        XCTAssertFalse(relaunched.inviteStoppedWorking)
        await relaunched.choose(me)
        XCTAssertEqual(relaunched.phase, .ready)
        XCTAssertFalse(relaunched.feed.isEmpty)
        XCTAssertEqual(backend.written, ["juno comment from the tunnel"])
        XCTAssertEqual(store.load(.session)?.invite, replacement)
    }

    func testABuildThatComesWithTheNewInviteGetsBackInWithEverythingStillThere() async {
        let model = await ready()
        await commentInATunnel(model)

        // The invite is replaced, and an update arrives that has the new one built in.
        backend.invite = replacement
        let updated = Phone(environment: environment(builtIn: replacement))
        await updated.start()
        guard case .choosingMember = updated.phase else { return XCTFail("phase is \(updated.phase)") }
        await updated.choose(me)
        XCTAssertEqual(updated.phase, .ready)
        XCTAssertEqual(backend.written, ["juno comment from the tunnel"])
    }

    func testAnInviteReplacedWhileTheAppIsOpenIsNoticedByAPoll() async {
        // This build already comes with the replacement; the phone is still on the old invite.
        let model = await ready(environment(builtIn: replacement, pollInterval: 0.02))
        model.setActive(true)
        backend.invite = replacement
        await eventually("the question who is holding the phone") {
            if case .choosingMember = model.phase { return true }
            return false
        }
        XCTAssertNil(store.load(.session))
        XCTAssertNotNil(store.miniApp(InstaDuck.id).load(.manifest))
        model.setActive(false)
    }

    // MARK: A member the space no longer has

    /// The space as it is after being set up again: the same invite, members with new ids.
    private func spaceWithNewMembers() -> Space {
        var space = backend.space
        space.members = space.members.map { Member(id: MemberID("new-\($0.id.rawValue)"), name: $0.name, handle: $0.handle) }
        return space
    }

    func testAMemberTheSpaceNoLongerHasIsAskedWhoHoldsThePhoneAndNothingIsDropped() async {
        let model = await ready()
        await commentInATunnel(model)

        backend.space = spaceWithNewMembers()
        await model.fetchUpdates()
        guard case .choosingMember(let space) = model.phase else { return XCTFail("phase is \(model.phase)") }
        XCTAssertEqual(space, backend.space)
        XCTAssertFalse(model.inviteStoppedWorking)
        XCTAssertNil(store.load(.session))
        XCTAssertEqual(store.load(.pendingJoin)?.invite, backend.invite, "closing the app now loses nothing")
        XCTAssertNotNil(store.miniApp(InstaDuck.id).load(.manifest), "the photos are still cached")
        XCTAssertEqual(store.miniApp(InstaDuck.id).load(.socialState(of: me))?.pending.count, 1, "the comment was not thrown away")
        XCTAssertEqual(backend.written, [])

        let picked = backend.space.members[0].id
        await model.choose(picked)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(store.load(.session)?.me, picked)
        XCTAssertFalse(model.feed.isEmpty)
        model.setLike(true, photos: [backend.photos[0]])
        await eventually("the like to be sent as the new member") { self.backend.written.contains { $0.hasPrefix("\(picked) like") } }
    }

    func testAMemberTheSpaceNoLongerHasIsNoticedByAPoll() async {
        let model = await ready(environment(pollInterval: 0.02))
        model.setActive(true)
        backend.space = spaceWithNewMembers()
        await eventually("the question who is holding the phone") {
            if case .choosingMember = model.phase { return true }
            return false
        }
        XCTAssertNil(store.load(.session))
        model.setActive(false)
    }

    func testJoiningAnotherSpaceAfterwardsForgetsTheOldOne() async throws {
        let model = await ready()
        await commentInATunnel(model)
        backend.invite = replacement
        await model.fetchUpdates()
        XCTAssertEqual(model.phase, .welcome)

        // Another space, whose members happen to have the same ids.
        let other = Invite("other.secret")!
        backend.space = Space(id: other.spaceID, name: "Another couple", handle: "another", members: backend.space.members)
        backend.invite = other
        try await model.join(inviteText: other.description)
        XCTAssertEqual(store.miniApp(InstaDuck.id).load(.socialState(of: me))?.pending.count, 1, "nothing goes before the other space is joined")
        await model.choose(me)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.space?.id, other.spaceID)
        XCTAssertTrue(model.social.pending.isEmpty)
        await model.fetchUpdates()
        XCTAssertEqual(backend.written, [], "a comment written in one space is never sent to another")
    }

    // MARK: Closing the app on "who is holding this phone?"

    func testSwitchPersonSurvivesTheAppBeingClosedEvenOffline() async {
        let model = await ready()
        model.switchMember()

        backend.isDown = true
        for builtIn in [DemoContent.session.invite, nil] {
            let relaunched = Phone(environment: environment(builtIn: builtIn))
            await relaunched.start()
            guard case .choosingMember(let space) = relaunched.phase else { return XCTFail("phase is \(relaunched.phase)") }
            XCTAssertEqual(space.id, backend.space.id)
        }

        let relaunched = Phone(environment: environment(builtIn: nil))
        await relaunched.start()
        await relaunched.choose(partner)
        XCTAssertEqual(relaunched.phase, .ready)
        XCTAssertEqual(relaunched.session?.me, partner)
        XCTAssertFalse(relaunched.feed.isEmpty, "the cached photos are still there")
    }

    // MARK: Opening a session

    func testAnUpdatedBuildTalksToItsOwnBackend() async throws {
        let old = URL(string: "https://old.example.test")!
        let new = URL(string: "https://new.example.test")!
        try store.save(Session(baseURL: old, invite: DemoContent.session.invite, me: me), to: .session)

        let model = await ready(environment(baseURL: new))
        XCTAssertEqual(Set(backend.urls), [new])
        XCTAssertEqual(model.session?.baseURL, new)
        XCTAssertEqual(store.load(.session)?.baseURL, new, "the next launch starts from the right address")
    }

    func testLaunchLoadsEverythingOnce() async {
        try? store.save(DemoContent.session, to: .session)
        let model = Phone(environment: environment())
        // The scene is active before the launch begins, as it is when the app is opened.
        model.setActive(true)
        await model.start()
        XCTAssertEqual(model.phase, .ready)
        await severalPolls()
        XCTAssertEqual(backend.asked.sorted(), ["manifest", "social 0", "space"])
        model.setActive(false)
    }

    func testBecomingActiveDuringTheFirstLoadDoesNotStartAnother() async {
        try? store.save(DemoContent.session, to: .session)
        let model = Phone(environment: environment())
        backend.isHeld = true
        let launch = Task { await model.start() }
        await eventually("the first load to be out") { model.phase == .ready }
        model.setActive(true)
        backend.isHeld = false
        await launch.value
        await severalPolls()
        XCTAssertEqual(backend.asked.sorted(), ["manifest", "social 0", "space"])
        model.setActive(false)
    }

    func testBecomingActiveWhileASavedSessionIsStillOpeningDoesNotStartAnotherLoad() async {
        try? store.save(DemoContent.session, to: .session)
        let model = Phone(environment: environment())
        backend.isHeld = true
        let launch = Task { await model.start() }
        // The launch runs until its first wait, which is inside the feed's own start().
        while model.session == nil { await Task.yield() }
        XCTAssertEqual(model.phase, .launching, "the session is known and its seat is still opening")
        model.setActive(true)
        backend.isHeld = false
        await launch.value
        XCTAssertEqual(model.phase, .ready)
        await severalPolls()
        XCTAssertEqual(backend.asked.sorted(), ["manifest", "social 0", "space"])
        model.setActive(false)
    }

    /// The feed's model as its descriptor makes it, with nothing of the shell around it.
    private func modelAlone() -> InstaDuckModel {
        let environment = environment()
        let session = DemoContent.session
        let server = InMemoryRecordsServer(now: environment.now)
        let sync = RecordSync(
            api: InMemoryRecordsAPI(server: server, member: session.me, device: "test"), store: store,
            space: session.invite.spaceID, me: session.me, build: 0, clock: environment.now
        )
        let context = MiniAppContext(
            session: session, records: Records(sync), store: feedStore, now: environment.now, timeZone: environment.timeZone
        )
        return InstaDuck.descriptor(api: environment.api, pollInterval: 3600).make(context)
    }

    func testAModelToldItIsInFrontWhileItIsStillStartingDoesNotLoadBesideItsFirstLoad() async {
        let duck = modelAlone()
        let starting = Task { await duck.start() }
        // start() runs until its first wait.
        await Task.yield()
        duck.setActive(true)
        await starting.value
        await duck.load()
        await severalPolls()
        XCTAssertEqual(backend.asked.sorted(), ["manifest", "social 0"])
        duck.setActive(false)
        await duck.stop()
    }

    func testPollingGoesOnAfterTheFirstLoad() async {
        try? store.save(DemoContent.session, to: .session)
        let model = Phone(environment: environment(pollInterval: 0.02))
        model.setActive(true)
        await model.start()
        await eventually("more polls") { self.backend.count("space") >= 4 }
        model.setActive(false)
    }
}
