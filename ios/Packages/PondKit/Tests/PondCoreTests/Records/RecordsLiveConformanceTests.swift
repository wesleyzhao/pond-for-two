import XCTest
@testable import PondCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A server over HTTP as the thing under test: the live runner of docs/conformance/README.md.
///
/// With `enrollsDevices` it has the `http` capability: it enrolls one device per member as the
/// standard credentials (`prepare()`) and removes them at the end (`finish()`). Without, it
/// sends the invite with `X-Member` and claims no capability, which is how the loopback test
/// below exercises the same code with no network.
final class HTTPConformanceBackend: ConformanceBackend, @unchecked Sendable {
    let capabilities: Set<String>
    private(set) var memberA = ""
    private(set) var memberB = ""
    var knownCursor = 0
    private let baseURL: URL
    private let inviteValue: Invite
    private let transport: any HTTPTransport
    private let enrollsDevices: Bool
    private var standard: [String: (id: String, token: String)] = [:]

    var spaceID: String? { enrollsDevices ? inviteValue.spaceID : nil }
    var invite: String? { enrollsDevices ? inviteValue.description : nil }

    init(baseURL: URL, invite: Invite, transport: any HTTPTransport, enrollsDevices: Bool, deviceOnly: Bool = false) {
        self.baseURL = baseURL
        inviteValue = invite
        self.transport = transport
        self.enrollsDevices = enrollsDevices
        capabilities = enrollsDevices ? ["http", deviceOnly ? "device-only" : "header-auth"] : []
    }

    /// Learns who a and b are, and with `http` enrolls their standard devices.
    func prepare() async throws {
        let space = try await HTTPSpaceReader(baseURL: baseURL, invite: inviteValue, transport: transport).space()
        guard space.members.count >= 2 else { throw ConformanceFailure("the space needs two members") }
        memberA = space.members[0].id.rawValue
        memberB = space.members[1].id.rawValue
        guard enrollsDevices else { return }
        let devices = HTTPDevicesAPI(baseURL: baseURL, auth: .invite(inviteValue), transport: transport)
        for (letter, member) in [("a", space.members[0].id), ("b", space.members[1].id)] {
            let enrolled = try await devices.enroll(member: member, name: "conformance \(letter)", platform: "test", build: 0)
            standard[letter] = (enrolled.device.id, enrolled.token.description)
        }
    }

    /// Removes the standard devices. The last one removes itself.
    func finish() async {
        guard let remover = standard["a"]?.token, let url = URL(string: baseURL.absoluteString) else { return }
        for letter in ["b", "a"] {
            guard let id = standard[letter]?.id else { continue }
            let target = url.appendingPathComponent("v1/devices/\(id)")
            _ = try? await transport.send(HTTPRequest(method: "DELETE", url: target, headers: ["Authorization": "Bearer \(remover)"], timeout: PondHTTP.timeout))
        }
        standard = [:]
    }

    func begin() async throws {}

    func wait(milliseconds: Int) async throws {
        try await Task.sleep(nanoseconds: UInt64(milliseconds) * 1_000_000)
    }

    func send(_ request: ConformanceRequest) async throws -> ConformanceReply {
        var path: String
        switch request.route {
        case .sync: path = "/v1/records/sync"
        case .media(let id): path = "/v1/media/\(PondHTTP.segment(id))"
        case .devices: path = "/v1/devices"
        case .deviceMe: path = "/v1/devices/me"
        case .device(let id): path = "/v1/devices/\(PondHTTP.segment(id))"
        }
        if !request.query.isEmpty {
            path += "?" + request.query.map { "\(PondHTTP.segment($0.0))=\(PondHTTP.segment($0.1))" }.joined(separator: "&")
        }
        let root = baseURL.absoluteString.hasSuffix("/") ? String(baseURL.absoluteString.dropLast()) : baseURL.absoluteString
        guard let url = URL(string: root + path) else { throw ConformanceFailure("not a URL: \(root + path)") }

        var headers: [String: String] = [:]
        switch request.credential {
        case .standard(let letter):
            if let device = standard[letter] {
                headers["Authorization"] = "Bearer \(device.token)"
            } else {
                headers["Authorization"] = "Bearer \(inviteValue)"
                headers["X-Member"] = letter == "a" ? memberA : memberB
            }
        case .headers(let authorization, let member):
            headers["Authorization"] = authorization
            headers["X-Member"] = member
        }
        var body = request.bytes
        if let json = request.json {
            body = json.compact()
            headers["Content-Type"] = "application/json"
        }
        if let contentType = request.contentType { headers["Content-Type"] = contentType }

        let response = try await transport.send(HTTPRequest(method: request.method, url: url, headers: headers, body: body, timeout: PondHTTP.timeout))
        var lowered: [String: String] = [:]
        for (name, value) in response.headers { lowered[name.lowercased()] = value }
        return ConformanceReply(
            status: response.status, json: try? JSONValue(parsing: response.body), bytes: response.body,
            headers: lowered, contentType: lowered["content-type"]
        )
    }
}

/// `GET /v1/space` with the invite: who the members are.
private struct HTTPSpaceReader {
    let baseURL: URL
    let invite: Invite
    let transport: any HTTPTransport

    func space() async throws -> Space {
        let http = PondHTTP(baseURL: baseURL, auth: .invite(invite), transport: transport)
        return try http.decode(try http.checked(try await http.exchange("GET", "/v1/space")))
    }
}

final class RecordsLiveConformanceTests: XCTestCase {
    /// docs/conformance/records.json against a deployed backend. Skipped unless both are set:
    ///
    ///     POND_LIVE_URL=https://… POND_LIVE_INVITE=<space>.<secret> \
    ///         swift test --filter RecordsLiveConformanceTests
    ///
    /// Add `POND_LIVE_DEVICE_ONLY=1` when the deployment refuses the invite on record routes.
    /// Use a space kept for this, at most once per clock hour (the README says why): the run
    /// writes about 1,150 of the space's 3,000 units and cleans up after every scenario.
    func testEveryScenarioTheLiveRunnerCanRunPasses() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["POND_LIVE_URL"].flatMap(URL.init(string:)),
              let invite = environment["POND_LIVE_INVITE"].flatMap(Invite.init)
        else { throw XCTSkip("set POND_LIVE_URL and POND_LIVE_INVITE to run the scenarios against a backend") }

        let file = try ConformanceFile.load()
        let backend = HTTPConformanceBackend(
            baseURL: url, invite: invite, transport: URLSessionTransport(), enrollsDevices: true,
            deviceOnly: environment["POND_LIVE_DEVICE_ONLY"] == "1"
        )
        try await backend.prepare()
        let report = await ConformanceRunner(backend: backend, seed: UInt64(Date().timeIntervalSince1970)).run(file)
        await backend.finish()
        XCTAssertEqual(report.failures, [], "\(report.failures.count) of \(report.ran.count) scenarios failed")
        XCTAssertEqual(report.ran.count, 58, "the README says the live runner runs 58")
    }

    /// The same backend class and runner with no network: every scenario that needs neither a
    /// new space, a clock nor HTTP details, through real request and reply bytes, with the
    /// clean-up a runner without `fresh` owes the space.
    func testTheLiveRunnerSpeaksHTTPAndLeavesTheSpaceClean() async throws {
        let file = try ConformanceFile.load()
        let loopback = LoopbackServer()
        let backend = HTTPConformanceBackend(baseURL: loopback.baseURL, invite: loopback.invite, transport: loopback, enrollsDevices: false)
        try await backend.prepare()
        XCTAssertEqual(backend.memberA, loopback.space.members[0].id.rawValue)

        // The space's hourly budgets would run out, as the README says they do for a kept space.
        loopback.records.limits.writeUnitsPerHour = 1_000_000
        loopback.records.limits.uploadsPerHour = 1_000_000
        let report = await ConformanceRunner(backend: backend, seed: 7).run(file)
        XCTAssertEqual(report.failures, [])
        let needsNothing = file.scenarios.filter(\.needs.isEmpty).map(\.name)
        XCTAssertEqual(report.ran, needsNothing)
        XCTAssertGreaterThan(report.ran.count, 30)

        // No record is left, for either member.
        for member in loopback.space.members {
            XCTAssertTrue(try loopback.records.everything(for: member.id).isEmpty)
        }
        // (Media no record ever named stays until the server's weekly sweep, as on a real backend.)
        XCTAssertEqual(Set(loopback.requests.map { $0.headers["Authorization"] }), ["Bearer \(loopback.invite)"])
    }
}
