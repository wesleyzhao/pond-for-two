import XCTest
@testable import PondCore

/// Each kind of record (the space's, a member's own, written once, sealed) end to end through
/// two phones, and the rules for values of docs/RECORDS.md section 8 as a mini app meets them.
@MainActor
final class RecordsRulesTests: XCTestCase {
    private func note(_ text: String) -> Note { Note(text: text) }

    // MARK: The space's records: the newest edit wins

    func testEitherMemberWritesASharedRecordAndTheNewerEditWinsWhateverArrivesFirst() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("from a"), in: Kinds.list, key: "k")
        await world.settle()
        XCTAssertEqual(b.records.get(Kinds.list, key: "k")?.value?.text, "from a")
        XCTAssertEqual(b.records.get(Kinds.list, key: "k")?.editedBy, a.me)
        XCTAssertNil(b.records.get(Kinds.list, key: "k")?.owner)

        // Both edit while apart. b's edit is the later one and arrives first.
        world.clock.tick(60)
        a.records.update(in: Kinds.list, key: "k") { $0.text = "a, earlier" }
        world.clock.tick(60)
        b.records.update(in: Kinds.list, key: "k") { $0.text = "b, later" }
        await b.sync()
        await a.sync()
        await world.settle()
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "b, later")
        XCTAssertEqual(b.records.get(Kinds.list, key: "k")?.value?.text, "b, later")
        XCTAssertEqual(a.records.failures.map(\.kind), [.conflict], "the member whose edit lost is told")
        XCTAssertTrue(b.records.failures.isEmpty)

        // The same the other way round: the later edit arrives last and simply replaces.
        world.clock.tick(60)
        b.records.update(in: Kinds.list, key: "k") { $0.text = "b, earlier" }
        world.clock.tick(60)
        a.records.update(in: Kinds.list, key: "k") { $0.text = "a, later" }
        await b.sync()
        await a.sync()
        await world.settle()
        XCTAssertEqual(b.records.get(Kinds.list, key: "k")?.value?.text, "a, later")
        XCTAssertTrue(b.records.failures.isEmpty)
        XCTAssertTrue(a.records.failures.isEmpty, "a new edit to the record clears its old failure")
    }

    func testADeleteThatIsOlderThanTheOtherMembersEditLoses() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("x"), in: Kinds.list, key: "k")
        await world.settle()
        world.clock.tick(10)
        a.records.delete(from: Kinds.list, key: "k")
        world.clock.tick(10)
        b.records.update(in: Kinds.list, key: "k") { $0.text = "still wanted" }
        await b.sync()
        await a.sync()
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "still wanted")
        XCTAssertEqual(a.records.failures.map(\.kind), [.conflict])
        XCTAssertEqual(a.records.failures.first?.entry.op, .delete)
    }

    func testADeletedRecordCanBeWrittenAgain() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("one"), in: Kinds.list, key: "k")
        await world.settle()
        world.clock.tick(1)
        b.records.delete(from: Kinds.list, key: "k")
        await world.settle()
        XCTAssertTrue(a.records.all(Kinds.list).isEmpty)
        world.clock.tick(1)
        a.records.put(note("two"), in: Kinds.list, key: "k")
        await world.settle()
        XCTAssertEqual(b.texts(Kinds.list), ["two"])
    }

    // MARK: A member's own records

    func testEachMemberHasTheirOwnRecordUnderTheSameKey() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("a's"), in: Kinds.own, key: "today")
        b.records.put(note("b's"), in: Kinds.own, key: "today")
        await world.settle()

        for phone in [a, b] {
            XCTAssertEqual(phone.records.all(Kinds.own).count, 2)
            XCTAssertEqual(phone.records.of(a.me, Kinds.own).map { $0.value?.text }, ["a's"])
            XCTAssertEqual(phone.records.of(b.me, Kinds.own).map { $0.value?.text }, ["b's"])
            XCTAssertEqual(phone.records.get(Kinds.own, key: "today", of: a.me)?.owner, a.me)
        }
        XCTAssertEqual(a.records.mine(Kinds.own).map { $0.value?.text }, ["a's"])
        XCTAssertEqual(a.records.get(Kinds.own, key: "today")?.value?.text, "a's", "get without a member is mine")
        XCTAssertEqual(b.records.get(Kinds.own, key: "today")?.value?.text, "b's")

        // Writing and deleting only ever touch the writer's own.
        world.clock.tick(1)
        b.records.update(in: Kinds.own, key: "today") { $0.text = "b's, edited" }
        a.records.delete(from: Kinds.own, key: "today")
        await world.settle()
        XCTAssertEqual(a.records.all(Kinds.own).map { $0.value?.text }, ["b's, edited"])
        XCTAssertEqual(b.records.all(Kinds.own).map(\.owner), [b.me])
    }

    func testTwoPhonesOfOneMemberShareTheirOwnRecords() async {
        let world = PondWorld()
        let phone = world.phone(0), ipad = world.secondPhone(for: 0)
        phone.records.put(note("from the phone"), in: Kinds.own, key: "k")
        await world.settle()
        XCTAssertEqual(ipad.records.mine(Kinds.own).map { $0.value?.text }, ["from the phone"])
        world.clock.tick(1)
        ipad.records.update(in: Kinds.own, key: "k") { $0.text = "from the iPad" }
        await world.settle()
        XCTAssertEqual(phone.records.get(Kinds.own, key: "k")?.value?.text, "from the iPad")
    }

    // MARK: Written once

    func testARecordWrittenOnceKeepsItsFirstValue() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("first"), in: Kinds.once, key: "k")
        await world.settle()

        // The same value again is no conflict.
        a.records.put(note("first"), in: Kinds.once, key: "k")
        await world.settle()
        XCTAssertTrue(a.records.failures.isEmpty)

        // Another value is refused, even from its writer, even much later.
        world.clock.tick(3_600)
        a.records.put(note("changed my mind"), in: Kinds.once, key: "k")
        XCTAssertEqual(a.records.get(Kinds.once, key: "k")?.value?.text, "changed my mind", "shown while it is pending")
        await world.settle()
        XCTAssertEqual(a.records.get(Kinds.once, key: "k")?.value?.text, "first")
        XCTAssertEqual(a.records.get(Kinds.once, key: "k")?.failure?.kind, .conflict)
        XCTAssertEqual(b.records.get(Kinds.once, key: "k")?.value?.text, "first")

        // Once forbids rewriting, not removing; and once removed it stays removed.
        b.records.delete(from: Kinds.once, key: "k")
        await world.settle()
        XCTAssertNil(a.records.get(Kinds.once, key: "k"))
        a.records.put(note("again"), in: Kinds.once, key: "k")
        await world.settle()
        XCTAssertNil(a.records.get(Kinds.once, key: "k"))
        XCTAssertEqual(a.records.failures.last?.kind, .conflict)
    }

    // MARK: Sealed until both have written

    func testASealedRecordOpensWhenTheOtherMemberHasWrittenTheirs() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("a's answer"), in: Kinds.sealed, key: "2026-12-20")
        await world.settle()

        let stub = b.records.get(Kinds.sealed, key: "2026-12-20", of: a.me)
        XCTAssertEqual(stub?.isSealed, true)
        XCTAssertNil(stub?.value)
        XCTAssertEqual(stub?.editedBy, a.me)
        XCTAssertEqual(stub?.editedAt, world.clock.now, "they can see that it was posted, and when")
        XCTAssertEqual(stub?.needsUpdate, false)
        XCTAssertNil(b.state.record(stub!.id)?.value, "the value never reached the phone")
        XCTAssertEqual(a.records.get(Kinds.sealed, key: "2026-12-20")?.isSealed, false, "its owner reads it")
        XCTAssertNil(b.records.get(Kinds.sealed, key: "2026-12-20"), "b has none of their own yet")

        // Another day's record does not open it.
        b.records.put(note("yesterday"), in: Kinds.sealed, key: "2026-12-19")
        await world.settle()
        XCTAssertEqual(b.records.get(Kinds.sealed, key: "2026-12-20", of: a.me)?.isSealed, true)
        XCTAssertEqual(a.records.get(Kinds.sealed, key: "2026-12-19", of: b.me)?.isSealed, true)

        b.records.put(note("b's answer"), in: Kinds.sealed, key: "2026-12-20")
        XCTAssertEqual(b.records.get(Kinds.sealed, key: "2026-12-20", of: a.me)?.isSealed, true, "not before the server has it")
        await world.settle()
        XCTAssertEqual(b.records.get(Kinds.sealed, key: "2026-12-20", of: a.me)?.value?.text, "a's answer")
        XCTAssertEqual(a.records.get(Kinds.sealed, key: "2026-12-20", of: b.me)?.value?.text, "b's answer")
        XCTAssertEqual(a.records.get(Kinds.sealed, key: "2026-12-19", of: b.me)?.isSealed, true)

        // Sealed records are written once.
        a.records.put(note("a peeked and rewrote"), in: Kinds.sealed, key: "2026-12-20")
        await world.settle()
        XCTAssertEqual(b.records.get(Kinds.sealed, key: "2026-12-20", of: a.me)?.value?.text, "a's answer")
        XCTAssertEqual(a.records.failures.map(\.kind), [.conflict])

        // Deleting your own after reading does not close the other's again.
        b.records.delete(from: Kinds.sealed, key: "2026-12-20")
        await world.settle()
        XCTAssertNil(a.records.get(Kinds.sealed, key: "2026-12-20", of: b.me))
        XCTAssertEqual(b.records.get(Kinds.sealed, key: "2026-12-20", of: a.me)?.value?.text, "a's answer")
    }

    func testTheGateCanBeSomethingOtherThanTheKey() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(note("a"), in: Kinds.sealed, key: "a-key", gate: "question-7")
        b.records.put(note("b"), in: Kinds.sealed, key: "b-key", gate: "question-7")
        await a.sync()
        XCTAssertEqual(a.state.held.values.map(\.gate), ["question-7"])
        await world.settle()
        XCTAssertEqual(a.records.get(Kinds.sealed, key: "b-key", of: b.me)?.value?.text, "b")
        XCTAssertEqual(b.records.get(Kinds.sealed, key: "a-key", of: a.me)?.value?.text, "a")
    }

    func testThePhotoOfASealedRecordIsSealedToo() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        let photo = Attachment(data: Data([9, 9, 9]), contentType: "image/heic")
        a.records.put(note(photo.id), in: Kinds.sealed, key: "day", attachments: [photo])
        await world.settle()
        let hidden = try? await b.records.media(photo.id)
        XCTAssertNil(hidden ?? nil)

        b.records.put(note("mine"), in: Kinds.sealed, key: "day")
        await world.settle()
        let shown = try? await b.records.media(photo.id)
        XCTAssertEqual(shown?.data, photo.data, "asked again because a record changed")
    }

    // MARK: Section 8: rules for values

    private struct Odd: Codable, Equatable, Sendable {
        var whole: Double
        var nothing: String?
        var nested: [String: [Int]]

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(whole, forKey: .whole)
            try container.encode(nothing, forKey: .nothing)
            try container.encode(nested, forKey: .nested)
        }
    }

    func testAValueComesBackEqualWithItsNullsAndItsNumbersByType() async {
        let odd = RecordCollection<Odd>("test.odd")
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        let value = Odd(whole: 2.0, nothing: nil, nested: ["z": [3, 1], "a": []])
        a.records.put(value, in: odd, key: "k")
        await world.settle()
        XCTAssertEqual(b.records.get(odd, key: "k")?.value, value)
        let raw = b.state.held.values.first?.value
        XCTAssertEqual(raw?["nothing"], .null, "null is kept (8.8)")
        XCTAssertEqual(raw?["v"], 1, "a top-level v (8.1)")
        XCTAssertEqual(raw?["whole"], .int(2), "a double with no fraction may be written as an integer (8.7)")
    }

    func testWritingTheStoredValueAgainChangesNothing() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(Note(text: "same", count: 1), in: Kinds.list, key: "k")
        await world.settle()
        let seq = world.server.seq
        let at = b.records.get(Kinds.list, key: "k")?.editedAt
        world.clock.tick(100)
        b.records.put(Note(text: "same", count: 1), in: Kinds.list, key: "k")
        await world.settle()
        XCTAssertEqual(world.server.seq, seq, "8.11: no new seq, the other phone is not told")
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.editedAt, at)
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.editedBy, a.me)
    }

    func testAValueSpelledWithOtherCodePointsIsAnotherValue() async {
        let world = PondWorld()
        let a = world.phone(0), b = world.phone(1)
        a.records.put(Note(text: "caf\u{E9}"), in: Kinds.list, key: "k")
        await world.settle()
        let seq = world.server.seq
        world.clock.tick(100)
        // The same word with "e" and a combining accent: section 1.4 compares code points.
        b.records.put(Note(text: "cafe\u{301}"), in: Kinds.list, key: "k")
        await world.settle()
        XCTAssertEqual(world.server.seq, seq + 1, "applied, not unchanged")
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.editedBy, b.me)
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value.map { Array($0.text.unicodeScalars).count }, 5)
    }

    func testAValueTheServerWillNeverTakeIsParkedAndShown() async {
        struct Deep: Codable, Sendable {
            var levels: [JSONValue]
        }
        let deep = RecordCollection<Deep>("test.deep")
        let world = PondWorld()
        let a = world.phone(0)
        var nest: JSONValue = []
        for _ in 0..<32 { nest = [nest] }
        a.records.put(Deep(levels: [nest]), in: deep, key: "deep")
        a.records.put(note("nul \u{0} inside"), in: Kinds.list, key: "nul")
        a.records.put(note("fine"), in: Kinds.list, key: "fine")
        await a.sync()
        XCTAssertEqual(a.records.failures.map(\.code), ["invalid", "invalid"], "8.4 depth and 8.5 text")
        XCTAssertEqual(a.records.failures.map(\.kind), [.rejected, .rejected])
        XCTAssertEqual(a.texts(Kinds.list), ["fine"])
        XCTAssertTrue(a.records.all(deep).isEmpty)
    }

    func testAValueThatIsNotAnObjectIsRefusedOnThePhone() {
        let world = PondWorld()
        let a = world.phone(0)
        let strings = RecordCollection<String>("test.strings")
        XCTAssertFalse(a.records.put("just text", in: strings, key: "k"))
        XCTAssertEqual(a.records.failures.map(\.code), ["invalid"], "8.1")
        XCTAssertTrue(a.state.outbox.isEmpty)
    }

    func testAValueThatDoesNotDecodeIsPresentWithoutAValue() async {
        struct Other: Codable, Sendable {
            var number: Int
        }
        let world = PondWorld()
        let a = world.phone(0)
        a.records.put(note("text"), in: Kinds.list, key: "k")
        await a.sync()
        let record = a.records.get(RecordCollection<Other>("test.list"), key: "k")
        XCTAssertNotNil(record)
        XCTAssertNil(record?.value)
        XCTAssertEqual(record?.needsUpdate, false)
        XCTAssertEqual(a.records.get(Kinds.list, key: "k")?.value?.text, "text", "and the next reader with the right type still reads it")
    }

    func testCollectionNamesFollowThePattern() {
        XCTAssertTrue(InMemoryRecordsServer.isCollection("grocery.items"))
        XCTAssertTrue(InMemoryRecordsServer.isCollection("daily.photo-notes"))
        for bad in ["grocery", "Grocery.items", "grocery.Items", "g.items", "grocery.", ".items", "grocery.items.more", "1app.items"] {
            XCTAssertFalse(InMemoryRecordsServer.isCollection(bad), bad)
        }
    }
}
