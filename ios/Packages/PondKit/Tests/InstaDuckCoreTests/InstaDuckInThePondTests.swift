import XCTest
@testable import InstaDuckCore
import PondCore

/// The photo feed as one mini app of the pond: what a refusal from its own requests may and
/// may not do, what is left on the phone when the space is left, and what happens to a write
/// the server keeps failing on.
@MainActor
final class InstaDuckInThePondTests: PhoneTestCase {
    /// Every file under the phone's folder, as paths relative to it.
    private func files() -> [String] {
        let root = directory.standardizedFileURL.path
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var found: [String] = []
        for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            found.append(String(url.standardizedFileURL.path.dropFirst(root.count + 1)))
        }
        return found.sorted()
    }

    // MARK: A refusal that is not the space's

    func testA401FromThePhotoFeedsRequestsAloneDoesNotEndTheSession() async throws {
        let model = await ready()
        let shown = model.feed.count
        XCTAssertGreaterThan(shown, 0)

        // Something between the phone and the server answers the feed's requests with a 401;
        // the space itself still accepts the invite.
        backend.feedRefusal = .unauthorized
        let checks = backend.count("space")
        await model.fetchUpdates()
        XCTAssertGreaterThan(backend.count("space"), checks, "the phone asked the space before believing it")
        XCTAssertEqual(model.phase, .ready)
        XCTAssertFalse(model.inviteStoppedWorking)
        XCTAssertEqual(store.load(.session), DemoContent.session, "the only copy of the invite is still there")
        XCTAssertNil(store.load(.refusedSession))
        XCTAssertEqual(model.feed.count, shown, "and so is the feed")

        // A comment written meanwhile waits, and goes once the feed is answered again.
        model.addComment("still here", on: backend.photos[0])
        await eventually("the comment to be queued") { model.social.pending.count == 1 }
        await model.fetchUpdates()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(backend.written, [])
        backend.feedRefusal = nil
        await model.fetchUpdates()
        XCTAssertEqual(backend.written, ["juno comment still here"])

        let relaunched = Phone(environment: environment())
        await relaunched.start()
        XCTAssertEqual(relaunched.phase, .ready)
    }

    func testANotAMemberAnswerFromThePhotoFeedAloneDoesNotAskWhoHoldsThePhone() async {
        let model = await ready()
        backend.feedRefusal = .server(status: 403, code: APIError.notMemberCode, message: "X-Member is not a member of this space")
        await model.fetchUpdates()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(store.load(.session), DemoContent.session)
    }

    func testAnInviteTheSpaceRefusedIsKeptAndThePhoneGetsBackInWhenItIsAcceptedAgain() async throws {
        let replacement = Invite("demo.replacement")!
        let model = await ready()
        backend.isDown = true
        let refused = backend.refused
        model.addComment("from the tunnel", on: backend.photos[0])
        await eventually("the comment to be queued") { model.social.pending.count == 1 }
        await eventually("the failed attempt") { self.backend.refused == refused + 2 }
        backend.isDown = false

        // The server refuses the invite for a while: a deploy with the wrong secret, say.
        backend.invite = replacement
        await model.fetchUpdates()
        XCTAssertEqual(model.phase, .welcome)
        XCTAssertTrue(model.inviteStoppedWorking)
        XCTAssertNil(store.load(.session))
        XCTAssertEqual(store.load(.refusedSession)?.session, DemoContent.session, "the invite is kept so the phone can ask again")

        // Still refused when the app comes to the front: nothing changes.
        model.setActive(true)
        let asked = backend.asked.count
        await eventually("the phone to ask again") { self.backend.asked.count > asked }
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(model.phase, .welcome)
        model.setActive(false)

        // The server accepts it again: the next time the app comes to the front the phone is
        // back in, as the same person, with what it had and what it had not sent yet.
        backend.invite = DemoContent.session.invite
        model.setActive(true)
        await eventually("the feed again") { model.phase == .ready && !model.feed.isEmpty }
        XCTAssertFalse(model.inviteStoppedWorking)
        XCTAssertEqual(model.session, DemoContent.session)
        XCTAssertEqual(store.load(.session), DemoContent.session)
        XCTAssertNil(store.load(.refusedSession))
        await eventually("the comment to be sent") { self.backend.written == ["juno comment from the tunnel"] }
        model.setActive(false)
    }

    func testAPhoneWhoseInviteWasRefusedAsksAgainAtTheNextLaunch() async {
        let model = await ready()
        backend.invite = Invite("demo.replacement")!
        await model.fetchUpdates()
        XCTAssertEqual(model.phase, .welcome)

        backend.invite = DemoContent.session.invite
        let relaunched = Phone(environment: environment())
        await relaunched.start()
        XCTAssertEqual(relaunched.phase, .ready)
        XCTAssertEqual(relaunched.session, DemoContent.session)
        XCTAssertFalse(relaunched.feed.isEmpty)
    }

    // MARK: Leaving the space

    func testLeavingTheSpaceWaitsForAWriteThatIsOutAndLeavesNothingOnThePhone() async throws {
        let model = await ready(environment(builtIn: nil))
        let duck = try XCTUnwrap(model.duck)
        let photo = backend.photos[0]
        XCTAssertTrue(files().contains("apps/instaduck/manifest.json"))

        // A like that has left the phone and is answered only later.
        backend.stickNextWrite(outlastingCancelling: true)
        model.setLike(true, photos: [photo])
        await eventually("the like to be on its way") { self.backend.hasStuckWrite }

        let leaving = Task { await model.leaveSpace() }
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(model.phase, .launching, "leaving is not over while the write is out")
        XCTAssertTrue(model.feed.isEmpty, "but nothing of the space is on screen")
        XCTAssertTrue(files().contains { $0.hasPrefix("apps/instaduck/") }, "its files go only after the write has returned")

        backend.releaseStuckWrite()
        await leaving.value
        XCTAssertEqual(model.phase, .welcome)
        XCTAssertEqual(backend.written, ["juno like \(photo)"], "the write did reach the server")
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(files(), [], "and its answer wrote nothing back to the phone")

        // The model that was on screen is stopped: it sends nothing and keeps nothing.
        let asked = backend.asked.count
        duck.setLike(true, photos: [backend.photos[1]])
        await duck.fetchUpdates()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(backend.asked.count, asked)
        XCTAssertEqual(files(), [])
    }

    func testAModelThatWasStoppedWritesNoFile() async throws {
        backend.like(backend.photos[0], by: partner, at: PhoneTestCase.start.addingTimeInterval(-60))
        let phone = await ready(environment(builtIn: nil))
        // A view can outlive the session it was drawn for by a moment and still call its model.
        let duck = try XCTUnwrap(phone.duck)
        let shown = posts(phone)
        let reel = try XCTUnwrap(duck.reels.first)
        XCTAssertGreaterThanOrEqual(shown.count, 10)
        await phone.leaveSpace()
        XCTAssertEqual(files(), [])

        duck.setFeedMode(.latest)
        duck.markActivitySeen()
        duck.markSeen(reel.photos[0].key, in: reel)
        for post in shown { duck.recordImpression(of: post) }
        duck.setActive(true)
        duck.setActive(false)
        duck.showNewPhotos()
        await duck.refresh()
        await duck.stop()
        XCTAssertEqual(files(), [], "the folder that was removed stays removed: nothing for the next person to find")
    }

    func testAPhotoListAnsweredAfterTheSpaceWasLeftIsNotWrittenBack() async throws {
        let phone = await ready(environment(builtIn: nil))
        let duck = try XCTUnwrap(phone.duck)
        // The album has a photo the phone has not heard of: the answer will be a new list.
        backend.addToAlbum([photo("late", at: clock.now)])

        // A pull to refresh whose requests are out when the space is left.
        backend.isHeld = true
        let refreshing = Task { await duck.refresh() }
        await eventually("the pull's requests to be out") { self.backend.heldRequests >= 2 }
        await phone.leaveSpace()
        XCTAssertEqual(phone.phase, .welcome)
        XCTAssertEqual(files(), [])

        // Its own request for the photo list is answered only now.
        backend.isHeld = false
        await refreshing.value
        XCTAssertGreaterThanOrEqual(backend.count("manifest"), 2, "the list was asked for and answered")
        XCTAssertEqual(files(), [], "the left space's photo list is not put back on the phone")
        XCTAssertNil(duck.library.photo(for: "late"), "and is not shown either")
    }

    func testARefusalStillBeingLookedIntoWhenTheSpaceIsLeftWritesNoFileEither() async throws {
        let phone = await ready(environment(builtIn: nil))
        let duck = try XCTUnwrap(phone.duck)
        backend.addToAlbum([photo("late", at: clock.now)])

        // The pull of likes is refused, the photo list is answered, and the space check that
        // is to say whether the refusal counts is still out when the space is left.
        backend.socialRefusal = .unauthorized
        backend.isSpaceHeld = true
        let manifests = backend.count("manifest")
        let fetching = Task { await duck.fetchUpdates(scanningAlbums: true) }
        await eventually("the feed's own answers to be in") { self.backend.count("manifest") == manifests + 1 }
        await eventually("the space check to be the one thing out") { self.backend.heldRequests == 1 }
        try? await Task.sleep(nanoseconds: 20_000_000)
        await phone.leaveSpace()
        XCTAssertEqual(files(), [])

        backend.isSpaceHeld = false
        await fetching.value
        XCTAssertEqual(files(), [], "the photo list that came with the refusal is not written after leaving")
        XCTAssertNil(duck.library.photo(for: "late"))
    }

    func testLeavingRemovesWhatEveryoneWhoHeldThePhoneLeftThere() async throws {
        let model = await ready(environment(builtIn: nil))
        model.setLike(true, photos: [backend.photos[0]])
        await eventually("the first like") { self.backend.written.count == 1 }
        model.switchMember()
        await model.choose(partner)
        model.setLike(true, photos: [backend.photos[1]])
        await eventually("the second like") { self.backend.written.count == 2 }
        XCTAssertNotNil(feedStore.load(.socialState(of: me)))
        XCTAssertNotNil(feedStore.load(.socialState(of: partner)))
        XCTAssertTrue(files().contains { $0.hasPrefix("records/") })

        await model.leaveSpace()
        XCTAssertEqual(model.phase, .welcome)
        XCTAssertEqual(files(), [])
    }

    // MARK: A write the server keeps failing on

    func testAWriteTheServerKeepsFailingOnIsSetAsideShownAndCanBeSentAgain() async throws {
        let model = await ready()
        let duck = try XCTUnwrap(model.duck)
        let photo = backend.photos[0]

        backend.brokenWrite = "cursed"
        model.addComment("cursed", on: photo)
        model.setLike(true, photos: [photo])
        await eventually("both to be queued") { model.social.pending.count == 2 }
        await eventually("the first attempt") { self.backend.brokenWrites >= 1 }
        for _ in 0..<3 { await model.fetchUpdates() }
        XCTAssertEqual(model.social.pending.count, 2, "a few failures are a server having a bad moment")
        XCTAssertEqual(backend.written, [], "and the like waits behind the comment")
        XCTAssertTrue(duck.parkedWrites.isEmpty)

        // An hour and many attempts later the comment is set aside, and the like goes.
        clock.now += 2 * 3600
        for _ in 0..<12 where duck.parkedWrites.isEmpty { await model.fetchUpdates() }
        XCTAssertEqual(duck.parkedWrites.count, 1)
        let parked = try XCTUnwrap(duck.parkedWrites.first)
        XCTAssertGreaterThanOrEqual(parked.failedAttempts, SyncEngine.Patience.standard.attempts)
        await eventually("the like to be sent") { self.backend.written == ["juno like \(photo)"] }
        XCTAssertTrue(model.social.pending.isEmpty)
        XCTAssertEqual(feedStore.load(.socialState(of: me))?.parked.count, 1, "what was set aside survives the app being closed")

        // Sent again by hand once the server is well.
        backend.brokenWrite = nil
        duck.retryParked(parked.id)
        await eventually("the comment to be sent") { self.backend.written.contains("juno comment cursed") }
        await eventually("nothing set aside") { duck.parkedWrites.isEmpty }
    }

    func testAWriteThatWasSetAsideCanBeDropped() async throws {
        let model = await ready()
        let duck = try XCTUnwrap(model.duck)
        backend.brokenWrite = "cursed"
        model.addComment("cursed", on: backend.photos[0])
        await eventually("the first attempt") { self.backend.brokenWrites >= 1 }
        clock.now += 2 * 3600
        for _ in 0..<12 where duck.parkedWrites.isEmpty { await model.fetchUpdates() }
        let parked = try XCTUnwrap(duck.parkedWrites.first)

        duck.dismissParked(parked.id)
        await eventually("nothing set aside") { duck.parkedWrites.isEmpty }
        let sent = backend.brokenWrites
        await model.fetchUpdates()
        XCTAssertEqual(backend.brokenWrites, sent, "it is not sent again")
        XCTAssertEqual(feedStore.load(.socialState(of: me))?.parked, [])
    }
}
