import XCTest
@testable import PondCore

/// The rules of docs/RECORDS.md section 7, each on real phones against the in-memory server.
@MainActor
final class RecordSyncTests: XCTestCase {
    private func note(_ text: String) -> Note { Note(text: text) }

    // MARK: 7.1 What a client keeps

    func testAnEditShowsAtOnceAndAHeldRecordNeverOverwritesIt() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("mine"), in: Kinds.list, key: "k")
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "mine")
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.isPending, true)

        world.clock.tick(1)
        b.records.put(note("theirs"), in: Kinds.list, key: "k")
        await b.sync()

        // The phone can pull and cannot push: the other member's record is held, the edit still shows.
        let scripted = await a.script()
        scripted.fail { $0.mutations.isEmpty ? nil : .server(status: 503, code: "", message: "") }
        await a.sync()
        XCTAssertEqual(a.state.isHeld(RecordID(collection: "test.list", owner: "", key: "k")), true)
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "mine")
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.isPending, true)

        // The edit's result decides: it was older, so the other one stays and the member is told.
        scripted.fail(nil)
        await a.sync()
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "theirs")
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.failure?.kind, .conflict)
        XCTAssertEqual(a.records.pendingCount, 0)
    }

    func testAPendingDeleteHidesTheRecord() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await world.settle()
        a.records.delete(from: Kinds.list, key: "k")
        XCTAssertNil(a.records.get(Kinds.list, key: "k"))
        XCTAssertEqual(a.records.pendingCount, 1)
        await world.settle()
        XCTAssertNil(world.phone(1).records.get(Kinds.list, key: "k"))
    }

    func testThePhoneShowsItsNewestWaitingEditOfARecord() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        // Three edits of one record wait, none of which replaces the one before it: a delete
        // never takes a put's place in the outbox, and a put never takes a delete's.
        a.records.put(note("first"), in: Kinds.list, key: "k")
        a.records.delete(from: Kinds.list, key: "k")
        XCTAssertEqual(a.records.pendingCount, 2)
        XCTAssertNil(a.records.get(Kinds.list, key: "k"), "the delete is the newest: the record is gone, although a put still waits")
        a.records.put(note("second"), in: Kinds.list, key: "k")
        XCTAssertEqual(a.records.pendingCount, 3)
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "second", "the newest put, not the first")
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.isPending, true)

        // And that is what the server ends up with.
        await world.settle()
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "second")
        XCTAssertEqual(b.records.get(Kinds.list, key: "k")?.value?.text, "second")
    }

    func testAnotherMemberOnTheSamePhoneSeesNothingOfTheFirstAndSendsNothingOfTheirs() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("a's"), in: Kinds.own, key: "k")

        // The same disk, the other member signed in.
        let other = world.members[1]
        let api = InMemoryRecordsAPI(server: world.server, member: other, device: "shared-phone")
        let engine = RecordSync(api: api, store: a.store, space: world.space, me: other, build: 100, clock: { world.clock.now })
        XCTAssertTrue(engine.snapshot().state.outbox.isEmpty)
        await engine.sync()
        XCTAssertEqual(world.server.seq, 0, "an edit is only ever sent as the member who made it")

        a.relaunch()
        XCTAssertEqual(a.records.pendingCount, 1, "and it is still there for the member who did")
    }

    func testWhatIsOnDiskForAnotherSpaceIsNotUsed() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await world.settle()
        let elsewhere = RecordSync(api: a.api, store: a.store, space: "another-space", me: a.me, build: 100)
        XCTAssertEqual(elsewhere.snapshot().state.cursor, 0)
        XCTAssertTrue(elsewhere.snapshot().state.collections.isEmpty)
    }

    // MARK: 7.2 Handling a reply

    func testAppliedAndUnchangedRemoveTheEntry() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(world.server.seq, 1)

        // The same value again, and a delete of something that never was: both `unchanged`.
        world.clock.tick(1)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        a.records.delete(from: Kinds.list, key: "never")
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(world.server.seq, 1)
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.texts(Kinds.list), ["x"])
    }

    func testAConflictIsToldAndNeverSentAgain() async throws {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("first"), in: Kinds.once, key: "k")
        b.records.put(note("second"), in: Kinds.once, key: "k")
        await a.sync()
        await b.sync()
        XCTAssertEqual(b.records.get(Kinds.once, key: "k")?.value?.text, "first")
        XCTAssertEqual(b.records.failures.map(\.kind), [.conflict])
        XCTAssertEqual(b.records.failures.first?.entry.value?["text"], "second", "what the member typed is kept")
        XCTAssertEqual(b.records.failures.first?.value(in: Kinds.once), Note(text: "second"), "and can be read as the collection's type")
        XCTAssertNil(b.records.failures.first?.value(in: Kinds.list), "not as another collection's")
        XCTAssertEqual(b.records.failures(in: Kinds.once).count, 1)
        XCTAssertTrue(b.records.failures(in: Kinds.list).isEmpty)

        let sent = b.api.syncRequests.flatMap(\.mutations).count
        await b.sync()
        await b.sync()
        XCTAssertEqual(b.api.syncRequests.flatMap(\.mutations).count, sent)

        // Unwrapped, not indexed: with no failure this is one failed test, not a crashed run.
        b.records.dismiss(try XCTUnwrap(b.records.failures.first))
        XCTAssertTrue(b.records.failures.isEmpty)
        XCTAssertNil(b.records.get(Kinds.once, key: "k")?.failure)
    }

    func testAFullSpaceIsARejectionTheMemberIsToldAbout() async {
        let world = PondWorld()
        world.server.limits.liveRecords = 1
        let a = world.phone(0)
        a.records.put(note("fits"), in: Kinds.list, key: "one")
        a.records.put(note("does not"), in: Kinds.list, key: "two")
        await a.sync()
        XCTAssertEqual(a.texts(Kinds.list), ["fits"])
        XCTAssertEqual(a.records.failures.map(\.code), ["quota"])
        XCTAssertEqual(a.records.failures.first?.isSpaceFull, true)
        XCTAssertEqual(a.records.pendingCount, 0)
    }

    func testAReplyThatDoesNotAnswerEveryMutationIsNotApplied() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        b.records.put(note("theirs"), in: Kinds.list, key: "other")
        await b.sync()

        let scripted = await a.script()
        scripted.rewrite { request, reply in
            var reply = reply
            if !request.mutations.isEmpty { reply.results = [] }
            return reply
        }
        a.records.put(note("mine"), in: Kinds.list, key: "k")
        let before = a.state.cursor
        await a.sync()
        // The broken reply carried the other member's record and a cursor; none of it was used.
        // (The plain pull that follows a failed push did bring the record, with its own cursor.)
        XCTAssertEqual(a.records.pendingCount, 1)
        XCTAssertEqual(a.status, .offline)
        XCTAssertEqual(before, 0)

        scripted.rewrite(nil)
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(a.texts(Kinds.list), ["mine", "theirs"])
        XCTAssertEqual(world.server.seq, 2, "the edit was applied once, however often it was sent")
    }

    func testAReplyWhoseResultsAnswerOtherMutationsIsNotApplied() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        b.records.put(note("theirs"), in: Kinds.list, key: "other")
        await b.sync()

        // The right number of results, and one of them is for a mutation that was not sent.
        let scripted = await a.script()
        scripted.rewrite { _, reply in
            var reply = reply
            if !reply.results.isEmpty { reply.results[0].id = "5d0c7f4e-0000-4000-8000-000000000000" }
            return reply
        }
        // The plain pull that follows a failed push does not get through, so that what the
        // phone holds afterwards is only what it took from the broken reply: nothing.
        scripted.fail { $0.mutations.isEmpty ? .transport("no network") : nil }
        a.records.put(note("mine"), in: Kinds.list, key: "k")
        let ids = a.state.outbox.map(\.id)
        await a.sync()
        XCTAssertEqual(a.state.outbox.map(\.id), ids, "the edit still waits")
        XCTAssertEqual(a.state.cursor, 0, "the cursor of the broken reply was not taken")
        XCTAssertTrue(a.state.held.isEmpty, "nor its records, nor the record of its result")
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.status, .offline)
        XCTAssertEqual(scripted.mutationCounts, [1, 0], "one push, one plain pull, and no more in this sync")

        scripted.rewrite(nil)
        scripted.fail(nil)
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(a.texts(Kinds.list), ["mine", "theirs"])
        XCTAssertEqual(world.server.seq, 2, "the edit was applied once, however often it was sent")
    }

    func testAReplyWhoseResultsAreInAnotherOrderIsNotApplied() async {
        let world = PondWorld()
        let a = world.phone(0)
        let scripted = await a.script()
        scripted.rewrite { _, reply in
            var reply = reply
            reply.results.reverse()
            return reply
        }
        a.records.put(note("one"), in: Kinds.list, key: "one")
        a.records.put(note("two"), in: Kinds.once, key: "two")
        let ids = a.state.outbox.map(\.id)
        await a.sync()
        // Section 2.3: one result per mutation, in the order of the request. A reply that
        // breaks that is not a reply this client knows how to read.
        XCTAssertEqual(a.state.outbox.map(\.id), ids, "both edits still wait")
        XCTAssertEqual(a.records.get(Kinds.list, key: "one")?.isPending, true)
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.status, .offline)
        XCTAssertEqual(scripted.mutationCounts, [2, 0])

        scripted.rewrite(nil)
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(world.server.seq, 2)
    }

    func testAStatusThisBuildDoesNotKnowStopsSendingAndAsksForAnUpdate() async {
        let world = PondWorld()
        let a = world.phone(0)
        let scripted = await a.script()
        scripted.rewrite { _, reply in
            var reply = reply
            reply.results = reply.results.map { MutationResult(id: $0.id, status: .unknown("merged"), record: $0.record) }
            return reply
        }
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 1, "the entry stays")
        XCTAssertEqual(a.status, .needsUpdate)

        a.records.put(note("y"), in: Kinds.list, key: "k2")
        let sent = a.api.syncRequests.flatMap(\.mutations).count
        await a.sync()
        XCTAssertEqual(a.api.syncRequests.flatMap(\.mutations).count, sent, "no more mutations")
        XCTAssertEqual(a.records.pendingCount, 2)
    }

    func testACodeThisBuildDoesNotKnowParksTheEntry() async {
        let world = PondWorld()
        let a = world.phone(0)
        let scripted = await a.script()
        scripted.rewrite { _, reply in
            var reply = reply
            reply.results = reply.results.map { MutationResult(id: $0.id, status: .rejected, code: "moon_phase", message: "not tonight") }
            return reply
        }
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(a.records.failures.map(\.code), ["moon_phase"])
        XCTAssertEqual(a.records.failures.map(\.message), ["not tonight"])
        XCTAssertEqual(a.records.failures.first?.isSpaceFull, false)
    }

    func testMediaOfAnEditThatLostIsDeletedOnce() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("first"), in: Kinds.once, key: "k")
        await a.sync()

        let photo = Attachment(data: Data([1, 2, 3]), contentType: "image/jpeg")
        let scripted = await b.script()
        b.records.put(note(photo.id), in: Kinds.once, key: "k", attachments: [photo])
        await b.sync()
        XCTAssertEqual(b.records.failures.map(\.kind), [.conflict])
        XCTAssertTrue(world.server.mediaIDs.isEmpty, "the upload nothing names is taken back")
        await b.sync()
        XCTAssertEqual(scripted.calls.filter { $0 == "delete \(photo.id)" }.count, 1, "once")
        XCTAssertEqual(scripted.calls.filter { $0 == "put \(photo.id)" }.count, 1)
    }

    func testAResetForgetsWhatWasHeldKeepsTheOutboxAndSyncsAgain() async throws {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("old"), in: Kinds.list, key: "old")
        await world.settle()
        let backup = world.server.snapshot()

        b.records.put(note("lost"), in: Kinds.list, key: "lost")
        await world.settle()
        XCTAssertEqual(a.texts(Kinds.list), ["lost", "old"])
        XCTAssertEqual(a.state.cursor, 2)

        // The database goes back to the backup while the phone has an edit waiting.
        world.server.restore(backup)
        a.records.put(note("new"), in: Kinds.list, key: "new")
        await a.sync()
        XCTAssertEqual(a.texts(Kinds.list), ["new", "old"], "what the server lost is gone; the waiting edit went through")
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(a.state.cursor, world.server.seq)
        XCTAssertEqual(a.state.held, try world.server.everything(for: a.me))
        XCTAssertTrue(a.api.syncRequests.contains { $0.since == 0 && $0 != a.api.syncRequests.first })
    }

    func testAResetKeepsEveryEditThatWasNotInTheRequestItAnswered() async throws {
        var options = RecordSyncOptions()
        options.mutationsPerRequest = 2
        let world = PondWorld(options: options)
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("old"), in: Kinds.list, key: "old")
        await world.settle()
        let backup = world.server.snapshot()
        b.records.put(note("lost"), in: Kinds.list, key: "lost")
        await world.settle()
        world.server.restore(backup)

        // Five edits, which is three requests' worth, and one that waits for its photo.
        for index in 0..<5 { a.records.put(note("n\(index)"), in: Kinds.list, key: "n\(index)") }
        let photo = Attachment(data: Data([7]), contentType: "image/jpeg")
        a.records.put(note(photo.id), in: Kinds.list, key: "photo", attachments: [photo])

        // And one made while the request that gets the reset reply is on its way.
        a.api.hold()
        let sync = Task { await a.sync() }
        await eventually("the first request is on its way") { a.api.heldRequests == 1 }
        XCTAssertEqual(a.api.syncRequests.last?.mutations.map(\.key), ["n0", "n1"])
        a.records.put(note("late"), in: Kinds.list, key: "late")
        a.api.release()
        await sync.value

        XCTAssertEqual(a.api.syncRequests.filter { $0.since == 0 }.count, 2, "the first sync ever, and the one after the reset")
        XCTAssertEqual(a.records.pendingCount, 0, "all seven were sent")
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.texts(Kinds.list), ["late", "n0", "n1", "n2", "n3", "n4", "old", photo.id])
        XCTAssertEqual(a.state.held, try world.server.everything(for: a.me))
        XCTAssertEqual(world.server.mediaIDs, [photo.id])
        XCTAssertEqual(world.server.seq, 8)
        // The other phone's cursor, 2, is behind the counter again, so it is not told of the
        // restore: section 1.11 accepts that.
    }

    func testMorePagesAreFetchedAtOnce() async {
        var options = RecordSyncOptions()
        options.pageSize = 2
        let world = PondWorld(options: options)
        let a = world.phone(0), b = world.phone(1)
        for index in 0..<7 { a.records.put(note("n\(index)"), in: Kinds.list, key: "k\(index)") }
        await a.sync()
        await b.sync()
        XCTAssertEqual(b.records.all(Kinds.list).count, 7)
        XCTAssertEqual(b.api.syncRequests.map(\.since), [0, 2, 4, 6])
        XCTAssertEqual(b.state.cursor, 7)
    }

    func testMergingGoesBySeq() throws {
        var state = RecordsState(space: "s", me: "me")
        func record(_ text: String, seq: Int, deleted: Bool = false) -> WireRecord {
            WireRecord(
                collection: "test.list", owner: "", key: "k", deleted: deleted,
                value: deleted ? nil : ["text": .string(text)], by: "other", at: 5, seq: seq
            )
        }
        let id = RecordID(collection: "test.list", owner: "", key: "k")
        func pull(_ records: [WireRecord], cursor: Int) throws {
            _ = try state.apply(SyncReply(cursor: cursor, now: 0, records: records), sent: [], now: Date())
        }
        try pull([record("gone", seq: 1, deleted: true)], cursor: 1)
        XCTAssertNil(state.record(id), "a tombstone for something not held is ignored")
        try pull([record("three", seq: 3)], cursor: 3)
        try pull([record("two", seq: 2)], cursor: 3)
        XCTAssertEqual(state.record(id)?.value?["text"], "three", "a lower seq is ignored")
        try pull([record("again", seq: 3)], cursor: 3)
        XCTAssertEqual(state.record(id)?.value?["text"], "again", "an equal seq replaces")
        try pull([record("", seq: 4, deleted: true)], cursor: 4)
        XCTAssertNil(state.record(id))
        XCTAssertFalse(state.isHeld(id), "a tombstone means the identity is no longer held")
    }

    func testTheMarkIsTheNewestThingAReplyToldEvenAheadOfTheCursor() async throws {
        var options = RecordSyncOptions()
        options.pageSize = 2
        let world = PondWorld(options: options)
        let a = world.phone(0), b = world.phone(1)
        for index in 0..<5 { b.records.put(note("n\(index)"), in: Kinds.list, key: "k\(index)") }
        await b.sync()

        // The first page answers a's edit with the record it became, seq 6, and ends at 2.
        // The pages after it do not arrive.
        let scripted = await a.script()
        scripted.fail { $0.mutations.isEmpty ? .transport("no network") : nil }
        a.records.put(note("mine"), in: Kinds.own, key: "mine")
        await a.sync()
        XCTAssertEqual(a.state.cursor, 2)
        XCTAssertEqual(a.state.held.values.map(\.seq).max(), 6)
        XCTAssertEqual(a.state.mark, 6, "what is held is as new as seq 6, whatever the cursor says")

        scripted.fail(nil)
        await a.sync()
        XCTAssertEqual(a.state.cursor, 6)
        XCTAssertEqual(a.state.mark, 6)
    }

    // MARK: 7.3 The outbox

    func testEntriesGoInTheOrderTheyWereMadeFiftyAtATime() async {
        let world = PondWorld()
        let a = world.phone(0)
        for index in 0..<120 {
            if index % 2 == 0 {
                a.records.put(note("n\(index)"), in: Kinds.list, key: "k\(index)")
            } else {
                a.records.put(note("n\(index)"), in: Kinds.own, key: "k\(index)")
            }
        }
        let made = a.state.outbox.map(\.id)
        XCTAssertEqual(made.count, 120)
        await a.sync()
        XCTAssertEqual(a.mutationCounts, [50, 50, 20])
        XCTAssertEqual(a.api.syncRequests.flatMap(\.mutations).map(\.id), made)
        XCTAssertEqual(world.server.seq, 120)
    }

    func testARequestCarriesFewerEntriesWhenTheyAreLargeButAlwaysOne() async {
        var options = RecordSyncOptions()
        options.requestBytes = 2_500
        let world = PondWorld(options: options)
        let a = world.phone(0)
        for index in 0..<5 { a.records.put(note(String(repeating: "x", count: 1_000)), in: Kinds.list, key: "k\(index)") }
        await a.sync()
        XCTAssertEqual(a.mutationCounts, [2, 2, 1])

        world.options.requestBytes = 10
        a.relaunch()
        for index in 5..<7 { a.records.put(note("small"), in: Kinds.list, key: "k\(index)") }
        await a.sync()
        XCTAssertEqual(a.mutationCounts.suffix(2), [1, 1])
    }

    func testOneRequestAtATimeAndAnEntryInFlightIsNotReplaced() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("one"), in: Kinds.list, key: "k")
        a.api.hold()
        async let first: Void = a.engine.sync()
        async let second: Void = a.engine.sync()
        await eventually("a request is on its way") { a.api.heldRequests == 1 }
        try? await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(a.api.heldRequests, 1, "the second sync waits for the first")
        XCTAssertEqual(a.status, .syncing)

        // A new edit to the same record while the first is in flight is appended, not merged in.
        a.records.put(note("two"), in: Kinds.list, key: "k")
        XCTAssertEqual(a.state.outbox.count, 2)

        a.api.release()
        _ = await (first, second)
        await world.settle()
        XCTAssertEqual(a.texts(Kinds.list), ["two"])
        XCTAssertEqual(a.api.syncRequests.flatMap(\.mutations).map(\.value?["text"]), ["one", "two"])
    }

    func testAgeIsCountedFromTheEditAndAgainForARetry() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        world.clock.tick(5.4)
        a.dropNextRequest()
        await a.sync()
        world.clock.tick(2)
        await a.sync()
        let sent = a.api.syncRequests.flatMap(\.mutations)
        XCTAssertEqual(sent.map(\.age), [5_400, 7_400])
        XCTAssertEqual(Set(sent.map(\.id)).count, 1, "a retry is the same mutation")
        // So the server dates the edit when it was made, not when it arrived.
        let stored = a.state.held.values.first
        XCTAssertEqual(stored.map { Double($0.at) / 1000 }, world.clock.now.timeIntervalSince1970 - 7.4)
    }

    func testAgeIsNeverNegativeWhenThePhonesClockWentBack() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        // The clock is set back an hour (by hand, or by the network's time) before the edit is sent.
        world.clock.tick(-3_600)
        await a.sync()
        XCTAssertEqual(a.api.syncRequests.flatMap(\.mutations).map(\.age), [0], "an edit from the phone's future is sent as made now")
        // The server refuses a negative age as invalid, which would park the edit for good.
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.isPending, false)
        XCTAssertEqual(world.server.seq, 1)
    }

    func testAReplyThatIsLostIsSafeToAskForAgain() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        a.dropNextReply()
        await a.sync()
        XCTAssertEqual(world.server.seq, 1, "the server did the work")
        XCTAssertEqual(a.records.pendingCount, 1, "and the phone does not know")
        XCTAssertEqual(a.status, .offline)
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(world.server.seq, 1, "sending it twice wrote it once")
        XCTAssertTrue(a.records.failures.isEmpty)
        XCTAssertEqual(a.status, .idle)
    }

    func testANewPutReplacesTheWaitingOneOnlyWhenTheContractAllows() async {
        let world = PondWorld()
        let a = world.phone(0)

        a.records.put(note("one"), in: Kinds.list, key: "k", notify: Notify(title: "t", body: "one", link: "l"))
        let id = a.state.outbox[0].id
        world.clock.tick(3)
        a.records.put(note("two"), in: Kinds.list, key: "k")
        XCTAssertEqual(a.state.outbox.count, 1)
        XCTAssertEqual(a.state.outbox.first?.id, id, "the entry keeps its place and its id")
        XCTAssertEqual(a.state.outbox.first?.value?["text"], "two")
        XCTAssertNil(a.state.outbox.first?.notify, "and takes the new notify")
        XCTAssertEqual(a.state.outbox.first?.editedAt, world.clock.now, "and the new time")

        // Another record in between does not matter; a later entry for the same record does.
        a.records.put(note("other"), in: Kinds.list, key: "other")
        a.records.put(note("three"), in: Kinds.list, key: "k")
        XCTAssertEqual(a.state.outbox.count, 2)
        a.records.delete(from: Kinds.list, key: "k")
        a.records.put(note("four"), in: Kinds.list, key: "k")
        a.records.put(note("five"), in: Kinds.list, key: "k")
        XCTAssertEqual(a.state.outbox.map(\.op), [.put, .put, .delete, .put])
        XCTAssertEqual(a.state.outbox.last?.value?["text"], "five")

        // Never for a record that is written once, sealed or not.
        a.records.put(note("a"), in: Kinds.once, key: "k")
        a.records.put(note("b"), in: Kinds.once, key: "k")
        a.records.put(note("a"), in: Kinds.sealed, key: "day")
        a.records.put(note("b"), in: Kinds.sealed, key: "day")
        XCTAssertEqual(a.state.outbox.count, 8)

        // The same key under another owner is another record.
        a.records.put(note("mine"), in: Kinds.own, key: "k")
        XCTAssertEqual(a.state.outbox.count, 9)
    }

    func testAValueOverSixtyThousandBytesIsRefusedOnThePhone() async {
        let world = PondWorld()
        let a = world.phone(0)
        // {"text":"…","v":1} is 17 bytes around the text.
        XCTAssertTrue(a.records.put(note(String(repeating: "x", count: 60_000 - 17)), in: Kinds.list, key: "fits"))
        XCTAssertFalse(a.records.put(note(String(repeating: "x", count: 60_000 - 16)), in: Kinds.list, key: "too-big"))
        XCTAssertEqual(a.state.outbox.map(\.key), ["fits"])
        XCTAssertEqual(a.records.failures.map(\.code), ["too_large"])
        XCTAssertEqual(a.records.failures.first?.record.key, "too-big")
        XCTAssertNil(a.records.get(Kinds.list, key: "too-big"))
        await a.sync()
        XCTAssertEqual(world.server.seq, 1)
        XCTAssertEqual(a.records.failures.count, 1)
    }

    func testAKeyThatIsNotAKeyIsRefusedOnThePhone() {
        let world = PondWorld()
        let a = world.phone(0)
        XCTAssertFalse(a.records.put(note("x"), in: Kinds.list, key: "has space"))
        XCTAssertFalse(a.records.put(note("x"), in: Kinds.sealed, key: "day", gate: "no gate!"))
        XCTAssertFalse(a.records.delete(from: Kinds.list, key: ""))
        XCTAssertTrue(a.state.outbox.isEmpty)
        XCTAssertEqual(a.records.failures.map(\.code), ["invalid", "invalid", "invalid"])
    }

    // MARK: 7.4 Attachments

    func testMediaIsUploadedBeforeTheRecordThatNamesItAndTheOutboxWaitsForIt() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        let photo = Attachment(data: Data(repeating: 7, count: 100), contentType: "image/heic")
        let scripted = await a.script()
        a.records.put(note(photo.id), in: Kinds.list, key: "with-photo", attachments: [photo])
        a.records.put(note("after"), in: Kinds.list, key: "after")

        // The upload fails: neither entry is sent, not even the one behind it.
        a.api.plan([.status(503, code: "")])
        await a.sync()
        XCTAssertEqual(a.mutationCounts, [0])
        XCTAssertEqual(a.records.pendingCount, 2)
        XCTAssertEqual(a.status, .offline)

        await a.sync()
        XCTAssertEqual(scripted.calls, ["put \(photo.id)", "sync", "put \(photo.id)", "sync"])
        XCTAssertEqual(a.mutationCounts, [0, 2])
        XCTAssertEqual(world.server.mediaIDs, [photo.id])

        // The author sees their photo from the phone; the other member fetches it once and keeps it.
        let own = try? await a.records.media(photo.id)
        XCTAssertEqual(own?.data, photo.data)
        XCTAssertFalse(scripted.calls.contains("get \(photo.id)"))
        await b.sync()
        let fetched = try? await b.records.media(photo.id)
        XCTAssertEqual(fetched, MediaObject(data: photo.data, contentType: "image/heic"))
        b.isOffline = true
        let again = try? await b.records.media(photo.id)
        XCTAssertEqual(again?.data, photo.data, "kept on disk by id")
    }

    func testABatchStopsAtAnEntryThatWaitsForItsUpload() {
        var state = RecordsState(space: "s", me: "me")
        func entry(_ key: String, upload: String? = nil) -> OutboxEntry {
            OutboxEntry(
                id: key, op: .put, collection: "test.list", key: key, own: false, value: ["v": 1], editedAt: Date(timeIntervalSince1970: 0),
                uploads: upload.map { [OutboxEntry.Upload(id: $0, contentType: "image/jpeg", done: false)] } ?? []
            )
        }
        for new in [entry("a"), entry("b", upload: "photo"), entry("c")] { _ = state.enqueue(new, inFlight: []) }
        let now = Date(timeIntervalSince1970: 1)
        XCTAssertEqual(state.batch(cap: 50, maxBytes: 1_000_000, now: now).map(\.key), ["a"], "not b, and not c ahead of b")
        state.markUploaded("photo", of: "b")
        XCTAssertEqual(state.batch(cap: 50, maxBytes: 1_000_000, now: now).map(\.key), ["a", "b", "c"])
        XCTAssertEqual(state.batch(cap: 2, maxBytes: 1_000_000, now: now).map(\.key), ["a", "b"])
        XCTAssertEqual(state.batch(cap: 50, maxBytes: 1, now: now).map(\.key), ["a"], "always at least one")
        XCTAssertEqual(state.batch(cap: 50, maxBytes: 1_000_000, now: now).map(\.age), [1_000, 1_000, 1_000])
    }

    func testAnUploadTheServerRefusesParksTheEntry() async {
        let world = PondWorld()
        let a = world.phone(0)
        world.server.limits.mediaBytes = 10
        let big = Attachment(data: Data(repeating: 1, count: 11), contentType: "image/jpeg")
        a.records.put(note(big.id), in: Kinds.list, key: "big", attachments: [big])
        a.records.put(note("after"), in: Kinds.list, key: "after")
        await a.sync()
        XCTAssertEqual(a.records.failures.map(\.code), ["too_large"])
        XCTAssertEqual(a.texts(Kinds.list), ["after"], "what was behind it goes")
        XCTAssertEqual(a.records.pendingCount, 0)

        // The id was used for other bytes: a bug, parked as `conflict`.
        world.server.limits.mediaBytes = 600_000
        let photo = Attachment(data: Data([1]), contentType: "image/jpeg")
        _ = world.server.putMedia(
            as: .init(member: a.me), id: photo.id, collection: "test.list", key: "k", gate: nil, contentType: "image/jpeg", bytes: Data([2])
        )
        a.records.put(note(photo.id), in: Kinds.list, key: "k", attachments: [photo])
        await a.sync()
        XCTAssertEqual(a.records.failures.map(\.code), ["too_large", "conflict"])
        XCTAssertEqual(a.records.failures.map(\.kind), [.rejected, .rejected])
        XCTAssertNil(a.records.get(Kinds.list, key: "k"))
    }

    func testTooManyUploadsThisHourWaitForTheNext() async {
        let world = PondWorld()
        world.server.limits.uploadsPerHour = 1
        let a = world.phone(0), b = world.phone(1)
        let one = Attachment(data: Data([1]), contentType: "image/jpeg"), two = Attachment(data: Data([2]), contentType: "image/jpeg")
        a.records.put(note(one.id), in: Kinds.list, key: "one", attachments: [one])
        a.records.put(note(two.id), in: Kinds.list, key: "two", attachments: [two])
        b.records.put(note("theirs"), in: Kinds.list, key: "theirs")
        await b.sync()
        await a.sync()
        // One upload fit. The second entry waits; reading went on.
        let until = Date(timeIntervalSince1970: (world.clock.now.timeIntervalSince1970 / 3600).rounded(.down) * 3600 + 3600 + 30)
        XCTAssertEqual(a.status, .rateLimited(until: until))
        XCTAssertEqual(a.records.pendingCount, 2, "the first entry is not sent ahead of its turn either: its request never went")
        XCTAssertEqual(a.records.get(Kinds.list, key: "theirs")?.value?.text, "theirs")

        await world.advance(by: until.timeIntervalSince(world.clock.now))
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(world.server.mediaIDs, [one.id, two.id])
        XCTAssertEqual(a.status, .idle)
    }

    func testMediaThatIsNotThereIsAskedForOnceUntilARecordChanges() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        let scripted = await a.script()
        let missing = Attachment.newID()
        let first = try? await a.records.media(missing)
        let second = try? await a.records.media(missing)
        XCTAssertNil(first ?? nil)
        XCTAssertNil(second ?? nil)
        XCTAssertEqual(scripted.calls.filter { $0 == "get \(missing)" }.count, 1)

        b.records.put(note("news"), in: Kinds.list, key: "k")
        await b.sync()
        await a.sync()
        _ = try? await a.records.media(missing)
        XCTAssertEqual(scripted.calls.filter { $0 == "get \(missing)" }.count, 2)

        // When the phone could not ask, that is an error, not "no such photo", and it asks again.
        a.isOffline = true
        do {
            _ = try await a.records.media(Attachment.newID())
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error is APIError)
        }
    }

    // MARK: 7.5 When the request fails

    func testA400SendsTheMutationsOneByOneAndParksTheOneThatStillFails() async {
        let world = PondWorld()
        let a = world.phone(0)
        for key in ["a", "b", "c"] { a.records.put(note(key), in: Kinds.list, key: key) }
        a.api.plan([.status(400, code: "invalid_request"), .none, .status(400, code: "invalid_request")])
        await a.sync()
        XCTAssertEqual(a.mutationCounts, [3, 1, 1, 1])
        XCTAssertEqual(a.texts(Kinds.list), ["a", "c"])
        XCTAssertEqual(a.records.failures.map(\.code), ["invalid"])
        XCTAssertEqual(a.records.failures.first?.record.key, "b")
        XCTAssertEqual(a.status, .idle)
    }

    func testAPlainPullThatGets400IsTriedAgainLater() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.api.plan([.status(400, code: "invalid_request")])
        await a.sync()
        XCTAssertEqual(a.status, .offline)
        await world.advance(by: 2)
        XCTAssertEqual(a.status, .idle)
    }

    func testA413HalvesTheRequestAndParksASingleMutation() async {
        let world = PondWorld()
        let a = world.phone(0)
        for key in ["a", "b", "c", "d"] { a.records.put(note(key), in: Kinds.list, key: key) }
        a.api.plan([.status(413, code: "")])
        await a.sync()
        XCTAssertEqual(a.mutationCounts, [4, 2, 2])
        XCTAssertEqual(world.server.seq, 4)

        a.records.put(note("e"), in: Kinds.list, key: "e")
        a.api.plan([.status(413, code: "too_large")])
        await a.sync()
        XCTAssertEqual(a.records.failures.map(\.code), ["too_large"])
        XCTAssertEqual(a.records.pendingCount, 0)
    }

    func testRefusalsDropNothingAndSayWhatTheShellMustDo() async {
        let cases: [(InMemoryRecordsAPI.Fault, SyncStatus)] = [
            (.status(401, code: "unauthorized"), .refused(.unauthorized)),
            (.status(403, code: "not_member"), .refused(.notMember)),
            (.status(403, code: "device_required"), .refused(.deviceRequired)),
        ]
        for (fault, status) in cases {
            let world = PondWorld()
            let a = world.phone(0)
            a.records.put(note("x"), in: Kinds.list, key: "k")
            a.api.plan([fault])
            await a.sync()
            XCTAssertEqual(a.status, status)
            XCTAssertEqual(a.records.pendingCount, 1, "nothing is dropped")
            XCTAssertEqual(a.records.status, status)

            // The shell fixes the session and hands over the new transport.
            await a.engine.setAPI(a.api)
            XCTAssertEqual(a.status, .waiting)
            await a.sync()
            XCTAssertEqual(a.status, .idle)
            XCTAssertEqual(world.server.seq, 1)
        }
    }

    func testEverythingElseBacksOffFromTwoSecondsToFiveMinutesUntilASuccess() async {
        let faults: [InMemoryRecordsAPI.Fault] = [
            .status(500, code: "internal"), .lostRequest, .status(404, code: "no_route"), .status(403, code: "forbidden"),
            .status(418, code: ""), .status(502, code: ""), .lostReply, .status(503, code: ""), .lostRequest, .lostRequest,
        ]
        let waits: [TimeInterval] = [2, 4, 8, 16, 32, 64, 128, 256, 300, 300]
        let world = PondWorld()
        let a = world.phone(0)
        a.api.plan(faults)
        await a.sync()
        var requests = 1
        for wait in waits {
            XCTAssertEqual(a.status, .offline)
            await world.advance(by: wait - 0.5)
            XCTAssertEqual(a.api.syncRequests.count, requests, "not before \(wait) s")
            await world.advance(by: 0.5)
            requests += 1
            XCTAssertEqual(a.api.syncRequests.count, requests, "after \(wait) s")
        }
        XCTAssertEqual(a.status, .idle, "the plan ran out: the last try worked")

        // A success starts the count again.
        a.isOffline = true
        await a.sync()
        let before = a.api.syncRequests.count
        await world.advance(by: 2)
        XCTAssertEqual(a.api.syncRequests.count, before + 1)
    }

    func testSyncIfDueWaitsOutABackoffAndSyncDoesNot() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.isOffline = true
        await a.sync()
        await a.engine.syncIfDue()
        XCTAssertEqual(a.api.syncRequests.count, 1)
        await a.sync()
        XCTAssertEqual(a.api.syncRequests.count, 2)
    }

    func testARateLimitStopsMutationsUntilTheNextHourWhilePullsGoOn() async {
        let world = PondWorld()
        world.server.limits.writeUnitsPerHour = 4
        let a = world.phone(0), b = world.phone(1)
        world.clock.tick(600)
        a.records.put(note("one"), in: Kinds.list, key: "one")
        a.records.put(note("two"), in: Kinds.list, key: "two")
        await world.settle()
        a.records.put(note("three"), in: Kinds.list, key: "three")
        await a.sync()

        // 12:10 plus the wait to 13:00 plus the random part: half of 60 s in this world.
        let until = Date(timeIntervalSince1970: 1_797_768_000 + 3_600 + 30)
        XCTAssertEqual(a.status, .rateLimited(until: until))
        XCTAssertEqual(a.records.pendingCount, 1)
        XCTAssertEqual(a.mutationCounts.suffix(2), [1, 0], "the refused push, then a plain pull")
        let refused = a.mutationCounts.count - 2

        // Until then no request carries a mutation: not a sync that is asked for, not a new
        // edit, not a timer, and not the app after it was closed and opened again.
        await a.sync()
        a.records.put(note("four"), in: Kinds.list, key: "four")
        await a.sync()
        await world.advance(by: 1_000)
        await a.sync()
        a.relaunch()
        XCTAssertEqual(a.status, .rateLimited(until: until), "the wait is on disk")
        await a.sync()
        await world.advance(by: 2_000 + 29)
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 2)
        XCTAssertGreaterThanOrEqual(a.mutationCounts.count - refused - 1, 6)
        XCTAssertEqual(Set(a.mutationCounts.dropFirst(refused + 1)), [0], "pulls only, all the way to the end of the wait")
        XCTAssertEqual(a.state.cursor, world.server.seq, "and the pulls did their work")

        // The first request after it carries what waited, without being asked: the phone that
        // was relaunched set its timer again.
        let before = a.mutationCounts.count
        await world.advance(by: 1)
        XCTAssertEqual(a.mutationCounts.dropFirst(before).first, 2)
        XCTAssertEqual(a.records.pendingCount, 0, "sent when the hour and the spread are over")
        XCTAssertEqual(a.status, .idle)
        await world.settle()
        XCTAssertEqual(b.texts(Kinds.list), ["four", "one", "three", "two"])
    }

    func testARateLimitFurtherAwayThanOneCanBeIsNotBelieved() async {
        let world = PondWorld()
        world.server.limits.writeUnitsPerHour = 2
        let a = world.phone(0)
        a.records.put(note("one"), in: Kinds.list, key: "one")
        await a.sync()
        a.records.put(note("two"), in: Kinds.list, key: "two")
        await a.sync()
        guard case .rateLimited = a.status else { return XCTFail("\(a.status)") }
        // The phone's clock was a day ahead when it was told to wait, and has been put right.
        world.clock.tick(-86_400)
        a.relaunch()
        await a.sync()
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(a.status, .idle)
    }

    // What a phone does while the server fails on its writes, and when it gives up on one edit,
    // is in RecordsWriteFailureTests.

    // MARK: 7.6 notify

    /// A world in which both phones have pulled everything once, so that what comes next is news.
    private func worldWithHistory() async -> PondWorld {
        let world = PondWorld()
        world.phone(0).records.put(note("history"), in: Kinds.list, key: "history")
        _ = world.phone(1)
        await world.settle()
        return world
    }

    func testARecordWithNotifyFromTheOtherMemberIsAnnouncedOnce() async {
        let world = await worldWithHistory()
        let a = world.phone(0), b = world.phone(1)
        let notify = Notify(title: "Theo", body: "added oat milk", link: "pond://grocery")
        a.records.put(note("oat milk"), in: Kinds.list, key: "k", notify: notify)
        a.records.put(note("quiet"), in: Kinds.list, key: "quiet")
        await world.settle()
        XCTAssertEqual(b.notices.map(\.notify), [notify])
        XCTAssertEqual(b.notices.first?.by, a.me)
        XCTAssertEqual(b.notices.first?.record, RecordID(collection: "test.list", owner: "", key: "k"))
        XCTAssertEqual(b.notices.first?.isSealed, false)
        XCTAssertTrue(a.notices.isEmpty, "not on the phone of the member who wrote it")

        await world.settle()
        b.relaunch()
        await world.settle()
        XCTAssertEqual(b.notices.count, 1)

        // A delete announces nothing; a new edit with notify is a new notice.
        world.clock.tick(1)
        a.records.put(note("oat milk, two"), in: Kinds.list, key: "k", notify: notify)
        a.records.delete(from: Kinds.list, key: "quiet")
        await world.settle()
        XCTAssertEqual(b.notices.count, 2)
        XCTAssertEqual(Set(b.notices.map(\.id)).count, 2)
    }

    func testASealedRecordIsAnnouncedAsATeaserAndNotAgainWhenItOpens() async {
        let world = await worldWithHistory()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("secret"), in: Kinds.sealed, key: "day", notify: Notify(title: "Theo", body: "answered", link: "l"))
        await world.settle()
        XCTAssertEqual(b.notices.map(\.isSealed), [true])

        // Posting their own sends the first record again, readable, with the same `at`.
        b.records.put(note("mine"), in: Kinds.sealed, key: "day")
        await world.settle()
        XCTAssertEqual(b.records.get(Kinds.sealed, key: "day", of: a.me)?.value?.text, "secret")
        XCTAssertEqual(b.notices.count, 1)
    }

    func testANewPhoneDoesNotAnnounceHistory() async {
        let world = await worldWithHistory()
        let a = world.phone(0)
        world.options.pageSize = 1
        for index in 0..<3 {
            a.records.put(note("n\(index)"), in: Kinds.list, key: "k\(index)", notify: Notify(title: "t", body: "b\(index)", link: "l"))
        }
        await a.sync()
        let ipad = world.secondPhone(for: 1)
        await ipad.sync()
        XCTAssertEqual(ipad.records.all(Kinds.list).count, 4)
        XCTAssertTrue(ipad.notices.isEmpty, "every page of a phone's first pull is history")

        world.clock.tick(1)
        a.records.put(note("news"), in: Kinds.list, key: "news", notify: Notify(title: "t", body: "news", link: "l"))
        await world.settle()
        XCTAssertEqual(ipad.notices.map(\.notify.body), ["news"])
    }

    private func notify(_ body: String) -> Notify { Notify(title: "t", body: body, link: "l") }

    /// Loses one of the phone's files of held records, so that its next launch cannot use what
    /// is on disk and starts over: nothing held, and a pull from 0.
    private func loseAFile(of phone: PondWorld.Phone) throws {
        let folder = phone.store.directory.appendingPathComponent("records").appendingPathComponent(phone.me.rawValue)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("test.list.json"))
    }

    /// The first record of a space is history like any other to a phone that has never pulled:
    /// it arrives in that phone's first pull. (Before the rule was "the phone's first pull",
    /// it was "a pull that started at 0", and this test pinned what that swallowed: see the
    /// next one.)
    func testTheFirstRecordOfASpaceIsNotAnnounced() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("first"), in: Kinds.list, key: "first", notify: notify("first"))
        await world.settle()
        XCTAssertEqual(b.texts(Kinds.list), ["first"])
        XCTAssertTrue(b.notices.isEmpty)
        a.records.put(note("second"), in: Kinds.list, key: "second", notify: notify("second"))
        await world.settle()
        XCTAssertEqual(b.notices.map(\.notify.body), ["second"])
    }

    /// In a space nobody has written to, a phone's cursor is still 0 after its first pull, so
    /// its next pull starts at 0 as well. It is not a first pull, and what it brings is news.
    func testTheFirstRecordOfASpaceIsAnnouncedToAPhoneThatHadPulledTheEmptySpace() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        await world.settle()
        XCTAssertEqual(b.state.cursor, 0)
        // That the phone has pulled everything once is on disk, not in the cursor.
        b.relaunch()
        a.records.put(note("first"), in: Kinds.list, key: "first", notify: notify("first"))
        await world.settle()
        XCTAssertEqual(b.notices.map(\.notify.body), ["first"])
    }

    func testAPhoneClosedOrStartedOverDuringItsFirstPullAnnouncesNothingOfIt() async throws {
        let world = await worldWithHistory()
        let a = world.phone(0)
        for index in 0..<3 {
            a.records.put(note("n\(index)"), in: Kinds.list, key: "k\(index)", notify: notify("b\(index)"))
        }
        await a.sync()
        // One record a page and one page a sync: the first pull of the new phone takes four.
        world.options.pageSize = 1
        world.options.requestsPerSync = 1
        let ipad = world.secondPhone(for: 1)
        await ipad.sync()
        ipad.relaunch()
        await ipad.sync()
        XCTAssertEqual(ipad.state.cursor, 2, "closed and opened in the middle, it goes on where it was")

        // Then its files are lost and it starts over, having heard of two of the four records.
        // The other two are newer than that, and still history: it has never had everything.
        try loseAFile(of: ipad)
        ipad.relaunch()
        XCTAssertEqual(ipad.state.cursor, 0)
        for _ in 0..<5 { await ipad.sync() }
        XCTAssertEqual(ipad.records.all(Kinds.list).count, 4)
        XCTAssertTrue(ipad.notices.isEmpty)

        world.clock.tick(1)
        a.records.put(note("news"), in: Kinds.list, key: "news", notify: notify("news"))
        await a.sync()
        await ipad.sync()
        XCTAssertEqual(ipad.notices.map(\.notify.body), ["news"])
    }

    func testWhatWasWrittenWhileTheAppWasDownIsAnnouncedOnceAfterALaunchThatStartsOver() async throws {
        let world = await worldWithHistory()
        let a = world.phone(0), b = world.phone(1)
        // b's app is closed. The other member writes, and b's next launch cannot use its files.
        world.clock.tick(1)
        a.records.put(note("while down"), in: Kinds.list, key: "down", notify: notify("while down"))
        await a.sync()
        try loseAFile(of: b)
        b.relaunch()
        XCTAssertEqual(b.state.cursor, 0, "the launch starts over")
        await b.sync()
        XCTAssertEqual(b.texts(Kinds.list), ["while down", "history"])
        XCTAssertEqual(b.notices.map(\.notify.body), ["while down"], "a pull from 0, and still news: the phone had not heard of it")

        // Once: not with the next sync, and not when the phone starts over again.
        await world.settle()
        try loseAFile(of: b)
        b.relaunch()
        XCTAssertEqual(b.state.cursor, 0)
        await world.settle()
        XCTAssertEqual(b.texts(Kinds.list), ["while down", "history"])
        XCTAssertEqual(b.notices.map(\.notify.body), ["while down"])
    }

    func testWhatThePhoneAlreadyHadIsNotAnnouncedAgainAfterItStartsOver() async throws {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        // One record arrives in b's first pull and is never announced; one is announced later.
        a.records.put(note("history"), in: Kinds.list, key: "history", notify: notify("history"))
        await world.settle()
        world.clock.tick(1)
        a.records.put(note("announced"), in: Kinds.list, key: "announced", notify: notify("announced"))
        await world.settle()
        XCTAssertEqual(b.notices.map(\.notify.body), ["announced"])

        try loseAFile(of: b)
        b.relaunch()
        XCTAssertEqual(b.state.cursor, 0)
        await world.settle()
        XCTAssertEqual(b.records.all(Kinds.list).count, 2, "it has both again")
        XCTAssertEqual(b.notices.map(\.notify.body), ["announced"], "neither the one it had announced nor the one it never did")

        // The pull has ended, and what comes next is news as before.
        world.clock.tick(1)
        a.records.put(note("news"), in: Kinds.list, key: "news", notify: notify("news"))
        await world.settle()
        XCTAssertEqual(b.notices.map(\.notify.body), ["announced", "news"])
    }

    func testAPhoneClosedOrStartedOverAgainWhilePullingEverythingAgainStillKnowsWhatIsNews() async throws {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        // Two records b gets in its first pull, so no notice of them was ever made or noted.
        a.records.put(note("old 1"), in: Kinds.list, key: "k1", notify: notify("old 1"))
        a.records.put(note("old 2"), in: Kinds.list, key: "k2", notify: notify("old 2"))
        await world.settle()
        world.clock.tick(1)
        a.records.put(note("new"), in: Kinds.list, key: "k3", notify: notify("new"))
        await a.sync()

        // b starts over, having heard of two records, and pulls one record a sync. It is
        // closed after the first.
        world.options.pageSize = 1
        world.options.requestsPerSync = 1
        try loseAFile(of: b)
        b.relaunch()
        await b.sync()
        b.relaunch()
        XCTAssertEqual(b.state.cursor, 1, "it goes on with the second page")
        XCTAssertEqual(b.state.heardBefore, 2, "how far it had heard before it started over is on disk")

        // Then it starts over a second time, now holding one record. It had still heard of two.
        try loseAFile(of: b)
        b.relaunch()
        XCTAssertEqual(b.state.cursor, 0)
        await b.sync()
        await b.sync()
        XCTAssertTrue(b.notices.isEmpty, "the second record is no news for having been dropped twice")
        await b.sync()
        XCTAssertEqual(b.records.all(Kinds.list).count, 3)
        XCTAssertEqual(b.notices.map(\.notify.body), ["new"])
        XCTAssertNil(b.state.heardBefore, "the pull has ended")
    }

    func testWhatAPhoneHadPulledIsNotNewsBecauseItsDiskCouldNotKeepIt() async {
        // First only one of the two files cannot be written, so the next launch finds a file
        // newer than its cursor and starts over. Then neither can, so the next launch finds a
        // cursor of 0 and no files, and has nothing to start over from.
        for failing: Set<String> in [["test.own"], ["test.list", "test.own"]] {
            let world = PondWorld()
            let a = world.phone(0), b = world.phone(1)
            a.records.put(note("history"), in: Kinds.list, key: "k", notify: notify("history"))
            a.records.put(note("a's"), in: Kinds.own, key: "k", notify: notify("a's"))
            await a.sync()

            // b's first pull. In memory it has everything; on disk its cursor stays at 0.
            let disk = b.breakableDisk()
            disk.fail(failing)
            await b.sync()
            XCTAssertEqual(b.state.cursor, 2)
            XCTAssertTrue(b.notices.isEmpty)
            disk.fail([])
            b.relaunch()
            XCTAssertEqual(b.state.cursor, 0, "failing: \(failing.sorted())")
            XCTAssertTrue(b.state.held.isEmpty)

            // The pull from 0 brings both records again. They were history the first time.
            await world.settle()
            XCTAssertEqual(b.state.held.count, 2)
            XCTAssertTrue(b.notices.isEmpty, "failing: \(failing.sorted())")

            world.clock.tick(1)
            a.records.put(note("news"), in: Kinds.list, key: "news", notify: notify("news"))
            await world.settle()
            XCTAssertEqual(b.notices.map(\.notify.body), ["news"])
        }
    }

    func testAResetAnnouncesOnlyWhatIsNewerThanThePhoneHadHeardOf() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("kept"), in: Kinds.list, key: "kept", notify: notify("kept"))
        await world.settle()
        let backup = world.server.snapshot()
        world.clock.tick(1)
        a.records.put(note("lost"), in: Kinds.list, key: "lost", notify: notify("lost"))
        await world.settle()
        XCTAssertEqual(b.notices.map(\.notify.body), ["lost"])
        XCTAssertEqual(b.state.mark, 2)

        // The server's data is put back. b is told to start over, and loses its network before
        // the pull from 0 that follows.
        world.server.restore(backup)
        b.api.plan([.none, .lostRequest])
        await b.sync()
        XCTAssertEqual(b.state.cursor, 0)
        XCTAssertTrue(b.state.held.isEmpty)

        // The other phone starts over too and writes on, past what b had heard of.
        await a.sync()
        world.clock.tick(1)
        a.records.put(note("second"), in: Kinds.list, key: "second", notify: notify("second"))
        a.records.put(note("third"), in: Kinds.list, key: "third", notify: notify("third"))
        await a.sync()
        XCTAssertEqual(world.server.seq, 3)

        // "kept" (seq 1) b had, without ever announcing it. "second" has the number "lost" had
        // (2), and b cannot tell it from what it had heard of: it is left out, because history
        // announced as news is worse than one notice missed. "third" (3) is news.
        await b.sync()
        XCTAssertEqual(b.records.all(Kinds.list).count, 3)
        XCTAssertEqual(b.notices.map(\.notify.body), ["lost", "third"])
    }

    func testAfterAResetAndItsPullThePhoneAnnouncesAsBefore() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("kept"), in: Kinds.list, key: "kept", notify: notify("kept"))
        await world.settle()
        let backup = world.server.snapshot()
        world.clock.tick(1)
        a.records.put(note("lost 1"), in: Kinds.list, key: "lost1", notify: notify("lost 1"))
        a.records.put(note("lost 2"), in: Kinds.list, key: "lost2", notify: notify("lost 2"))
        await world.settle()
        XCTAssertEqual(b.notices.count, 2)
        XCTAssertEqual(b.state.mark, 3)

        // Both phones start over and pull what the restored server has: nothing to announce.
        world.server.restore(backup)
        await world.settle()
        XCTAssertEqual(b.state.cursor, 1)
        XCTAssertEqual(b.notices.count, 2)

        // What is written now gets a number b had heard of before the reset (2). That was
        // another history: once the pull after the reset has ended, the delta is news again.
        world.clock.tick(1)
        a.records.put(note("after"), in: Kinds.list, key: "after", notify: notify("after"))
        await world.settle()
        XCTAssertEqual(world.server.seq, 2)
        XCTAssertEqual(b.notices.map(\.notify.body), ["lost 1", "lost 2", "after"])
    }

    func testARecordInAResultIsNotAnnounced() async {
        let world = await worldWithHistory()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("first"), in: Kinds.once, key: "k", notify: Notify(title: "t", body: "first", link: "l"))
        await a.sync()
        // b's put loses; the winner comes back in the result and then in the delta of the same reply.
        b.records.put(note("second"), in: Kinds.once, key: "k")
        await b.sync()
        XCTAssertEqual(b.records.failures.map(\.kind), [.conflict])
        XCTAssertEqual(b.notices.map(\.notify.body), ["first"], "announced because it is also in the delta, and once")
    }

    /// A record the phone was sent only in a result has not come through the delta, so it has
    /// not been announced. A phone that starts over before the delta brings it still owes the
    /// notice: what it had heard through the delta is its cursor, not the newest thing it held.
    func testARecordKnownOnlyFromAResultIsStillAnnouncedAfterThePhoneStartsOver() async throws {
        let world = await worldWithHistory()
        let a = world.phone(0), b = world.phone(1)
        world.clock.tick(1)
        a.records.put(note("listed"), in: Kinds.list, key: "listed", notify: notify("listed"))
        a.records.put(note("theirs"), in: Kinds.once, key: "k", notify: notify("theirs"))
        await a.sync()

        // One record a page and one page a sync. b's put of the record written once loses: the
        // result carries the winner (seq 3), and the delta of that reply ends at "listed" (2).
        world.options.pageSize = 1
        world.options.requestsPerSync = 1
        b.relaunch()
        b.records.put(note("mine"), in: Kinds.once, key: "k")
        await b.sync()
        XCTAssertEqual(b.records.failures.map(\.kind), [.conflict])
        XCTAssertEqual(b.records.get(Kinds.once, key: "k")?.value?.text, "theirs", "held, from the result")
        XCTAssertEqual(b.state.cursor, 2)
        XCTAssertEqual(b.state.mark, 3)
        XCTAssertEqual(b.notices.map(\.notify.body), ["listed"])

        // b starts over before the next page. The winner is above what the delta had brought.
        try loseAFile(of: b)
        b.relaunch()
        XCTAssertEqual(b.state.cursor, 0)
        XCTAssertEqual(b.state.heardBefore, 2, "how far the delta had brought it, not the newest record it held")
        for _ in 0..<3 { await b.sync() }
        XCTAssertEqual(b.state.cursor, 3)
        XCTAssertEqual(b.notices.map(\.notify.body), ["listed", "theirs"], "\"history\" and \"listed\" it had; the winner is news")

        // Once: not when the phone starts over again, with the winner behind its cursor now.
        try loseAFile(of: b)
        b.relaunch()
        XCTAssertEqual(b.state.heardBefore, 3)
        await world.settle()
        XCTAssertEqual(b.notices.map(\.notify.body), ["listed", "theirs"])
    }

    /// The same number decides after a launch that goes on from a cursor on disk that is behind
    /// the one the phone had. That a result once told the phone of something newer still does
    /// not make up for it: what the delta brought after that cursor was saved comes again.
    func testWhatAPhoneHadPulledIsNotNewsThoughAResultHadToldItOfSomethingNewer() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("old 1"), in: Kinds.list, key: "k1", notify: notify("old 1"))
        a.records.put(note("old 2"), in: Kinds.list, key: "k2", notify: notify("old 2"))
        a.records.put(note("theirs"), in: Kinds.once, key: "k", notify: notify("theirs"))
        await a.sync()

        // A new phone, one record a page and one page a sync. Its first request carries a put
        // that loses, so the files of that reply are as new as the winner (3), with a cursor of 1.
        world.options.pageSize = 1
        world.options.requestsPerSync = 1
        let ipad = world.secondPhone(for: 1)
        let disk = ipad.breakableDisk()
        ipad.records.put(note("mine"), in: Kinds.once, key: "k")
        await ipad.sync()
        XCTAssertEqual(ipad.state.cursor, 1)
        XCTAssertEqual(ipad.state.mark, 3)

        // The rest of its first pull it cannot keep: the list's file is not written, and the
        // cursor on disk stays at 1.
        disk.fail(["test.list"])
        await ipad.sync()
        await ipad.sync()
        XCTAssertEqual(ipad.state.cursor, 3)
        XCTAssertTrue(ipad.state.hasPulledEverything)
        XCTAssertTrue(ipad.notices.isEmpty)
        disk.fail([])
        ipad.relaunch()
        XCTAssertEqual(ipad.state.cursor, 1, "it goes on from the cursor its files stand for")
        XCTAssertEqual(ipad.state.held.count, 2, "and uses them")

        // The pull from 1 brings "old 2" and the winner again. They were history the first time.
        for _ in 0..<3 { await ipad.sync() }
        XCTAssertEqual(ipad.state.cursor, 3)
        XCTAssertEqual(ipad.state.held.count, 3)
        XCTAssertTrue(ipad.notices.isEmpty)

        world.clock.tick(1)
        a.records.put(note("news"), in: Kinds.list, key: "news", notify: notify("news"))
        await a.sync()
        await ipad.sync()
        XCTAssertEqual(ipad.notices.map(\.notify.body), ["news"])
    }

    // MARK: 7.7 minBuild

    func testABuildOlderThanMinBuildKeepsItsEditsAndKeepsPulling() async {
        let world = PondWorld(build: 100)
        let a = world.phone(0), b = world.phone(1)
        await a.sync()
        XCTAssertEqual(a.status, .idle)
        world.server.minBuild = 101
        await a.sync()
        XCTAssertEqual(a.status, .needsUpdate)

        a.records.put(note("kept"), in: Kinds.list, key: "kept")
        world.server.minBuild = 0
        b.records.put(note("theirs"), in: Kinds.list, key: "theirs")
        world.server.minBuild = 101
        await b.sync()
        await a.sync()
        XCTAssertEqual(a.mutationCounts.last, 0, "no mutations")
        XCTAssertEqual(a.records.pendingCount, 1, "the outbox is kept")
        XCTAssertEqual(a.texts(Kinds.list), ["kept", "theirs"], "it keeps pulling")

        a.relaunch()
        XCTAssertEqual(a.status, .needsUpdate, "known again after a relaunch, before any reply")

        // The updated build sends what the old one kept.
        let updated = RecordSync(api: a.api, store: a.store, space: world.space, me: a.me, build: 101, clock: { world.clock.now })
        await updated.sync()
        XCTAssertTrue(updated.snapshot().state.outbox.isEmpty)
        XCTAssertEqual(updated.snapshot().status(at: world.clock.now), .idle)
    }

    // MARK: 7.8 Mixed builds

    private struct NewerNote: Codable, Equatable, Sendable {
        var text: String
        var count: Int?
        var mood: String?
    }

    func testAnOlderBuildKeepsTheFieldsANewerOneAdded() async {
        let newer = RecordCollection<NewerNote>("test.list")
        let world = PondWorld()
        let old = world.phone(0), new = world.phone(1)
        new.records.put(NewerNote(text: "hello", count: 3, mood: "happy"), in: newer, key: "k")
        await world.settle()

        world.clock.tick(1)
        old.records.update(in: Kinds.list, key: "k") { $0.text = "hello again" }
        await world.settle()
        XCTAssertEqual(new.records.get(newer, key: "k")?.value, NewerNote(text: "hello again", count: 3, mood: "happy"))

        // A field the old build does know is its to clear.
        world.clock.tick(1)
        old.records.update(in: Kinds.list, key: "k") { $0.count = nil }
        await world.settle()
        XCTAssertEqual(new.records.get(newer, key: "k")?.value, NewerNote(text: "hello again", count: nil, mood: "happy"))
        XCTAssertNil(new.state.held.values.first?.value?["count"])

        // Two edits in a row before any sync keep them too.
        world.clock.tick(1)
        old.records.put(Note(text: "one"), in: Kinds.list, key: "k")
        old.records.put(Note(text: "two"), in: Kinds.list, key: "k")
        await world.settle()
        XCTAssertEqual(new.records.get(newer, key: "k")?.value, NewerNote(text: "two", count: nil, mood: "happy"))
    }

    func testEveryValueCarriesItsVersion() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        a.records.put(note("y"), in: RecordCollection<Note>("test.versioned", version: 3), key: "k")
        await a.sync()
        XCTAssertEqual(Set(a.state.held.values.map { $0.value?["v"] }), [1, 3])
    }

    func testARecordWithAHigherVersionIsPresentUnreadableAndNeverWritten() async {
        let breaking = RecordCollection<NewerNote>("test.list", version: 2)
        let world = PondWorld()
        let old = world.phone(0), new = world.phone(1)
        new.records.put(NewerNote(text: "v2"), in: breaking, key: "k")
        await world.settle()

        let seen = old.records.get(Kinds.list, key: "k")
        XCTAssertNotNil(seen)
        XCTAssertNil(seen?.value)
        XCTAssertEqual(seen?.needsUpdate, true)
        XCTAssertEqual(seen?.isSealed, false)

        XCTAssertFalse(old.records.put(note("clobber"), in: Kinds.list, key: "k"))
        XCTAssertFalse(old.records.update(in: Kinds.list, key: "k") { $0.text = "clobber" })
        XCTAssertFalse(old.records.delete(from: Kinds.list, key: "k"))
        XCTAssertTrue(old.state.outbox.isEmpty)
        XCTAssertEqual(old.records.failures.map(\.code), ["needs_update"], "one failure per record, the newest")
        XCTAssertEqual(new.records.get(breaking, key: "k")?.value?.text, "v2")
        XCTAssertEqual(new.records.get(breaking, key: "k")?.needsUpdate, false)
    }

    // MARK: Status and hurry

    func testStatusFollowsTheOutbox() async {
        let world = PondWorld()
        let a = world.phone(0)
        XCTAssertEqual(a.records.status, .idle)
        XCTAssertNil(a.records.lastSyncedAt)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        XCTAssertEqual(a.records.status, .waiting)
        XCTAssertEqual(a.records.pendingCount, 1)
        await a.sync()
        XCTAssertEqual(a.records.status, .idle)
        XCTAssertEqual(a.records.lastSyncedAt, world.clock.now)
        a.isOffline = true
        a.records.put(note("y"), in: Kinds.list, key: "k")
        await a.sync()
        XCTAssertEqual(a.records.status, .offline)
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "y")
    }

    func testTheServersClockIsKeptFromItsLastReplyWhateverThePhonesClockSays() async {
        let world = PondWorld()
        let a = world.phone(0)
        // The phone's clock runs three days ahead of the server's.
        let engine = RecordSync(api: a.api, store: a.store, space: world.space, me: a.me, build: 100, clock: { world.clock.now.addingTimeInterval(3 * 86_400) })
        XCTAssertNil(engine.snapshot().serverTime, "nothing heard yet")
        await engine.sync()
        XCTAssertEqual(engine.snapshot().serverTime, world.clock.now)
        await world.advance(by: 60)
        await engine.sync()
        XCTAssertEqual(engine.snapshot().serverTime, world.clock.now, "from the newest reply")
        XCTAssertEqual(engine.snapshot().lastSyncedAt, world.clock.now.addingTimeInterval(3 * 86_400), "the phone's own clock")
        await a.sync()
        XCTAssertEqual(a.records.serverTime, world.clock.now)
    }

    func testHurrySyncsEveryFiveSecondsForTwoMinutes() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        b.records.hurry()
        XCTAssertTrue(b.records.isHurrying)
        await world.advance(by: 0)
        XCTAssertEqual(b.api.syncRequests.count, 1, "at once")

        a.records.put(note("answer"), in: Kinds.list, key: "k")
        await a.sync()
        await world.advance(by: 4.9)
        XCTAssertTrue(b.state.collections.isEmpty)
        await world.advance(by: 0.1)
        XCTAssertEqual(b.state.collections, ["test.list"], "the waiting phone has it within 5 s")

        await world.advance(by: 300)
        XCTAssertEqual(b.api.syncRequests.count, 24, "at 0, 5, … 115 s, and then it stops")
        XCTAssertFalse(b.records.isHurrying)

        // Asking again starts the two minutes afresh; relax ends them.
        b.records.hurry()
        await world.advance(by: 100)
        b.records.hurry()
        await world.advance(by: 100)
        XCTAssertEqual(b.api.syncRequests.count, 24 + 41)
        b.records.relax()
        XCTAssertFalse(b.records.isHurrying)
        await world.advance(by: 100)
        XCTAssertEqual(b.api.syncRequests.count, 24 + 41)
    }

    func testTheEndOfHurryIsAnEventSoThatAViewIsDrawnAgain() async {
        let world = PondWorld()
        let b = world.phone(1)
        let events = b.records.changes()
        b.records.hurry()
        await world.advance(by: 119.9)
        XCTAssertTrue(b.records.isHurrying)
        await next(events, "the ticks so far")
        // Nothing has happened since. The tick at 120 s finds the two minutes over and syncs
        // no more; the event is what tells a view that `isHurrying` turned false.
        let requests = b.api.syncRequests.count
        await world.advance(by: 0.2)
        XCTAssertFalse(b.records.isHurrying)
        XCTAssertEqual(b.api.syncRequests.count, requests)
        await next(events, "the end of hurry")

        b.engine.hurry()
        await next(events, "hurry beginning")
        await world.advance(by: 1)
        await next(events, "its first sync")
        b.engine.relax()
        await next(events, "relax")
    }

    /// Waits for the next event of a stream of changes, and fails when none comes.
    private func next(_ events: AsyncStream<Void>, _ what: String, file: StaticString = #filePath, line: UInt = #line) async {
        let seen = Flag()
        Task {
            var iterator = events.makeAsyncIterator()
            _ = await iterator.next()
            seen.set()
        }
        await eventually("an event for \(what)", file: file, line: line) { seen.isSet }
    }

    func testHurryKeepsToTheWaitsOfAFailingSync() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.isOffline = true
        a.records.hurry()
        await world.advance(by: 120)
        // Not one request per tick (that would be 24): the tries at 0, 2, 6, 14, 30 and 62 s.
        XCTAssertEqual(a.api.syncRequests.count, 6)
        XCTAssertEqual(a.status, .offline)
        a.isOffline = false
        await world.advance(by: 6)
        XCTAssertEqual(a.api.syncRequests.count, 7, "the try that was due at 126 s")
        XCTAssertEqual(a.status, .idle)
    }

    func testAutoSyncSendsAnEditWithoutBeingAsked() async {
        let world = PondWorld()
        let a = world.phone(0)
        let records = Records(a.engine, autoSync: true)
        records.put(note("x"), in: Kinds.list, key: "k")
        await eventually("the edit reaches the server") { world.server.seq == 1 }
        await eventually("the facade hears of it") { records.pendingCount == 0 }
        XCTAssertEqual(records.get(Kinds.list, key: "k")?.isPending, false)
    }

    func testUpdateStartsFromTheDefaultOnlyWhenThereIsNoRecord() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        XCTAssertFalse(a.records.update(in: Kinds.list, key: "k") { $0.count = 1 }, "nothing to change and nothing to start from")
        XCTAssertNil(a.records.get(Kinds.list, key: "k"))

        XCTAssertTrue(a.records.update(in: Kinds.list, key: "k", default: Note(text: "new", count: 0)) { $0.count = ($0.count ?? 0) + 1 })
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value, Note(text: "new", count: 1))
        XCTAssertTrue(a.records.update(in: Kinds.list, key: "k", default: Note(text: "unused", count: 100)) { $0.count = ($0.count ?? 0) + 1 })
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value, Note(text: "new", count: 2), "a record that exists is the one changed")

        // A record that is there and cannot be read is never replaced by the default.
        b.records.put(note("hidden"), in: Kinds.sealed, key: "day")
        await world.settle()
        XCTAssertEqual(a.records.get(Kinds.sealed, key: "day", of: b.me)?.isSealed, true)
        let newer = RecordCollection<Note>("test.list", version: 2)
        b.records.put(note("from a newer build"), in: newer, key: "v2")
        await world.settle()
        XCTAssertEqual(a.records.get(Kinds.list, key: "v2")?.needsUpdate, true)
        XCTAssertFalse(a.records.update(in: Kinds.list, key: "v2", default: note("mine")) { $0.count = 1 })
        XCTAssertEqual(a.records.pendingCount, 0)

        // The same for a value of this version that this build's type cannot read.
        struct Other: Codable, Sendable { var number: Int }
        b.records.put(Other(number: 7), in: RecordCollection<Other>("test.list"), key: "odd")
        await world.settle()
        XCTAssertNotNil(a.records.get(Kinds.list, key: "odd"))
        XCTAssertNil(a.records.get(Kinds.list, key: "odd")?.value)
        XCTAssertFalse(a.records.update(in: Kinds.list, key: "odd", default: note("mine")) { $0.count = 1 })
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertTrue(a.records.failures.isEmpty)
    }

    func testRetrySendsAFailedEditAgainAsANewOne() async throws {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("old"), in: Kinds.list, key: "k")
        await world.settle()

        // B edits offline, A edits later and syncs first; B's reply is lost, so B's edit
        // reaches the server late, twice, and loses to A's newer one.
        b.records.put(note("b's"), in: Kinds.list, key: "k")
        world.clock.tick(10)
        a.records.put(note("a's"), in: Kinds.list, key: "k")
        await a.sync()
        await b.sync()
        let failure = try XCTUnwrap(b.records.failures.first)
        XCTAssertEqual(failure.kind, .conflict)
        XCTAssertEqual(b.records.get(Kinds.list, key: "k")?.value?.text, "a's")

        // "Use mine": the same value, made now, under a new id.
        world.clock.tick(10)
        XCTAssertTrue(b.records.retry(failure))
        XCTAssertTrue(b.records.failures.isEmpty)
        XCTAssertEqual(b.state.outbox.map(\.editedAt), [world.clock.now])
        XCTAssertNotEqual(b.state.outbox.first?.id, failure.id)
        XCTAssertEqual(b.records.get(Kinds.list, key: "k")?.value?.text, "b's")
        XCTAssertFalse(b.records.retry(failure), "it is gone")
        await world.settle()
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "b's")
    }

    func testRetryRefusesWhatCannotBeSentAsItIs() async throws {
        var options = RecordSyncOptions()
        options.mutationsPerRequest = 1
        let world = PondWorld(options: options)
        let a = world.phone(0), b = world.phone(1)

        // Refused on the phone before it had a value.
        XCTAssertFalse(a.records.put(Note(text: String(repeating: "x", count: 70_000)), in: Kinds.list, key: "big"))
        let tooLarge = try XCTUnwrap(a.records.failures.first)
        XCTAssertNil(tooLarge.entry.value)
        XCTAssertFalse(a.records.retry(tooLarge))
        XCTAssertEqual(a.records.failures.count, 1, "nothing changed")
        XCTAssertEqual(a.records.pendingCount, 0)

        // The member has edited the record since: that edit is what counts.
        a.records.put(note("first"), in: Kinds.once, key: "k")
        await a.sync()
        let script = await b.script()
        b.records.put(note("second"), in: Kinds.once, key: "k")
        b.records.put(note("third"), in: Kinds.once, key: "k")
        script.fail { request in request.mutations.contains { $0.value?["text"] == "third" } ? .transport("offline") : nil }
        await b.sync()
        let second = try XCTUnwrap(b.records.failures.first)
        XCTAssertEqual(second.entry.value?["text"], "second", "it lost to the first")
        XCTAssertEqual(b.state.outbox.map { $0.value?["text"] }, ["third"], "and a newer edit of the record is waiting")
        XCTAssertFalse(b.records.retry(second))
        XCTAssertEqual(b.records.failures.count, 1)
        XCTAssertEqual(b.state.outbox.count, 1)

        // A new edit of a record clears its failure.
        b.records.put(note("fourth"), in: Kinds.once, key: "k")
        XCTAssertTrue(b.records.failures.isEmpty)
        XCTAssertFalse(b.records.retry(second), "it is gone")
    }

    func testCallersThatArriveDuringASyncShareTheOneThatFollows() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        a.records.put(note("first"), in: Kinds.list, key: "first")
        a.api.hold()
        let first = Task { await a.sync() }
        await eventually("the first request is on its way") { a.api.heldRequests == 1 }

        // Thirty edits while it is, each followed by what `autoSync` does.
        var waiting: [Task<Void, Never>] = []
        for index in 0..<30 {
            a.records.put(note("n\(index)"), in: Kinds.list, key: "n\(index)")
            waiting.append(Task { [engine = a.engine] in await engine.syncIfDue() })
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
        a.api.release()
        await first.value
        for task in waiting { await task.value }

        XCTAssertEqual(world.server.seq, 31, "every caller's edit was sent by the time its call returned")
        XCTAssertEqual(a.state.outbox.count, 0)
        XCTAssertEqual(script.mostSyncRequestsInFlight, 1)
        XCTAssertLessThanOrEqual(script.syncRequests.count, 6, "not one sync per caller: \(script.mutationCounts)")
    }

    func testASyncAskedForBehindOneThatFailsGoesAllTheSameAndOneThatIsOnlyDueWaits() async {
        for forced in [true, false] {
            let world = PondWorld()
            let a = world.phone(0)
            a.records.put(note("x"), in: Kinds.list, key: "k")
            a.api.plan([.lostRequest])
            a.api.hold()
            let first = Task { await a.sync() }
            await eventually("the first request is on its way") { a.api.heldRequests == 1 }
            let second = Task { [engine = a.engine] in
                if forced { await engine.sync() } else { await engine.syncIfDue() }
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
            a.api.release()
            await first.value
            await second.value
            // The first failed and set a wait of 2 s. `sync()` does not keep to it; `syncIfDue()` does.
            XCTAssertEqual(a.api.syncRequests.count, forced ? 2 : 1)
            XCTAssertEqual(a.status, forced ? .idle : .offline)
            XCTAssertEqual(world.server.seq, forced ? 1 : 0)
        }
    }

    func testManyCallersAtOnceNeverHaveTwoRequestsOnTheirWayAndMissNoEdit() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        let tasks: [Task<Void, Never>] = (0..<60).map { index in
            Task { @MainActor in
                a.records.put(Note(text: "n\(index)"), in: Kinds.list, key: "n\(index)")
                switch index % 3 {
                case 0: await a.engine.sync()
                case 1: await a.engine.syncIfDue()
                default:
                    a.engine.hurry()
                    await a.engine.sync()
                }
            }
        }
        for task in tasks { await task.value }
        a.engine.relax()
        XCTAssertEqual(world.server.seq, 60)
        XCTAssertEqual(a.state.outbox.count, 0)
        XCTAssertEqual(script.mostSyncRequestsInFlight, 1)
    }

    func testChangesAreAnnouncedToCodeThatIsNotAView() async {
        let world = PondWorld()
        let a = world.phone(0)
        var iterator = a.records.changes().makeAsyncIterator()
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await iterator.next()
        XCTAssertEqual(a.records.pendingCount, 1)
    }
}
