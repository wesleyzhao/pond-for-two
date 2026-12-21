import XCTest
@testable import PondCore

/// What a phone keeps is on disk: quitting the app, or the phone dying mid-sync, loses nothing.
@MainActor
final class RecordsPersistenceTests: XCTestCase {
    private func note(_ text: String) -> Note { Note(text: text) }

    private func folder(_ phone: PondWorld.Phone) -> URL {
        phone.store.directory.appendingPathComponent("records").appendingPathComponent(phone.me.rawValue)
    }

    func testTheOutboxSurvivesARelaunch() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.isOffline = true
        a.records.put(note("typed in a tunnel"), in: Kinds.list, key: "k", notify: Notify(title: "t", body: "b", link: "l"))
        a.records.delete(from: Kinds.own, key: "gone")
        let before = a.state.outbox
        await a.sync()

        a.relaunch()
        XCTAssertEqual(a.state.outbox, before, "the same entries, ids and times")
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "typed in a tunnel")
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.isPending, true)

        a.isOffline = false
        await world.settle()
        XCTAssertEqual(world.phone(1).texts(Kinds.list), ["typed in a tunnel"])
        XCTAssertEqual(world.server.syncCalls.filter { $0.status == 200 }.flatMap(\.mutationIDs), before.map(\.id))
    }

    func testTheCursorAndTheHeldRecordsSurviveARelaunch() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        for index in 0..<5 { b.records.put(note("n\(index)"), in: Kinds.list, key: "k\(index)") }
        b.records.put(note("b's"), in: Kinds.sealed, key: "day")
        await world.settle()
        let held = a.state.held
        XCTAssertEqual(held.count, 6)

        a.relaunch()
        a.isOffline = true
        XCTAssertEqual(a.state.cursor, 6)
        XCTAssertEqual(a.state.held, held, "readable with no network, the sealed stub included")
        XCTAssertEqual(a.records.all(Kinds.list).count, 5)
        XCTAssertEqual(a.records.get(Kinds.sealed, key: "day", of: b.me)?.isSealed, true)

        a.isOffline = false
        await a.sync()
        XCTAssertEqual(a.api.syncRequests.last?.since, 6, "it asks for what is new, not for everything")
    }

    func testAnEditWhoseAnswerWasLostBeforeARelaunchIsStillWrittenOnce() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        let id = a.state.outbox[0].id
        a.dropNextReply()
        await a.sync()
        a.relaunch()
        XCTAssertEqual(a.state.outbox.map(\.id), [id])
        await a.sync()
        XCTAssertEqual(world.server.seq, 1)
        XCTAssertEqual(a.records.pendingCount, 0)
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.isPending, false)
        XCTAssertTrue(a.records.failures.isEmpty)
    }

    func testFailuresAndNoticesAlreadyShownSurviveARelaunch() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("history"), in: Kinds.list, key: "h")
        await world.settle()
        a.records.put(note("first"), in: Kinds.once, key: "k", notify: Notify(title: "t", body: "b", link: "l"))
        await a.sync()
        b.records.put(note("second"), in: Kinds.once, key: "k")
        await b.sync()
        XCTAssertEqual(b.notices.count, 1)
        let failures = b.records.failures
        XCTAssertEqual(failures.map(\.kind), [.conflict])

        b.relaunch()
        XCTAssertEqual(b.records.failures, failures)
        XCTAssertEqual(b.state.noticed.count, 1)
        if let first = failures.first { b.records.dismiss(first) }
        b.relaunch()
        XCTAssertTrue(b.records.failures.isEmpty)
    }

    func testAPhotoWaitingToBeUploadedSurvivesARelaunch() async {
        let world = PondWorld()
        let a = world.phone(0)
        let photo = Attachment(data: Data(repeating: 3, count: 2_000), contentType: "image/heic")
        a.isOffline = true
        a.records.put(note(photo.id), in: Kinds.list, key: "k", attachments: [photo])
        a.relaunch()
        let shown = try? await a.records.media(photo.id)
        XCTAssertEqual(shown?.data, photo.data, "shown from the phone while it waits")
        a.isOffline = false
        await world.settle()
        XCTAssertEqual(world.server.mediaIDs, [photo.id])
        let fetched = try? await world.phone(1).records.media(photo.id)
        XCTAssertEqual(fetched, MediaObject(data: photo.data, contentType: "image/heic"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder(a).appendingPathComponent("_up-\(photo.id).json").path))
    }

    func testAResetRebuildsWhatIsOnDisk() async throws {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("kept"), in: Kinds.list, key: "kept")
        a.records.put(note("mine"), in: Kinds.own, key: "mine")
        await world.settle()
        let backup = world.server.snapshot()
        b.records.put(note("lost"), in: Kinds.list, key: "lost")
        b.records.put(note("lost too"), in: Kinds.once, key: "lost")
        b.records.delete(from: Kinds.list, key: "kept")
        await world.settle()
        XCTAssertEqual(a.state.collections, ["test.list", "test.once", "test.own"])

        world.server.restore(backup)
        a.isOffline = true
        a.records.put(note("after"), in: Kinds.own, key: "after")
        a.isOffline = false
        await a.sync()
        let truth = try world.server.everything(for: a.me)
        XCTAssertEqual(a.state.held, truth)
        XCTAssertEqual(a.state.collections, ["test.list", "test.own"])
        // The mark starts again with the history: the old one was higher than this counter.
        XCTAssertEqual(a.state.mark, world.server.seq)
        XCTAssertEqual(Store(directory: folder(a)).load(Store.Document<RecordsState.SyncDocument>.recordsSync)?.mark, world.server.seq)

        // And that is what the next launch starts from, with no network.
        a.relaunch()
        a.isOffline = true
        XCTAssertEqual(a.state.held, truth)
        XCTAssertEqual(a.state.cursor, world.server.seq)
        XCTAssertEqual(a.texts(Kinds.list), ["kept"])
        XCTAssertEqual(a.records.mine(Kinds.own).map { $0.value?.text }, ["after", "mine"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder(a).appendingPathComponent("test.once.json").path))
    }

    func testAMissingOrBrokenFileOfHeldRecordsMeansPullingEverythingAgain() async throws {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        b.records.put(note("x"), in: Kinds.list, key: "k")
        b.records.put(note("y"), in: Kinds.own, key: "k")
        await world.settle()
        a.isOffline = true
        a.records.put(note("waiting"), in: Kinds.list, key: "waiting")

        try FileManager.default.removeItem(at: folder(a).appendingPathComponent("test.list.json"))
        a.relaunch()
        XCTAssertEqual(a.state.cursor, 0, "a cursor ahead of what is held would hide records for good")
        XCTAssertEqual(a.records.pendingCount, 1, "the outbox is not touched")
        a.isOffline = false
        await a.sync()
        XCTAssertEqual(a.state.held, try world.server.everything(for: a.me))

        try Data("not json".utf8).write(to: folder(a).appendingPathComponent("test.own.json"))
        a.relaunch()
        XCTAssertEqual(a.state.cursor, 0)
        await a.sync()
        XCTAssertEqual(a.state.held, try world.server.everything(for: a.me))
    }

    func testTheFilesAreOnePerCollectionUnderTheMember() async {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await a.sync()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder(a).path))?.sorted()
        XCTAssertEqual(names, ["_sync.json", "test.list.json"])
    }

    func testAnEditIsOnDiskBeforePutReturns() {
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        // No await since the put: nothing asynchronous can have written it.
        let onDisk = Store(directory: folder(a)).load(Store.Document<RecordsState.SyncDocument>.recordsSync)
        XCTAssertEqual(onDisk?.outbox.map(\.key), ["k"])
    }

    // MARK: A disk that fails

    /// A phone of member 0 on a disk the test can break, in a folder that is removed afterwards.
    private func faultyPhone(_ world: PondWorld) -> (records: Records, disk: FaultyDisk, relaunch: () -> Records) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pond-faulty-\(UUID().uuidString.lowercased())")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let disk = FaultyDisk(Store(directory: directory))
        return (world.faultyPhone(for: 0, disk: disk), disk, { world.faultyPhone(for: 0, disk: disk) })
    }

    func testHeldRecordsAreWrittenBeforeTheCursorThatStandsForThem() async {
        let world = PondWorld()
        let b = world.phone(1)
        let (records, disk, _) = faultyPhone(world)
        b.records.put(note("x"), in: Kinds.list, key: "k")
        b.records.put(note("y"), in: Kinds.own, key: "k")
        await b.sync()
        let before = disk.writes.count
        await records.sync()
        // Nothing is written for the request. Then the reply: the records, and only after them
        // the cursor.
        XCTAssertEqual(Array(disk.writes.dropFirst(before)), ["test.list", "test.own", "_sync"])
    }

    func testAnAppKilledBetweenTheRecordsAndTheCursorPullsThemAgain() async throws {
        let world = PondWorld()
        let b = world.phone(1)
        let (records, disk, relaunch) = faultyPhone(world)
        b.records.put(note("one"), in: Kinds.list, key: "one")
        await b.sync()
        await records.sync()
        XCTAssertEqual(records.engine.snapshot().state.cursor, 1)

        // The next sync brings a second record. The app dies after the first of the two files
        // that sync writes: whichever is written first is the only one that reaches the disk.
        b.records.put(note("two"), in: Kinds.list, key: "two")
        await b.sync()
        disk.die(afterWrites: 1)
        await records.sync()
        disk.die(afterWrites: nil)

        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.SyncDocument>.recordsSync)?.cursor, 1, "the cursor on disk is not ahead of the records on disk")
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.CollectionDocument>.records("test.list"))?.records.map(\.key), ["one", "two"])

        // The file is newer than the cursor stands for. The next launch does not use it: it
        // starts over and pulls everything.
        let again = relaunch()
        XCTAssertEqual(again.engine.snapshot().state.cursor, 0)
        XCTAssertTrue(again.engine.snapshot().state.held.isEmpty)
        await again.sync()
        XCTAssertEqual(again.all(Kinds.list).map { $0.value?.text }, ["one", "two"])
        XCTAssertEqual(again.engine.snapshot().state.held, try world.server.everything(for: world.members[0]))
    }

    func testACollectionFileThatCannotBeWrittenHoldsTheSavedCursorBack() async throws {
        let world = PondWorld()
        let b = world.phone(1)
        let (records, disk, relaunch) = faultyPhone(world)
        b.records.put(note("one"), in: Kinds.list, key: "one")
        b.records.put(note("mine"), in: Kinds.own, key: "mine")
        await b.sync()
        await records.sync()

        // From here the file of one collection cannot be written. Everything else can.
        disk.fail(["test.list"])
        b.records.put(note("two"), in: Kinds.list, key: "two")
        b.records.put(note("theirs"), in: Kinds.own, key: "theirs")
        b.records.delete(from: Kinds.list, key: "one")
        await b.sync()
        await records.sync()
        XCTAssertEqual(records.all(Kinds.list).map { $0.value?.text }, ["two"], "in memory the phone is up to date")
        XCTAssertEqual(records.engine.snapshot().state.cursor, world.server.seq)
        let onDisk = disk.store.load(Store.Document<RecordsState.SyncDocument>.recordsSync)
        XCTAssertEqual(onDisk?.cursor, 2, "on disk the cursor stays where every file had been written")

        // An edit made meanwhile is saved all the same: the outbox does not wait for that file.
        records.put(note("typed"), in: Kinds.list, key: "typed")
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.SyncDocument>.recordsSync)?.outbox.map(\.key), ["typed"])

        // The app is closed. The file of the list on disk is the old one: it has "one" and
        // lacks "two". The file of the other collection was written and is newer than the
        // cursor on disk, so the two are not a state the phone was ever in: it starts over.
        disk.fail([])
        let again = relaunch()
        XCTAssertEqual(again.all(Kinds.list).map { $0.value?.text }, ["typed"], "only the edit that waits")
        XCTAssertEqual(again.engine.snapshot().state.cursor, 0)
        XCTAssertEqual(again.pendingCount, 1)
        await again.sync()
        XCTAssertEqual(again.all(Kinds.list).map { $0.value?.text }, ["two", "typed"])
        XCTAssertEqual(again.engine.snapshot().state.held, try world.server.everything(for: world.members[0]))
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.SyncDocument>.recordsSync)?.cursor, world.server.seq)
    }

    func testAFileThatCouldNotBeWrittenIsWrittenWithTheNextChange() async {
        let world = PondWorld()
        let b = world.phone(1)
        let (records, disk, relaunch) = faultyPhone(world)
        disk.fail(["test.list", "_sync"])
        b.records.put(note("one"), in: Kinds.list, key: "one")
        await b.sync()
        await records.sync()
        XCTAssertNil(disk.store.load(Store.Document<RecordsState.CollectionDocument>.records("test.list")))

        disk.fail([])
        records.put(note("mine"), in: Kinds.own, key: "mine")
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.CollectionDocument>.records("test.list"))?.records.map(\.key), ["one"])
        let again = relaunch()
        XCTAssertEqual(again.engine.snapshot().state.cursor, 1)
        XCTAssertEqual(again.all(Kinds.list).map { $0.value?.text }, ["one"])
        XCTAssertEqual(again.pendingCount, 1)
    }

    // MARK: Files that are not all there

    func testADeleteIsNotMissedWhenTheFirstFileOfACollectionCouldNotBeWritten() async throws {
        let world = PondWorld()
        let b = world.phone(1)
        let (records, disk, relaunch) = faultyPhone(world)
        b.records.put(note("a"), in: Kinds.list, key: "a")
        await b.sync()
        await records.sync()

        // A record of a collection the phone has no file for arrives, and that file cannot be
        // written. Everything else can.
        disk.fail(["test.own"])
        b.records.put(note("theirs"), in: Kinds.own, key: "k")
        await b.sync()
        await records.sync()
        disk.fail([])
        let onDisk = disk.store.load(Store.Document<RecordsState.SyncDocument>.recordsSync)
        XCTAssertEqual(onDisk?.cursor, 1, "the cursor on disk waits for the file")
        XCTAssertEqual(onDisk?.collections, ["test.list"], "a file that was never written is not listed")

        // The other member deletes the first record, and the app is closed before it hears of it.
        b.records.delete(from: Kinds.list, key: "a")
        await b.sync()
        let again = relaunch()
        XCTAssertEqual(again.all(Kinds.list).map { $0.value?.text }, ["a"], "what the disk has, until the phone syncs")
        await again.sync()
        XCTAssertEqual(world.server.syncCalls.last?.since, 1, "from the saved cursor, so the delete is in the reply")
        XCTAssertTrue(again.all(Kinds.list).isEmpty, "a record the other member deleted does not stay on this phone")
        XCTAssertEqual(again.of(b.me, Kinds.own).map { $0.value?.text }, ["theirs"])
        XCTAssertEqual(again.engine.snapshot().state.held, try world.server.everything(for: world.members[0]))
    }

    func testFilesAreNotUsedWhileTheCursorOnDiskIsStillAtZero() async throws {
        let world = PondWorld()
        let b = world.phone(1)
        let (records, disk, relaunch) = faultyPhone(world)
        b.records.put(note("a"), in: Kinds.list, key: "a")
        b.records.put(note("theirs"), in: Kinds.own, key: "k")
        await b.sync()

        // The phone's first pull: one of the two files cannot be written, so the cursor on
        // disk stays at 0 beside a file that has the first record.
        disk.fail(["test.own"])
        await records.sync()
        disk.fail([])
        XCTAssertEqual(records.all(Kinds.list).map { $0.value?.text }, ["a"])
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.SyncDocument>.recordsSync)?.cursor, 0)
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.CollectionDocument>.records("test.list"))?.records.map(\.key), ["a"])

        // The record is deleted before the phone is opened again. Its next pull starts at 0,
        // and a pull from 0 does not mention deleted records.
        b.records.delete(from: Kinds.list, key: "a")
        await b.sync()
        let again = relaunch()
        XCTAssertTrue(again.engine.snapshot().state.held.isEmpty, "with the cursor at 0 the file is not read")
        await again.sync()
        XCTAssertTrue(again.all(Kinds.list).isEmpty, "the deleted record does not come back from the file")
        XCTAssertEqual(again.engine.snapshot().state.held, try world.server.everything(for: world.members[0]))
    }

    func testWhenAFileOfHeldRecordsIsMissingEverythingHeldIsDroppedAndPulledAgain() async throws {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        b.records.put(note("stays"), in: Kinds.list, key: "stays")
        b.records.put(note("goes"), in: Kinds.list, key: "goes")
        b.records.put(note("y"), in: Kinds.own, key: "k")
        await world.settle()
        a.isOffline = true
        a.records.put(note("waiting"), in: Kinds.list, key: "waiting")
        b.records.delete(from: Kinds.list, key: "goes")
        await b.sync()

        // One file is lost. The other still has "goes", which the server no longer has, and a
        // pull from 0 carries no word of a deleted record.
        try FileManager.default.removeItem(at: folder(a).appendingPathComponent("test.own.json"))
        a.relaunch()
        XCTAssertEqual(a.state.cursor, 0)
        XCTAssertTrue(a.state.held.isEmpty, "nothing of the files is kept: none of it can be trusted with the cursor at 0")
        XCTAssertEqual(a.texts(Kinds.list), ["waiting"], "the outbox is not touched")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder(a).appendingPathComponent("test.list.json").path))

        // Closed again before it could sync: the next launch starts from the same place.
        a.relaunch()
        XCTAssertEqual(a.state.cursor, 0)
        XCTAssertTrue(a.state.held.isEmpty)
        XCTAssertEqual(a.records.pendingCount, 1)

        a.isOffline = false
        await a.sync()
        XCTAssertEqual(a.texts(Kinds.list), ["stays", "waiting"])
        XCTAssertEqual(a.state.held, try world.server.everything(for: a.me))
        a.relaunch()
        XCTAssertEqual(a.state.held, try world.server.everything(for: a.me), "and the rebuilt files are what the next launch reads")
        XCTAssertEqual(a.state.cursor, world.server.seq)
    }

    func testAnAppKilledWhileAResetRemovesItsFilesStartsOverAtTheNextLaunch() async throws {
        let world = PondWorld()
        let b = world.phone(1)
        let (records, disk, relaunch) = faultyPhone(world)
        b.records.put(note("kept"), in: Kinds.list, key: "kept")
        await b.sync()
        let backup = world.server.snapshot()
        b.records.put(note("lost"), in: Kinds.list, key: "lost")
        b.records.put(note("lost too"), in: Kinds.own, key: "lost")
        await b.sync()
        await records.sync()
        XCTAssertEqual(records.engine.snapshot().state.cursor, 3)

        // The server's database is put back from a backup. The phone is told to start over (a
        // reset reply) and is killed when it has removed the first of its two files.
        world.server.restore(backup)
        disk.die(afterWrites: 1)
        await records.sync()
        disk.die(afterWrites: nil)
        let onDisk = disk.store.load(Store.Document<RecordsState.SyncDocument>.recordsSync)
        XCTAssertEqual(onDisk?.cursor, 3, "the sync document on disk is still the old one")
        XCTAssertEqual(onDisk?.collections, ["test.list", "test.own"])
        XCTAssertNil(disk.store.load(Store.Document<RecordsState.CollectionDocument>.records("test.list")))
        XCTAssertNotNil(disk.store.load(Store.Document<RecordsState.CollectionDocument>.records("test.own")))

        let again = relaunch()
        XCTAssertEqual(again.engine.snapshot().state.cursor, 0)
        XCTAssertTrue(again.engine.snapshot().state.held.isEmpty, "the file that was left has a record the server no longer has")
        await again.sync()
        XCTAssertEqual(again.all(Kinds.list).map { $0.value?.text }, ["kept"])
        XCTAssertTrue(again.all(Kinds.own).isEmpty)
        XCTAssertEqual(again.engine.snapshot().state.held, try world.server.everything(for: world.members[0]))
    }

    func testFilesWrittenAfterAResetAreNotReadWithTheSyncDocumentFromBeforeIt() async throws {
        let world = PondWorld()
        let b = world.phone(1)
        let (records, disk, relaunch) = faultyPhone(world)
        b.records.put(note("kept"), in: Kinds.list, key: "kept")
        await b.sync()
        let backup = world.server.snapshot()
        b.records.put(note("lost"), in: Kinds.list, key: "lost")
        b.records.put(note("lost too"), in: Kinds.list, key: "lost2")
        await b.sync()
        await records.sync()
        XCTAssertEqual(records.engine.snapshot().state.cursor, 3)

        // The server's data is put back, and from here the sync document cannot be written.
        // The phone starts over in memory and writes the file of the new pull; the document
        // on disk still has the cursor from before.
        world.server.restore(backup)
        disk.fail(["_sync"])
        await records.sync()
        XCTAssertEqual(records.all(Kinds.list).map { $0.value?.text }, ["kept"])
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.SyncDocument>.recordsSync)?.cursor, 3)
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.CollectionDocument>.records("test.list"))?.records.map(\.key), ["kept"])

        // The other phone starts over too and writes on, until the server's counter is past
        // the old cursor: the server would no longer answer it with a reset.
        await b.sync()
        b.records.put(note("new 1"), in: Kinds.list, key: "new1")
        b.records.put(note("new 2"), in: Kinds.list, key: "new2")
        b.records.put(note("new 3"), in: Kinds.list, key: "new3")
        await b.sync()
        XCTAssertEqual(world.server.seq, 4)

        // The app is closed. What tells the next launch that file and cursor do not belong
        // together is the epoch: the file is of the one after the reset.
        disk.fail([])
        let again = relaunch()
        XCTAssertEqual(again.engine.snapshot().state.cursor, 0)
        await again.sync()
        XCTAssertEqual(again.all(Kinds.list).map { $0.value?.text }, ["kept", "new 1", "new 2", "new 3"])
        XCTAssertEqual(again.engine.snapshot().state.held, try world.server.everything(for: world.members[0]))
    }

    func testFilesNewerThanTheCursorOnDiskAreNotUsedSoThatARestoredServerIsNotMissed() async throws {
        let world = PondWorld()
        let b = world.phone(1)
        let (records, disk, relaunch) = faultyPhone(world)
        b.records.put(note("keep"), in: Kinds.list, key: "keep")
        await b.sync()
        await records.sync()
        let backup = world.server.snapshot()

        // The record is deleted and another collection gets its first record, whose file
        // cannot be written. The file of the list is written, now empty; the cursor on disk
        // stays where it was.
        disk.fail(["test.own"])
        b.records.delete(from: Kinds.list, key: "keep")
        b.records.put(note("y"), in: Kinds.own, key: "y")
        await b.sync()
        await records.sync()
        disk.fail([])
        XCTAssertTrue(records.all(Kinds.list).isEmpty)
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.SyncDocument>.recordsSync)?.cursor, 1)
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.CollectionDocument>.records("test.list"))?.records.count, 0)

        // The server's data is put back to before the delete, and the app is opened again.
        // Its cursor on disk is not ahead of the server, so the server would not tell it to
        // start over; the empty file is from a history that no longer exists.
        world.server.restore(backup)
        let again = relaunch()
        XCTAssertEqual(again.engine.snapshot().state.cursor, 0, "a file newer than the cursor stands for: the phone starts over by itself")
        await again.sync()
        XCTAssertEqual(again.all(Kinds.list).map { $0.value?.text }, ["keep"])
        XCTAssertEqual(again.engine.snapshot().state.held, try world.server.everything(for: world.members[0]))
    }

    func testASyncDocumentWithoutAMarkStillGivesItsOutboxBack() async throws {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        b.records.put(note("held"), in: Kinds.list, key: "held")
        await world.settle()
        a.isOffline = true
        a.records.put(note("waiting"), in: Kinds.list, key: "waiting")
        let before = a.state.outbox

        // The document as a build before the mark would have written it.
        let url = folder(a).appendingPathComponent("_sync.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "mark"))
        try JSONSerialization.data(withJSONObject: json).write(to: url)

        a.relaunch()
        XCTAssertEqual(a.state.outbox, before, "an edit that waits is never lost to a change of format")
        a.isOffline = false
        await world.settle()
        XCTAssertEqual(a.state.held, try world.server.everything(for: a.me))
        XCTAssertEqual(b.texts(Kinds.list), ["held", "waiting"])
    }

    /// Rewrites a phone's sync document as the build of pull request 14 wrote it: with
    /// `pullingFromZero`, and without the three fields the rule for notices added since.
    private func writeTheSyncDocumentAsBeforeTheRuleForNotices(of phone: PondWorld.Phone) throws {
        let url = folder(phone).appendingPathComponent("_sync.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "hasPulledEverything"))
        XCTAssertNotNil(json.removeValue(forKey: "heard"))
        json.removeValue(forKey: "heardBefore")
        json["pullingFromZero"] = false
        try JSONSerialization.data(withJSONObject: json).write(to: url)
    }

    func testASyncDocumentFromBeforeTheRuleForNoticesIsReadByItsCursor() async throws {
        // A cursor past 0: the phone has pulled before, and what comes next is news.
        var world = PondWorld()
        var a = world.phone(0), b = world.phone(1)
        a.records.put(note("history"), in: Kinds.list, key: "history", notify: Notify(title: "t", body: "history", link: "l"))
        await world.settle()
        b.isOffline = true
        b.records.put(note("waiting"), in: Kinds.own, key: "waiting")
        var before = b.state.outbox
        XCTAssertEqual(b.state.cursor, 1)

        try writeTheSyncDocumentAsBeforeTheRuleForNotices(of: b)
        b.relaunch()
        XCTAssertEqual(b.state.outbox, before, "an edit that waits is never lost to a change of format")
        XCTAssertEqual(b.state.cursor, 1)
        XCTAssertEqual(b.texts(Kinds.list), ["history"], "and the files are used")
        world.clock.tick(1)
        a.records.put(note("news"), in: Kinds.list, key: "news", notify: Notify(title: "t", body: "news", link: "l"))
        await a.sync()
        b.isOffline = false
        await b.sync()
        XCTAssertEqual(b.notices.map(\.notify.body), ["news"])
        XCTAssertEqual(b.records.pendingCount, 0)

        // A cursor of 0: the phone is taken to be new, and its first pull is history.
        world = PondWorld()
        a = world.phone(0)
        b = world.phone(1)
        a.records.put(note("history"), in: Kinds.list, key: "history", notify: Notify(title: "t", body: "history", link: "l"))
        await a.sync()
        b.isOffline = true
        b.records.put(note("waiting"), in: Kinds.own, key: "waiting")
        before = b.state.outbox

        try writeTheSyncDocumentAsBeforeTheRuleForNotices(of: b)
        b.relaunch()
        XCTAssertEqual(b.state.outbox, before)
        b.isOffline = false
        await b.sync()
        XCTAssertEqual(b.texts(Kinds.list), ["history"])
        XCTAssertTrue(b.notices.isEmpty)
        world.clock.tick(1)
        a.records.put(note("news"), in: Kinds.list, key: "news", notify: Notify(title: "t", body: "news", link: "l"))
        await world.settle()
        XCTAssertEqual(b.notices.map(\.notify.body), ["news"])
    }

    func testAFileLeftBehindByAKilledAppIsNotReadWhenItsCollectionIsWrittenAgain() async throws {
        let world = PondWorld()
        let b = world.phone(1)
        let (records, disk, relaunch) = faultyPhone(world)
        b.records.put(note("one"), in: Kinds.list, key: "one")
        await b.sync()
        await records.sync()

        // A record of a new collection arrives, and the app is killed between that collection's
        // file and the sync document: the file is on disk and nothing lists it.
        b.records.put(note("x"), in: Kinds.own, key: "x")
        await b.sync()
        disk.die(afterWrites: 1)
        await records.sync()
        disk.die(afterWrites: nil)
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.CollectionDocument>.records("test.own"))?.records.map(\.key), ["x"])
        XCTAssertEqual(disk.store.load(Store.Document<RecordsState.SyncDocument>.recordsSync)?.collections, ["test.list"])

        // The record is deleted before the phone is opened again, so the phone never holds it
        // and has no reason to touch the file.
        b.records.delete(from: Kinds.own, key: "x")
        await b.sync()
        var again = relaunch()
        await again.sync()
        XCTAssertTrue(again.all(Kinds.own).isEmpty)

        // Later a record of that collection arrives while its file cannot be written, and the
        // app is closed. The old file must not be taken for the collection's.
        disk.fail(["test.own"])
        b.records.put(note("y"), in: Kinds.own, key: "y")
        await b.sync()
        await again.sync()
        disk.fail([])
        again = relaunch()
        await again.sync()
        XCTAssertEqual(again.all(Kinds.own).map { $0.value?.text }, ["y"], "the deleted record does not come back from the old file")
        XCTAssertEqual(again.engine.snapshot().state.held, try world.server.everything(for: world.members[0]))
    }

    func testAnAppKilledWhileAnEditWithAPhotoIsGivenUpOnStillSaysWhy() async {
        // The server refuses the photo, so the edit becomes a failure and its bytes are
        // removed from the phone. Whichever of the two writes is the last before the app is
        // killed, the next launch must not find an edit that waits for bytes that are gone.
        for writes in [0, 1] {
            let world = PondWorld()
            world.server.limits.mediaBytes = 10
            let (records, disk, relaunch) = faultyPhone(world)
            let photo = Attachment(data: Data(repeating: 7, count: 11), contentType: "image/jpeg")
            records.put(note(photo.id), in: Kinds.list, key: "k", attachments: [photo])
            disk.die(afterWrites: writes)
            await records.sync()
            disk.die(afterWrites: nil)

            let again = relaunch()
            await again.sync()
            XCTAssertEqual(again.failures.map(\.code), ["too_large"], "killed after \(writes) more writes")
            XCTAssertEqual(again.failures.first?.value(in: Kinds.list)?.text, photo.id)
            XCTAssertEqual(again.pendingCount, 0)
            XCTAssertNil(disk.store.load(Store.Document<StoredMedia>.upload(photo.id)), "and the bytes are not kept for nothing")
        }
    }

    func testARateLimitAndTheAttemptsOfAnEditSurviveARelaunch() async {
        let world = PondWorld()
        let a = world.phone(0)
        let script = await a.script()
        script.fail { $0.mutations.isEmpty ? nil : .server(status: 500, code: "internal", message: "") }
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await a.sync()
        await world.advance(by: 6)
        let before = a.state.outbox
        XCTAssertEqual(before.map(\.attempts), [3])
        XCTAssertNotNil(before.first?.failingSince)
        a.relaunch()
        XCTAssertEqual(a.state.outbox, before)
    }
}
