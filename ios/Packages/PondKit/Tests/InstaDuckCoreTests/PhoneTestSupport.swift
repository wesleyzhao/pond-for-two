import XCTest
@testable import InstaDuckCore
import PondCore

/// Mutable time for tests; only touched from the main actor.
final class AdjustableClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

/// What a phone in these tests is made from: the disk, the build's settings and the backend
/// that answers both the space's requests and the feed's.
struct PhoneEnvironment: Sendable {
    var store: Store
    var baseURL: URL
    var builtInInvite: Invite?
    var api: @Sendable (URL, HTTPAPIClient.Auth) -> any APIClient
    var now: @Sendable () -> Date
    var timeZone: @Sendable () -> TimeZone
    var pollInterval: TimeInterval
    var manifestMaxAge: TimeInterval

    init(
        store: Store,
        baseURL: URL,
        builtInInvite: Invite? = nil,
        api: @escaping @Sendable (URL, HTTPAPIClient.Auth) -> any APIClient = { HTTPAPIClient(baseURL: $0, auth: $1) },
        now: @escaping @Sendable () -> Date = { Date() },
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        pollInterval: TimeInterval = 20,
        manifestMaxAge: TimeInterval = 600
    ) {
        self.store = store
        self.baseURL = baseURL
        self.builtInInvite = builtInInvite
        self.api = api
        self.now = now
        self.timeZone = timeZone
        self.pollInterval = pollInterval
        self.manifestMaxAge = manifestMaxAge
    }
}

/// One phone as its screens read it: the shell with the photo feed as its only mini app.
///
/// Everything about the space comes from `SpaceModel`. Everything about the feed comes from
/// the `InstaDuckModel` of whoever holds the phone, and reads as empty while nobody does,
/// which is what is on screen then: the feed's views exist only while a session is open.
@MainActor
@dynamicMemberLookup
final class Phone {
    let shell: ShellModel
    let descriptor: MiniAppDescriptor<InstaDuckModel>
    /// The records both the shell and the mini apps of this phone sync with.
    let recordsServer: InMemoryRecordsServer

    init(environment: PhoneEnvironment) {
        let api = environment.api
        let server = InMemoryRecordsServer(now: environment.now)
        recordsServer = server
        descriptor = InstaDuck.descriptor(api: api, pollInterval: environment.pollInterval, manifestMaxAge: environment.manifestMaxAge)
        shell = ShellModel(
            environment: PondEnvironment(
                store: environment.store, baseURL: environment.baseURL, builtInInvite: environment.builtInInvite,
                space: { api($0, $1) },
                records: { InMemoryRecordsAPI(server: server, member: $0.me, device: "test") },
                now: environment.now, timeZone: environment.timeZone, pollInterval: environment.pollInterval
            ),
            apps: [AnyMiniApp(descriptor)]
        )
    }

    var spaceModel: SpaceModel { shell.space }
    /// The feed's model for whoever holds the phone. Nil while nobody does.
    var duck: InstaDuckModel? { shell.model(for: descriptor) }

    subscript<Value>(dynamicMember keyPath: KeyPath<SpaceModel, Value>) -> Value {
        shell.space[keyPath: keyPath]
    }

    // MARK: The space

    func start() async { await shell.space.start() }
    func retryLaunch() async { await shell.space.retryLaunch() }
    func join(inviteText: String) async throws { try await shell.space.join(inviteText: inviteText) }
    func createSpace(_ draft: SpaceDraft) async throws { try await shell.space.createSpace(draft) }
    func choose(_ member: MemberID) async { await shell.space.choose(member) }
    func useAnotherSpace() { shell.space.useAnotherSpace() }
    func returnToSpaceSetAside() { shell.space.returnToSpaceSetAside() }
    func switchMember() { shell.space.switchMember() }
    func leaveSpace() async { await shell.space.leaveSpace() }
    func setActive(_ active: Bool) { shell.setActive(active) }

    // MARK: The feed

    var library: PhotoLibrary { duck?.library ?? PhotoLibrary(manifest: .empty) }
    var social: SocialState { duck?.social ?? SocialState(me: MemberID("")) }
    var feed: [FeedEntry] { duck?.feed ?? [] }
    var reels: [StoryReel] { duck?.reels ?? [] }
    var feedMode: FeedMode { duck?.feedMode ?? .forYou }
    var feedGeneration: Int { duck?.feedGeneration ?? 0 }
    var isLoadingLibrary: Bool { duck?.isLoadingLibrary ?? false }
    var libraryError: String? { duck?.libraryError }
    var needsAlbum: Bool { duck?.needsAlbum ?? false }
    var hasNewPhotos: Bool { duck?.hasNewPhotos ?? false }
    var lastSeenActivity: Date? { duck?.lastSeenActivity }
    var unreadActivityCount: Int { duck?.unreadActivityCount ?? 0 }
    var savedPhotos: [Photo] { duck?.savedPhotos ?? [] }
    var likedPhotos: [Photo] { duck?.likedPhotos ?? [] }

    func refresh() async { await duck?.refresh() }
    func fetchUpdates(scanningAlbums: Bool = false) async { await duck?.fetchUpdates(scanningAlbums: scanningAlbums) }
    func rescanAlbums() async throws { try await duck?.rescanAlbums() }
    func addAlbum(url: String) async throws { try await duck?.addAlbum(url: url) }
    func removeAlbum(id: String) async throws { try await duck?.removeAlbum(id: id) }
    func setFeedMode(_ mode: FeedMode) { duck?.setFeedMode(mode) }
    func showNewPhotos() { duck?.showNewPhotos() }
    func recordImpression(of post: Post) { duck?.recordImpression(of: post) }
    func recordImpression(of post: Post.ID) { duck?.recordImpression(of: post) }
    func isSeen(_ reel: StoryReel) -> Bool { duck?.isSeen(reel) ?? false }
    func resumeIndex(in reel: StoryReel) -> Int { duck?.resumeIndex(in: reel) ?? 0 }
    func markSeen(_ photo: PhotoKey, in reel: StoryReel) { duck?.markSeen(photo, in: reel) }
    func isLiked(_ post: Post) -> Bool { duck?.isLiked(post) ?? false }
    func isSaved(_ post: Post) -> Bool { duck?.isSaved(post) ?? false }
    func caption(for post: Post) -> String? { duck?.caption(for: post) ?? post.caption }
    func setLike(_ on: Bool, photos: [PhotoKey], tapped: PhotoKey? = nil) { duck?.setLike(on, photos: photos, tapped: tapped) }
    func setSaved(_ on: Bool, photos: [PhotoKey]) { duck?.setSaved(on, photos: photos) }
    func addComment(_ text: String, on photo: PhotoKey) { duck?.addComment(text, on: photo) }
    func deleteComment(_ id: Comment.ID) { duck?.deleteComment(id) }
    func setCommentLiked(_ on: Bool, comment: Comment.ID) { duck?.setCommentLiked(on, comment: comment) }
    func setCaption(_ text: String, on photo: PhotoKey) { duck?.setCaption(text, on: photo) }
    func markActivitySeen() { duck?.markActivitySeen() }
    func post(containing photo: PhotoKey) -> Post? { duck?.post(containing: photo) }
    var gridPosts: [Post] { duck?.gridPosts ?? [] }

    func updateSpace(_ patch: SpacePatch) async throws { try await shell.space.updateSpace(patch) }
    func updateMe(_ patch: MemberPatch) async throws { try await shell.space.updateMe(patch) }
}

/// A phone, a clock and a backend the test controls. The phone starts in the background.
@MainActor
class PhoneTestCase: XCTestCase {
    /// 2026-12-19 10:30 UTC.
    nonisolated static let start = Date(timeIntervalSince1970: 1_797_676_200)
    nonisolated static let utc = TimeZone(secondsFromGMT: 0)!

    let me = DemoContent.me
    let partner = DemoContent.partner
    private(set) var directory: URL!
    private(set) var clock: AdjustableClock!
    private(set) var backend: ScriptedBackend!

    var store: Store { Store(directory: directory) }
    /// The folder the photo feed keeps its own files in.
    var feedStore: Store { store.miniApp(InstaDuck.id) }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("phone-\(UUID().uuidString)")
        clock = AdjustableClock(PhoneTestCase.start)
        backend = ScriptedBackend(now: PhoneTestCase.start, timeZone: PhoneTestCase.utc)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func environment(
        builtIn: Invite? = DemoContent.session.invite, baseURL: URL = DemoContent.session.baseURL,
        pollInterval: TimeInterval = 3600, server: (any APIClient)? = nil
    ) -> PhoneEnvironment {
        let clock = clock!
        let backend = backend!
        return PhoneEnvironment(
            store: store, baseURL: baseURL, builtInInvite: builtIn,
            api: { url, auth in server ?? backend.client(url, auth) },
            now: { clock.now }, timeZone: { PhoneTestCase.utc }, pollInterval: pollInterval
        )
    }

    /// A phone that is already signed in as `me`, launched and loaded.
    func ready(_ environment: PhoneEnvironment? = nil) async -> Phone {
        if store.load(.session) == nil { try? store.save(DemoContent.session, to: .session) }
        let model = Phone(environment: environment ?? self.environment())
        await model.start()
        XCTAssertEqual(model.phase, .ready)
        return model
    }

    /// Social changes arrive through the engine's stream, and polls on their own schedule.
    func eventually(_ what: String, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("timed out waiting for: \(what)", file: file, line: line)
    }

    /// Long enough for several polls at the short intervals these tests use.
    func severalPolls() async {
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    func posts(_ model: Phone) -> [Post] {
        model.feed.compactMap { entry in
            if case .post(let post) = entry { return post }
            return nil
        }
    }

    /// A photo taken and added at `date`, far from anything in the demo library.
    func photo(_ key: String, at date: Date) -> Photo {
        Photo(key: PhotoKey(key), baseURL: "demo://photo/\(key)", width: 4, height: 3, takenAt: date, utcOffset: 0, addedAt: date)
    }
}

/// A backend a test can script: take it down, hold its answers back, replace its invite, add
/// photos to the album behind it, and read back what it was asked.
final class ScriptedBackend: @unchecked Sendable {
    private enum Stuck { case none, next, waiting }

    private struct State {
        var space: Space
        var invite: Invite
        var created: CreatedSpace?
        var stored: Manifest
        var album: Manifest
        /// The album nobody has linked to the space yet; see `startWithoutAnAlbum()`.
        var unlinked: Manifest?
        var scansAfterAnswering = false
        var down = false
        var refused = 0
        var held = false
        var spaceHeld = false
        var waiting = 0
        var socialRefusal: APIError?
        var stuck = Stuck.none
        var stuckOutlastsCancelling = false
        var feedRefusal: APIError?
        var brokenWrite: String?
        var broken = 0
        var now: Date
        var likes: [SocialDelta.Like] = []
        var asked: [String] = []
        var written: [String] = []
        var urls: [URL] = []
        var invites: [Invite] = []
    }

    private let lock = NSLock()
    private var state: State

    init(now: Date, timeZone: TimeZone) {
        let manifest = DemoContent.manifest(now: now, timeZone: timeZone)
        state = State(
            space: DemoContent.space(now: now), invite: DemoContent.session.invite, stored: manifest, album: manifest, now: now
        )
    }

    var photos: [PhotoKey] { locked { $0.stored.photos.map(\.key) } }

    /// The only invite the backend accepts; any other is answered with 401.
    var invite: Invite {
        get { locked { $0.invite } }
        set { locked { $0.invite = newValue } }
    }

    var space: Space {
        get { locked { $0.space } }
        set { locked { $0.space = newValue } }
    }

    /// What `POST /v1/spaces` answers; creating fails while this is nil.
    var created: CreatedSpace? {
        get { locked { $0.created } }
        set { locked { $0.created = newValue } }
    }

    /// While true every request fails the way a phone without a connection sees it.
    var isDown: Bool {
        get { locked { $0.down } }
        set { locked { $0.down = newValue } }
    }

    /// While true no request is answered; they all wait.
    var isHeld: Bool {
        get { locked { $0.held } }
        set { locked { $0.held = newValue } }
    }

    /// While true the space check is not answered; everything else is.
    var isSpaceHeld: Bool {
        get { locked { $0.spaceHeld } }
        set { locked { $0.spaceHeld = newValue } }
    }

    /// How many requests are waiting at this moment because the backend holds them.
    var heldRequests: Int { locked { $0.waiting } }

    /// While set, the pull of likes and comments is answered with this error and everything
    /// else as usual.
    var socialRefusal: APIError? {
        get { locked { $0.socialRefusal } }
        set { locked { $0.socialRefusal = newValue } }
    }

    /// The next write hangs on its way, as on a connection that has stalled: it reaches the
    /// server only at `releaseStuckWrite()`, after everything that was sent in the meantime.
    ///
    /// With `outlastingCancelling` the write is one the phone can no longer take back: it has
    /// left, and its answer comes whenever the server gives it, whatever the app does meanwhile.
    func stickNextWrite(outlastingCancelling: Bool = false) {
        locked {
            $0.stuck = .next
            $0.stuckOutlastsCancelling = outlastingCancelling
        }
    }
    func releaseStuckWrite() { locked { $0.stuck = .none } }
    var hasStuckWrite: Bool { locked { $0.stuck == .waiting } }

    /// While set, everything but the space itself is answered with this error: the photo list,
    /// likes and comments, and every write. The space check is still answered as usual.
    var feedRefusal: APIError? {
        get { locked { $0.feedRefusal } }
        set { locked { $0.feedRefusal = newValue } }
    }

    /// While set, a write whose description contains this text is answered with a fault of
    /// the server (a 500), every time it is sent.
    var brokenWrite: String? {
        get { locked { $0.brokenWrite } }
        set { locked { $0.brokenWrite = newValue } }
    }

    /// How many writes were answered with that fault.
    var brokenWrites: Int { locked { $0.broken } }

    /// The copy the server holds is old: it answers the next manifest request from that copy
    /// and only then reads the album, as the real server does.
    var scansAfterAnswering: Bool {
        get { locked { $0.scansAfterAnswering } }
        set { locked { $0.scansAfterAnswering = newValue } }
    }

    /// How many requests found the backend down.
    var refused: Int { locked { $0.refused } }
    /// Every request that reached the backend, by name, in order.
    var asked: [String] { locked { $0.asked } }
    /// Every write that was accepted, as "<member> <what>".
    var written: [String] { locked { $0.written } }
    /// The address of every client the app made.
    var urls: [URL] { locked { $0.urls } }
    /// The invite of every client the app made with one.
    var invites: [Invite] { locked { $0.invites } }

    func count(_ request: String) -> Int {
        asked.filter { $0 == request }.count
    }

    /// The space was started without an album: its photo list names none and is empty. The
    /// album the backend had is what the next `addAlbum` links.
    func startWithoutAnAlbum() {
        locked {
            $0.unlinked = $0.album
            let none = Manifest(version: "none", generatedAt: $0.now, albums: [], photos: [])
            $0.album = none
            $0.stored = none
        }
    }

    /// Someone adds photos to the shared album. The server only knows after it reads the album.
    func addToAlbum(_ photos: [Photo]) {
        locked {
            let all = $0.album.photos + photos
            $0.album = Manifest(version: "v\(all.count)", generatedAt: $0.album.generatedAt, albums: $0.album.albums, photos: all)
        }
    }

    /// Photos leave the shared album until only `photos` are in it.
    func leaveInAlbum(_ photos: [Photo]) {
        locked {
            $0.album = Manifest(version: "v\(photos.count)", generatedAt: $0.album.generatedAt, albums: $0.album.albums, photos: photos)
        }
    }

    /// A like as the server records it: `at` is the server's time.
    func like(_ photo: PhotoKey, by member: MemberID, at: Date) {
        locked { $0.likes.append(SocialDelta.Like(photo: photo, member: member, on: true, at: at)) }
    }

    /// Whether `member` likes `photo` as far as the server knows; nil when it never heard of it.
    func lastLike(_ photo: PhotoKey, by member: MemberID) -> Bool? {
        locked { $0.likes.last { $0.photo == photo && $0.member == member }?.on }
    }

    func client(_ url: URL, _ auth: HTTPAPIClient.Auth) -> any APIClient {
        locked {
            $0.urls.append(url)
            switch auth {
            case .anonymous, .device: break
            case .invite(let invite), .member(let invite, _): $0.invites.append(invite)
            }
        }
        return Client(backend: self, auth: auth)
    }

    private func locked<T>(_ body: (inout State) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(&state)
    }

    private func holds(_ request: String) -> Bool {
        locked { $0.held || ($0.spaceHeld && request == "space") }
    }

    private func becomesStuck() -> Bool {
        locked { state in
            guard state.stuck == .next else { return false }
            state.stuck = .waiting
            return true
        }
    }

    private func answer<T>(_ request: String, _ auth: HTTPAPIClient.Auth, _ body: (inout State) throws -> T) async throws -> T {
        // As with URLSession, a cancelled task gets no answer, and does not wait for one either.
        if holds(request) {
            locked { $0.waiting += 1 }
            while holds(request), !Task.isCancelled { try? await Task.sleep(nanoseconds: 2_000_000) }
            locked { $0.waiting -= 1 }
        }
        var isOnItsWay = false
        if request == "write", becomesStuck() {
            isOnItsWay = locked { $0.stuckOutlastsCancelling }
            while hasStuckWrite, isOnItsWay || !Task.isCancelled { try? await Task.sleep(nanoseconds: 2_000_000) }
        }
        if Task.isCancelled, !isOnItsWay { throw APIError.transport("cancelled") }
        return try locked { state in
            guard !state.down else {
                state.refused += 1
                throw APIError.transport("offline")
            }
            state.asked.append(request)
            switch auth {
            case .anonymous, .device: break
            case .invite(let invite), .member(let invite, _):
                guard invite == state.invite else { throw APIError.unauthorized }
            }
            if case .member(_, let member) = auth, !state.space.members.contains(where: { $0.id == member }) {
                throw APIError.server(status: 403, code: APIError.notMemberCode, message: "X-Member is not a member of this space")
            }
            if let refusal = state.feedRefusal, request != "space", request != "create" { throw refusal }
            if let refusal = state.socialRefusal, request.hasPrefix("social ") { throw refusal }
            return try body(&state)
        }
    }

    private struct Client: APIClient {
        let backend: ScriptedBackend
        let auth: HTTPAPIClient.Auth

        private var member: MemberID? {
            if case .member(_, let member) = auth { return member }
            return nil
        }

        private func write(_ what: String) async throws {
            try await backend.answer("write", auth) { state in
                try Self.fault(what, &state)
                state.written.append("\(member?.rawValue ?? "nobody") \(what)")
            }
        }

        private static func fault(_ what: String, _ state: inout State) throws {
            guard let broken = state.brokenWrite, what.contains(broken) else { return }
            state.broken += 1
            throw APIError.server(status: 500, code: "internal", message: "Something went wrong.")
        }

        func manifest(ifNoneMatch etag: String?) async throws -> ManifestFetch {
            try await backend.answer("manifest", auth) { state in
                // As on the server, the tag also changes when only the albums do.
                let current = "\"\(state.stored.version)/\(state.stored.albums.map(\.id).joined(separator: ","))\""
                let answer: ManifestFetch = etag == current ? .notModified : .manifest(state.stored, etag: current)
                if state.scansAfterAnswering {
                    state.scansAfterAnswering = false
                    state.stored = state.album
                }
                return answer
            }
        }

        func refreshManifest() async throws -> String {
            try await backend.answer("scan", auth) { state in
                state.stored = state.album
                return state.stored.version
            }
        }

        func social(since cursor: Int) async throws -> SocialDelta {
            try await backend.answer("social \(cursor)", auth) { state in
                SocialDelta(cursor: state.likes.count, likes: Array(state.likes.dropFirst(cursor)))
            }
        }

        func setLike(photo: PhotoKey, on: Bool) async throws {
            try await backend.answer("write", auth) { state in
                let member = self.member ?? MemberID("nobody")
                try Self.fault("\(on ? "like" : "unlike") \(photo)", &state)
                state.written.append("\(member) \(on ? "like" : "unlike") \(photo)")
                state.likes.append(SocialDelta.Like(photo: photo, member: member, on: on, at: state.now))
            }
        }

        func setSave(photo: PhotoKey, on: Bool) async throws { try await write("\(on ? "save" : "unsave") \(photo)") }
        func putComment(_ comment: Comment) async throws { try await write("comment \(comment.text)") }
        func deleteComment(id: Comment.ID) async throws { try await write("delete \(id)") }
        func setCommentLike(comment: Comment.ID, on: Bool) async throws { try await write("comment like \(comment)") }
        func setCaption(photo: PhotoKey, text: String, age: TimeInterval) async throws { try await write("caption \(text)") }

        func space() async throws -> Space { try await backend.answer("space", auth) { $0.space } }
        func updateSpace(_ patch: SpacePatch) async throws { try await write("space") }
        func updateMember(_ id: MemberID, _ patch: MemberPatch) async throws { try await write("member \(id)") }

        func createSpace(_ draft: SpaceDraft) async throws -> CreatedSpace {
            try await backend.answer("create", auth) { state in
                guard let created = state.created else { throw APIError.rateLimited }
                state.space = created.space
                state.invite = created.invite
                return created
            }
        }

        func addAlbum(url: String) async throws {
            try await backend.answer("write", auth) { state in
                try Self.fault("album", &state)
                state.written.append("\(member?.rawValue ?? "nobody") album")
                // As on the server: the album is read before the answer, so the list has its photos.
                if let linked = state.unlinked {
                    state.album = linked
                    state.stored = linked
                    state.unlinked = nil
                }
            }
        }

        func removeAlbum(id: String) async throws {
            try await backend.answer("write", auth) { state in
                guard state.album.albums.contains(where: { $0.id == id }) else { throw APIError.notFound }
                state.written.append("\(member?.rawValue ?? "nobody") remove album \(id)")
                // As on the server: the list is rebuilt at once, without the album.
                let albums = state.album.albums.filter { $0.id != id }
                state.album = Manifest(version: state.album.version, generatedAt: state.now, albums: albums, photos: state.album.photos)
                state.stored = state.album
            }
        }
    }
}
