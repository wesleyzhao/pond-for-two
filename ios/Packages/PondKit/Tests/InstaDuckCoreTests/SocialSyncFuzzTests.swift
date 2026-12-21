import XCTest
@testable import InstaDuckCore
import PondCore

/// Random sessions against a model of the real server with a flaky network in between. Whatever
/// the member did must end up on the server exactly once, and the device must end up showing
/// exactly what the server holds, through lost requests, lost responses, 5xx, 429 and relaunches.
final class SocialSyncFuzzTests: XCTestCase {
    private let me: MemberID = "m1"
    private let photos: [PhotoKey] = ["p0", "p1", "p2", "p3", "p4"]

    func testDeviceAndServerConvergeAndNothingTheMemberDidIsLostOrRefused() async throws {
        for seed in 0..<60 {
            try await runSession(seed: seed)
        }
    }

    private func runSession(seed: Int) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("InstaDuckFuzz-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = Store(directory: directory)
        let server = ModelServer(me: me)
        let clock = TickingClock()
        var random = SeededRandom("fuzz", seed)
        var engine = SyncEngine(me: me, api: server, store: store, now: { clock.tick() })
        var made = 0

        func post() -> [PhotoKey] {
            let start = Int.random(in: 0..<photos.count, using: &random)
            return Array(photos[start..<min(photos.count, start + Int.random(in: 1...3, using: &random))])
        }

        for _ in 0..<60 {
            let state = await engine.state
            switch Int.random(in: 0..<13, using: &random) {
            case 0, 1:
                let post = post()
                await engine.enqueue(state.likeActions(for: post, on: !state.isLiked(post), tapped: post.last))
            case 2:
                let post = post()
                await engine.enqueue(state.saveActions(for: post, on: !state.isSaved(post)))
            case 3:
                made += 1
                let comment = Comment(
                    id: "c\(seed)-\(made)", photo: photos[Int.random(in: 0..<photos.count, using: &random)],
                    author: me, text: "mine \(made)", createdAt: clock.tick()
                )
                await engine.enqueue([.putComment(comment)])
            case 4:
                if let mine = state.comments(for: photos).filter({ $0.author == me }).randomElement(using: &random) {
                    await engine.enqueue([.deleteComment(id: mine.id)])
                }
            case 12:
                if let mine = state.comments(for: photos).filter({ $0.author == me }).randomElement(using: &random) {
                    made += 1
                    let edited = Comment(id: mine.id, photo: mine.photo, author: me, text: "edited \(made)", createdAt: mine.createdAt)
                    await engine.enqueue([.putComment(edited)])
                }
            case 5:
                if let any = state.comments(for: photos).randomElement(using: &random) {
                    await engine.enqueue([.setCommentLike(comment: any.id, on: !state.isCommentLiked(any.id))])
                }
            case 6:
                let text = Bool.random(using: &random) ? "" : "caption \(Int.random(in: 0..<3, using: &random))"
                await engine.enqueue([.setCaption(photo: photos[Int.random(in: 0..<photos.count, using: &random)], text: text)])
            case 7, 8:
                server.plan((0..<Int.random(in: 0...3, using: &random)).map { _ in
                    ModelServer.Fault.allCases[Int.random(in: 0..<ModelServer.Fault.allCases.count, using: &random)]
                })
                try? await engine.sync()
            case 9:
                // Killed and relaunched: only what reached the disk survives.
                engine = SyncEngine(me: me, api: server, store: store, now: { clock.tick() })
            default:
                server.partnerActs(photo: photos[Int.random(in: 0..<photos.count, using: &random)], roll: Int.random(in: 0..<4, using: &random))
            }
        }

        let intended = Snapshot(await engine.state, photos: photos)
        server.plan([])
        try await engine.sync()
        let synced = await engine.state
        XCTAssertTrue(synced.pending.isEmpty, "seed \(seed)")
        XCTAssertEqual(server.refused, [], "seed \(seed): the device sent something the server could never take")
        XCTAssertEqual(Snapshot(synced, photos: photos).mine(me), intended.mine(me), "seed \(seed): something the member did was lost")
        XCTAssertEqual(Snapshot(synced, photos: photos), server.snapshot(photos: photos), "seed \(seed): incremental pulls drifted from the server")

        let relaunched = SyncEngine(me: me, api: server, store: store, now: { clock.tick() })
        try await relaunched.sync()
        let fresh = await relaunched.state
        XCTAssertEqual(Snapshot(fresh, photos: photos), server.snapshot(photos: photos), "seed \(seed): full pull differs from the server")
    }
}

/// Everything visible about a small set of photos, in a form two sources can be compared in.
private struct Snapshot: Equatable {
    var likes: [PhotoKey: [MemberID]] = [:]
    var saved: Set<PhotoKey> = []
    var comments: [String: String] = [:]
    var commentAuthors: [String: MemberID] = [:]
    var commentLikes: [String: [MemberID]] = [:]
    var commentCounts: [PhotoKey: Int] = [:]
    var captions: [PhotoKey: String] = [:]

    init() {}

    init(_ state: SocialState, photos: [PhotoKey]) {
        for photo in photos {
            let likers = state.likers(of: [photo])
            if !likers.isEmpty { likes[photo] = likers }
            if state.isSaved([photo]) { saved.insert(photo) }
            captions[photo] = state.caption(for: [photo])
        }
        commentCounts = Dictionary(uniqueKeysWithValues: photos.map { ($0, state.commentCount(for: [$0])) }).filter { $0.value > 0 }
        for comment in state.comments(for: photos) {
            comments[comment.id] = "\(comment.photo): \(comment.text)"
            commentAuthors[comment.id] = comment.author
            let likers = state.commentLikers(of: comment.id)
            if !likers.isEmpty { commentLikes[comment.id] = likers }
        }
    }

    /// Only the facts `me` controls alone, which is what "my intention" can be checked against.
    func mine(_ me: MemberID) -> Snapshot {
        var copy = Snapshot()
        copy.likes = likes.compactMapValues { $0.contains(me) ? [me] : nil }
        copy.saved = saved
        copy.comments = comments.filter { commentAuthors[$0.key] == me }
        copy.commentLikes = commentLikes.compactMapValues { $0.contains(me) ? [me] : nil }
        return copy
    }
}

private final class TickingClock: @unchecked Sendable {
    private let lock = NSLock()
    private var seconds: TimeInterval = 1_000

    func tick() -> Date {
        lock.lock()
        defer { lock.unlock() }
        seconds += 1
        return Date(timeIntervalSince1970: seconds)
    }
}

/// The social half of the backend as docs/ARCHITECTURE.md describes it, plus a scripted network.
private final class ModelServer: APIClient, @unchecked Sendable {
    enum Fault: CaseIterable {
        case none
        /// The request never arrived.
        case lostRequest
        /// The server did the work but the answer never arrived.
        case lostResponse
        case unavailable
        case rateLimited
    }

    private struct Row<Value> {
        var value: Value
        var seq: Int
    }

    private let me: MemberID
    private let lock = NSLock()
    private var faults: [Fault] = []
    private var seq = 0
    private var time: TimeInterval = 500_000
    private var likes: [String: Row<SocialDelta.Like>] = [:]
    private var saves: [PhotoKey: Row<SocialDelta.Save>] = [:]
    private var comments: [String: Row<SocialDelta.CommentChange>] = [:]
    private var commentLikes: [String: Row<SocialDelta.CommentLike>] = [:]
    private var captions: [PhotoKey: Row<SocialDelta.Caption>] = [:]
    private var partnerComments = 0
    private var refusals: [String] = []

    init(me: MemberID) {
        self.me = me
    }

    var refused: [String] { locked { refusals } }

    func plan(_ faults: [Fault]) {
        locked { self.faults = faults }
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func stamp<Value>(_ value: Value) -> Row<Value> {
        seq += 1
        return Row(value: value, seq: seq)
    }

    private func now() -> Date {
        time += 1
        return Date(timeIntervalSince1970: time)
    }

    private func isLive(_ comment: String) -> Bool {
        if case .put? = comments[comment]?.value { return true }
        return false
    }

    /// One request through the scripted network.
    private func request(_ name: String, _ work: () throws -> Void) throws {
        try locked {
            let fault = faults.isEmpty ? Fault.none : faults.removeFirst()
            switch fault {
            case .lostRequest: throw APIError.transport("offline")
            case .unavailable: throw APIError.server(status: 503, code: "unavailable", message: "")
            case .rateLimited: throw APIError.rateLimited
            case .none, .lostResponse:
                do { try work() } catch {
                    refusals.append(name)
                    throw error
                }
                if fault == .lostResponse { throw APIError.transport("timed out") }
            }
        }
    }

    func partnerActs(photo: PhotoKey, roll: Int) {
        locked {
            let partner: MemberID = "m2"
            switch roll {
            case 0:
                let on = !(likes["\(partner)/\(photo)"]?.value.on ?? false)
                likes["\(partner)/\(photo)"] = stamp(SocialDelta.Like(photo: photo, member: partner, on: on, at: now()))
            case 1:
                partnerComments += 1
                let comment = Comment(id: "partner-\(partnerComments)", photo: photo, author: partner, text: "theirs", createdAt: now())
                comments[comment.id] = stamp(.put(comment))
            case 2:
                guard let id = comments.keys.sorted().first(where: isLive) else { return }
                let on = !(commentLikes["\(partner)/\(id)"]?.value.on ?? false)
                commentLikes["\(partner)/\(id)"] = stamp(SocialDelta.CommentLike(comment: id, member: partner, on: on))
            default:
                captions[photo] = stamp(SocialDelta.Caption(photo: photo, text: "theirs \(seq)"))
            }
        }
    }

    func snapshot(photos: [PhotoKey]) -> Snapshot {
        locked {
            var snapshot = Snapshot()
            for like in likes.values.map(\.value) where like.on {
                snapshot.likes[like.photo, default: []].append(like.member)
            }
            snapshot.likes = snapshot.likes.mapValues { $0.sorted() }
            snapshot.saved = Set(saves.values.map(\.value).filter(\.on).map(\.photo))
            for case .put(let comment) in comments.values.map(\.value) {
                snapshot.comments[comment.id] = "\(comment.photo): \(comment.text)"
                snapshot.commentAuthors[comment.id] = comment.author
                snapshot.commentCounts[comment.photo, default: 0] += 1
            }
            for like in commentLikes.values.map(\.value) where like.on && isLive(like.comment) {
                snapshot.commentLikes[like.comment, default: []].append(like.member)
            }
            snapshot.commentLikes = snapshot.commentLikes.mapValues { $0.sorted() }
            for caption in captions.values.map(\.value) where !caption.text.isEmpty {
                snapshot.captions[caption.photo] = caption.text
            }
            return snapshot
        }
    }

    // MARK: APIClient

    func social(since cursor: Int) async throws -> SocialDelta {
        var delta = SocialDelta(cursor: 0)
        try request("pull") {
            func changed<Key, Value>(_ table: [Key: Row<Value>]) -> [Value] {
                table.values.filter { $0.seq > cursor }.sorted { $0.seq < $1.seq }.map(\.value)
            }
            delta = SocialDelta(
                cursor: seq, likes: changed(likes), saves: changed(saves), comments: changed(comments),
                commentLikes: changed(commentLikes), captions: changed(captions)
            )
        }
        return delta
    }

    func setLike(photo: PhotoKey, on: Bool) async throws {
        try request("like \(photo)") {
            likes["\(me)/\(photo)"] = stamp(SocialDelta.Like(photo: photo, member: me, on: on, at: now()))
        }
    }

    func setSave(photo: PhotoKey, on: Bool) async throws {
        try request("save \(photo)") { saves[photo] = stamp(SocialDelta.Save(photo: photo, on: on, at: now())) }
    }

    func putComment(_ comment: Comment) async throws {
        try request("comment \(comment.id)") {
            if case .deleted? = comments[comment.id]?.value { throw APIError.server(status: 409, code: "gone", message: "") }
            let stored = Comment(id: comment.id, photo: comment.photo, author: me, text: comment.text, createdAt: now())
            comments[comment.id] = stamp(.put(stored))
        }
    }

    func deleteComment(id: Comment.ID) async throws {
        try request("delete \(id)") {
            guard case .put(let comment)? = comments[id]?.value else {
                if comments[id] == nil { throw APIError.notFound }
                return
            }
            guard comment.author == me else { throw APIError.server(status: 403, code: "forbidden", message: "") }
            comments[id] = stamp(.deleted(id: id))
        }
    }

    func setCommentLike(comment: Comment.ID, on: Bool) async throws {
        try request("comment like \(comment)") {
            guard isLive(comment) else { throw APIError.notFound }
            commentLikes["\(me)/\(comment)"] = stamp(SocialDelta.CommentLike(comment: comment, member: me, on: on))
        }
    }

    func setCaption(photo: PhotoKey, text: String, age: TimeInterval) async throws {
        try request("caption \(photo)") { captions[photo] = stamp(SocialDelta.Caption(photo: photo, text: text)) }
    }

    func manifest(ifNoneMatch etag: String?) async throws -> ManifestFetch { .notModified }
    func refreshManifest() async throws -> String { "" }
    func space() async throws -> Space { Space(id: "s", name: "", handle: "", members: []) }
    func updateSpace(_ patch: SpacePatch) async throws {}
    func updateMember(_ id: MemberID, _ patch: MemberPatch) async throws {}
    func createSpace(_ draft: SpaceDraft) async throws -> CreatedSpace { throw APIError.notFound }
    func addAlbum(url: String) async throws {}
    func removeAlbum(id: String) async throws {}
}
