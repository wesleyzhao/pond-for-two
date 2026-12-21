import XCTest
@testable import InstaDuckCore
import PondCore

/// The photo feed in a space that was started without a Google Photos album: it says so, and
/// linking one is all it takes to get a feed.
@MainActor
final class InstaDuckNoAlbumTests: PhoneTestCase {
    func testASpaceWithoutAnAlbumAsksForOneInsteadOfLoadingOrFailing() async {
        backend.startWithoutAnAlbum()
        let model = await ready()
        XCTAssertTrue(model.needsAlbum)
        XCTAssertEqual(model.library.albums, [])
        XCTAssertTrue(model.feed.isEmpty)
        XCTAssertFalse(model.isLoadingLibrary, "nothing is on its way")
        XCTAssertNil(model.libraryError, "and nothing went wrong")
        XCTAssertEqual(model.phase, .ready, "the space itself is whole: the other mini apps work")
    }

    func testLinkingAnAlbumBringsTheFeed() async throws {
        backend.startWithoutAnAlbum()
        let model = await ready()
        let generation = model.feedGeneration

        try await model.addAlbum(url: "  https://photos.app.goo.gl/demo\n")
        XCTAssertEqual(backend.written, ["\(me) album"])
        XCTAssertFalse(model.needsAlbum)
        XCTAssertEqual(model.library.albums.count, 1)
        XCTAssertFalse(model.feed.isEmpty, "the feed is dealt without a pull or a relaunch")
        XCTAssertGreaterThan(model.feedGeneration, generation)
        XCTAssertFalse(model.hasNewPhotos, "there was no feed for the photos to be new in")
        XCTAssertFalse(model.reels.isEmpty)
    }

    func testALinkThatCannotBeReadLeavesTheSpaceAskingForOne() async {
        backend.startWithoutAnAlbum()
        let model = await ready()
        backend.brokenWrite = "album"
        do {
            try await model.addAlbum(url: "https://photos.app.goo.gl/fake1")
            XCTFail("the server refused the link")
        } catch {
            XCTAssertEqual(error as? APIError, .server(status: 500, code: "internal", message: "Something went wrong."))
        }
        XCTAssertTrue(model.needsAlbum)
        XCTAssertNil(model.libraryError)

        // The same link works once the server can read it.
        backend.brokenWrite = nil
        try? await model.addAlbum(url: "https://photos.app.goo.gl/fake1")
        XCTAssertFalse(model.needsAlbum)
    }

    func testNobodyIsAskedForAnAlbumBeforeThePhotoListHasArrived() async {
        backend.startWithoutAnAlbum()
        backend.isDown = true
        let model = await ready()
        XCTAssertFalse(model.needsAlbum, "offline on the first launch, the phone cannot know")
        XCTAssertNotNil(model.libraryError)

        backend.isDown = false
        await model.fetchUpdates()
        XCTAssertTrue(model.needsAlbum)
        XCTAssertNil(model.libraryError)
    }

    func testThePhoneRemembersThatThereIsNoAlbumWhileItIsOffline() async {
        backend.startWithoutAnAlbum()
        _ = await ready()

        backend.isDown = true
        let relaunched = Phone(environment: environment())
        await relaunched.start()
        XCTAssertTrue(relaunched.needsAlbum, "read from this phone's copy of the list")
        XCTAssertFalse(relaunched.isLoadingLibrary)
        XCTAssertNil(relaunched.libraryError, "an empty feed with no album is not a failed load")

        // Trying to link one says why it cannot be done now.
        do {
            try await relaunched.duck?.addAlbum(url: "https://photos.app.goo.gl/demo")
            XCTFail("the phone is offline")
        } catch {
            XCTAssertEqual(error as? APIError, .transport("offline"))
        }
        XCTAssertTrue(relaunched.needsAlbum)
    }

    func testTakingOutTheOnlyAlbumAsksForOneAgain() async throws {
        let model = await ready()
        XCTAssertFalse(model.needsAlbum)
        let album = try XCTUnwrap(model.library.albums.first)
        try await model.removeAlbum(id: album.id)
        XCTAssertTrue(model.needsAlbum)
    }

    func testAnAlbumWithNoPhotosYetIsNotAMissingAlbum() async {
        backend.leaveInAlbum([])
        backend.scansAfterAnswering = false
        let model = await ready()
        await model.fetchUpdates(scanningAlbums: true)
        XCTAssertTrue(model.library.photos.isEmpty)
        XCTAssertEqual(model.library.albums.count, 1)
        XCTAssertFalse(model.needsAlbum, "the album is linked; it is the photos that are missing")
    }
}
