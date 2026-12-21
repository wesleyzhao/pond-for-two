import XCTest
@testable import InstaDuckCore
import PondCore

final class StoreTests: XCTestCase {
    private var directory: URL!
    private var store: Store!

    override func setUp() {
        // Nested and not yet created: the store has to make its own directory.
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("InstaDuckStoreTests-\(UUID().uuidString)")
            .appendingPathComponent("store")
        store = Store(directory: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
    }

    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    private func file(_ name: String) -> URL { directory.appendingPathComponent(name) }

    func testMissingDocumentsAreNil() {
        XCTAssertNil(store.load(.manifest))
        XCTAssertNil(store.load(.socialState))
        XCTAssertNil(store.load(.session))
        XCTAssertNil(store.load(.impressions))
        XCTAssertNil(store.load(.storySeen))
        XCTAssertNil(store.load(.storyDeal))
        XCTAssertNil(store.load(.pendingJoin))
        XCTAssertNil(store.load(.settings))
    }

    func testTheDaysStoryDealAndAPendingJoinRoundTrip() throws {
        let deal = Store.StoryDeal(
            member: "m1", day: DayStamp(year: 2026, month: 12, day: 19), libraryVersion: "v1", likedKeys: ["a", "b"]
        )
        let join = Store.PendingJoin(
            invite: Invite("sp1.s3cret")!,
            space: Space(id: "sp1", name: "Us", handle: "us", members: [Member(id: "m1", name: "One", handle: "one")])
        )
        try store.save(deal, to: .storyDeal)
        try store.save(join, to: .pendingJoin)

        let reopened = Store(directory: directory)
        XCTAssertEqual(reopened.load(.storyDeal), deal)
        XCTAssertEqual(reopened.load(.pendingJoin), join)
        try reopened.remove(.pendingJoin)
        XCTAssertNil(store.load(.pendingJoin))
    }

    func testEveryDocumentRoundTripsThroughAFreshStore() throws {
        let manifest = Store.CachedManifest(
            manifest: Manifest(version: "v1", generatedAt: at(1_797_700_000), albums: [.init(id: "al", title: "Us", count: 1)], photos: [
                Photo(key: "a", baseURL: "demo://photo/1", width: 4, height: 3, takenAt: at(1000), utcOffset: 3600, addedAt: at(2000),
                      coordinate: Coordinate(latitude: 1.5, longitude: -2.5), place: "Somewhere", liveDurationMs: 900),
            ]),
            etag: "\"v1\""
        )
        var social = SocialState(me: "m1")
        social.apply(SocialDelta(cursor: 4, likes: [.init(photo: "a", member: "m2", on: true, at: at(10))]), .full)
        social.enqueue(PendingMutation(id: UUID(), createdAt: at(20), .setLike(photo: "a", on: true)))
        let session = Session(baseURL: URL(string: "https://example.test")!, invite: Invite("sp1.s3cret")!, me: "m1")
        let impressions = ["post-1": FeedContext.Impression(count: 3, lastSeen: at(500)), "post-2": FeedContext.Impression(count: 1, lastSeen: at(600))]
        var seen = Store.StorySeen()
        seen.markSeen("a", in: "reel-1", at: at(100))
        let settings = Store.Settings(feedMode: .latest, lastVisit: at(700), lastSeenActivity: nil)

        try store.save(manifest, to: .manifest)
        try store.save(social, to: .socialState)
        try store.save(session, to: .session)
        try store.save(impressions, to: .impressions)
        try store.save(seen, to: .storySeen)
        try store.save(settings, to: .settings)

        let reopened = Store(directory: directory)
        XCTAssertEqual(reopened.load(.manifest), manifest)
        XCTAssertEqual(reopened.load(.socialState), social)
        XCTAssertEqual(reopened.load(.socialState)?.pending.count, 1)
        XCTAssertEqual(reopened.load(.session), session)
        XCTAssertEqual(reopened.load(.impressions), impressions)
        XCTAssertEqual(reopened.load(.storySeen)?.seenPhotos(in: "reel-1", at: at(100)), ["a"])
        XCTAssertEqual(reopened.load(.settings), settings)
        XCTAssertEqual(Store.Settings().feedMode, .forYou)
    }

    func testSavingReplacesThePreviousVersionAndLeavesOneFilePerDocument() throws {
        try store.save(Store.Settings(feedMode: .forYou), to: .settings)
        try store.save(Store.Settings(feedMode: .latest), to: .settings)
        XCTAssertEqual(store.load(.settings)?.feedMode, .latest)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["settings.json"])
    }

    func testCorruptFileIsMovedAsideAndTreatedAsEmpty() throws {
        try store.save(Store.Settings(), to: .settings)
        let garbage = Data("{\"feedMode\": \"timel".utf8)
        try garbage.write(to: file("settings.json"))

        XCTAssertNil(store.load(.settings))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file("settings.json").path))
        XCTAssertEqual(try Data(contentsOf: file("settings.corrupt.json")), garbage)

        try store.save(Store.Settings(feedMode: .latest), to: .settings)
        XCTAssertEqual(store.load(.settings)?.feedMode, .latest)
    }

    func testValidJSONOfTheWrongShapeIsAlsoCorruptAndOnlyTheLatestWreckIsKept() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("[1,2,3]".utf8).write(to: file("social.json"))
        XCTAssertNil(store.load(.socialState))
        try Data("{\"me\":42}".utf8).write(to: file("social.json"))
        XCTAssertNil(store.load(.socialState))
        XCTAssertEqual(try Data(contentsOf: file("social.corrupt.json")), Data("{\"me\":42}".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["social.corrupt.json"])
    }

    func testACorruptDocumentDoesNotAffectItsNeighbours() throws {
        try store.save(["post-1": FeedContext.Impression(count: 2, lastSeen: at(1))], to: .impressions)
        try Data("nope".utf8).write(to: file("settings.json"))
        XCTAssertNil(store.load(.settings))
        XCTAssertEqual(store.load(.impressions)?["post-1"]?.count, 2)
    }

    func testRemoveDeletesOnlyThatDocumentAndIsHarmlessWhenAbsent() throws {
        let session = Session(baseURL: URL(string: "https://example.test")!, invite: Invite("sp1.s3cret")!, me: "m1")
        try store.save(session, to: .session)
        try store.save(Store.Settings(), to: .settings)
        try store.remove(.session)
        try store.remove(.session)
        XCTAssertNil(store.load(.session))
        XCTAssertNotNil(store.load(.settings))
    }

    func testStorySeenForgetsReelsNotWatchedForThreeDays() {
        let day: TimeInterval = 86_400
        var seen = Store.StorySeen()
        seen.markSeen("a", in: "old", at: at(0))
        seen.markSeen("b", in: "kept", at: at(0))
        seen.markSeen("c", in: "kept", at: at(2 * day))
        XCTAssertEqual(seen.seenPhotos(in: "old", at: at(3 * day)), ["a"], "exactly three days old is still kept")
        XCTAssertEqual(seen.seenPhotos(in: "old", at: at(3 * day + 1)), [], "forgotten by the clock alone, not only once another reel is watched")
        XCTAssertEqual(seen.seenPhotos(in: "kept", at: at(3 * day + 1)), ["b", "c"], "watching a reel again keeps it alive")
        XCTAssertEqual(seen.seenPhotos(in: "never", at: at(0)), [])

        seen.markSeen("y", in: "today", at: at(3 * day + 1))
        var remembered = Store.StorySeen()
        remembered.markSeen("b", in: "kept", at: at(0))
        remembered.markSeen("c", in: "kept", at: at(2 * day))
        remembered.markSeen("y", in: "today", at: at(3 * day + 1))
        XCTAssertEqual(seen, remembered, "the forgotten reel is gone from what gets saved")
    }

    func testWatchingAForgottenReelAgainStartsItFromNothing() {
        var seen = Store.StorySeen()
        seen.markSeen("a", in: "reel", at: at(0))
        seen.markSeen("b", in: "reel", at: at(10 * 86_400))
        XCTAssertEqual(seen.seenPhotos(in: "reel", at: at(10 * 86_400)), ["b"])
    }
}
