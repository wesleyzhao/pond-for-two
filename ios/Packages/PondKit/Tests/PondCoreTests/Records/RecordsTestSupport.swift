import Foundation
import XCTest
@testable import PondCore

struct Note: Codable, Equatable, Sendable {
    var text: String
    var count: Int?
}

/// One collection per rule, used by every records test.
enum Kinds {
    /// The space's records, newest edit wins.
    static let list = RecordCollection<Note>("test.list")
    /// Each member's own records.
    static let own = RecordCollection<Note>("test.own", ownership: .own)
    /// The space's records, written once.
    static let once = RecordCollection<Note>("test.once", rule: .once)
    /// Each member's own, hidden until both have written.
    static let sealed = RecordCollection<Note>("test.sealed", ownership: .own, rule: .sealed)
}

/// Sits between a phone and its network, so a test can count calls, fail chosen requests and
/// change replies.
final class ScriptedAPI: RecordsAPI, @unchecked Sendable {
    private let base: any RecordsAPI
    private let lock = NSLock()
    private var failing: (@Sendable (SyncRequest) -> APIError?)?
    private var failingUploads: (@Sendable (Attachment) -> APIError?)?
    private var rewriting: (@Sendable (SyncRequest, SyncReply) -> SyncReply)?
    private var log: [String] = []
    private var requests: [SyncRequest] = []
    private var received: [MutationResult] = []
    private var inFlight = 0
    private var mostInFlight = 0

    init(_ base: any RecordsAPI) {
        self.base = base
    }

    /// Requests for which this returns an error never reach the server.
    func fail(_ rule: (@Sendable (SyncRequest) -> APIError?)?) {
        lock.withLock { failing = rule }
    }

    /// Uploads for which this returns an error never reach the server.
    func failUploads(_ rule: (@Sendable (Attachment) -> APIError?)?) {
        lock.withLock { failingUploads = rule }
    }

    func rewrite(_ rule: (@Sendable (SyncRequest, SyncReply) -> SyncReply)?) {
        lock.withLock { rewriting = rule }
    }

    /// Every sync request the phone made, failed ones included, oldest first.
    var syncRequests: [SyncRequest] { lock.withLock { requests } }
    /// How many mutations each of them carried.
    var mutationCounts: [Int] { syncRequests.map(\.mutations.count) }
    /// The most sync requests that were ever on their way at the same time.
    var mostSyncRequestsInFlight: Int { lock.withLock { mostInFlight } }

    /// Every call, as `sync`, `put <id>`, `get <id>` or `delete <id>`, oldest first.
    var calls: [String] { lock.withLock { log } }
    /// Every result the phone was sent.
    var results: [MutationResult] { lock.withLock { received } }

    /// Forgets the results so far: after the server's data was put back from a backup, what
    /// they said was stored may no longer be.
    func forgetResults() {
        lock.withLock { received = [] }
    }

    func sync(_ request: SyncRequest) async throws -> SyncReply {
        let (failing, rewriting) = lock.withLock {
            log.append("sync")
            requests.append(request)
            inFlight += 1
            mostInFlight = max(mostInFlight, inFlight)
            return (self.failing, self.rewriting)
        }
        defer { lock.withLock { inFlight -= 1 } }
        if let error = failing?(request) { throw error }
        var reply = try await base.sync(request)
        if let rewriting { reply = rewriting(request, reply) }
        lock.withLock { received += reply.results }
        return reply
    }

    func putMedia(_ attachment: Attachment, for address: MediaAddress) async throws {
        let failing = lock.withLock {
            log.append("put \(attachment.id)")
            return failingUploads
        }
        if let error = failing?(attachment) { throw error }
        try await base.putMedia(attachment, for: address)
    }

    func media(_ id: String) async throws -> MediaObject {
        lock.withLock { log.append("get \(id)") }
        return try await base.media(id)
    }

    func deleteMedia(_ id: String) async throws {
        lock.withLock { log.append("delete \(id)") }
        try await base.deleteMedia(id)
    }
}

@MainActor
extension PondWorld.Phone {
    /// Puts a `ScriptedAPI` in front of this phone's network. Gone after `relaunch()`.
    func script() async -> ScriptedAPI {
        let scripted = ScriptedAPI(api)
        await engine.setAPI(scripted)
        return scripted
    }

    var state: RecordsState { engine.snapshot().state }

    /// Puts a disk a test can break under this phone's records, and relaunches over it.
    func breakableDisk() -> FaultyDisk {
        let faulty = FaultyDisk(RecordSync.disk(in: store, for: me))
        disk = faulty
        relaunch()
        return faulty
    }
    var status: SyncStatus { engine.snapshot().status(at: engine.clock()) }

    /// How many mutations each sync request of this phone carried, oldest first.
    var mutationCounts: [Int] { api.syncRequests.map(\.mutations.count) }

    func texts(_ collection: RecordCollection<Note>) -> [String?] {
        records.all(collection).map { $0.value?.text }
    }
}

extension InMemoryRecordsServer {
    /// Everything a member would get on a new phone: all pages of a pull from 0.
    func everything(for member: MemberID) throws -> [RecordID: WireRecord] {
        var held: [RecordID: WireRecord] = [:]
        var since = 0
        while true {
            let response = sync(as: Caller(member: member, device: "observer"), body: ["since": .int(since)])
            let reply = try (response.body ?? .null).decode(SyncReply.self)
            for record in reply.records { held[record.id] = record }
            since = reply.cursor
            if !reply.more { return held }
        }
    }
}

/// Something another task says happened.
final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

/// Waits, on the real clock, for something another task is about to do.
@MainActor
func eventually(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ condition: @MainActor () -> Bool) async {
    for _ in 0..<2_000 {
        if condition() { return }
        try? await Task.sleep(nanoseconds: 1_000_000)
    }
    XCTFail("never happened: \(what)", file: file, line: line)
}

/// A phone's disk that a test can break. `store` is the real one behind it.
final class FaultyDisk: RecordsDisk, @unchecked Sendable {
    struct Failure: Error {}

    let store: Store
    private let lock = NSLock()
    private var failing: Set<String> = []
    private var writesLeft: Int?
    private var log: [String] = []

    init(_ store: Store) {
        self.store = store
    }

    /// Writes to the documents with these names fail until this is called again.
    func fail(_ names: Set<String>) {
        lock.withLock { failing = names }
    }

    /// The app is killed after this many more writes: they succeed and every later one fails.
    /// Nil: it is not killed.
    func die(afterWrites count: Int?) {
        lock.withLock { writesLeft = count }
    }

    /// The names of the documents written or removed, in order, failed attempts left out.
    var writes: [String] { lock.withLock { log } }

    private func write(_ name: String, _ work: () throws -> Void) throws {
        try lock.withLock {
            if failing.contains(name) { throw Failure() }
            if let left = writesLeft {
                if left <= 0 { throw Failure() }
                writesLeft = left - 1
            }
            try work()
            log.append(name)
        }
    }

    func load<Value>(_ document: Store.Document<Value>) -> Value? {
        store.load(document)
    }

    func save<Value>(_ value: Value, to document: Store.Document<Value>) throws {
        try write(document.name) { try store.save(value, to: document) }
    }

    func remove<Value>(_ document: Store.Document<Value>) throws {
        try write(document.name) { try store.remove(document) }
    }
}

@MainActor
extension PondWorld {
    /// A phone of member `index` whose disk a test can break, on this world's server and clock.
    /// Calling it again with the same disk is a relaunch.
    func faultyPhone(for index: Int, disk: FaultyDisk, device: String = "faulty") -> Records {
        let clock = self.clock
        let engine = RecordSync(
            api: InMemoryRecordsAPI(server: server, member: members[index], device: device), disk: disk, space: space,
            me: members[index], build: 100, options: options, clock: { clock.now }, timer: { clock.schedule(after: $0, $1) },
            random: random
        )
        return Records(engine, autoSync: false)
    }
}
