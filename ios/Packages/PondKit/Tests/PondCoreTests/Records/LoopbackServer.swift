import Foundation
@testable import PondCore

/// The in-memory records server behind HTTP, as an `HTTPTransport`: the routes, credentials
/// and JSON of docs/RECORDS.md, so that the HTTP clients are tested on real request and reply
/// bytes without a network. The device routes are the happy path only (no eviction, no rate
/// limit): enough for a client to enroll and act as its member.
final class LoopbackServer: HTTPTransport, @unchecked Sendable {
    let records: InMemoryRecordsServer
    let space: Space
    let invite: Invite
    private let lock = NSLock()
    private var devices: [(id: String, member: MemberID, secret: String, name: String, platform: String, build: Int)] = []
    private var seen: [HTTPRequest] = []
    private var refusesInvite = false

    init(records: InMemoryRecordsServer = InMemoryRecordsServer()) {
        self.records = records
        let id = "5d0c3c1e-8a52-4f0b-9a57-6c2f3f1b7e10"
        space = Space(id: id, name: "Loopback", handle: "loopback", bio: "", members: [
            Member(id: "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01", name: "A", handle: "a"),
            Member(id: "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02", name: "B", handle: "b"),
        ])
        invite = Invite("\(id).\(String(repeating: "s", count: 43))")!
    }

    var baseURL: URL { URL(string: "https://loopback.test")! }
    /// Every request received, oldest first.
    var requests: [HTTPRequest] { lock.withLock { seen } }
    /// True: record and media routes want a device token (`403 device_required` for the invite).
    var isDeviceOnly: Bool {
        get { lock.withLock { refusesInvite } }
        set { lock.withLock { refusesInvite = newValue } }
    }

    private enum Who {
        case invite(MemberID?)
        case device(Int)
    }

    private func refusal(_ status: Int, _ code: String) -> HTTPResponse {
        json(status, ["error": ["code": .string(code), "message": .string("Refused by the loopback server.")]])
    }

    private func json(_ status: Int, _ body: JSONValue) -> HTTPResponse {
        HTTPResponse(status: status, headers: ["Content-Type": "application/json; charset=utf-8"], body: body.compact())
    }

    private func device(_ index: Int, current: Bool) -> JSONValue {
        let device = devices[index]
        return [
            "id": .string(device.id), "member": .string(device.member.rawValue), "name": .string(device.name),
            "platform": .string(device.platform), "build": .int(device.build), "createdAt": 1_797_786_000_000,
            "seenAt": 1_797_786_000_000, "current": .bool(current),
        ]
    }

    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        lock.withLock {
            seen.append(request)
            return answer(request)
        }
    }

    private func answer(_ request: HTTPRequest) -> HTTPResponse {
        let components = URLComponents(url: request.url, resolvingAgainstBaseURL: false)
        let path = components?.path ?? ""
        func query(_ name: String) -> String? { components?.queryItems?.first { $0.name == name }?.value }
        func header(_ name: String) -> String? { request.headers.first { $0.key.lowercased() == name.lowercased() }?.value }

        // Section 4.2: from credential to caller.
        guard let authorization = header("Authorization"), authorization.hasPrefix("Bearer ") else { return refusal(401, "unauthorized") }
        let token = String(authorization.dropFirst(7))
        let who: Who
        if token == invite.description {
            let member = header("X-Member").map { MemberID($0) }
            if let member, space.member(member) == nil { return refusal(403, "not_member") }
            who = .invite(member)
        } else if let index = devices.firstIndex(where: { "\(space.id).\($0.id).\($0.secret)" == token }) {
            who = .device(index)
        } else {
            return refusal(401, "unauthorized")
        }

        switch (request.method, path) {
        case ("GET", "/v1/space"):
            let members: [JSONValue] = space.members.map { ["id": .string($0.id.rawValue), "name": .string($0.name), "handle": .string($0.handle)] }
            return json(200, ["id": .string(space.id), "name": .string(space.name), "handle": .string(space.handle), "bio": "", "members": .array(members)])
        case ("POST", "/v1/devices"):
            guard case .invite = who else { return refusal(403, "forbidden") }
            guard let body = request.body.flatMap({ try? JSONValue(parsing: $0) }), let member = body["member"]?.stringValue,
                  let name = body["name"]?.stringValue, let platform = body["platform"]?.stringValue
            else { return refusal(400, "invalid_request") }
            guard space.member(MemberID(member)) != nil else { return refusal(403, "not_member") }
            let secret = String(UUID().uuidString.replacingOccurrences(of: "-", with: "") + "abcdefghijk").prefix(43)
            devices.append((UUID().uuidString.lowercased(), MemberID(member), String(secret), name, platform, body["build"]?.intValue ?? 0))
            let last = devices.count - 1
            return json(201, ["device": device(last, current: true), "token": .string("\(space.id).\(devices[last].id).\(secret)")])
        case ("GET", "/v1/devices"):
            guard case .device(let mine) = who else { return refusal(403, "forbidden") }
            return json(200, ["devices": .array(devices.indices.map { device($0, current: $0 == mine) })])
        case ("PATCH", "/v1/devices/me"):
            guard case .device(let mine) = who else { return refusal(403, "forbidden") }
            guard let body = request.body.flatMap({ try? JSONValue(parsing: $0) })?.objectValue, !body.isEmpty else { return refusal(400, "invalid_request") }
            if let name = body["name"]?.stringValue { devices[mine].name = name }
            if let build = body["build"]?.intValue { devices[mine].build = build }
            return json(200, ["device": device(mine, current: true)])
        case ("DELETE", _) where path.hasPrefix("/v1/devices/"):
            guard case .device = who else { return refusal(403, "forbidden") }
            devices.removeAll { $0.id == path.dropFirst("/v1/devices/".count) }
            return HTTPResponse(status: 204)
        default:
            break
        }

        // Record and media routes act as a member.
        let caller: InMemoryRecordsServer.Caller
        switch who {
        case .device(let index):
            caller = .init(member: devices[index].member, device: devices[index].id)
        case .invite(let member):
            if refusesInvite { return refusal(403, "device_required") }
            guard let member else { return refusal(403, "forbidden") }
            caller = .init(member: member)
        }
        if (request.method, path) == ("POST", "/v1/records/sync") {
            guard let body = request.body.flatMap({ try? JSONValue(parsing: $0) }) else { return refusal(400, "invalid_request") }
            let response = records.sync(as: caller, body: body)
            return json(response.status, response.body ?? .null)
        }
        guard path.hasPrefix("/v1/media/") else { return refusal(404, "no_route") }
        let id = String(path.dropFirst("/v1/media/".count))
        switch request.method {
        case "PUT":
            let response = records.putMedia(
                as: caller, id: id, collection: query("collection"), key: query("key"), gate: query("gate"),
                contentType: header("Content-Type"), bytes: request.body ?? Data()
            )
            return json(response.status, response.body ?? .null)
        case "GET":
            let response = records.getMedia(as: caller, id: id)
            guard response.status == 200 else { return json(response.status, response.body ?? .null) }
            return HTTPResponse(status: 200, headers: ["Content-Type": response.contentType ?? ""], body: response.bytes)
        case "DELETE":
            let response = records.deleteMedia(as: caller, id: id)
            return response.body.map { json(response.status, $0) } ?? HTTPResponse(status: response.status)
        default:
            return refusal(404, "no_route")
        }
    }
}
