import XCTest
@testable import InstaDuckCore
import PondCore

@MainActor
final class InstaDuckModelTests: XCTestCase {
    /// 2026-12-19 10:30 UTC.
    private static let start = Date(timeIntervalSince1970: 1_797_676_200)
    private let utc = TimeZone(secondsFromGMT: 0)!
    private var directory: URL!
    private var clock: TestClock!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("appmodel-\(UUID().uuidString)")
        clock = TestClock(InstaDuckModelTests.start)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func environment(server: (any APIClient)? = nil, signedIn: Bool = true) -> PhoneEnvironment {
        let clock = clock!
        let zone = utc
        let store = Store(directory: directory)
        if signedIn, store.load(.session) == nil { try? store.save(DemoContent.session, to: .session) }
        let api: any APIClient = server ?? DemoAPIClient(now: clock.now, timeZone: zone)
        return PhoneEnvironment(
            store: store, baseURL: DemoContent.session.baseURL, builtInInvite: DemoContent.session.invite,
            api: { _, _ in api }, now: { clock.now }, timeZone: { zone }, pollInterval: 3600
        )
    }

    private func ready(_ environment: PhoneEnvironment) async -> Phone {
        let model = Phone(environment: environment)
        await model.start()
        XCTAssertEqual(model.phase, .ready)
        return model
    }

    /// Social changes arrive through the engine's stream, a few hops after the call that made them.
    private func eventually(_ what: String, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("timed out waiting for: \(what)", file: file, line: line)
    }

    private func posts(_ model: Phone) -> [Post] {
        model.feed.compactMap { entry in
            if case .post(let post) = entry { return post }
            return nil
        }
    }

    // MARK: Launch

    func testFirstLaunchAsksWhoIsHoldingThePhoneThenOpensTheFeed() async {
        let model = Phone(environment: environment(signedIn: false))
        await model.start()
        guard case .choosingMember(let space) = model.phase else { return XCTFail("phase is \(model.phase)") }
        XCTAssertEqual(space.members.map(\.id), [DemoContent.me, DemoContent.partner])

        await model.choose(DemoContent.me)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.me?.id, DemoContent.me)
        XCTAssertEqual(model.partner?.id, DemoContent.partner)
        XCTAssertFalse(model.feed.isEmpty)
        XCTAssertFalse(model.reels.isEmpty)
        XCTAssertFalse(model.isLoadingLibrary)
        XCTAssertNil(model.libraryError)
        XCTAssertEqual(Store(directory: directory).load(.session), DemoContent.session)
    }

    func testRelaunchSkipsOnboardingAndWorksOfflineFromTheCache() async {
        _ = await ready(environment())
        let offline = Phone(environment: environment(server: OfflineAPI()))
        await offline.start()
        XCTAssertEqual(offline.phase, .ready)
        XCTAssertFalse(offline.feed.isEmpty, "the cached manifest feeds the app without a network")
        XCTAssertNotNil(offline.space, "the cached space names the members offline")
        XCTAssertNil(offline.libraryError)
    }

    func testSignedInWithNothingCachedAndNoNetworkExplainsItself() async {
        let model = Phone(environment: environment(server: OfflineAPI()))
        await model.start()
        XCTAssertEqual(model.phase, .ready)
        XCTAssertTrue(model.feed.isEmpty)
        XCTAssertFalse(model.isLoadingLibrary)
        XCTAssertNotNil(model.libraryError)
    }

    // MARK: Feed

    func testTimelineModesShowEveryPostOnceInDateOrder() async {
        let model = await ready(environment())
        model.setFeedMode(.latest)
        let latest = posts(model)
        XCTAssertEqual(latest.count, model.library.timeline.count)
        XCTAssertEqual(latest.map(\.date), latest.map(\.date).sorted(by: >))
        XCTAssertFalse(model.feed.contains(.caughtUp))

        model.setFeedMode(.oldest)
        XCTAssertEqual(posts(model).map(\.id), latest.reversed().map(\.id))
    }

    func testFeedModeSurvivesARelaunch() async {
        let first = await ready(environment())
        first.setFeedMode(.oldest)
        let second = await ready(environment())
        XCTAssertEqual(second.feedMode, .oldest)
    }

    func testPullToRefreshDealsADifferentForYouButLikingDoesNot() async {
        let model = await ready(environment())
        let before = model.feed
        let generation = model.feedGeneration
        guard let post = posts(model).first else { return XCTFail("empty feed") }

        model.setLike(true, photos: post.photos.map(\.key))
        await eventually("the like to land") { model.isLiked(post) }
        XCTAssertEqual(model.feed, before, "a like must not reshuffle the feed under the reader")
        XCTAssertEqual(model.feedGeneration, generation)

        await model.refresh()
        XCTAssertNotEqual(model.feed, before)
        XCTAssertEqual(model.feedGeneration, generation + 1)
    }

    func testFeedIsDealtAgainWhenTheAppComesBackOnAnotherDay() async {
        let model = await ready(environment())
        model.setActive(true)
        let generation = model.feedGeneration
        model.setActive(false)
        clock.now = clock.now.addingTimeInterval(60)
        model.setActive(true)
        XCTAssertEqual(model.feedGeneration, generation, "a minute away changes nothing")
        model.setActive(false)
        clock.now = clock.now.addingTimeInterval(86_400)
        model.setActive(true)
        XCTAssertEqual(model.feedGeneration, generation + 1)
        model.setActive(false)
    }

    // MARK: Social

    func testLikeSaveCommentAndCaptionRoundTrip() async {
        let model = await ready(environment())
        guard let post = posts(model).first(where: { !model.isLiked($0) && $0.photos.count > 1 }) else {
            return XCTFail("no unliked carousel in the demo feed")
        }
        let keys = post.photos.map(\.key)
        let tapped = keys[1]

        model.setLike(true, photos: keys, tapped: tapped)
        await eventually("like") { model.isLiked(post) }
        XCTAssertTrue(model.social.isLiked([tapped]), "the like lands on the photo that was on screen")
        XCTAssertTrue(model.likedPhotos.contains { $0.key == tapped })

        model.setLike(false, photos: keys)
        await eventually("unlike") { !model.isLiked(post) }

        model.setSaved(true, photos: keys)
        await eventually("save") { model.isSaved(post) }
        XCTAssertTrue(model.savedPhotos.contains { $0.key == keys[0] }, "saving a post saves its first photo")

        let count = model.social.commentCount(for: keys)
        model.addComment("  so good  ", on: tapped)
        await eventually("comment") { model.social.commentCount(for: keys) == count + 1 }
        let mine = model.social.comments(for: keys).last
        XCTAssertEqual(mine?.text, "so good")
        XCTAssertEqual(mine?.author, DemoContent.me)
        model.addComment("   ", on: tapped)

        if let mine {
            model.deleteComment(mine.id)
            await eventually("delete") { model.social.commentCount(for: keys) == count }
        }

        model.setCaption("Our favourite", on: keys[0])
        await eventually("caption") { model.caption(for: post) == "Our favourite" }
        model.setCaption("", on: keys[0])
        await eventually("generated caption back") { model.caption(for: post) == post.caption }
    }

    func testEverythingDoneIsStillThereAfterARelaunch() async {
        let server = DemoAPIClient(now: clock.now, timeZone: utc)
        let first = await ready(environment(server: server))
        guard let post = posts(first).first(where: { !first.isLiked($0) }) else { return XCTFail("nothing to like") }
        first.setLike(true, photos: post.photos.map(\.key))
        await eventually("like") { first.isLiked(post) }
        await eventually("outbox to drain") { first.social.pending.isEmpty }

        let second = await ready(environment(server: server))
        XCTAssertTrue(second.social.isLiked(post.photos.map(\.key)))
    }

    func testActivityFromThePartnerIsUnreadUntilSeen() async {
        // One server across the relaunch: a new one would stamp its scripted history a second later.
        let server = DemoAPIClient(now: clock.now, timeZone: utc)
        let model = await ready(environment(server: server))
        XCTAssertGreaterThan(model.unreadActivityCount, 0, "the scripted partner has liked and commented")
        clock.now = clock.now.addingTimeInterval(1)
        model.markActivitySeen()
        XCTAssertEqual(model.unreadActivityCount, 0)
        let relaunched = await ready(environment(server: server))
        XCTAssertEqual(relaunched.unreadActivityCount, 0)
    }

    // MARK: Stories

    func testWatchingAReelMarksItSeenAndResumesWhereItStopped() async {
        let model = await ready(environment())
        guard let reel = model.reels.first else { return XCTFail("no reels") }
        XCTAssertFalse(model.isSeen(reel))
        XCTAssertEqual(model.resumeIndex(in: reel), 0)

        model.markSeen(reel.photos[0].key, in: reel)
        XCTAssertEqual(model.resumeIndex(in: reel), 1)
        XCTAssertFalse(model.isSeen(reel))
        for photo in reel.photos { model.markSeen(photo.key, in: reel) }
        XCTAssertTrue(model.isSeen(reel))
        XCTAssertEqual(model.resumeIndex(in: reel), 0)

        let relaunched = await ready(environment())
        XCTAssertTrue(relaunched.reels.contains { $0.id == reel.id && relaunched.isSeen($0) })
        XCTAssertEqual(relaunched.reels.last.map(relaunched.isSeen), true, "watched reels move to the back")
    }

    // MARK: Leaving

    func testSwitchingMemberKeepsTheSpaceAndForgetsTheSession() async {
        let model = await ready(environment())
        model.switchMember()
        guard case .choosingMember = model.phase else { return XCTFail("phase is \(model.phase)") }
        XCTAssertNil(Store(directory: directory).load(.session))
        await model.choose(DemoContent.partner)
        XCTAssertEqual(model.phase, .ready)
        XCTAssertEqual(model.session?.me, DemoContent.partner)
        XCTAssertFalse(model.feed.isEmpty)
    }
}

/// Mutable time for tests; only touched from the main actor.
private final class TestClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

/// A backend that cannot be reached.
private struct OfflineAPI: APIClient {
    private var down: APIError { .transport("offline") }
    func manifest(ifNoneMatch etag: String?) async throws -> ManifestFetch { throw down }
    func refreshManifest() async throws -> String { throw down }
    func social(since cursor: Int) async throws -> SocialDelta { throw down }
    func setLike(photo: PhotoKey, on: Bool) async throws { throw down }
    func setSave(photo: PhotoKey, on: Bool) async throws { throw down }
    func putComment(_ comment: Comment) async throws { throw down }
    func deleteComment(id: Comment.ID) async throws { throw down }
    func setCommentLike(comment: Comment.ID, on: Bool) async throws { throw down }
    func setCaption(photo: PhotoKey, text: String, age: TimeInterval) async throws { throw down }
    func space() async throws -> Space { throw down }
    func updateSpace(_ patch: SpacePatch) async throws { throw down }
    func updateMember(_ id: MemberID, _ patch: MemberPatch) async throws { throw down }
    func createSpace(_ draft: SpaceDraft) async throws -> CreatedSpace { throw down }
    func addAlbum(url: String) async throws { throw down }
    func removeAlbum(id: String) async throws { throw down }
}
