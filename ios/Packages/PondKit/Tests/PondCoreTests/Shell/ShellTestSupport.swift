import Foundation
import XCTest
@testable import PondCore

/// The made-up couple of the shell's tests.
enum Couple {
    static let juno: MemberID = "juno"
    static let miles: MemberID = "miles"
    static let baseURL = URL(string: "https://pond.example.test")!
    static let invite = Invite("demo.s3cret")!
    static let space = Space(
        id: "demo", name: "Juno & Miles", handle: "junoandmiles",
        members: [Member(id: juno, name: "Juno", handle: "juno"), Member(id: miles, name: "Miles", handle: "miles")]
    )
    static let session = Session(baseURL: baseURL, invite: invite, me: juno)
    /// 2026-12-19 10:30 UTC.
    static let start = Date(timeIntervalSince1970: 1_797_676_200)
    static let utc = TimeZone(secondsFromGMT: 0)!
}

/// Time a test moves.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Date

    init(_ now: Date) { stored = now }

    var now: Date {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// The space's endpoints as a test scripts them: take the server down, replace its invite,
/// change the space, make the space check fail, and read back what it was asked.
final class ScriptedSpace: @unchecked Sendable {
    private struct State {
        var space = Couple.space
        var invite = Couple.invite
        var created: CreatedSpace?
        var drafts: [SpaceDraft] = []
        var down = false
        var held = false
        var holdsNonMember = false
        var failure: APIError?
        var refused = 0
        var asked: [String] = []
        var written: [String] = []
        var urls: [URL] = []
        var invites: [Invite] = []
    }

    private let lock = NSLock()
    private var state = State()

    /// The only invite the server accepts; any other is answered with 401.
    var invite: Invite {
        get { lock.withLock { state.invite } }
        set { lock.withLock { state.invite = newValue } }
    }

    var space: Space {
        get { lock.withLock { state.space } }
        set { lock.withLock { state.space = newValue } }
    }

    /// What `POST /v1/spaces` answers; creating fails while this is nil.
    var created: CreatedSpace? {
        get { lock.withLock { state.created } }
        set { lock.withLock { state.created = newValue } }
    }

    /// What each `POST /v1/spaces` was sent, in order.
    var drafts: [SpaceDraft] { lock.withLock { state.drafts } }

    /// While true every request fails the way a phone without a connection sees it.
    var isDown: Bool {
        get { lock.withLock { state.down } }
        set { lock.withLock { state.down = newValue } }
    }

    /// While true no request is answered; they all wait.
    var isHeld: Bool {
        get { lock.withLock { state.held } }
        set { lock.withLock { state.held = newValue } }
    }

    /// While true the requests made without a member, look-ups of an invite and creating a
    /// space, wait; the others are answered.
    var holdsRequestsWithoutAMember: Bool {
        get { lock.withLock { state.holdsNonMember } }
        set { lock.withLock { state.holdsNonMember = newValue } }
    }

    /// While set, every request that reaches the server is answered with this error.
    var failure: APIError? {
        get { lock.withLock { state.failure } }
        set { lock.withLock { state.failure = newValue } }
    }

    /// How many requests found the server down.
    var refused: Int { lock.withLock { state.refused } }
    /// Every request that reached the server, by name, in order.
    var asked: [String] { lock.withLock { state.asked } }
    /// Every write that was accepted.
    var written: [String] { lock.withLock { state.written } }
    /// The address of every client the phone made.
    var urls: [URL] { lock.withLock { state.urls } }
    /// The invite of every client the phone made with one.
    var invites: [Invite] { lock.withLock { state.invites } }

    func count(_ request: String) -> Int {
        asked.filter { $0 == request }.count
    }

    func client(_ url: URL, _ auth: PondHTTP.Auth) -> any SpaceAPI {
        lock.withLock {
            state.urls.append(url)
            switch auth {
            case .anonymous, .device: break
            case .invite(let invite), .member(let invite, _): state.invites.append(invite)
            }
        }
        return Client(server: self, auth: auth)
    }

    private func answer<T>(_ request: String, _ auth: PondHTTP.Auth, _ body: (inout State) throws -> T) async throws -> T {
        var withoutAMember: Bool {
            if case .member = auth { return false }
            return true
        }
        while isHeld || (withoutAMember && holdsRequestsWithoutAMember), !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        // As with URLSession, a cancelled task gets no answer.
        if Task.isCancelled { throw APIError.transport("cancelled") }
        return try lock.withLock {
            guard !state.down else {
                state.refused += 1
                throw APIError.transport("offline")
            }
            state.asked.append(request)
            if let failure = state.failure { throw failure }
            switch auth {
            case .anonymous, .device: break
            case .invite(let invite), .member(let invite, _):
                guard invite == state.invite else { throw APIError.unauthorized }
            }
            if case .member(_, let member) = auth, !state.space.members.contains(where: { $0.id == member }) {
                throw APIError.server(status: 403, code: APIError.notMemberCode, message: "X-Member is not a member of this space")
            }
            return try body(&state)
        }
    }

    private struct Client: SpaceAPI {
        let server: ScriptedSpace
        let auth: PondHTTP.Auth

        func space() async throws -> Space { try await server.answer("space", auth) { $0.space } }

        func updateSpace(_ patch: SpacePatch) async throws {
            try await server.answer("write", auth) { state in
                if let name = patch.name { state.space.name = name }
                state.written.append("space")
            }
        }

        func updateMember(_ id: MemberID, _ patch: MemberPatch) async throws {
            try await server.answer("write", auth) { $0.written.append("member \(id)") }
        }

        func createSpace(_ draft: SpaceDraft) async throws -> CreatedSpace {
            try await server.answer("create", auth) { state in
                state.drafts.append(draft)
                guard let created = state.created else { throw APIError.rateLimited }
                state.space = created.space
                state.invite = created.invite
                return created
            }
        }
    }
}

/// A mini app made for these tests. It writes one file of its own when it starts, and notes
/// everything the shell asks of it.
@MainActor
final class FakeModel: MiniAppModel {
    struct Note: Codable, Equatable, Sendable { var text: String }
    static let note = Store.Document<Note>(name: "note")
    static let notes = RecordCollection<Note>("fake.notes")

    let context: MiniAppContext
    private(set) var events: [String] = []
    var badge = 0
    var planned: [PlannedNotification] = []
    /// The first path part of the links this mini app understands.
    var understands: Set<String> = []
    private(set) var links: [DeepLink] = []
    /// Whether the file and the records folder were still there when `stop()` was called.
    private(set) var filesWereThereAtStop: Bool?
    /// Held open by a test to see that the shell waits for `stop()`.
    var stopGate: Gate?
    /// Held open by a test to act while this model is still reading the disk in `start()`.
    var startGate: Gate?
    /// Held open by a test to act while this model's `load()` is waiting for the server.
    var loadGate: Gate?
    /// The model's own request that is out. `stop()` waits for it, as the seam asks of a model.
    private(set) var request: Task<Void, Never>?
    /// What `context.sessionWasRefused` answered, for each `report(_:)`.
    private(set) var answers: [Bool] = []
    /// The note in this mini app's folder at the moment the model was made.
    let noteWhenMade: Note?

    init(context: MiniAppContext) {
        self.context = context
        noteWhenMade = context.store.load(FakeModel.note)
    }

    /// A request of this mini app's own comes back refused, and it tells the shell.
    func report(_ error: APIError) {
        request = Task {
            events.append("reporting")
            answers.append(await context.sessionWasRefused(error))
            events.append("reported")
        }
    }

    /// The member pulls to refresh, and the mini app asks for the space as well.
    func pullToRefresh() {
        request = Task {
            events.append("refreshing")
            await context.refreshSpace()
            events.append("refreshed")
        }
    }

    var summary: MiniAppSummary { MiniAppSummary(badge: badge, line: badge > 0 ? "\(badge) waiting" : nil) }

    func start() async {
        events.append("start")
        await startGate?.pass()
        try? context.store.save(Note(text: "kept by \(context.session.me)"), to: FakeModel.note)
    }

    func load() async {
        events.append("load")
        await loadGate?.pass()
    }

    func setActive(_ active: Bool) {
        events.append(active ? "active" : "inactive")
    }

    func open(_ link: DeepLink) -> Bool {
        guard let first = link.path.first, understands.contains(first) else { return false }
        links.append(link)
        return true
    }

    func notifications(from now: Date) -> [PlannedNotification] { planned }

    func stop() async {
        events.append("stop")
        filesWereThereAtStop = context.store.load(FakeModel.note) != nil
        await request?.value
        await stopGate?.pass()
        events.append("stopped")
    }
}

/// Holds whoever passes until the test opens it.
actor Gate {
    private var isOpen = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private(set) var arrivals = 0

    func pass() async {
        arrivals += 1
        guard !isOpen else { return }
        await withCheckedContinuation { held.append($0) }
    }

    func open() {
        isOpen = true
        held.forEach { $0.resume() }
        held = []
    }
}

/// A registry for tests: descriptors of fake mini apps, and every model they made.
@MainActor
final class FakeRegistry {
    private(set) var made: [FakeModel] = []
    /// Handed to the models of a mini app as they are made: see `FakeModel.startGate`.
    var startGates: [MiniAppID: Gate] = [:]
    /// Handed to the models of a mini app as they are made: see `FakeModel.stopGate`.
    var stopGates: [MiniAppID: Gate] = [:]
    /// The names of the files an earlier build of a mini app kept directly in the phone's folder.
    var earlierFiles: [MiniAppID: Set<String>] = [:]

    func descriptor(_ id: MiniAppID, title: String = "Fake") -> MiniAppDescriptor<FakeModel> {
        let claimed = earlierFiles[id] ?? []
        return MiniAppDescriptor(id: id, title: title, symbol: "circle", claimsEarlierFile: { claimed.contains($0) }) { [self] context in
            let model = FakeModel(context: context)
            model.startGate = startGates[id]
            model.stopGate = stopGates[id]
            made.append(model)
            return model
        }
    }

    /// The models of one mini app, in the order they were made.
    func models(of id: MiniAppID) -> [FakeModel] {
        made.filter { $0.context.store.directory.lastPathComponent == id.rawValue }
    }
}

/// A phone, a clock, a space server and a records server the test controls.
@MainActor
class ShellTestCase: XCTestCase {
    private(set) var directory: URL!
    private(set) var clock: TestClock!
    private(set) var backend: ScriptedSpace!
    private(set) var recordsServer: InMemoryRecordsServer!
    /// The records of every space but the couple's: a server keeps one space's records apart from another's.
    private(set) var otherRecordsServer: InMemoryRecordsServer!
    private(set) var registry: FakeRegistry!

    var store: Store { Store(directory: directory) }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shell-\(UUID().uuidString)/phone")
        let clock = TestClock(Couple.start)
        self.clock = clock
        backend = ScriptedSpace()
        recordsServer = InMemoryRecordsServer(now: { clock.now })
        otherRecordsServer = InMemoryRecordsServer(now: { clock.now })
        registry = FakeRegistry()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory.deletingLastPathComponent())
    }

    /// `phone` names another phone: a folder of its own on the same servers.
    func environment(
        builtIn: Invite? = Couple.invite, baseURL: URL = Couple.baseURL, pollInterval: TimeInterval = 3600, phone: String? = nil,
        recordsAPI: InMemoryRecordsAPI? = nil
    ) -> PondEnvironment {
        let clock = clock!
        let backend = backend!
        let records = recordsServer!
        let others = otherRecordsServer!
        let store = phone.map { Store(directory: directory.deletingLastPathComponent().appendingPathComponent("phone-\($0)")) } ?? store
        return PondEnvironment(
            store: store, baseURL: baseURL, builtInInvite: builtIn,
            space: { backend.client($0, $1) },
            records: {
                // A test that hands in its own transport (to hold its requests) gets it for every client.
                recordsAPI ?? InMemoryRecordsAPI(
                    server: $0.invite.spaceID == Couple.invite.spaceID ? records : others, member: $0.me, device: "test"
                )
            },
            now: { clock.now }, timeZone: { Couple.utc }, pollInterval: pollInterval
        )
    }

    /// The space layer alone, launched on a phone that is already signed in as Juno.
    func readySpace(_ environment: PondEnvironment? = nil) async -> SpaceModel {
        if store.load(.session) == nil { try? store.save(Couple.session, to: .session) }
        let model = SpaceModel(environment: environment ?? self.environment())
        await model.start()
        XCTAssertEqual(model.phase, .ready)
        return model
    }

    /// A shell with fake mini apps, launched on a phone that is already signed in as Juno.
    func readyShell(_ ids: [MiniAppID] = ["fake"], _ environment: PondEnvironment? = nil) async -> ShellModel {
        if store.load(.session) == nil { try? store.save(Couple.session, to: .session) }
        let shell = shell(ids, environment)
        await shell.space.start()
        XCTAssertEqual(shell.space.phase, .ready)
        return shell
    }

    func shell(_ ids: [MiniAppID] = ["fake"], _ environment: PondEnvironment? = nil) -> ShellModel {
        ShellModel(environment: environment ?? self.environment(), apps: ids.map { AnyMiniApp(registry.descriptor($0)) })
    }

    func eventually(_ what: String, _ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("timed out waiting for: \(what)", file: file, line: line)
    }

    /// Every file under the phone's folder, as paths relative to it.
    func files() -> [String] {
        let root = directory.standardizedFileURL.path
        guard let walker = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]) else { return [] }
        var found: [String] = []
        for case let url as URL in walker where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            found.append(String(url.standardizedFileURL.path.dropFirst(root.count + 1)))
        }
        return found.sorted()
    }
}
