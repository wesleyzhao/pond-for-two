import XCTest
@testable import PondCore

/// The JSON value type and the wire types: what goes on the wire is exactly what the contract
/// spells, and what comes back is read without guessing.
final class JSONValueTests: XCTestCase {
    func testCompactJSONIsWrittenAsJavaScriptWritesIt() throws {
        let value: JSONValue = [
            "b": [1, 2.5, -0.0, 1e21, true, nil], "a": "é/\"\\\n\u{1}\u{7f}😀", "c": [:], "d": 1.0, "e": 9007199254740991,
        ]
        XCTAssertEqual(
            value.compactString,
            #"{"a":"é/\"\\\n\u0001\#u{7f}😀","b":[1,2.5,0,1e+21,true,null],"c":{},"d":1,"e":9007199254740991}"#
        )
        XCTAssertEqual(value.compactByteCount, value.compact().count)
        XCTAssertEqual(JSONValue.double(.infinity).compactString, "null", "what JSON.stringify writes for a number JSON cannot hold")
        XCTAssertEqual(JSONValue.double(0.1 + 0.2).compactString, "0.30000000000000004")
        // Checked against node: [1e-7, 1e-6, 1.5e-7, 1e20, 1e21, 123456789012345680000, 5e-324, -2.5e-5, 1.7976931348623157e308, 100, 0.1].
        let spelled: [(Double, String)] = [
            (1e-7, "1e-7"), (1e-6, "0.000001"), (1.5e-7, "1.5e-7"), (1e20, "100000000000000000000"), (1e21, "1e+21"),
            (1.2345678901234568e20, "123456789012345680000"), (Double.leastNonzeroMagnitude, "5e-324"), (-2.5e-5, "-0.000025"),
            (1.7976931348623157e308, "1.7976931348623157e+308"), (100, "100"), (0.1, "0.1"), (-0.0, "0"), (123.456, "123.456"),
            (9007199254740992.0, "9007199254740992"), (1.5e300, "1.5e+300"), (0.000123, "0.000123"),
        ]
        for (number, text) in spelled { XCTAssertEqual(JSONValue.double(number).compactString, text) }
    }

    func testParsingReadsWhatTheServerMaySend() throws {
        let parsed = try JSONValue(parsing: #" { "n" : [ 1, 1.0, 1e3, -2.5E-1, 12345678901234567890 ], "s" : "\u00e9\ud83d\ude00\/", "k": null, "k": 2 } "#)
        XCTAssertEqual(parsed["n"], [1, 1, 1000, -0.25, 12345678901234567890.0])
        XCTAssertEqual(parsed["n"]?.arrayValue?[0], .int(1))
        XCTAssertEqual(parsed["n"]?.arrayValue?[1].intValue, 1, "1.0 reads as the integer it is")
        XCTAssertEqual(parsed["s"], "é😀/")
        XCTAssertEqual(parsed["k"], 2, "the last of two equal keys is kept, as in jsonb")
        for bad in ["", "{", "[1,]", "{\"a\":1,}", "01", "1.", "\"\\ud83d\"", "\"\\x\"", "nul", "[1] 2", "\"a\nb\"", "{a:1}"] {
            XCTAssertThrowsError(try JSONValue(parsing: bad), bad)
        }
        XCTAssertThrowsError(try JSONValue(parsing: String(repeating: "[", count: 600) + String(repeating: "]", count: 600)))
    }

    func testEqualityIsThatOfJSONData() {
        XCTAssertEqual(JSONValue.int(1), JSONValue.double(1.0))
        XCTAssertEqual(JSONValue.int(1).hashValue, JSONValue.double(1.0).hashValue)
        XCTAssertNotEqual(JSONValue.int(1), JSONValue.bool(true))
        XCTAssertNotEqual(JSONValue.null, JSONValue.bool(false))
        XCTAssertEqual(["a": 1, "b": [1, 2]] as JSONValue, ["b": [1.0, 2], "a": 1.0])
        XCTAssertNotEqual([1, 2] as JSONValue, [2, 1])
        XCTAssertEqual((["a": ["x", ["y": "needle"]]] as JSONValue).mentions("needle"), true)
        XCTAssertEqual((["needle": 1] as JSONValue).mentions("needle"), false, "a key is not a mention")
        XCTAssertEqual((["a": [[]]] as JSONValue).depth, 3)
    }

    func testStringsAndKeysAreComparedByCodePoints() {
        // "é" as one code point and as "e" with a combining accent: one character to Swift,
        // two different strings to JSON and to the server (section 1.4).
        let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
        XCTAssertEqual(composed, decomposed, "Swift's own equality calls them equal")
        XCTAssertNotEqual(JSONValue.string(composed), JSONValue.string(decomposed))
        XCTAssertEqual(JSONValue.string(decomposed), JSONValue.string("cafe\u{301}"))
        XCTAssertNotEqual(["name": .string(composed)] as JSONValue, ["name": .string(decomposed)])
        XCTAssertNotEqual([.string(composed)] as JSONValue, [.string(decomposed)])
        XCTAssertNotEqual(JSONValue.object([composed: 1]), JSONValue.object([decomposed: 1]), "keys too")
        XCTAssertEqual(JSONValue.object([composed: 1, "b": 2]), JSONValue.object(["b": 2.0, composed: 1]))
        XCTAssertNotEqual(JSONValue.object([composed: 1]), JSONValue.object([composed: 1, "b": 2]))
        XCTAssertFalse(JSONValue.string(composed).mentions(decomposed))
        XCTAssertTrue(JSONValue.string(composed).mentions(composed))
        // Equal values still hash alike.
        XCTAssertEqual(Set([JSONValue.string(composed), .string(decomposed), .string(composed)]).count, 2)
        // And the two spellings go over the wire as they are.
        XCTAssertEqual(JSONValue.string(composed).compactByteCount, 7)
        XCTAssertEqual(JSONValue.string(decomposed).compactByteCount, 8)
    }

    func testTypedValuesGoThroughUnchanged() throws {
        struct Sample: Codable, Equatable {
            var text: String
            var whole: Int
            var part: Double
            var flag: Bool
            var maybe: String?
            var list: [Int]
            var when: Date
        }
        let sample = Sample(text: "é", whole: -3, part: 2.0, flag: true, maybe: nil, list: [1, 2], when: Date(timeIntervalSince1970: 1_797_768_000.123))
        let raw = try JSONValue(encoding: sample)
        XCTAssertEqual(raw["whole"], .int(-3))
        XCTAssertNil(raw["maybe"], "an absent optional is left out")
        XCTAssertEqual(try raw.decode(Sample.self), sample)
        // Through the wire and back, with the numbers respelled as a server may respell them.
        let respelled = try JSONValue(parsing: raw.compactString.replacingOccurrences(of: "\"whole\":-3", with: "\"whole\":-3.0"))
        XCTAssertEqual(try respelled.decode(Sample.self), sample)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(raw)), raw)
    }

    func testAMutationIsEncodedWithExactlyTheFieldsOfTheContract() throws {
        func json(_ mutation: RecordMutation) throws -> JSONValue { try JSONValue(encoding: mutation) }
        XCTAssertEqual(
            try json(RecordMutation(id: "1", op: .put, collection: "a.b", key: "k", value: [:])),
            ["id": "1", "op": "put", "collection": "a.b", "key": "k", "own": false, "age": 0, "once": false, "value": [:]]
        )
        XCTAssertEqual(
            try json(RecordMutation(id: "1", op: .delete, collection: "a.b", key: "k", own: true, age: 9, gate: "g", once: true, value: ["x": 1])),
            ["id": "1", "op": "delete", "collection": "a.b", "key": "k", "own": true, "age": 9],
            "a delete carries no gate, once, value or notify"
        )
        let full = RecordMutation(
            id: "1", op: .put, collection: "a.b", key: "k", own: true, age: 5, gate: "g", once: true, value: ["v": 1],
            notify: Notify(title: "t", body: "b", link: "l")
        )
        XCTAssertEqual(try JSONValue(encoding: full).decode(RecordMutation.self), full)
    }

    func testAReplyIsReadAsTheContractWritesIt() throws {
        let reply = try JSONValue(parsing: """
        { "cursor": 1042, "more": false, "reset": false, "minBuild": 3, "now": 1797786000000, "later": "field",
          "results": [
            { "id": "a", "status": "applied", "record": { "collection": "a.b", "owner": "", "key": "k", "once": false, "deleted": false,
              "sealed": false, "value": { "v": 1, "new": [1] }, "by": "m", "at": 5, "seq": 1042, "extra": true } },
            { "id": "b", "status": "unchanged" },
            { "id": "c", "status": "rejected", "code": "quota", "message": "This space is full." },
            { "id": "d", "status": "merged" } ],
          "records": [
            { "collection": "a.b", "owner": "m", "key": "s", "gate": "g", "once": true, "deleted": false, "sealed": true,
              "notify": { "title": "t", "body": "b", "link": "l", "sound": "x" }, "by": "m", "at": 6, "seq": 7 },
            { "collection": "a.b", "owner": "", "key": "t", "once": false, "deleted": true, "sealed": false, "by": "m", "at": 6, "seq": 8 } ] }
        """).decode(SyncReply.self)
        XCTAssertEqual(reply.cursor, 1042)
        XCTAssertEqual(reply.minBuild, 3)
        XCTAssertEqual(reply.results.map(\.status), [.applied, .unchanged, .rejected, .unknown("merged")])
        XCTAssertEqual(reply.results[0].record?.value, ["v": 1, "new": [1]], "fields this build does not know stay in the value")
        XCTAssertEqual(reply.results[2].code, "quota")
        XCTAssertEqual(reply.records[0].sealed, true)
        XCTAssertNil(reply.records[0].value)
        XCTAssertEqual(reply.records[0].notify, Notify(title: "t", body: "b", link: "l"))
        XCTAssertEqual(reply.records[0].noticeID, "a.b/m/s@6")
        XCTAssertEqual(reply.records[1].deleted, true)
        XCTAssertEqual(try JSONValue(encoding: reply).decode(SyncReply.self), reply)

        // A record that should have a value and has none, or has a value that is not an object, does not decode.
        for broken in [
            #"{"collection":"a.b","owner":"","key":"k","once":false,"deleted":false,"sealed":false,"by":"m","at":1,"seq":1}"#,
            #"{"collection":"a.b","owner":"","key":"k","once":false,"deleted":false,"sealed":false,"value":[1],"by":"m","at":1,"seq":1}"#,
            #"{"collection":"a.b","key":"k","once":false,"deleted":false,"sealed":false,"value":{},"by":"m","at":1,"seq":1}"#,
        ] {
            XCTAssertThrowsError(try JSONValue(parsing: broken).decode(WireRecord.self), broken)
        }
    }

    func testRecordIdentitiesOrderByCollectionOwnerKey() {
        let ids = [
            RecordID(collection: "b.x", owner: "", key: "a"), RecordID(collection: "a.x", owner: "m", key: "a"),
            RecordID(collection: "a.x", owner: "", key: "b"), RecordID(collection: "a.x", owner: "", key: "B"),
        ]
        XCTAssertEqual(ids.sorted().map(\.description), ["a.x//B", "a.x//b", "a.x/m/a", "b.x//a"])
    }
}

/// The in-memory server where the scenarios cannot reach: limits a test lowers, the clock a
/// test supplies, and putting an older copy back.
final class InMemoryRecordsServerTests: XCTestCase {
    private let a = InMemoryRecordsServer.Caller(member: "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01")

    private func put(_ key: String, _ text: String, id: String = UUID().uuidString.lowercased()) -> JSONValue {
        ["id": .string(id), "op": "put", "collection": "test.list", "key": .string(key), "value": ["text": .string(text)]]
    }

    private func reply(_ server: InMemoryRecordsServer, since: Int = 0, limit: Int? = nil, _ mutations: [JSONValue] = []) throws -> SyncReply {
        var body: [String: JSONValue] = ["since": .int(since), "mutations": .array(mutations)]
        if let limit { body["limit"] = .int(limit) }
        let response = server.sync(as: a, body: .object(body))
        XCTAssertEqual(response.status, 200)
        return try (response.body ?? .null).decode(SyncReply.self)
    }

    func testLimitsCanBeLowered() throws {
        let server = InMemoryRecordsServer()
        server.limits.mutationsPerRequest = 2
        server.limits.valueBytes = 30
        server.limits.liveRecords = 2
        server.limits.defaultPageSize = 1
        XCTAssertEqual(server.sync(as: a, body: ["since": 0, "mutations": [put("a", "1"), put("b", "2"), put("c", "3")]]).status, 400)

        let results = try reply(server, [put("a", "1"), put("b", String(repeating: "x", count: 30))]).results
        XCTAssertEqual(results.map(\.status), [.applied, .rejected])
        XCTAssertEqual(results[1].code, "too_large")
        let more = try reply(server, [put("b", "2"), put("c", "3")])
        XCTAssertEqual(more.results.map(\.code), [nil, "quota"])
        XCTAssertEqual(more.records.count, 1, "the default page is one record now")
        XCTAssertTrue(more.more)
        XCTAssertEqual(try reply(server, since: more.cursor).records.map(\.key), ["b"])
    }

    func testTheWriteBudgetIsPerClockHourOfTheClockTheTestSupplies() throws {
        let clock = WorldClock(start: Date(timeIntervalSince1970: 1_797_768_000 + 3_590))
        let server = InMemoryRecordsServer(now: { clock.now })
        server.limits.writeUnitsPerHour = 2
        XCTAssertEqual(try reply(server, [put("a", "1")]).now, 1_797_771_590_000)
        XCTAssertEqual(server.sync(as: a, body: ["since": 0, "mutations": [put("b", "2")]]).status, 429)
        XCTAssertEqual(try reply(server).records.count, 1, "a plain pull is free")
        clock.tick(10)
        XCTAssertEqual(try reply(server, [put("b", "2")]).results.map(\.status), [.applied], "a new clock hour, a new budget")
        XCTAssertEqual(server.syncCalls.map(\.status), [200, 429, 200, 200])
        XCTAssertEqual(server.syncCalls.map(\.mutationIDs.count), [1, 1, 0, 1])
    }

    func testARefusedRequestHasStillSpentItsUnits() throws {
        // Section 1.12: "the units stay spent".
        let server = InMemoryRecordsServer()
        server.limits.writeUnitsPerHour = 5
        XCTAssertEqual(try reply(server, [put("a", "1")]).results.map(\.status), [.applied], "2 of 5")
        let over = server.sync(as: a, body: ["since": 0, "mutations": [put("b", "2"), put("c", "3")]])
        XCTAssertEqual(over.status, 429, "2 + 4 is over 5")
        XCTAssertEqual(over.errorCode, "rate_limited")
        XCTAssertEqual(server.seq, 1, "and none of its mutations was applied")
        // One more mutation would fit (2 + 2) if the refused request had cost nothing.
        XCTAssertEqual(server.sync(as: a, body: ["since": 0, "mutations": [put("d", "4")]]).status, 429)
        XCTAssertEqual(server.seq, 1)
    }

    func testARequestRefusedWith400CostsNothing() throws {
        let server = InMemoryRecordsServer()
        server.limits.writeUnitsPerHour = 2
        server.limits.mutationsPerRequest = 1
        XCTAssertEqual(server.sync(as: a, body: ["since": 0, "mutations": [put("a", "1"), put("b", "2")]]).status, 400)
        XCTAssertEqual(try reply(server, [put("a", "1")]).results.map(\.status), [.applied])
    }

    func testAgeIsRoundedHalfUp() throws {
        // Section 1.6: t = now - min(round(age), now), and round is Math.round.
        let clock = WorldClock(start: Date(timeIntervalSince1970: 1_797_768_000))
        let server = InMemoryRecordsServer(now: { clock.now })
        let now = 1_797_768_000_000
        func at(age: JSONValue, _ key: String) throws -> Int? {
            var mutation = put(key, "x").objectValue ?? [:]
            mutation["age"] = age
            return try reply(server, [.object(mutation)]).results.first?.record?.at
        }
        XCTAssertEqual(try at(age: 0.4, "a"), now)
        XCTAssertEqual(try at(age: 0.5, "b"), now - 1)
        XCTAssertEqual(try at(age: 1.4, "c"), now - 1)
        XCTAssertEqual(try at(age: 1.5, "d"), now - 2)
        XCTAssertEqual(try at(age: 2, "e"), now - 2)
        XCTAssertEqual(try at(age: 1e300, "f"), 0, "an age larger than the clock gives 0, never a negative time")
    }

    func testTheQuotaCountsLiveRecordsNotDeletedOnes() throws {
        let server = InMemoryRecordsServer()
        server.limits.liveRecords = 2
        func delete(_ key: String) -> JSONValue {
            ["id": .string(UUID().uuidString.lowercased()), "op": "delete", "collection": "test.list", "key": .string(key)]
        }
        XCTAssertEqual(try reply(server, [put("a", "1"), put("b", "2")]).results.map(\.status), [.applied, .applied])
        XCTAssertEqual(try reply(server, [put("c", "3")]).results.map(\.code), ["quota"], "the space is full")
        XCTAssertEqual(try reply(server, [delete("a"), put("c", "3")]).results.map(\.status), [.applied, .applied], "a deleted record makes room")
        XCTAssertEqual(try reply(server, [put("a", "again")]).results.map(\.code), ["quota"], "also for the record that was deleted")
        XCTAssertEqual(try reply(server, [delete("b"), put("a", "again")]).results.map(\.status), [.applied, .applied])
    }

    func testNotifyLengthsAreCountedInUTF16CodeUnits() throws {
        // Section 1.5. An emoji outside the basic plane is one character and two code units.
        let server = InMemoryRecordsServer()
        func result(_ field: String, _ text: String) throws -> MutationResult? {
            var notify: [String: JSONValue] = ["title": "t", "body": "b", "link": "l"]
            notify[field] = .string(text)
            var mutation = put(UUID().uuidString.lowercased(), "x").objectValue ?? [:]
            mutation["notify"] = .object(notify)
            return try reply(server, [.object(mutation)]).results.first
        }
        let duck = "\u{1F986}"
        XCTAssertEqual(duck.utf16.count, 2)
        for (field, longest) in [("title", 100), ("body", 300), ("link", 500)] {
            XCTAssertEqual(try result(field, String(repeating: duck, count: longest / 2))?.status, .applied, "\(field) of \(longest) code units")
            let over = try result(field, String(repeating: duck, count: longest / 2 + 1))
            XCTAssertEqual(over?.status, .rejected, "\(field) of \(longest + 2) code units, which is \(longest / 2 + 1) characters")
            XCTAssertEqual(over?.code, "invalid")
            XCTAssertEqual(try result(field, String(repeating: "x", count: longest))?.status, .applied)
            XCTAssertEqual(try result(field, String(repeating: "x", count: longest + 1))?.code, "invalid")
        }
    }

    // MARK: Who the writer is (section 1.7)

    /// One mutation sent by `caller`, and the server's result for it.
    private func result(_ server: InMemoryRecordsServer, as caller: InMemoryRecordsServer.Caller, _ mutation: JSONValue, age: Int) throws -> MutationResult {
        var mutation = mutation.objectValue ?? [:]
        mutation["age"] = .int(age)
        let response = server.sync(as: caller, body: ["since": 0, "mutations": [.object(mutation)]])
        XCTAssertEqual(response.status, 200)
        return try XCTUnwrap((response.body ?? .null).decode(SyncReply.self).results.first)
    }

    func testTwoDevicesOfOneMemberAreTwoWriters() throws {
        // "The writer" is the pair (member id, device id): the member's other device is another
        // writer, so its older edit loses, while the device that made the stored edit may send
        // an older one of its own (its outbox is in order).
        let member: MemberID = "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01"
        let phone = InMemoryRecordsServer.Caller(member: member, device: "phone")
        let pad = InMemoryRecordsServer.Caller(member: member, device: "pad")
        func delete() -> JSONValue {
            ["id": .string(UUID().uuidString.lowercased()), "op": "delete", "collection": "test.list", "key": "k"]
        }
        for (name, older) in [("put", { self.put("k", "older") }), ("delete", delete)] {
            let server = InMemoryRecordsServer()
            XCTAssertEqual(try result(server, as: phone, put("k", "newest"), age: 0).status, .applied)

            let fromThePad = try result(server, as: pad, older(), age: 60_000)
            XCTAssertEqual(fromThePad.status, .conflict, "an older \(name) from the member's other device loses")
            XCTAssertEqual(fromThePad.record?.seq, 1, "and comes back with what is stored")
            XCTAssertEqual(server.seq, 1)

            let fromThePhone = try result(server, as: phone, older(), age: 60_000)
            XCTAssertEqual(fromThePhone.status, .applied, "an older \(name) from the device that made the stored edit is taken")
            XCTAssertEqual(fromThePhone.record?.seq, 2)
        }
    }

    func testTheStoredValueSentAgainIsUnchangedHoweverOldAndWhoeverSendsIt() throws {
        // "Already so" is decided before "a newer edit is stored": the other member's put of
        // the value that is stored is unchanged, an hour old or not, and writes nothing.
        let b = InMemoryRecordsServer.Caller(member: "7c2e8d4f-5b1a-4e9c-9f26-4e3b0a5d7c02")
        let server = InMemoryRecordsServer()
        let first = try result(server, as: a, put("k", "same"), age: 0)
        XCTAssertEqual(first.status, .applied)

        let again = try result(server, as: b, put("k", "same"), age: 3_600_000)
        XCTAssertEqual(again.status, .unchanged)
        XCTAssertEqual(again.record?.seq, 1)
        XCTAssertEqual(again.record?.by, a.member.rawValue, "the stored edit is still the first member's")
        XCTAssertNotNil(first.record?.at)
        XCTAssertEqual(again.record?.at, first.record?.at, "and still has its time")
        XCTAssertEqual(server.seq, 1, "nothing was written")
    }

    func testMinBuildIsCarriedByEveryReply() throws {
        let server = InMemoryRecordsServer()
        XCTAssertEqual(try reply(server).minBuild, 0)
        server.minBuild = 512
        XCTAssertEqual(try reply(server).minBuild, 512)
    }

    func testPuttingAnOlderCopyBackMakesACursorAheadOfItAReset() throws {
        let server = InMemoryRecordsServer()
        _ = try reply(server, [put("a", "1")])
        let backup = server.snapshot()
        let ahead = try reply(server, [put("b", "2"), put("c", "3")]).cursor
        XCTAssertEqual(ahead, 3)
        server.restore(backup)
        XCTAssertEqual(server.seq, 1)
        let reset = try reply(server, since: ahead)
        XCTAssertTrue(reset.reset)
        XCTAssertEqual(reset.cursor, 0)
        XCTAssertTrue(reset.records.isEmpty)
        XCTAssertEqual(try reply(server).records.map(\.key), ["a"])
    }
}
