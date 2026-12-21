import XCTest
@testable import InstaDuckCore
import PondCore

/// A phone that ran the first TestFlight build (202612201829) and is updated to a build that
/// keeps each mini app's files in a folder of its own. The old build kept the photo feed's
/// files directly in the phone's folder; `Fixtures/phone-on-main` holds what it wrote there,
/// two unsent writes included. Nothing of it may be lost, and nothing may be left behind.
@MainActor
final class InstaDuckUpgradeTests: PhoneTestCase {
    private let feedFiles = [
        "impressions.json", "manifest.json", "settings.json", "social-juno.json", "stories-deal.json", "stories-seen.json",
    ]

    /// Puts the old build's files where it kept them, and the server where that phone last heard from it.
    private func installTheFirstBuildsFiles() throws {
        let source = try XCTUnwrap(Bundle.module.url(forResource: "phone-on-main", withExtension: nil, subdirectory: "Fixtures"))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in try FileManager.default.contentsOfDirectory(at: source, includingPropertiesForKeys: nil) {
            let target = directory.appendingPathComponent(file.lastPathComponent)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: file, to: target)
        }
        backend.like(backend.photos[3], by: partner, at: PhoneTestCase.start.addingTimeInterval(-60))
        backend.like(backend.photos[0], by: me, at: PhoneTestCase.start)
    }

    private func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    func testTheFixtureIsWhatTheOldBuildLeft() throws {
        try installTheFirstBuildsFiles()
        XCTAssertEqual(names(in: directory), (feedFiles + ["session.json", "space.json"]).sorted())
        XCTAssertEqual(store.load(.session), DemoContent.session)
    }

    func testAnUpdatedPhoneStillHasItsFeedAndWhatItHadNotSent() async throws {
        try installTheFirstBuildsFiles()
        // In a tunnel again at the first launch after the update: everything shown comes from the files.
        backend.isDown = true
        let phone = Phone(environment: environment())
        await phone.start()
        XCTAssertEqual(phone.phase, .ready, "still signed in")
        XCTAssertEqual(phone.session, DemoContent.session)

        XCTAssertEqual(phone.social.pending.count, 2, "the comment and the like from the tunnel are still waiting")
        XCTAssertEqual(phone.social.comments(for: [backend.photos[1]]).map(\.text), ["from the tunnel"])
        XCTAssertTrue(phone.social.likedPhotos.contains(backend.photos[0]), "what was sent before is still shown")
        XCTAssertTrue(phone.social.likedPhotos.contains(backend.photos[2]))
        XCTAssertEqual(phone.feedMode, .latest, "the feed is the one she chose")
        XCTAssertEqual(phone.lastSeenActivity, PhoneTestCase.start.addingTimeInterval(-60), "nothing old is unread again")
        XCTAssertEqual(phone.unreadActivityCount, 0)
        XCTAssertEqual(phone.library.photos.count, 91, "the photos are there without the server")
        XCTAssertFalse(phone.feed.isEmpty)
        XCTAssertNil(phone.libraryError)
        let watched = try XCTUnwrap(phone.reels.first { $0.id == "2026-12-19/onThisDay/demo_004" }, "today's stories are the ones dealt before")
        XCTAssertEqual(phone.duck?.storySeen.seenPhotos(in: watched.id, at: clock.now), ["demo_004"], "a story that was watched stays watched")
        XCTAssertEqual(feedStore.load(.impressions)?.count, 12)

        XCTAssertEqual(names(in: feedStore.directory), feedFiles, "the feed's files are in the feed's folder")
        XCTAssertEqual(names(in: directory).filter { $0.hasSuffix(".json") }, ["session.json", "space.json"], "and no longer beside the session")

        // Out of the tunnel: the two writes go out, oldest first.
        backend.isDown = false
        await phone.fetchUpdates()
        await eventually("the outbox to be sent") { phone.social.pending.isEmpty }
        XCTAssertEqual(backend.written, ["juno comment from the tunnel", "juno like \(backend.photos[2])"])
        XCTAssertEqual(backend.count("social 0"), 1, "one full pull, as after any launch")
    }

    func testAnUpdatedPhoneWithAConnectionSendsWhatWasWaitingAtItsFirstLaunch() async throws {
        try installTheFirstBuildsFiles()
        let phone = Phone(environment: environment())
        await phone.start()
        XCTAssertEqual(phone.phase, .ready)
        await eventually("the outbox to be sent") { phone.social.pending.isEmpty }
        XCTAssertEqual(backend.written, ["juno comment from the tunnel", "juno like \(backend.photos[2])"])
        XCTAssertEqual(phone.feedMode, .latest)
        XCTAssertEqual(backend.asked.filter { $0 == "manifest" }.count, 1)
        XCTAssertEqual(phone.library.photos.count, 91)
    }

    func testLeavingTheSpaceAfterTheUpdateLeavesNothingBehind() async throws {
        try installTheFirstBuildsFiles()
        let phone = Phone(environment: environment(builtIn: nil))
        await phone.start()
        await eventually("the outbox to be sent") { phone.social.pending.isEmpty }
        await phone.leaveSpace()
        XCTAssertEqual(phone.phase, .welcome)
        XCTAssertEqual(names(in: directory), [], "neither where the old build kept its files nor where this one does")
    }

    func testAFileTheFeedsFolderAlreadyHasIsNotReplacedAndTheOldOneGoesWhenTheSpaceIsLeft() async throws {
        // A phone that already keeps files in the feed's folder and still has the old build's.
        let first = await ready(environment(builtIn: nil))
        first.setLike(true, photos: [backend.photos[5]])
        await eventually("the like to be sent") { self.backend.written.count == 1 }
        XCTAssertTrue(names(in: feedStore.directory).contains("social-juno.json"))
        XCTAssertFalse(names(in: feedStore.directory).contains("impressions.json"))
        try installTheFirstBuildsFiles()

        let phone = Phone(environment: environment(builtIn: nil))
        await phone.start()
        XCTAssertTrue(phone.social.pending.isEmpty, "the folder's own file is the one read")
        XCTAssertTrue(phone.social.likedPhotos.contains(backend.photos[5]))
        XCTAssertEqual(backend.written.count, 1, "and the old outbox is not sent beside it")
        XCTAssertTrue(names(in: directory).contains("social-juno.json"), "the old file is not deleted while the space is in use")
        XCTAssertTrue(names(in: feedStore.directory).contains("impressions.json"), "a file the folder did not have is moved in")
        XCTAssertFalse(names(in: directory).contains("impressions.json"))

        await phone.leaveSpace()
        XCTAssertEqual(names(in: directory), [], "leaving removes it with everything else")
    }

    func testWhichFilesOfThePhonesFolderThePhotoFeedClaims() {
        let claimed = feedFiles + [
            "social.json", "social-miles.json", "social-a%2Fb.json", "manifest.corrupt.json", "social-juno.corrupt.json",
            "settings.corrupt.json", "social.corrupt.json",
        ]
        for name in claimed { XCTAssertTrue(InstaDuck.claimsEarlierFile(name), name) }
        let others = [
            "session.json", "space.json", "pending-join.json", "refused-session.json", "apps", "records", "manifest", "notes.json",
            "socialite.json", "settings.txt", "impressions.json.bak", "",
        ]
        for name in others { XCTAssertFalse(InstaDuck.claimsEarlierFile(name), name) }
        XCTAssertTrue(InstaDuck.descriptor().claimsEarlierFile("social-juno.json"), "the descriptor the app registers carries the claim")
    }
}
