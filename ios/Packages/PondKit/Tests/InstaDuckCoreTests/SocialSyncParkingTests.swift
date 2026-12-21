import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import InstaDuckCore
import PondCore

/// One write the server keeps failing on must not hold back every later write, and an engine
/// that was stopped must stay silent.
final class SocialSyncParkingTests: XCTestCase {
    private var directory: URL!
    private var store: Store!
    private let me: MemberID = "m1"
    private let clock = Locked(Date(timeIntervalSince1970: 1_000_000))

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("InstaDuckParkingTests-\(UUID().uuidString)")
        store = Store(directory: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func engine(_ transport: FakeTransport) -> SyncEngine {
        let session = Session(baseURL: FakeTransport.base, invite: Invite("sp1.s3cret")!, me: me)
        let clock = clock
        return SyncEngine(me: me, api: HTTPAPIClient(session: session, transport: transport), store: store, now: { clock.value })
    }

    private func pass(_ seconds: TimeInterval) {
        clock.value = clock.value.addingTimeInterval(seconds)
    }

    /// A server that answers everything except the save of photo "b", which it fails on every time.
    private func poisoned() -> FakeTransport {
        FakeTransport { request in
            if request.isSocialPull { return .json(#"{"cursor":5}"#) }
            return request.url.path == "/v1/saves/b" ? .failure(500, code: "internal", message: "Boom.") : .json("{}")
        }
    }

    private func syncFailing(_ engine: SyncEngine, times: Int, every seconds: TimeInterval) async {
        for _ in 0..<times {
            pass(seconds)
            do {
                try await engine.sync()
                XCTFail("the write the server fails on should still stop the outbox")
            } catch {}
        }
    }

    func testAWriteTheServerKeepsFailingOnIsSetAsideSoTheOnesBehindItGoOut() async throws {
        let transport = poisoned()
        let engine = engine(transport)
        await engine.enqueue([.setSave(photo: "b", on: true), .setLike(photo: "c", on: true)])

        // Seven failures spread over more than an hour: long enough, not yet often enough.
        await syncFailing(engine, times: 7, every: 600)
        var state = await engine.state
        XCTAssertEqual(state.pending.map(\.action), [.setSave(photo: "b", on: true), .setLike(photo: "c", on: true)])
        XCTAssertEqual(state.pending.first?.failedAttempts, 7)
        XCTAssertFalse(transport.calls.contains("PUT /v1/likes/c"), "the like is still waiting behind the save")

        // The eighth failure, with the server answering the pull, sets the save aside.
        pass(600)
        try await engine.sync()
        state = await engine.state
        XCTAssertTrue(state.pending.isEmpty)
        XCTAssertEqual(state.parked.map(\.action), [.setSave(photo: "b", on: true)])
        XCTAssertEqual(state.parked.first?.failedAttempts, 8)
        XCTAssertEqual(transport.calls.last, "PUT /v1/likes/c", "the write behind it went out in the same sync")
        XCTAssertTrue(state.isLiked(["c"]))
        XCTAssertFalse(state.isSaved(["b"]), "what was set aside is no longer shown as done")
        XCTAssertEqual(store.load(.socialState(of: me)), state, "and it is on disk, so a relaunch does not put it back in the way")

        // Later writes are no longer held back either.
        await engine.enqueue([.setLike(photo: "d", on: true)])
        try await engine.sync()
        XCTAssertTrue(transport.calls.contains("PUT /v1/likes/d"))
        XCTAssertEqual(transport.calls.filter { $0 == "PUT /v1/saves/b" }.count, 8, "the parked write is not sent again by itself")
    }

    func testManyFailuresInAShortOutageSetNothingAside() async throws {
        let engine = engine(poisoned())
        await engine.enqueue([.setSave(photo: "b", on: true), .setLike(photo: "c", on: true)])
        await syncFailing(engine, times: 30, every: 20)
        let state = await engine.state
        XCTAssertEqual(state.pending.count, 2)
        XCTAssertEqual(state.pending.first?.failedAttempts, 30)
        XCTAssertTrue(state.parked.isEmpty, "thirty failures in ten minutes is a bad deploy, not a bad write")
    }

    func testAFewFailuresOverALongTimeSetNothingAside() async throws {
        let engine = engine(poisoned())
        await engine.enqueue([.setSave(photo: "b", on: true)])
        await syncFailing(engine, times: 3, every: 7200)
        let state = await engine.state
        XCTAssertEqual(state.pending.count, 1)
        XCTAssertTrue(state.parked.isEmpty)
    }

    func testNoConnectionARateLimitAndARefusedSessionAreNeverCountedAgainstAWrite() async throws {
        for failure in ["offline", "429", "401", "not_member"] {
            try? FileManager.default.removeItem(at: directory)
            let transport = FakeTransport { request in
                if request.isSocialPull { return .json(#"{"cursor":1}"#) }
                switch failure {
                case "offline": throw URLError(.notConnectedToInternet)
                case "429": return .failure(429)
                case "401": return .failure(401)
                default: return .failure(403, code: APIError.notMemberCode, message: "Who?")
                }
            }
            let engine = engine(transport)
            await engine.enqueue([.setLike(photo: "a", on: true)])
            await syncFailing(engine, times: 12, every: 3600)
            let state = await engine.state
            XCTAssertEqual(state.pending.map(\.failedAttempts), [0], failure)
            XCTAssertTrue(state.parked.isEmpty, failure)
        }
    }

    func testNothingIsSetAsideWhileTheServerFailsOnThePullToo() async throws {
        let transport = FakeTransport { _ in .failure(503, code: "unavailable", message: "Later.") }
        let engine = engine(transport)
        await engine.enqueue([.setSave(photo: "b", on: true), .setLike(photo: "c", on: true)])
        await syncFailing(engine, times: 12, every: 3600)
        let state = await engine.state
        XCTAssertEqual(state.pending.count, 2, "a server that is down for everything says nothing about this write")
        XCTAssertTrue(state.parked.isEmpty)
    }

    func testAnAnswerFromTheHostInFrontOfTheAPICountsLikeAServerError() async throws {
        let transport = FakeTransport { request in
            if request.isSocialPull { return .json(#"{"cursor":1}"#) }
            return request.url.path == "/v1/captions/a" ? .hostPage(413) : .json("{}")
        }
        let engine = engine(transport)
        await engine.enqueue([.setCaption(photo: "a", text: "too long for the host"), .setLike(photo: "c", on: true)])
        await syncFailing(engine, times: 7, every: 600)
        pass(600)
        try await engine.sync()
        let state = await engine.state
        XCTAssertEqual(state.parked.map(\.action), [.setCaption(photo: "a", text: "too long for the host")])
        XCTAssertTrue(transport.calls.contains("PUT /v1/likes/c"))
    }

    func testAParkedWriteCanBeSentAgainDismissedOrReplacedByDoingItAgain() async throws {
        let failing = Locked(true)
        let transport = FakeTransport { request in
            if request.isSocialPull { return .json(#"{"cursor":5}"#) }
            return failing.value && request.method == "PUT" && request.url.path != "/v1/likes/z"
                ? .failure(500, code: "internal", message: "Boom.") : .json("{}")
        }
        let engine = engine(transport)

        func park(_ action: PendingMutation.Action) async throws -> PendingMutation.ID {
            failing.value = true
            await engine.enqueue([action])
            await syncFailing(engine, times: 7, every: 600)
            pass(600)
            try await engine.sync()
            failing.value = false
            let parked = await engine.state.parked
            return try XCTUnwrap(parked.last { $0.action == action }?.id)
        }

        // Sent again: it is a new write, with nothing counted against it.
        let save = try await park(.setSave(photo: "b", on: true))
        await engine.retryParked(save)
        var state = await engine.state
        XCTAssertTrue(state.parked.isEmpty)
        XCTAssertEqual(state.pending.map(\.action), [.setSave(photo: "b", on: true)])
        XCTAssertEqual(state.pending.map(\.failedAttempts), [0])
        XCTAssertNotEqual(state.pending.first?.id, save)
        XCTAssertEqual(state.pending.first?.createdAt, clock.value)
        try await engine.sync()
        state = await engine.state
        XCTAssertTrue(state.isSaved(["b"]) && state.pending.isEmpty)

        // Dismissed: gone, and nothing is sent for it.
        let caption = try await park(.setCaption(photo: "a", text: "us"))
        let sent = transport.calls.count
        await engine.dismissParked(caption)
        state = await engine.state
        XCTAssertTrue(state.parked.isEmpty && state.pending.isEmpty)
        try await engine.sync()
        XCTAssertEqual(transport.calls.count, sent + 1, "only the pull")

        // Done again by hand: the new write is the last word, the parked one has nothing to add.
        _ = try await park(.setLike(photo: "c", on: true))
        await engine.enqueue([.setLike(photo: "c", on: true)])
        state = await engine.state
        XCTAssertTrue(state.parked.isEmpty)
        XCTAssertEqual(state.pending.map(\.action), [.setLike(photo: "c", on: true)])
    }

    func testAStateSavedBeforeFailuresWereCountedStillLoadsWithItsOutbox() async throws {
        var state = SocialState(me: me)
        state.enqueue(PendingMutation(id: UUID(), createdAt: clock.value, .setLike(photo: "a", on: true)))
        // What an earlier build wrote: no list of parked writes, no counts on a mutation.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) as? [String: Any])
        json["parked"] = nil
        json["pending"] = (json["pending"] as? [[String: Any]])?.map { mutation in
            mutation.filter { $0.key != "failedAttempts" && $0.key != "firstFailedAt" }
        }
        let old = try JSONSerialization.data(withJSONObject: json)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("failedAttempts"))

        let loaded = try JSONDecoder().decode(SocialState.self, from: old)
        XCTAssertEqual(loaded, state)
        XCTAssertEqual(loaded.pending.map(\.failedAttempts), [0])
        XCTAssertTrue(loaded.parked.isEmpty)
    }

    // MARK: Stopping

    func testStopWaitsForTheWriteInFlightAndNothingIsSentOrSavedAfterwards() async throws {
        let gate = Gate()
        let transport = FakeTransport { request in
            if request.method == "PUT" { await gate.pass() }
            return request.isSocialPull ? .json(#"{"cursor":2}"#) : .json("{}")
        }
        let engine = engine(transport)
        await engine.enqueue([.setLike(photo: "a", on: true), .setLike(photo: "b", on: true)])
        let syncing = Task { try await engine.sync() }
        await gate.firstArrival()

        let stopped = Locked(false)
        let stopping = Task {
            await engine.stop()
            stopped.value = true
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(stopped.value, "stop() does not return while a write is still out")

        await gate.open()
        await stopping.value
        _ = try? await syncing.value
        // The caller removes the files once stop() has returned, as leaving a space does.
        try store.remove(.socialState(of: me))

        XCTAssertEqual(transport.calls, ["PUT /v1/likes/a"], "neither the next write nor the pull goes out")
        await engine.enqueue([.setLike(photo: "c", on: true)])
        try await engine.sync()
        await engine.pullEverythingNext()
        try await engine.sync()
        XCTAssertEqual(transport.calls, ["PUT /v1/likes/a"])
        XCTAssertNil(store.load(.socialState(of: me)), "a stopped engine never writes its file back")
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(files, [])

        var states = engine.states.makeAsyncIterator()
        var last: SocialState?
        while let next = await states.next() { last = next }
        XCTAssertNotNil(last, "the stream ends instead of leaving its consumer waiting")
    }

    func testStoppingAnIdleEngineReturnsAtOnce() async throws {
        let transport = FakeTransport { request in request.isSocialPull ? .json(#"{"cursor":2}"#) : .json("{}") }
        let engine = engine(transport)
        try await engine.sync()
        await engine.stop()
        try await engine.sync()
        XCTAssertEqual(transport.calls.count, 1)
    }
}
