import XCTest
@testable import InstaDuckCore
import PondCore

/// The made-up couple's pond as the app builds it for `-demo 1` and `-demoSignedOut 1`: a
/// shell over `DemoPond`'s environment with the photo feed registered, as `Registry` does.
@MainActor
final class DemoPondTests: XCTestCase {
    /// 2026-12-19 10:30 UTC.
    private nonisolated static let now = Date(timeIntervalSince1970: 1_797_676_200)
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("demo-pond-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func launch(signedIn: Bool) -> (pond: DemoPond, shell: ShellModel) {
        let pond = DemoPond(store: Store(directory: directory), signedIn: signedIn, now: { DemoPondTests.now })
        return (pond, ShellModel(environment: pond.environment, apps: [AnyMiniApp(pond.instaDuck)]))
    }

    func testTheDemoOpensSignedInWithThePhotoFeedOnScreenAndLoaded() async throws {
        let (pond, shell) = launch(signedIn: true)
        await shell.space.start()

        XCTAssertEqual(shell.space.phase, .ready)
        XCTAssertEqual(shell.space.session, DemoContent.session)
        XCTAssertEqual(shell.space.space?.members.map(\.id), [DemoContent.me, DemoContent.partner])
        XCTAssertEqual(shell.space.me?.id, DemoContent.me)
        XCTAssertEqual(shell.space.partner?.id, DemoContent.partner)
        XCTAssertEqual(shell.current, InstaDuck.id, "the photo feed is the mini app on screen")

        let feed = try XCTUnwrap(shell.model(for: pond.instaDuck))
        XCTAssertEqual(feed.me, DemoContent.me)
        XCTAssertFalse(feed.library.photos.isEmpty, "the made-up album is loaded")
        XCTAssertFalse(feed.feed.isEmpty)
        XCTAssertFalse(feed.reels.isEmpty)
        XCTAssertNil(feed.libraryError)
        XCTAssertGreaterThan(feed.social.activity().count, 0, "the partner has liked and commented")
        await shell.space.leaveSpace()
    }

    func testTheDemoSignedOutAsksWhoHoldsThePhoneAndOpensForWhoeverIsPicked() async throws {
        let (pond, shell) = launch(signedIn: false)
        await shell.space.start()

        guard case .choosingMember(let space) = shell.space.phase else {
            return XCTFail("expected the question who holds the phone, got \(shell.space.phase)")
        }
        XCTAssertEqual(space.members.map(\.id), [DemoContent.me, DemoContent.partner])
        XCTAssertNil(shell.model(for: pond.instaDuck), "nobody holds the phone yet")
        XCTAssertNil(shell.recentModel(for: InstaDuck.id), "and nobody did before: the screen shows initials")

        await shell.space.choose(DemoContent.partner)
        XCTAssertEqual(shell.space.phase, .ready)
        let feed = try XCTUnwrap(shell.model(for: pond.instaDuck))
        XCTAssertEqual(feed.me, DemoContent.partner)
        XCTAssertFalse(feed.library.photos.isEmpty)

        // "Switch person": the question again, with the pictures of whoever held the phone last.
        shell.space.switchMember()
        guard case .choosingMember(let again) = shell.space.phase else {
            return XCTFail("expected the question who holds the phone, got \(shell.space.phase)")
        }
        XCTAssertNil(shell.model(for: pond.instaDuck))
        let recent = try XCTUnwrap(shell.recentModel(for: pond.instaDuck))
        XCTAssertTrue(recent === feed)
        for member in again.members {
            let key = try XCTUnwrap(member.avatarKey, "\(member.name) has a picture in the demo")
            XCTAssertNotNil(recent.library.photo(for: key), "which the album that was loaded can draw")
        }
        await shell.space.leaveSpace()
    }
}
