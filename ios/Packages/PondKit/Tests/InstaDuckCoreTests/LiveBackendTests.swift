import XCTest
@testable import InstaDuckCore
import PondCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Two phones against a real backend. Skipped unless both variables are set:
///
///     INSTADUCK_LIVE_URL=http://localhost:8787 INSTADUCK_LIVE_INVITE=<space>.<secret> \
///         swift test --filter LiveBackendTests
///
/// It likes, saves, comments on and captions one photo, then puts everything back.
@MainActor
final class LiveBackendTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() async throws {
        for directory in directories { try? FileManager.default.removeItem(at: directory) }
    }

    private func phone(_ baseURL: URL, _ invite: Invite) -> Phone {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("live-\(UUID().uuidString)")
        directories.append(directory)
        return Phone(environment: PhoneEnvironment(
            store: Store(directory: directory), baseURL: baseURL, builtInInvite: invite, pollInterval: 3600
        ))
    }

    private func eventually(_ what: String, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<1000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("timed out waiting for: \(what)", file: file, line: line)
    }

    func testTwoPhonesShareLikesCommentsAndCaptions() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["INSTADUCK_LIVE_URL"].flatMap(URL.init(string:)),
              let invite = environment["INSTADUCK_LIVE_INVITE"].flatMap(Invite.init)
        else { throw XCTSkip("set INSTADUCK_LIVE_URL and INSTADUCK_LIVE_INVITE to run against a backend") }

        // First phone: launch, pick the first member.
        let mine = phone(url, invite)
        await mine.start()
        guard case .choosingMember(let space) = mine.phase else { return XCTFail("phase is \(mine.phase)") }
        XCTAssertGreaterThanOrEqual(space.members.count, 2)
        await mine.choose(space.members[0].id)
        XCTAssertEqual(mine.phase, .ready)
        XCTAssertNil(mine.libraryError)
        XCTAssertFalse(mine.library.photos.isEmpty)
        XCTAssertFalse(mine.feed.isEmpty)

        let stats = mine.library.stats
        let located = mine.library.photos.filter { $0.coordinate != nil }.count
        let placed = mine.library.photos.filter { $0.place != nil }.count
        let posts = mine.feed.compactMap { entry -> Post? in
            if case .post(let post) = entry { return post }
            return nil
        }
        print("LIVE photos \(stats.photoCount) posts \(stats.postCount) places \(stats.placeCount) days \(stats.dayCount)")
        print("LIVE located \(located) placed \(placed) trips \(mine.library.trips.count) reels \(mine.reels.count) feed \(mine.feed.count)")
        print("LIVE reel kinds \(mine.reels.map(\.kind.rawValue)) sizes \(mine.reels.map(\.photos.count))")
        print("LIVE first reasons \(posts.prefix(6).map { $0.reason.map(String.init(describing:)) ?? "-" })")
        XCTAssertGreaterThanOrEqual(mine.reels.count, 5)
        XCTAssertEqual(Set(posts.map(\.id)).count, posts.count, "no post twice in one feed")

        // Second phone: the other member.
        let theirs = phone(url, invite)
        await theirs.start()
        await theirs.choose(space.members[1].id)
        XCTAssertEqual(theirs.phase, .ready)
        XCTAssertEqual(theirs.library.version, mine.library.version)

        guard let post = posts.first(where: { !mine.isLiked($0) && !theirs.isLiked($0) && !mine.isSaved($0) }) else {
            return XCTFail("no untouched post to try")
        }
        let keys = post.photos.map(\.key)
        let photo = keys[0]

        // Like on one phone shows on the other.
        mine.setLike(true, photos: keys)
        await eventually("my like to be sent") { mine.isLiked(post) && mine.social.pending.isEmpty }
        await theirs.refresh()
        XCTAssertEqual(theirs.social.likers(of: keys), [space.members[0].id])
        XCTAssertTrue(theirs.social.activity().contains { $0.photo == photo && $0.member == space.members[0].id })
        XCTAssertFalse(theirs.social.isLiked(keys), "their heart stays empty: the like is mine")

        // A comment travels, and so does a like on it.
        let marker = "live test \(UUID().uuidString.prefix(8)) 🦆"
        theirs.addComment(marker, on: photo)
        await eventually("their comment to be sent") {
            theirs.social.comments(for: keys).contains { $0.text == marker } && theirs.social.pending.isEmpty
        }
        await mine.refresh()
        guard let comment = mine.social.comments(for: keys).first(where: { $0.text == marker }) else {
            return XCTFail("the comment never reached the first phone")
        }
        XCTAssertEqual(comment.author, space.members[1].id)
        mine.setCommentLiked(true, comment: comment.id)
        await eventually("comment like") { mine.social.isCommentLiked(comment.id) && mine.social.pending.isEmpty }
        await theirs.refresh()
        XCTAssertEqual(theirs.social.commentLikers(of: comment.id), [space.members[0].id])

        // Caption and save.
        mine.setCaption("Caption \(marker)", on: photo)
        mine.setSaved(true, photos: keys)
        await eventually("caption and save") { mine.isSaved(post) && mine.social.pending.isEmpty }
        await theirs.refresh()
        XCTAssertEqual(theirs.caption(for: post), "Caption \(marker)")
        XCTAssertFalse(theirs.isSaved(post), "saves are private to the member")

        // Put everything back.
        theirs.deleteComment(comment.id)
        mine.setLike(false, photos: keys)
        mine.setSaved(false, photos: keys)
        mine.setCaption("", on: photo)
        await eventually("cleanup sent") {
            mine.social.pending.isEmpty && theirs.social.pending.isEmpty && !mine.isLiked(post) && !mine.isSaved(post)
        }
        await mine.refresh()
        await theirs.refresh()
        XCTAssertTrue(mine.social.likers(of: keys).isEmpty)
        XCTAssertFalse(mine.social.comments(for: keys).contains { $0.text == marker })
        XCTAssertEqual(theirs.caption(for: post), post.caption)

        // A relaunch of the first phone goes straight to the feed from its cache.
        let relaunched = Phone(environment: PhoneEnvironment(
            store: Store(directory: directories[0]), baseURL: url, builtInInvite: invite, pollInterval: 3600
        ))
        await relaunched.start()
        XCTAssertEqual(relaunched.phase, .ready)
        XCTAssertEqual(relaunched.session?.me, space.members[0].id)
        XCTAssertEqual(relaunched.library.version, mine.library.version)
    }
}
