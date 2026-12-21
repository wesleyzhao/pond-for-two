import XCTest
@testable import InstaDuckCore
import PondCore

/// What fetching does to what is on screen: the feed, the stories tray, the photo list and the
/// unread count.
@MainActor
final class InstaDuckModelRefreshTests: PhoneTestCase {
    func testRemovingAnAlbumTakesItOffTheListAtOnce() async throws {
        let model = await ready()
        let album = try XCTUnwrap(model.library.albums.first)
        try await model.removeAlbum(id: album.id)
        XCTAssertEqual(backend.written, ["\(me) remove album \(album.id)"])
        XCTAssertEqual(model.library.albums, [])
        XCTAssertEqual(store.miniApp(InstaDuck.id).load(.manifest)?.manifest.albums, [], "and it stays off after a relaunch")

        do {
            try await model.removeAlbum(id: album.id)
            XCTFail("the album is gone")
        } catch {
            XCTAssertEqual(error as? APIError, .notFound)
        }
    }

    private var photos: [PhotoKey] { backend.photos }

    private func contents(_ reels: [StoryReel]) -> [String: [PhotoKey]] {
        Dictionary(uniqueKeysWithValues: reels.map { ($0.id, $0.photos.map(\.key)) })
    }

    // MARK: Pulling away from the feed

    func testFetchingUpdatesAwayFromTheFeedLeavesTheFeedAndTheStoriesAsDealt() async {
        let model = await ready()
        let feed = model.feed
        let reels = model.reels
        let generation = model.feedGeneration

        backend.like(photos[0], by: partner, at: clock.now)
        await model.fetchUpdates()
        XCTAssertEqual(model.social.activity().map(\.photo), [photos[0]], "what the partner did has arrived")
        XCTAssertEqual(model.feed, feed)
        XCTAssertEqual(model.reels, reels)
        XCTAssertEqual(model.feedGeneration, generation)
        XCTAssertEqual(backend.count("scan"), 0, "the albums are only read again when asked")

        await model.fetchUpdates(scanningAlbums: true)
        XCTAssertEqual(backend.count("scan"), 1)
        XCTAssertEqual(model.feed, feed)
        XCTAssertEqual(model.feedGeneration, generation)

        // The feed's own pull is the one that deals again.
        await model.refresh()
        XCTAssertNotEqual(model.feed, feed)
        XCTAssertEqual(model.feedGeneration, generation + 1)
    }

    // MARK: Photos that were just added

    func testPullToRefreshBringsInAPhotoThatWasJustAdded() async {
        let model = await ready()
        backend.addToAlbum([photo("just-added", at: clock.now)])
        await model.refresh()
        XCTAssertNotNil(model.library.photo(for: "just-added"))
        XCTAssertTrue(posts(model).contains { $0.photos.contains { $0.key == "just-added" } })
        XCTAssertFalse(model.hasNewPhotos, "it is already in the feed")
    }

    func testAwayFromTheFeedAScanPutsThePhotoInTheLibraryAndOffersItToTheFeed() async {
        let model = await ready()
        let feed = model.feed
        backend.addToAlbum([photo("just-added", at: clock.now)])

        await model.fetchUpdates()
        XCTAssertNil(model.library.photo(for: "just-added"), "the server has not read the album since")

        await model.fetchUpdates(scanningAlbums: true)
        XCTAssertNotNil(model.library.photo(for: "just-added"))
        XCTAssertTrue(model.hasNewPhotos)
        XCTAssertEqual(model.feed, feed)
    }

    func testComingBackAsksForThePhotoListTwiceSoWhatTheServerThenReadArrives() async {
        let model = await ready(environment(pollInterval: 0.02))
        XCTAssertEqual(backend.count("manifest"), 1)

        // Twenty minutes later there is a new photo in the album and the server's list is old:
        // it answers from that list and only then reads the album again.
        backend.addToAlbum([photo("while-away", at: clock.now)])
        backend.scansAfterAnswering = true
        clock.now = clock.now.addingTimeInterval(1200)
        model.setActive(true)
        await eventually("the photo the first ask set in motion") { model.hasNewPhotos }
        XCTAssertNotNil(model.library.photo(for: "while-away"))

        // After the second answer the list is trusted again for a while.
        await severalPolls()
        XCTAssertEqual(backend.count("manifest"), 3)
        model.setActive(false)
    }

    // MARK: The feed

    func testComingBackInAnotherPartOfTheDayLeavesATimelineWhereItWas() async {
        let model = await ready()
        model.setFeedMode(.latest)
        model.setActive(true)
        let generation = model.feedGeneration
        let latest = model.feed

        // 10:30 to 11:15: morning to afternoon.
        model.setActive(false)
        clock.now = clock.now.addingTimeInterval(45 * 60)
        model.setActive(true)
        XCTAssertEqual(model.feed, latest)
        XCTAssertEqual(model.feedGeneration, generation, "the same rows in the same order: the reader keeps their place")

        // For You is meant to change through the day.
        model.setActive(false)
        model.setFeedMode(.forYou)
        XCTAssertEqual(model.feedGeneration, generation + 1)
        clock.now = clock.now.addingTimeInterval(6 * 3600)
        model.setActive(true)
        XCTAssertEqual(model.feedGeneration, generation + 2)
        model.setActive(false)
    }

    func testOnTheFirstDayPhotosAddedSinceTheFirstOpenAreNew() async {
        let model = await ready()
        XCTAssertFalse(posts(model).contains { $0.reason == .new }, "at the first open nothing is news")

        clock.now = clock.now.addingTimeInterval(600)
        backend.addToAlbum([photo("first-day", at: clock.now)])
        await model.fetchUpdates(scanningAlbums: true)
        XCTAssertTrue(model.hasNewPhotos)
        model.showNewPhotos()
        XCTAssertEqual(posts(model).first?.reason, .new)
        XCTAssertEqual(posts(model).first?.photos.contains { $0.key == "first-day" }, true)
        XCTAssertFalse(model.reels.contains { $0.kind == .new }, "the tray still treats the first day as a first launch")
    }

    func testAHeroPhotoCountsAgainstItsMomentAndACollectionAgainstNothing() async throws {
        let model = await ready()
        model.setActive(true)
        var hero: Post?
        var collection: Post?
        for _ in 0..<20 {
            hero = posts(model).first { $0.kind == .single }
            collection = posts(model).first { $0.kind == .collection }
            if hero != nil, collection != nil { break }
            await model.refresh()
        }
        let single = try XCTUnwrap(hero, "no hero photo in twenty deals of the demo feed")
        let place = try XCTUnwrap(collection, "no collection in twenty deals of the demo feed")
        let moment = try XCTUnwrap(model.library.timelinePost(containing: single.photos[0].key))
        let plain = try XCTUnwrap(posts(model).first { $0.kind == .moment && $0.id != moment.id })

        model.recordImpression(of: single)
        model.recordImpression(of: place)
        // By id, as a caller that holds nothing else does it.
        model.recordImpression(of: place.id)
        model.recordImpression(of: plain.id)
        model.recordImpression(of: "moment:not-in-the-feed")
        // Leaving the app saves what was counted.
        model.setActive(false)
        XCTAssertEqual(store.miniApp(InstaDuck.id).load(.impressions).map { Set($0.keys) }, [moment.id, plain.id])
    }

    // MARK: Stories

    func testALikeDoesNotDealTodaysStoriesAgain() async throws {
        let server = DemoAPIClient(now: clock.now, timeZone: PhoneTestCase.utc)
        let model = await ready(environment(server: server))
        let tray = contents(model.reels)
        for reel in model.reels {
            for photo in reel.photos { model.markSeen(photo.key, in: reel) }
        }

        // A like that would deal the tray differently if it were dealt again now.
        let library = model.library
        let now = clock.now
        func dealt(_ liked: Set<PhotoKey>) -> [StoryReel] {
            StoriesEngine.reels(library: library, now: now, timeZone: PhoneTestCase.utc, likedKeys: liked, lastVisit: nil)
        }
        let liked = Set(model.social.likedPhotos)
        XCTAssertEqual(contents(dealt(liked)), tray)
        let photo = try XCTUnwrap(library.photos.first { !liked.contains($0.key) && contents(dealt(liked.union([$0.key]))) != tray })

        model.setLike(true, photos: [photo.key])
        await eventually("the like") { model.social.isLiked([photo.key]) }
        await model.refresh()
        XCTAssertEqual(contents(model.reels), tray)
        XCTAssertTrue(model.reels.allSatisfy(model.isSeen), "nothing that was watched comes back as unseen")

        // The same holds after a relaunch later that day.
        clock.now = clock.now.addingTimeInterval(3 * 3600)
        let relaunched = await ready(environment(server: server))
        XCTAssertTrue(relaunched.social.isLiked([photo.key]))
        XCTAssertEqual(contents(relaunched.reels), tray)
        XCTAssertTrue(relaunched.reels.allSatisfy(relaunched.isSeen))

        // Tomorrow's tray is dealt from tomorrow's likes.
        clock.now = clock.now.addingTimeInterval(86_400)
        let nextDay = await ready(environment(server: server))
        XCTAssertFalse(nextDay.reels.isEmpty)
        XCTAssertTrue(Set(contents(nextDay.reels).keys).isDisjoint(with: tray.keys))
        XCTAssertEqual(store.miniApp(InstaDuck.id).load(.storyDeal)?.likedKeys.contains(photo.key), true)
    }

    // MARK: Activity

    func testActivityThatHappenedBeforeItArrivedIsStillUnread() async {
        let start = PhoneTestCase.start
        backend.like(photos[0], by: partner, at: start.addingTimeInterval(-3600))
        let model = await ready()
        XCTAssertEqual(model.unreadActivityCount, 1)

        // 10:35, no signal: Activity is opened and closed with only the old like on it.
        backend.isDown = true
        clock.now = start.addingTimeInterval(5 * 60)
        model.markActivitySeen()
        XCTAssertEqual(model.unreadActivityCount, 0)

        // The partner had liked another photo at 10:33; it reaches the phone at 10:40.
        backend.like(photos[1], by: partner, at: start.addingTimeInterval(3 * 60))
        backend.isDown = false
        clock.now = start.addingTimeInterval(10 * 60)
        await model.fetchUpdates()
        XCTAssertEqual(model.social.activity().count, 2)
        XCTAssertEqual(model.unreadActivityCount, 1)
        XCTAssertEqual(model.lastSeenActivity, start.addingTimeInterval(-3600), "what was on screen, in the server's time")

        model.markActivitySeen()
        XCTAssertEqual(model.unreadActivityCount, 0)
        let relaunched = await ready()
        XCTAssertEqual(relaunched.unreadActivityCount, 0)
    }

    func testOpeningActivityWithNothingOnItMarksNothingSeen() async {
        let model = await ready()
        clock.now = clock.now.addingTimeInterval(5 * 60)
        model.markActivitySeen()
        XCTAssertNil(model.lastSeenActivity)

        backend.like(photos[0], by: partner, at: PhoneTestCase.start)
        await model.fetchUpdates()
        XCTAssertEqual(model.unreadActivityCount, 1)
    }
}
