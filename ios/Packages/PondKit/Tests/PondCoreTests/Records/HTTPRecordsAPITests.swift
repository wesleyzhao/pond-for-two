import XCTest
@testable import PondCore

/// The HTTP clients on real request and reply bytes, against the loopback server.
@MainActor
final class HTTPRecordsAPITests: XCTestCase {
    private func body(_ request: HTTPRequest?) -> JSONValue? {
        request?.body.flatMap { try? JSONValue(parsing: $0) }
    }

    func testASyncRequestIsTheJSONOfSection21() async throws {
        let loopback = LoopbackServer()
        let me = loopback.space.members[0].id
        let api = HTTPRecordsAPI(session: Session(baseURL: loopback.baseURL, invite: loopback.invite, me: me), transport: loopback)

        let put = RecordMutation(
            id: "m1", op: .put, collection: "test.sealed", key: "2026-12-20", own: true, age: 1500, gate: "2026-12-20", once: true,
            value: ["v": 1, "text": "héllo/world"], notify: Notify(title: "t", body: "b", link: "pond://x")
        )
        let delete = RecordMutation(id: "m2", op: .delete, collection: "test.list", key: "gone")
        let reply = try await api.sync(SyncRequest(since: 0, limit: 10, mutations: [put, delete]))

        let request = loopback.requests[0]
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.url.absoluteString, "https://loopback.test/v1/records/sync")
        XCTAssertEqual(request.headers["Authorization"], "Bearer \(loopback.invite)")
        XCTAssertEqual(request.headers["X-Member"], me.rawValue)
        XCTAssertEqual(request.headers["Content-Type"], "application/json")
        XCTAssertEqual(body(request), [
            "since": 0, "limit": 10,
            "mutations": [
                [
                    "id": "m1", "op": "put", "collection": "test.sealed", "key": "2026-12-20", "own": true, "age": 1500,
                    "gate": "2026-12-20", "once": true, "value": ["v": 1, "text": "héllo/world"],
                    "notify": ["title": "t", "body": "b", "link": "pond://x"],
                ],
                ["id": "m2", "op": "delete", "collection": "test.list", "key": "gone", "own": false, "age": 0],
            ],
        ])

        XCTAssertEqual(reply.results.map(\.status), [.applied, .unchanged])
        XCTAssertEqual(reply.results[0].record?.value, ["v": 1, "text": "héllo/world"])
        XCTAssertEqual(reply.results[0].record?.owner, me.rawValue)
        XCTAssertNil(reply.results[1].record)
        XCTAssertEqual(reply.cursor, 1)
        XCTAssertEqual(reply.records.map(\.seq), [1])
    }

    func testARequestWithoutALimitLeavesItOut() async throws {
        let loopback = LoopbackServer()
        let api = HTTPRecordsAPI(baseURL: loopback.baseURL, auth: .member(loopback.invite, loopback.space.members[0].id), transport: loopback)
        _ = try await api.sync(SyncRequest(since: 7))
        // The server answers a cursor ahead of its counter with a reset; the body is the point here.
        XCTAssertEqual(body(loopback.requests[0]), ["since": 7, "mutations": []])
    }

    func testMediaRoutesCarryTheRecordTheyAreFor() async throws {
        let loopback = LoopbackServer()
        let me = loopback.space.members[0].id
        let api = HTTPRecordsAPI(baseURL: loopback.baseURL, auth: .member(loopback.invite, me), transport: loopback)
        let photo = Attachment(id: "3F0C1A52-8F0E-4A43-9A53-0C2F3F6F1D11", data: Data([1, 2, 3]), contentType: "image/heic")
        XCTAssertEqual(photo.id, "3f0c1a52-8f0e-4a43-9a53-0c2f3f6f1d11", "ids are lower case")

        try await api.putMedia(photo, for: MediaAddress(collection: "test.sealed", key: "a/b:c", gate: "2026-12-20"))
        try await api.putMedia(photo, for: MediaAddress(collection: "test.sealed", key: "a/b:c", gate: "2026-12-20"))
        let put = loopback.requests[0]
        XCTAssertEqual(put.method, "PUT")
        XCTAssertEqual(
            put.url.absoluteString,
            "https://loopback.test/v1/media/3f0c1a52-8f0e-4a43-9a53-0c2f3f6f1d11?collection=test.sealed&key=a%2Fb%3Ac&gate=2026-12-20"
        )
        XCTAssertEqual(put.headers["Content-Type"], "image/heic")
        XCTAssertEqual(put.body, Data([1, 2, 3]))

        // Sealed for the other member until they post; the error says so.
        let other = HTTPRecordsAPI(baseURL: loopback.baseURL, auth: .member(loopback.invite, loopback.space.members[1].id), transport: loopback)
        _ = try await api.sync(SyncRequest(since: 0, mutations: [RecordMutation(
            id: "m", op: .put, collection: "test.sealed", key: "a/b:c", own: true, gate: "2026-12-20", value: ["p": .string(photo.id)]
        )]))
        do {
            _ = try await other.media(photo.id)
            XCTFail("expected sealed")
        } catch {
            guard case .server(403, "sealed", _)? = error as? APIError else { return XCTFail("\(error)") }
        }
        let mine = try await api.media(photo.id)
        XCTAssertEqual(mine, MediaObject(data: Data([1, 2, 3]), contentType: "image/heic"))

        try await api.deleteMedia(photo.id)
        try await api.deleteMedia(photo.id)
        XCTAssertEqual(loopback.requests.last?.method, "DELETE")
        do {
            _ = try await api.media(photo.id)
            XCTFail("expected not found")
        } catch {
            XCTAssertEqual(error as? APIError, .notFound)
        }
    }

    func testRefusalsBecomeTheErrorsRecordSyncActsOn() async throws {
        let loopback = LoopbackServer()
        let stranger = HTTPRecordsAPI(baseURL: loopback.baseURL, auth: .member(loopback.invite, "11111111-1111-4111-8111-111111111111"), transport: loopback)
        let wrong = HTTPRecordsAPI(
            baseURL: loopback.baseURL, auth: .member(Invite("\(loopback.space.id).nope")!, loopback.space.members[0].id), transport: loopback
        )
        let nameless = HTTPRecordsAPI(baseURL: loopback.baseURL, auth: .invite(loopback.invite), transport: loopback)
        func failure(_ api: HTTPRecordsAPI) async -> APIError? {
            do {
                _ = try await api.sync(SyncRequest(since: 0))
                return nil
            } catch {
                return error as? APIError
            }
        }
        let first = await failure(stranger), second = await failure(wrong), third = await failure(nameless)
        XCTAssertEqual(first?.isNotMember, true)
        XCTAssertEqual(second, .unauthorized)
        XCTAssertEqual(third, .server(status: 403, code: "forbidden", message: "Refused by the loopback server."))
    }

    func testAPhoneEnrollsAsADeviceWhenTheServerAsksAndLosesNothing() async throws {
        let loopback = LoopbackServer()
        loopback.isDeviceOnly = true
        let me = loopback.space.members[0].id
        let session = Session(baseURL: loopback.baseURL, invite: loopback.invite, me: me)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("pond-http-\(UUID().uuidString.lowercased())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let engine = RecordSync(
            api: HTTPRecordsAPI(session: session, transport: loopback), store: Store(directory: directory),
            space: loopback.space.id, me: me, build: 7, timer: { _, _ in }
        )
        let records = Records(engine, autoSync: false)
        records.put(Note(text: "kept"), in: Kinds.list, key: "k")
        await records.sync()
        XCTAssertEqual(records.status, .refused(.deviceRequired))
        XCTAssertEqual(records.pendingCount, 1)

        // What the shell does next (PR 9 owns the flow; these are the calls).
        let enrolled = try await HTTPDevicesAPI(baseURL: loopback.baseURL, auth: .invite(loopback.invite), transport: loopback)
            .enroll(member: me, name: "Theo's iPhone", build: 7)
        XCTAssertEqual(enrolled.device.member, me)
        XCTAssertEqual(enrolled.device.current, true)
        XCTAssertEqual(enrolled.token.spaceID, loopback.space.id)
        XCTAssertEqual(enrolled.token.deviceID, enrolled.device.id)
        await engine.setAPI(HTTPRecordsAPI(baseURL: loopback.baseURL, auth: .device(enrolled.token), transport: loopback))
        await records.sync()
        XCTAssertEqual(records.status, .idle)
        XCTAssertEqual(loopback.records.seq, 1)

        let last = loopback.requests.last
        XCTAssertEqual(last?.headers["Authorization"], "Bearer \(enrolled.token)")
        XCTAssertNil(last?.headers["X-Member"], "a device token names the member by itself")
    }

    func testDeviceRoutes() async throws {
        let loopback = LoopbackServer()
        let a = loopback.space.members[0].id, b = loopback.space.members[1].id
        let invited = HTTPDevicesAPI(baseURL: loopback.baseURL, auth: .invite(loopback.invite), transport: loopback)
        let phone = try await invited.enroll(member: a, name: "Theo's iPhone", build: 512)
        XCTAssertEqual(body(loopback.requests[0]), ["member": .string(a.rawValue), "name": "Theo's iPhone", "platform": "ios", "build": 512])
        XCTAssertEqual(loopback.requests[0].url.path, "/v1/devices")
        let other = try await invited.enroll(member: b, name: "Iris's iPhone", build: 512)
        XCTAssertEqual(DeviceToken(phone.token.description), phone.token)
        XCTAssertNil(DeviceToken("not.a-token"))

        let mine = HTTPDevicesAPI(baseURL: loopback.baseURL, auth: .device(phone.token), transport: loopback)
        let listed = try await mine.devices()
        XCTAssertEqual(listed.map(\.id), [phone.device.id, other.device.id])
        XCTAssertEqual(listed.map(\.current), [true, false])
        XCTAssertEqual(listed.map(\.name), ["Theo's iPhone", "Iris's iPhone"])

        let updated = try await mine.updateDevice(DevicePatch(build: 513, pushToken: .clear))
        XCTAssertEqual(updated.build, 513)
        XCTAssertEqual(loopback.requests.last?.method, "PATCH")
        XCTAssertEqual(loopback.requests.last?.url.path, "/v1/devices/me")
        XCTAssertEqual(body(loopback.requests.last), ["build": 513, "pushToken": nil], "an explicit null clears the push token")
        _ = try await mine.updateDevice(DevicePatch(name: "New name", pushToken: .set("abc")))
        XCTAssertEqual(body(loopback.requests.last), ["name": "New name", "pushToken": "abc"])

        try await mine.removeDevice(id: other.device.id)
        XCTAssertEqual(loopback.requests.last?.url.path, "/v1/devices/\(other.device.id)")
        let left = try await mine.devices()
        XCTAssertEqual(left.map(\.id), [phone.device.id])
        do {
            _ = try await HTTPDevicesAPI(baseURL: loopback.baseURL, auth: .device(other.token), transport: loopback).devices()
            XCTFail("a removed device is refused")
        } catch {
            XCTAssertEqual(error as? APIError, .unauthorized)
        }
    }

    func testTwoPhonesSyncOverHTTP() async throws {
        let loopback = LoopbackServer()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pond-http-\(UUID().uuidString.lowercased())")
        defer { try? FileManager.default.removeItem(at: root) }
        func phone(_ index: Int) -> Records {
            let me = loopback.space.members[index].id
            let api = HTTPRecordsAPI(session: Session(baseURL: loopback.baseURL, invite: loopback.invite, me: me), transport: loopback)
            let store = Store(directory: root.appendingPathComponent("phone-\(index)"))
            return Records(RecordSync(api: api, store: store, space: loopback.space.id, me: me, build: 1, timer: { _, _ in }), autoSync: false)
        }
        let a = phone(0), b = phone(1)
        let photo = Attachment(data: Data(repeating: 5, count: 50), contentType: "image/jpeg")
        a.put(Note(text: photo.id), in: Kinds.sealed, key: "2026-12-20", notify: Notify(title: "A", body: "posted", link: "pond://daily"), attachments: [photo])
        a.put(Note(text: "milk – 2 l", count: 2), in: Kinds.list, key: "milk")
        await a.sync()
        await b.sync()
        XCTAssertEqual(b.get(Kinds.list, key: "milk")?.value, Note(text: "milk – 2 l", count: 2))
        XCTAssertEqual(b.get(Kinds.sealed, key: "2026-12-20", of: a.me)?.isSealed, true)
        b.put(Note(text: "mine"), in: Kinds.sealed, key: "2026-12-20")
        await b.sync()
        XCTAssertEqual(b.get(Kinds.sealed, key: "2026-12-20", of: a.me)?.value?.text, photo.id)
        let bytes = try await b.media(photo.id)
        XCTAssertEqual(bytes?.data, photo.data)
        await a.sync()
        XCTAssertEqual(a.get(Kinds.sealed, key: "2026-12-20", of: b.me)?.value?.text, "mine")
    }
}
