import XCTest
@testable import InstaDuckCore
import PondCore

/// What the app does around the sync engine: when it pulls everything again, and what becomes
/// of unsent work when the person holding the phone changes.
@MainActor
final class InstaDuckModelSocialTests: XCTestCase {
    /// 2026-12-19 10:30 UTC.
    private static let start = Date(timeIntervalSince1970: 1_797_676_200)
    private static let utc = TimeZone(secondsFromGMT: 0)!
    private let me = DemoContent.me
    private let partner = DemoContent.partner
    private var directory: URL!
    private var backend: FakeBackend!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("appmodel-social-\(UUID().uuidString)")
        backend = FakeBackend(now: InstaDuckModelSocialTests.start, timeZone: InstaDuckModelSocialTests.utc)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    /// A phone that is already signed in as `me`, in the background until a test says otherwise.
    private func ready() async -> Phone {
        let backend = backend!
        let now = InstaDuckModelSocialTests.start
        let zone = InstaDuckModelSocialTests.utc
        let store = Store(directory: directory)
        try? store.save(DemoContent.session, to: .session)
        let model = Phone(environment: PhoneEnvironment(
            store: store, baseURL: DemoContent.session.baseURL, builtInInvite: DemoContent.session.invite,
            api: { _, auth in backend.client(auth) }, now: { now }, timeZone: { zone }, pollInterval: 3600
        ))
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

    private var photos: [PhotoKey] { backend.photos }

    // MARK: A sequence that started again

    /// One life of the server's database: the partner's like on `photo` is its newest row. Like
    /// the real server, it never answers with a cursor below the one it was asked about.
    private func database(head: Int, partnerLikes photo: PhotoKey) -> @Sendable (Int) -> SocialDelta {
        let like = SocialDelta.Like(photo: photo, member: partner, on: true, at: InstaDuckModelSocialTests.start)
        return { since in since < head ? SocialDelta(cursor: head, likes: [like]) : SocialDelta(cursor: since) }
    }

    func testTheSwitchersTileSaysWhoseLikesAndCommentsAreNew() async throws {
        let model = await ready()
        let duck = try XCTUnwrap(model.duck)
        XCTAssertEqual(duck.summary, MiniAppSummary(), "nothing new: no badge, and the tile says what the mini app is")

        backend.social = database(head: 40, partnerLikes: photos[0])
        await duck.fetchUpdates()
        await eventually("the partner's like") { duck.unreadActivityCount == 1 }
        XCTAssertEqual(duck.summary, MiniAppSummary(badge: 1, line: "1 new from Miles"))
        XCTAssertEqual(model.shell.tiles.map(\.badge), [.dot])

        duck.markActivitySeen()
        XCTAssertEqual(duck.summary, MiniAppSummary())
    }

    func testComingBackToTheForegroundPullsEverythingSoASequenceThatStartedAgainIsRepaired() async {
        backend.social = database(head: 40, partnerLikes: photos[0])
        let model = await ready()
        model.setActive(true)
        // The pull at launch and the one for coming to the foreground.
        await eventually("the first pulls") { self.backend.pulls == [0, 0] }
        await eventually("the partner's like") { model.social.likers(of: [self.photos[0]]) == [self.partner] }
        XCTAssertEqual(model.social.cursor, 40)
        model.setActive(false)

        // While the phone is away the server comes back on a new database: same space, same
        // members, and the partner's next like is row 1 again.
        backend.social = database(head: 1, partnerLikes: photos[1])
        model.setActive(true)
        await eventually("the like made after the restart") { model.social.likers(of: [self.photos[1]]) == [self.partner] }
        XCTAssertEqual(model.social.likers(of: [photos[0]]), [], "a like the server no longer has is not shown")
        XCTAssertEqual(model.social.cursor, 1)
        XCTAssertEqual(backend.pulls, [0, 0, 0])
        model.setActive(false)
    }

    func testPullToRefreshPullsEverythingToo() async {
        backend.social = database(head: 40, partnerLikes: photos[0])
        let model = await ready()
        await eventually("the partner's like") { model.social.likers(of: [self.photos[0]]) == [self.partner] }

        backend.social = database(head: 1, partnerLikes: photos[1])
        await model.refresh()
        await eventually("the like made after the restart") { model.social.likers(of: [self.photos[1]]) == [self.partner] }
        XCTAssertEqual(model.social.likers(of: [photos[0]]), [])
        XCTAssertEqual(backend.pulls, [0, 0])
    }

    // MARK: Switching person

    /// Does something with no connection and waits until the phone has given up sending it, so
    /// that nothing is still on its way when the connection comes back.
    private func inATunnel(_ model: Phone, _ action: () -> Void) async {
        backend.isDown = true
        let refused = backend.refused
        action()
        await eventually("the action to be queued") { model.social.pending.count == 1 }
        // The write and the pull that follows it.
        await eventually("the failed attempt") { self.backend.refused == refused + 2 }
        XCTAssertEqual(backend.written, [])
    }

    private func commentInATunnel(_ model: Phone) async {
        await inATunnel(model) { model.addComment("from the tunnel", on: photos[0]) }
    }

    func testSwitchingPersonAndPickingTheSameOneAgainStillSendsWhatWasWaiting() async {
        let model = await ready()
        await commentInATunnel(model)

        model.switchMember()
        guard case .choosingMember = model.phase else { return XCTFail("phase is \(model.phase)") }
        XCTAssertTrue(model.social.pending.isEmpty, "nobody is signed in")
        backend.isDown = false
        await model.choose(me)
        XCTAssertEqual(backend.written, ["juno comment from the tunnel"])
        await eventually("the outbox to drain") { model.social.pending.isEmpty }
    }

    func testTheOtherPersonNeitherSeesNorSendsItAndItIsStillThereWhenTheFirstComesBack() async {
        let model = await ready()
        await commentInATunnel(model)

        model.switchMember()
        backend.isDown = false
        await model.choose(partner)
        XCTAssertEqual(model.social.me, partner)
        XCTAssertTrue(model.social.pending.isEmpty)
        XCTAssertEqual(model.social.commentCount(for: [photos[0]]), 0)
        XCTAssertEqual(backend.written, [])

        // The partner's own work goes through the same phone without disturbing what is waiting.
        model.setLike(true, photos: [photos[1]])
        await eventually("the partner's like") { self.backend.written == ["miles like \(self.photos[1])"] }
        await eventually("the outbox to drain") { model.social.pending.isEmpty }

        model.switchMember()
        await model.choose(me)
        XCTAssertEqual(backend.written, ["miles like \(photos[1])", "juno comment from the tunnel"])
    }

    func testLeavingTheSpaceForgetsEveryonesUnsentWork() async {
        let model = await ready()
        await commentInATunnel(model)
        model.switchMember()
        await model.choose(partner)
        await inATunnel(model) { model.setLike(true, photos: [photos[1]]) }

        backend.isDown = false
        await model.leaveSpace()
        guard case .choosingMember = model.phase else { return XCTFail("phase is \(model.phase)") }
        let left = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        XCTAssertEqual(left.filter { $0.hasPrefix("social") }, [])

        // The next space may number its members the same way; nothing may leak into it.
        await model.choose(me)
        XCTAssertTrue(model.social.pending.isEmpty)
        await model.refresh()
        XCTAssertEqual(backend.written, [])
    }
}

/// A backend the test can take down and bring back, that remembers who wrote what.
private final class FakeBackend: @unchecked Sendable {
    private let lock = NSLock()
    private let manifest: Manifest
    private let space: Space
    private var down = false
    private var refusedCount = 0
    private var pulled: [Int] = []
    private var writes: [String] = []
    private var answer: @Sendable (Int) -> SocialDelta = { SocialDelta(cursor: $0) }

    init(now: Date, timeZone: TimeZone) {
        manifest = DemoContent.manifest(now: now, timeZone: timeZone)
        space = DemoContent.space(now: now)
    }

    var photos: [PhotoKey] { manifest.photos.map(\.key) }

    /// While true every request fails the way a phone without a connection sees it.
    var isDown: Bool {
        get { locked { down } }
        set { locked { down = newValue } }
    }

    /// What `GET /v1/social` answers for a cursor.
    var social: @Sendable (Int) -> SocialDelta {
        get { locked { answer } }
        set { locked { answer = newValue } }
    }

    /// How many requests found the backend down.
    var refused: Int { locked { refusedCount } }
    /// The cursor of every pull that was answered.
    var pulls: [Int] { locked { pulled } }
    /// Every write that was accepted, as "<member> <what>".
    var written: [String] { locked { writes } }

    func client(_ auth: HTTPAPIClient.Auth) -> any APIClient {
        if case .member(_, let member) = auth { return Client(backend: self, member: member) }
        return Client(backend: self, member: nil)
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func request<T>(_ body: () -> T) throws -> T {
        try locked {
            guard !down else {
                refusedCount += 1
                throw APIError.transport("offline")
            }
            return body()
        }
    }

    private struct Client: APIClient {
        let backend: FakeBackend
        let member: MemberID?

        private func write(_ what: String) throws {
            try backend.request { backend.writes.append("\(member?.rawValue ?? "nobody") \(what)") }
        }

        func manifest(ifNoneMatch etag: String?) async throws -> ManifestFetch {
            try backend.request { .manifest(backend.manifest, etag: "\"\(backend.manifest.version)\"") }
        }

        func refreshManifest() async throws -> String { try backend.request { backend.manifest.version } }

        func social(since cursor: Int) async throws -> SocialDelta {
            try backend.request {
                backend.pulled.append(cursor)
                return backend.answer(cursor)
            }
        }

        func setLike(photo: PhotoKey, on: Bool) async throws { try write("\(on ? "like" : "unlike") \(photo)") }
        func setSave(photo: PhotoKey, on: Bool) async throws { try write("\(on ? "save" : "unsave") \(photo)") }
        func putComment(_ comment: Comment) async throws { try write("comment \(comment.text)") }
        func deleteComment(id: Comment.ID) async throws { try write("delete \(id)") }
        func setCommentLike(comment: Comment.ID, on: Bool) async throws { try write("comment like \(comment)") }
        func setCaption(photo: PhotoKey, text: String, age: TimeInterval) async throws { try write("caption \(text)") }

        func space() async throws -> Space { try backend.request { backend.space } }
        func updateSpace(_ patch: SpacePatch) async throws { try write("space") }
        func updateMember(_ id: MemberID, _ patch: MemberPatch) async throws { try write("member \(id)") }
        func createSpace(_ draft: SpaceDraft) async throws -> CreatedSpace { throw APIError.transport("not here") }
        func addAlbum(url: String) async throws { try write("album") }
        func removeAlbum(id: String) async throws { try write("remove album \(id)") }
    }
}
