import XCTest
@testable import PondCore

/// The server's own "something went wrong".
private let serverError = APIError.server(status: 500, code: "internal", message: "boom")

/// What a phone does while the server fails on its writes (docs/RECORDS.md section 7.5, last
/// row, and docs/PLAN.md "a write that keeps failing is parked"): nothing is dropped, the
/// tries follow the backoff, and an edit is given up on only after a long time, and kept.
///
/// Every test here moves the clock: the waits are the point.
@MainActor
final class RecordsWriteFailureTests: XCTestCase {
    private func note(_ text: String) -> Note { Note(text: text) }

    /// Advances through `seconds` of the backoff ladder that starts with a wait of 2 s, and
    /// checks that the phone makes `requestsPerStep` requests at the end of each wait and none
    /// before. Returns how many steps were made.
    private func walkLadder(
        _ world: PondWorld, _ script: ScriptedAPI, for seconds: TimeInterval, requestsPerStep: Int,
        file: StaticString = #filePath, line: UInt = #line
    ) async -> Int {
        var elapsed: TimeInterval = 0, wait: TimeInterval = 2, steps = 0
        var requests = script.syncRequests.count
        while elapsed + wait <= seconds {
            await world.advance(by: wait - 0.5)
            XCTAssertEqual(script.syncRequests.count, requests, "no request before the \(wait) s are over", file: file, line: line)
            await world.advance(by: 0.5)
            requests += requestsPerStep
            XCTAssertEqual(script.syncRequests.count, requests, "the try after \(wait) s", file: file, line: line)
            elapsed += wait
            wait = min(wait * 2, 300)
            steps += 1
        }
        await world.advance(by: seconds - elapsed)
        XCTAssertEqual(script.syncRequests.count, requests, file: file, line: line)
        return steps
    }

    // MARK: A write path that is down

    func testAWriteOutageKeepsEveryEditAndTriesAgainAtTheBackoffRate() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        let script = await a.script()
        script.fail { $0.mutations.isEmpty ? nil : serverError }
        for index in 0..<5 { a.records.put(note("typed \(index)"), in: Kinds.list, key: "k\(index)") }
        b.records.put(note("theirs"), in: Kinds.list, key: "theirs")
        await b.sync()

        await a.sync()
        XCTAssertEqual(script.mutationCounts, [5, 0], "the mutations, refused, then one plain pull")
        XCTAssertEqual(a.status, .offline)
        XCTAssertEqual(a.records.get(Kinds.list, key: "theirs")?.value?.text, "theirs", "reading goes on")

        // 30 minutes: tries after 2, 4, ... 256 s and then every 300 s. Two requests each.
        let steps = await walkLadder(world, script, for: 1_800, requestsPerStep: 2)
        XCTAssertEqual(steps, 12)
        XCTAssertEqual(script.syncRequests.count, 26)
        let pushes = script.mutationCounts.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        XCTAssertEqual(pushes, [5, 2] + Array(repeating: 1, count: 11), "fewer at a time, to find one edit at fault")

        XCTAssertEqual(a.records.pendingCount, 5, "every edit is still waiting")
        XCTAssertTrue(a.records.failures.isEmpty, "none was given up on")
        XCTAssertEqual(a.texts(Kinds.list).count, 6)
        XCTAssertEqual(a.status, .offline)
        XCTAssertEqual(world.server.seq, 1)

        // The server heals: the next try, at most 5 minutes away, sends everything.
        script.fail(nil)
        await world.advance(by: 300)
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(a.status, .idle)
        XCTAssertEqual(world.server.seq, 6)
        await b.sync()
        XCTAssertEqual(b.texts(Kinds.list), ["typed 0", "typed 1", "typed 2", "typed 3", "typed 4", "theirs"])
    }

    func testAWriteOutageWithManyEditsWaitingLosesNone() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        let script = await a.script()
        for index in 0..<150 { a.records.put(note("typed \(index)"), in: Kinds.list, key: String(format: "k%03d", index)) }
        script.fail { $0.mutations.isEmpty ? nil : serverError }
        await a.sync()
        await world.advance(by: 1_800)
        XCTAssertEqual(a.records.pendingCount, 150)
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.texts(Kinds.list).count, 150)
        XCTAssertEqual(script.syncRequests.count, 26, "13 tries in 30 minutes, each a request and a plain pull")
        XCTAssertEqual(Array(script.mutationCounts.enumerated().filter { $0.offset % 2 == 0 }.map(\.element).prefix(7)), [50, 25, 12, 6, 3, 1, 1])

        script.fail(nil)
        await world.advance(by: 300)
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(world.server.seq, 150)
        XCTAssertEqual(Array(script.mutationCounts.suffix(8)), [1, 2, 4, 8, 16, 32, 50, 37], "larger again with every request that works")
        await b.sync()
        XCTAssertEqual(b.texts(Kinds.list), (0..<150).map { "typed \($0)" })
    }

    func testForcedSyncsAreNotStepsOfTheBackoffAndCountNoAttempt() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        script.fail { $0.mutations.isEmpty ? nil : serverError }
        a.records.put(note("x"), in: Kinds.list, key: "k")
        for _ in 0..<20 { await a.sync() }
        XCTAssertEqual(a.state.outbox.map(\.attempts), [1], "the first try counted; the 19 made before its wait was over did not")
        XCTAssertEqual(a.state.outbox.first?.failingSince, world.clock.now)

        // The phone sleeps for two hours and no timer runs. Long enough, but not often enough.
        world.clock.tick(7_200)
        await a.sync()
        XCTAssertEqual(a.state.outbox.map(\.attempts), [2])
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.records.pendingCount, 1)
    }

    func testAServerThatFailsOnEverythingParksNothing() async {
        var options = RecordSyncOptions()
        options.attemptsBeforeParking = 2
        options.parkAfter = 10
        let world = PondWorld(options: options)
        let a = world.phone(0)
        let script = await a.script()
        script.fail { _ in .server(status: 503, code: "", message: "") }
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await a.sync()
        await world.advance(by: 7_200)
        XCTAssertEqual(a.records.pendingCount, 1)
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.state.outbox.first?.attempts, 0, "attempts count only while plain pulls work")
        XCTAssertGreaterThan(script.syncRequests.count, 20)
    }

    // MARK: One edit the server cannot take

    func testOneEditAtFaultIsFoundAndWhatIsAheadOfItGoes() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        script.fail { request in request.mutations.contains { $0.key == "k07" } ? serverError : nil }
        for index in 0..<12 { a.records.put(note("n\(index)"), in: Kinds.list, key: String(format: "k%02d", index)) }
        await a.sync()
        XCTAssertEqual(world.server.seq, 0, "the request failed as a whole")
        await world.advance(by: 120)
        XCTAssertEqual(world.server.seq, 7, "the seven edits ahead of it are on the server")
        XCTAssertEqual(a.state.outbox.map(\.key), ["k07", "k08", "k09", "k10", "k11"], "it is not skipped: the order is strict")
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertGreaterThan(a.state.outbox.first?.attempts ?? 0, 0)
        XCTAssertEqual(a.state.outbox.dropFirst().map(\.attempts), [0, 0, 0, 0])
        XCTAssertEqual(script.mutationCounts.max(), 12)
    }

    func testAnEditTheServerKeepsFailingOnIsParkedOnlyAfterAnHourAndKeepsItsValue() async throws {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        let script = await a.script()
        script.fail { request in request.mutations.contains { $0.key == "poison" } ? serverError : nil }
        for key in ["a", "poison", "b"] { a.records.put(note(key), in: Kinds.list, key: key) }

        await a.sync()
        await world.advance(by: 4)
        XCTAssertEqual(a.state.outbox.map(\.key), ["poison", "b"], "what was ahead of it went")
        XCTAssertEqual(a.state.outbox.map(\.attempts), [1, 0], "sent alone, at 4 s, for the first time")
        XCTAssertEqual(a.status, .offline)

        // Just under an hour after that first try it has failed 18 times, far more often than
        // it has to, and it is kept: an hour has not passed.
        await world.advance(by: 3_590)
        XCTAssertEqual(a.state.outbox.map(\.key), ["poison", "b"])
        XCTAssertEqual(a.state.outbox.first?.attempts, 18)
        XCTAssertTrue(a.records.failures.isEmpty)

        // The next try is past the hour.
        await world.advance(by: 300)
        let failure = try XCTUnwrap(a.records.failures.first)
        XCTAssertEqual(a.records.failures.count, 1)
        XCTAssertEqual(failure.code, "server_error")
        XCTAssertEqual(failure.kind, .rejected)
        XCTAssertEqual(failure.record.key, "poison")
        XCTAssertEqual(failure.entry.value?["text"], "poison", "what the member wrote is kept")
        XCTAssertEqual(a.records.pendingCount, 0, "the edit behind it went in the same sync")
        XCTAssertEqual(a.texts(Kinds.list), ["a", "b"])
        XCTAssertEqual(a.status, .idle)
        XCTAssertEqual(world.server.seq, 2)

        // It survives a relaunch, and "Try again" sends it once the server can take it.
        a.relaunch()
        XCTAssertEqual(a.records.failures.map(\.id), [failure.id])
        XCTAssertTrue(a.records.retry(failure))
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.records.get(Kinds.list, key: "poison")?.isPending, true)
        await world.settle()
        XCTAssertEqual(world.server.seq, 3)
        XCTAssertEqual(b.texts(Kinds.list), ["a", "b", "poison"])
    }

    func testFewerAttemptsAndLessTimeParkSoonerWhenATestAsksForIt() async {
        var options = RecordSyncOptions()
        options.attemptsBeforeParking = 3
        options.parkAfter = 10
        let world = PondWorld(options: options)
        let a = world.phone(0)
        let script = await a.script()
        script.fail { $0.mutations.isEmpty ? nil : serverError }
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await a.sync()
        // Tries at 0, 2 and 6 s: three attempts, but only 6 s since the first.
        await world.advance(by: 6)
        XCTAssertEqual(a.state.outbox.map(\.attempts), [3])
        XCTAssertTrue(a.records.failures.isEmpty)
        // The fourth, at 14 s, is past both limits.
        await world.advance(by: 8)
        XCTAssertEqual(a.records.failures.map(\.code), ["server_error"])
        XCTAssertEqual(a.records.pendingCount, 0)
    }

    func testAnEditTheMemberWritesAgainStartsItsCountAgain() async {
        var options = RecordSyncOptions()
        options.attemptsBeforeParking = 3
        options.parkAfter = 10
        let world = PondWorld(options: options)
        let a = world.phone(0)
        let script = await a.script()
        script.fail { $0.mutations.isEmpty ? nil : serverError }
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await a.sync()
        await world.advance(by: 6)
        XCTAssertEqual(a.state.outbox.map(\.attempts), [3])
        XCTAssertNotNil(a.state.outbox.first?.failingSince)

        // The member writes the record again. The entry keeps its place and takes the new
        // value, so what failed three times is no longer what waits.
        a.records.put(note("y"), in: Kinds.list, key: "k")
        XCTAssertEqual(a.state.outbox.map(\.attempts), [0])
        XCTAssertNil(a.state.outbox.first?.failingSince)

        // The try at 14 s would have parked the old edit. The new one has failed once.
        await world.advance(by: 8)
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.state.outbox.map(\.attempts), [1])
        XCTAssertEqual(a.state.outbox.first?.value?["text"], "y")
    }

    // MARK: A 400 that is not the API's

    func testA400WithoutTheEnvelopeIsTriedAgainAndParksNothing() async {
        for code in ["", "something_else"] {
            let world = PondWorld()
            let a = world.phone(0)
            let script = await a.script()
            script.fail { _ in .server(status: 400, code: code, message: "") }
            a.records.put(note("x"), in: Kinds.list, key: "k")
            await a.sync()
            XCTAssertEqual(a.records.pendingCount, 1, "code \"\(code)\"")
            XCTAssertTrue(a.records.failures.isEmpty, "code \"\(code)\"")
            XCTAssertEqual(a.status, .offline)
            XCTAssertEqual(script.mutationCounts, [1, 0], "the edit, then a plain pull that fails too")

            let steps = await walkLadder(world, script, for: 600, requestsPerStep: 2)
            XCTAssertEqual(steps, 8)
            XCTAssertEqual(a.records.pendingCount, 1)
            XCTAssertTrue(a.records.failures.isEmpty)

            script.fail(nil)
            await world.advance(by: 300)
            XCTAssertEqual(a.status, .idle)
            XCTAssertEqual(world.server.seq, 1)
        }
    }

    func testA400WithoutTheEnvelopeAndManyEditsWaitingLosesNone() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        for index in 0..<150 { a.records.put(note("typed \(index)"), in: Kinds.list, key: String(format: "k%03d", index)) }
        // A host that answers its own 400 page to every request with a body it does not like.
        script.fail { $0.mutations.isEmpty ? nil : .server(status: 400, code: "", message: "") }
        await a.sync()
        XCTAssertEqual(script.syncRequests.count, 2, "one request and one plain pull, not one request per edit")
        XCTAssertEqual(a.records.pendingCount, 150)
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.texts(Kinds.list).count, 150)

        await world.advance(by: 1_800)
        XCTAssertEqual(script.syncRequests.count, 26)
        XCTAssertEqual(a.records.pendingCount, 150)
        XCTAssertTrue(a.records.failures.isEmpty)

        script.fail(nil)
        await world.advance(by: 300)
        XCTAssertEqual(world.server.seq, 150)
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertTrue(a.records.failures.isEmpty)
    }

    func testOnlyTheAPIsOwnInvalidRequestParksAnEdit() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        script.fail { $0.mutations.isEmpty ? nil : .server(status: 400, code: "invalid_request", message: "value: must be an object") }
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await a.sync()
        XCTAssertEqual(a.records.failures.map(\.code), ["invalid"])
        XCTAssertEqual(a.records.failures.first?.message, "value: must be an object")
        XCTAssertEqual(a.records.failures.first?.entry.value?["text"], "x")
        XCTAssertEqual(a.status, .idle)
    }

    // MARK: Failures are kept

    func testEveryFailedEditIsKeptHoweverManyThereAre() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        script.fail { $0.mutations.isEmpty ? nil : .server(status: 400, code: "invalid_request", message: "no") }
        for index in 0..<150 { a.records.put(note("typed \(index)"), in: Kinds.list, key: String(format: "k%03d", index)) }
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(a.records.failures.count, 150)
        XCTAssertEqual(a.records.failures.compactMap { $0.entry.value?["text"]?.stringValue }, (0..<150).map { "typed \($0)" })

        a.relaunch()
        XCTAssertEqual(a.records.failures.count, 150, "and all of them are on disk")
        XCTAssertEqual(a.records.failures(in: Kinds.list).count, 150)

        // The app is fixed: every one of them can be sent again.
        for failure in a.records.failures { XCTAssertTrue(a.records.retry(failure)) }
        XCTAssertTrue(a.records.failures.isEmpty)
        await world.settle()
        XCTAssertEqual(world.server.seq, 150)
    }

    // MARK: An upload the server fails on

    func testAnUploadTheServerFailsOnIsTriedAgainAtTheBackoffRateAndWhatIsAheadGoes() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        let photo = Attachment(data: Data([1, 2, 3]), contentType: "image/jpeg")
        a.records.put(note("ahead"), in: Kinds.list, key: "ahead")
        a.records.put(note(photo.id), in: Kinds.list, key: "photo", attachments: [photo])
        a.records.put(note("behind"), in: Kinds.list, key: "behind")
        script.failUploads { _ in serverError }

        await a.sync()
        XCTAssertEqual(world.server.seq, 1, "the edit ahead of the photo went")
        XCTAssertEqual(a.state.outbox.map(\.key), ["photo", "behind"], "the one behind it waits: the order is strict")
        XCTAssertEqual(a.status, .offline)

        let steps = await walkLadder(world, script, for: 1_800, requestsPerStep: 1)
        XCTAssertEqual(steps, 12)
        XCTAssertEqual(script.calls.filter { $0 == "put \(photo.id)" }.count, 13, "one upload per step")
        XCTAssertEqual(a.records.pendingCount, 2)
        XCTAssertTrue(a.records.failures.isEmpty)

        script.failUploads(nil)
        await world.advance(by: 300)
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(world.server.mediaIDs, [photo.id])
        XCTAssertEqual(world.server.seq, 3)
        XCTAssertEqual(a.status, .idle)
    }

    func testAnUploadTheServerKeepsFailingOnIsParkedAfterAnHour() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        let photo = Attachment(data: Data([1, 2, 3]), contentType: "image/jpeg")
        a.records.put(note(photo.id), in: Kinds.list, key: "photo", attachments: [photo])
        a.records.put(note("behind"), in: Kinds.list, key: "behind")
        // The host's own page, without the envelope: not a refusal of the photo.
        script.failUploads { _ in .server(status: 400, code: "", message: "") }
        await a.sync()
        XCTAssertTrue(a.records.failures.isEmpty, "not parked at once")
        await world.advance(by: 3_590)
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.records.pendingCount, 2)
        await world.advance(by: 300)
        XCTAssertEqual(a.records.failures.map(\.code), ["server_error"])
        XCTAssertEqual(a.records.failures.first?.record.key, "photo")
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(a.texts(Kinds.list), ["behind"])
        XCTAssertEqual(a.records.failures.first.map { a.records.retry($0) }, false, "the photo's bytes are gone: the mini app puts it again")
        XCTAssertEqual(a.records.failures.count, 1)
    }

    func testAnUploadWithoutANetworkIsNotAnAttempt() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        let photo = Attachment(data: Data([1, 2, 3]), contentType: "image/jpeg")
        a.records.put(note(photo.id), in: Kinds.list, key: "photo", attachments: [photo])
        script.failUploads { _ in .transport("The request timed out.") }
        await a.sync()
        await world.advance(by: 7_200)
        XCTAssertEqual(a.state.outbox.map(\.attempts), [0])
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.status, .offline)
    }
}
