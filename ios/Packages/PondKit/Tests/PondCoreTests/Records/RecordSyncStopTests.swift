import XCTest
@testable import PondCore

/// Leaving a space stops its record sync: the request in flight is waited for, and afterwards
/// nothing is sent and nothing is written, so the folder that was removed stays removed.
@MainActor
final class RecordSyncStopTests: XCTestCase {
    private func folder(_ phone: PondWorld.Phone) -> URL {
        phone.store.directory.appendingPathComponent("records").appendingPathComponent(phone.me.rawValue)
    }

    private func files(_ phone: PondWorld.Phone) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder(phone).path)) ?? []).sorted()
    }

    func testStopWaitsForTheRequestInFlightAndNothingIsSentOrWrittenAfterwards() async throws {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(Note(text: "one"), in: Kinds.list, key: "k1")
        XCTAssertFalse(files(a).isEmpty, "the edit is on disk before anything is sent")

        a.api.hold()
        let engine = a.engine
        let syncing = Task { await engine.sync() }
        await eventually("the request is on its way") { a.api.heldRequests == 1 }

        let stopped = Flag()
        let stopping = Task {
            await engine.stop()
            stopped.set()
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(stopped.isSet, "stop() does not return while a request is still out")

        a.api.release()
        await stopping.value
        await syncing.value
        // What leaving a space does once stop() has returned.
        try FileManager.default.removeItem(at: folder(a))

        let sent = a.api.syncRequests.count
        XCTAssertEqual(sent, 1, "the round ends with the request that was out")
        a.records.put(Note(text: "two"), in: Kinds.list, key: "k2")
        await a.sync()
        await engine.syncIfDue()
        engine.hurry()
        await world.advance(by: 600)
        XCTAssertEqual(a.api.syncRequests.count, sent, "a stopped sync sends nothing, by itself or when asked")
        XCTAssertEqual(files(a), [], "and writes nothing: the folder that was removed stays removed")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder(a).path))
    }

    func testStopDoesNotWaitOutAConnectionThatHasStalled() async throws {
        let world = PondWorld()
        let a = world.phone(0)
        let stalled = StalledAPI()
        await a.engine.setAPI(stalled)
        a.records.put(Note(text: "one"), in: Kinds.list, key: "k1")
        let engine = a.engine
        let syncing = Task { await engine.sync() }
        await eventually("the request is on its way") { stalled.waiting == 1 }

        // Nothing answers and nothing will: only giving the request up ends it.
        let stopped = Flag()
        Task {
            await engine.stop()
            stopped.set()
        }
        await eventually("stop() to return without an answer from the server") { stopped.isSet }
        XCTAssertEqual(stalled.givenUp, 1, "the request in flight was cancelled")
        // So that this test ends even when the request was not given up.
        stalled.timeOut()
        await syncing.value
        XCTAssertEqual(stalled.requests, 1, "and no other was sent")
        XCTAssertEqual(a.state.outbox.count, 1, "the edit was not taken for sent")
    }

    func testStoppingEndsTheStreamOfChanges() async {
        let world = PondWorld()
        let a = world.phone(0)
        let changes = a.engine.changes()
        await a.engine.stop()
        var events = 0
        for await _ in changes { events += 1 }
        for await _ in a.engine.changes() { events += 1 }
        XCTAssertEqual(events, 0, "both loops end instead of waiting for a change that cannot come")
    }
}

/// A connection that has stalled: a request gets no answer until the task that made it is
/// cancelled, as `URLSession` behaves until its timeout.
private final class StalledAPI: RecordsAPI, @unchecked Sendable {
    private let lock = NSLock()
    private var counts = (requests: 0, waiting: 0, givenUp: 0)
    private var timedOut = false

    var requests: Int { lock.withLock { counts.requests } }
    var waiting: Int { lock.withLock { counts.waiting } }
    var givenUp: Int { lock.withLock { counts.givenUp } }

    private func stall() async -> APIError {
        lock.withLock {
            counts.requests += 1
            counts.waiting += 1
        }
        while !Task.isCancelled, !lock.withLock({ timedOut }) { try? await Task.sleep(nanoseconds: 2_000_000) }
        let cancelled = Task.isCancelled
        lock.withLock {
            counts.waiting -= 1
            if cancelled { counts.givenUp += 1 }
        }
        return APIError.transport(cancelled ? "cancelled" : "The request timed out.")
    }

    /// The timeout of every request that is waiting, and of every later one.
    func timeOut() { lock.withLock { timedOut = true } }

    func sync(_ request: SyncRequest) async throws -> SyncReply { throw await stall() }
    func putMedia(_ attachment: Attachment, for address: MediaAddress) async throws { throw await stall() }
    func media(_ id: String) async throws -> MediaObject { throw await stall() }
    func deleteMedia(_ id: String) async throws { throw await stall() }
}
