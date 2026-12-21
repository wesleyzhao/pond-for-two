import Foundation
import PondCore
import XCTest

// Runs docs/conformance/records.json as docs/conformance/README.md defines it. The same runner
// drives the in-memory server (RecordsConformanceTests) and a server over HTTP
// (RecordsLiveConformanceTests), through `ConformanceBackend`.

/// Whose credential a request carries.
enum ConformanceCredential: Hashable {
    /// The standard credential of member `a` or `b`.
    case standard(String)
    /// Exactly these headers, either of which may be left off. Needs `http`.
    case headers(authorization: String?, member: String?)
}

struct ConformanceRequest {
    enum Route: Hashable {
        case sync
        case media(String)
        case devices
        case deviceMe
        case device(String)
    }

    var method: String
    var route: Route
    var credential: ConformanceCredential
    var query: [(String, String)] = []
    var contentType: String?
    var json: JSONValue?
    var bytes: Data?
}

struct ConformanceReply {
    var status: Int
    /// The body when it parsed as JSON.
    var json: JSONValue?
    var bytes = Data()
    /// Reply headers by lower-case name. Empty for a backend without `http`.
    var headers: [String: String] = [:]
    var contentType: String?
}

/// What the runner needs from the thing under test.
protocol ConformanceBackend: AnyObject {
    /// What this backend can do, in the README's words: `fresh`, `clock`, `http`, `header-auth`, `device-only`.
    var capabilities: Set<String> { get }
    var memberA: String { get }
    var memberB: String { get }
    /// With `http`: the space id and the invite, for the credential forms a scenario spells out.
    var spaceID: String? { get }
    var invite: String? { get }
    /// A cursor this runner already has for the space, 0 if none.
    var knownCursor: Int { get set }
    /// Called before each scenario. A `fresh` backend starts a new space here.
    func begin() async throws
    func send(_ request: ConformanceRequest) async throws -> ConformanceReply
    func wait(milliseconds: Int) async throws
}

struct ConformanceFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

struct ConformanceScenario {
    let name: String
    let proves: String
    let needs: [String]
    let steps: [JSONValue]
}

struct ConformanceFile {
    let scenarios: [ConformanceScenario]

    /// Finds docs/conformance/records.json by walking up from this source file. Throws when it
    /// is not there: a missing file is a failure, never a skip.
    static func load(from file: String = #filePath) throws -> ConformanceFile {
        var folder = URL(fileURLWithPath: file).deletingLastPathComponent()
        var found: URL?
        for _ in 0..<12 {
            let candidate = folder.appendingPathComponent("docs/conformance/records.json")
            if FileManager.default.fileExists(atPath: candidate.path) { found = candidate; break }
            folder = folder.deletingLastPathComponent()
        }
        guard let found else {
            throw ConformanceFailure("docs/conformance/records.json was not found above \(file)")
        }
        let root = try JSONValue(parsing: try Data(contentsOf: found))
        guard let top = root.objectValue, Set(top.keys) == ["format", "contract", "scenarios"] else {
            throw ConformanceFailure("records.json: the top level must be exactly format, contract and scenarios")
        }
        guard top["format"] == 1 else { throw ConformanceFailure("records.json: this runner knows format 1 only") }
        guard top["contract"] == "docs/RECORDS.md" else { throw ConformanceFailure("records.json: contract must be docs/RECORDS.md") }
        var scenarios: [ConformanceScenario] = []
        for entry in top["scenarios"]?.arrayValue ?? [] {
            guard let fields = entry.objectValue, Set(fields.keys).isSubset(of: ["name", "proves", "needs", "steps"]),
                  let name = fields["name"]?.stringValue, let proves = fields["proves"]?.stringValue,
                  let steps = fields["steps"]?.arrayValue
            else { throw ConformanceFailure("records.json: a scenario has a field this runner does not know, or lacks one") }
            let needs = (fields["needs"]?.arrayValue ?? []).compactMap(\.stringValue)
            scenarios.append(ConformanceScenario(name: name, proves: proves, needs: needs, steps: steps))
        }
        guard Set(scenarios.map(\.name)).count == scenarios.count else {
            throw ConformanceFailure("records.json: two scenarios have the same name")
        }
        return ConformanceFile(scenarios: scenarios)
    }
}

/// The outcome of running a file against one backend.
struct ConformanceReport {
    var ran: [String] = []
    /// Scenario name to the capabilities it needs and the backend lacks.
    var skipped: [(name: String, missing: [String])] = []
    var failures: [String] = []
}

/// Seeded when a seed is given, the system's generator otherwise.
struct ConformanceRandom: RandomNumberGenerator {
    var seeded: SeededRandom?

    mutating func next() -> UInt64 {
        if seeded != nil { return seeded!.next() }
        var system = SystemRandomNumberGenerator()
        return system.next()
    }
}

final class ConformanceRunner {
    private let backend: any ConformanceBackend
    private var random: ConformanceRandom
    /// Whether to leave the space as it was found after each scenario (a runner without `fresh`).
    private var cleansUp: Bool { !backend.capabilities.contains("fresh") }

    // Per scenario.
    private var namespace = ""
    private var uuids: [String] = []
    private var variables: [String: JSONValue] = [:]
    private var devices: [String: (id: String, token: String)] = [:]

    /// - Parameter seed: makes the namespaces and UUIDs the same on every run. Leave it out
    ///   against a kept space, where a namespace must not meet last week's records.
    init(backend: any ConformanceBackend, seed: UInt64? = nil) {
        self.backend = backend
        random = ConformanceRandom(seeded: seed.map(SeededRandom.init(seed:)))
    }

    func run(_ file: ConformanceFile, only names: Set<String>? = nil) async -> ConformanceReport {
        var report = ConformanceReport()
        for scenario in file.scenarios where names?.contains(scenario.name) ?? true {
            let missing = scenario.needs.filter { !backend.capabilities.contains($0) }
            guard missing.isEmpty else {
                report.skipped.append((scenario.name, missing))
                continue
            }
            report.ran.append(scenario.name)
            do {
                try await run(scenario)
            } catch {
                report.failures.append("\(scenario.name): \(error)")
            }
        }
        return report
    }

    private func run(_ scenario: ConformanceScenario) async throws {
        try await backend.begin()
        namespace = "t" + String((0..<8).map { _ in Array("0123456789abcdefghijklmnopqrstuvwxyz").randomElement(using: &random)! })
        uuids = (0..<9).map { _ in randomUUID() }
        variables = [:]
        devices = [:]

        // The setup write: after it the counter is at least 1, so "since start" is never a pull from 0.
        let setup: JSONValue = [
            "id": "setup", "op": "put", "collection": "conformance.setup", "key": .string(namespace), "value": ["v": 1],
        ]
        var reply = try await sync(.standard("a"), body: ["since": .int(backend.knownCursor), "mutations": [setup]], step: "setup")
        while reply["more"] == true {
            reply = try await sync(.standard("a"), body: ["since": reply["cursor"] ?? 0], step: "setup")
        }
        guard let start = reply["cursor"]?.intValue else { throw ConformanceFailure("setup: the reply has no cursor") }
        variables["start"] = .int(start)
        backend.knownCursor = start

        var failure: Error?
        for (index, raw) in scenario.steps.enumerated() {
            do {
                try await perform(substitute(raw, copy: nil), label: "step \(index + 1)")
            } catch {
                failure = ConformanceFailure("step \(index + 1) of \(scenario.steps.count): \(error)")
                break
            }
        }
        if cleansUp {
            do { try await cleanUp() } catch { failure = failure ?? ConformanceFailure("clean-up: \(error)") }
        }
        if let failure { throw failure }
    }

    // MARK: Steps

    private func perform(_ step: JSONValue, label: String) async throws {
        guard let fields = step.objectValue, let action = fields["do"]?.stringValue else {
            throw ConformanceFailure("a step must be an object with \"do\"")
        }
        let times = fields["times"]?.intValue ?? 1
        let expect = fields["expect"]?.objectValue ?? [:]
        func known(_ names: Set<String>, expect expected: Set<String>) throws {
            let extra = Set(fields.keys).subtracting(names).union(Set(expect.keys).subtracting(expected).map { "expect.\($0)" })
            guard extra.isEmpty else { throw ConformanceFailure("\(action): fields this runner does not know: \(extra.sorted())") }
        }
        switch action {
        case "wait":
            try known(["do", "ms"], expect: [])
            guard let ms = fields["ms"]?.intValue else { throw ConformanceFailure("wait: needs ms") }
            try await backend.wait(milliseconds: ms)
        case "sync":
            try known(["do", "as", "since", "limit", "mutations", "generate", "body", "drain", "expect", "times"],
                      expect: ["status", "error", "reply", "counts"])
            for _ in 0..<times { try await syncStep(fields, expect) }
        case "media.put":
            try known(["do", "as", "id", "collection", "key", "gate", "type", "body", "expect", "times"],
                      expect: ["status", "error", "reply"])
            for _ in 0..<times { try await mediaPut(fields, expect) }
        case "media.get":
            try known(["do", "as", "id", "expect", "times"], expect: ["status", "error", "type", "body", "headers"])
            for _ in 0..<times { try await mediaGet(fields, expect) }
        case "media.delete":
            try known(["do", "as", "id", "expect", "times"], expect: ["status", "error"])
            for _ in 0..<times { try await mediaDelete(fields, expect) }
        case "device.enroll":
            try known(["do", "as", "member", "name", "platform", "build", "save", "expect"], expect: ["status", "error", "reply"])
            try await deviceEnroll(fields, expect)
        case "device.list":
            try known(["do", "as", "expect"], expect: ["status", "error", "reply", "without"])
            try await deviceList(fields, expect)
        case "device.update":
            try known(["do", "as", "body", "expect"], expect: ["status", "error", "reply"])
            let reply = try await backend.send(ConformanceRequest(
                method: "PATCH", route: .deviceMe, credential: try credential(fields["as"]), json: fields["body"] ?? [:]
            ))
            try checkStatus(reply, expect)
            if let pattern = expect["reply"] { try match(pattern, reply.json, at: "reply") }
        case "device.remove":
            try known(["do", "as", "device", "id", "expect"], expect: ["status", "error"])
            let id: String
            if let name = fields["device"]?.stringValue {
                guard let saved = devices[name] else { throw ConformanceFailure("device.remove: no device was saved as \(name)") }
                id = saved.id
            } else {
                id = fields["id"]?.stringValue ?? ""
            }
            let reply = try await backend.send(ConformanceRequest(method: "DELETE", route: .device(id), credential: try credential(fields["as"])))
            try checkStatus(reply, expect)
        default:
            throw ConformanceFailure("a step this runner does not know: \(action)")
        }
    }

    private func syncStep(_ fields: [String: JSONValue], _ expect: [String: JSONValue]) async throws {
        let sender = try credential(fields["as"])
        var body: JSONValue
        if let whole = fields["body"] {
            body = whole
            if var object = whole.objectValue, let since = object["since"]?.stringValue, since.hasPrefix("$") {
                object["since"] = try number(since)
                body = .object(object)
            }
        } else {
            var object: [String: JSONValue] = [:]
            if let since = fields["since"] {
                if let reference = since.stringValue, reference.hasPrefix("$") {
                    object["since"] = try number(reference)
                } else {
                    object["since"] = since
                }
            }
            if let limit = fields["limit"] { object["limit"] = limit }
            var mutations = fields["mutations"]?.arrayValue ?? []
            if let generate = fields["generate"]?.objectValue, let count = generate["count"]?.intValue, let template = generate["mutation"] {
                for copy in 1...max(count, 1) where count > 0 { mutations.append(substitute(template, copy: copy)) }
            }
            if fields["mutations"] != nil || fields["generate"] != nil { object["mutations"] = .array(mutations) }
            body = .object(object)
        }

        let reply = try await backend.send(ConformanceRequest(method: "POST", route: .sync, credential: sender, json: body))
        try checkStatus(reply, expect)
        guard reply.status == 200 else { return }
        guard var combined = reply.json?.objectValue else { throw ConformanceFailure("the reply is not a JSON object") }
        try checkSyncReply(combined, request: body)
        if fields["drain"] == true {
            var records = combined["records"]?.arrayValue ?? []
            var page = combined
            while page["more"] == true {
                var next: [String: JSONValue] = ["since": page["cursor"] ?? 0]
                if let limit = fields["limit"] { next["limit"] = limit }
                let following = try await backend.send(ConformanceRequest(method: "POST", route: .sync, credential: sender, json: .object(next)))
                guard following.status == 200, let object = following.json?.objectValue else {
                    throw ConformanceFailure("draining: status \(following.status)")
                }
                try checkSyncReply(object, request: .object(next))
                page = object
                records += object["records"]?.arrayValue ?? []
            }
            combined["records"] = .array(records)
            combined["cursor"] = page["cursor"]
            combined["more"] = page["more"]
        }
        if case .standard = sender, let cursor = combined["cursor"]?.intValue, combined["reset"] != true {
            backend.knownCursor = max(backend.knownCursor, cursor)
        }
        // What else lives in the space is none of the scenario's business.
        combined["records"] = .array((combined["records"]?.arrayValue ?? []).filter {
            ($0["collection"]?.stringValue ?? "").hasPrefix(namespace)
        })
        if let pattern = expect["reply"] { try matchReply(pattern, .object(combined)) }
        if let counts = expect["counts"]?.objectValue {
            for (field, wanted) in counts {
                let actual = combined[field]?.arrayValue?.count
                guard actual == wanted.intValue else {
                    throw ConformanceFailure("counts.\(field): expected \(wanted.compactString), got \(actual.map(String.init) ?? "none")")
                }
            }
        }
    }

    private func mediaPut(_ fields: [String: JSONValue], _ expect: [String: JSONValue]) async throws {
        var query: [(String, String)] = []
        for name in ["collection", "key", "gate"] {
            if let value = fields[name]?.stringValue { query.append((name, value)) }
        }
        let reply = try await backend.send(ConformanceRequest(
            method: "PUT", route: .media(fields["id"]?.stringValue ?? ""), credential: try credential(fields["as"]),
            query: query, contentType: fields["type"]?.stringValue, bytes: try filled(fields["body"])
        ))
        try checkStatus(reply, expect)
        if let pattern = expect["reply"] { try match(pattern, reply.json, at: "reply") }
    }

    private func mediaGet(_ fields: [String: JSONValue], _ expect: [String: JSONValue]) async throws {
        let reply = try await backend.send(ConformanceRequest(
            method: "GET", route: .media(fields["id"]?.stringValue ?? ""), credential: try credential(fields["as"])
        ))
        try checkStatus(reply, expect)
        if reply.status < 400 {
            guard let type = expect["type"]?.stringValue, let body = expect["body"] else {
                throw ConformanceFailure("media.get: a successful step must expect type and body")
            }
            guard reply.contentType == type else { throw ConformanceFailure("Content-Type: expected \(type), got \(reply.contentType ?? "none")") }
            guard reply.bytes == (try filled(body)) else { throw ConformanceFailure("the bytes differ: got \(reply.bytes.count) of them") }
        }
        for (name, wanted) in expect["headers"]?.objectValue ?? [:] {
            guard reply.headers[name] == wanted.stringValue else {
                throw ConformanceFailure("header \(name): expected \(wanted.compactString), got \(reply.headers[name] ?? "none")")
            }
        }
    }

    private func mediaDelete(_ fields: [String: JSONValue], _ expect: [String: JSONValue]) async throws {
        let reply = try await backend.send(ConformanceRequest(
            method: "DELETE", route: .media(fields["id"]?.stringValue ?? ""), credential: try credential(fields["as"])
        ))
        try checkStatus(reply, expect)
    }

    private func deviceEnroll(_ fields: [String: JSONValue], _ expect: [String: JSONValue]) async throws {
        var body: [String: JSONValue] = [:]
        if let member = fields["member"]?.stringValue {
            body["member"] = .string(member == "$a" ? backend.memberA : member == "$b" ? backend.memberB : member)
        }
        for name in ["name", "platform", "build"] { body[name] = fields[name] }
        let reply = try await backend.send(ConformanceRequest(
            method: "POST", route: .devices, credential: try credential(fields["as"]), json: .object(body)
        ))
        if reply.status == 201 {
            guard let id = reply.json?["device"]?["id"]?.stringValue, let token = reply.json?["token"]?.stringValue else {
                throw ConformanceFailure("device.enroll: the reply has no device id or token")
            }
            let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            let base64url = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
            guard parts.count == 3, parts[0] == backend.spaceID, parts[1] == id, parts[2].count == 43, parts[2].allSatisfy(base64url.contains) else {
                throw ConformanceFailure("device.enroll: the token is not <space id>.<device id>.<43 base64url characters>")
            }
            if let name = fields["save"]?.stringValue { devices[name] = (id, token) }
        } else if fields["save"] != nil {
            throw ConformanceFailure("device.enroll: a step with save must be answered 201, got \(reply.status)")
        }
        try checkStatus(reply, expect)
        if let pattern = expect["reply"] { try match(pattern, reply.json, at: "reply") }
    }

    private func deviceList(_ fields: [String: JSONValue], _ expect: [String: JSONValue]) async throws {
        let reply = try await backend.send(ConformanceRequest(method: "GET", route: .devices, credential: try credential(fields["as"])))
        try checkStatus(reply, expect)
        guard reply.status == 200 else { return }
        let listed = reply.json?["devices"]?.arrayValue ?? []
        guard listed.filter({ $0["current"] == true }).count == 1 else {
            throw ConformanceFailure("device.list: exactly one device must be current")
        }
        for pattern in expect["reply"]?["devices"]?.arrayValue ?? [] {
            guard let reference = pattern["id"]?.stringValue, reference.hasPrefix("$device:"),
                  let saved = devices[String(reference.dropFirst("$device:".count))]
            else { throw ConformanceFailure("device.list: every pattern names a saved device as its id") }
            guard let device = listed.first(where: { $0["id"]?.stringValue == saved.id }) else {
                throw ConformanceFailure("device.list: \(reference) is not listed")
            }
            try match(pattern, device, at: "devices[\(reference)]")
        }
        for name in (expect["without"]?.arrayValue ?? []).compactMap(\.stringValue) {
            if let saved = devices[name], listed.contains(where: { $0["id"]?.stringValue == saved.id }) {
                throw ConformanceFailure("device.list: \(name) is listed and must not be")
            }
        }
    }

    // MARK: Who sends

    private func credential(_ raw: JSONValue?) throws -> ConformanceCredential {
        guard let raw else { throw ConformanceFailure("the step has no \"as\"") }
        if let name = raw.stringValue {
            switch name {
            case "a", "b": return .standard(name)
            case "nobody": return .headers(authorization: nil, member: nil)
            default: throw ConformanceFailure("as: \(name) is not a sender")
            }
        }
        guard let form = raw.objectValue else { throw ConformanceFailure("as: must be a name or an object") }
        func memberHeader(_ value: JSONValue?) -> String? {
            switch value?.stringValue {
            case "a": return backend.memberA
            case "b": return backend.memberB
            case let text: return text
            }
        }
        func bearer(_ token: String) -> String { "Bearer \(token)" }
        guard let space = backend.spaceID, let invite = backend.invite else {
            throw ConformanceFailure("as: this sender needs a backend that speaks HTTP")
        }
        if let member = form["invite"] {
            return .headers(authorization: bearer(invite), member: member.isNull ? nil : memberHeader(member))
        }
        if let wrong = form["wrong"]?.stringValue {
            let secret = String(repeating: "x", count: 43)
            if wrong == "invite" { return .headers(authorization: bearer("\(space).\(secret)"), member: backend.memberA) }
            guard let name = form["device"]?.stringValue, let saved = devices[name] else {
                throw ConformanceFailure("as: wrong device needs a saved device")
            }
            return .headers(authorization: bearer("\(space).\(saved.id).\(secret)"), member: nil)
        }
        if let name = form["device"]?.stringValue {
            guard let saved = devices[name] else { throw ConformanceFailure("as: no device was saved as \(name)") }
            return .headers(authorization: bearer(saved.token), member: memberHeader(form["member"]))
        }
        if let text = form["bearer"]?.stringValue { return .headers(authorization: bearer(text), member: nil) }
        throw ConformanceFailure("as: \(raw.compactString) is not a sender")
    }

    // MARK: Templates

    /// Replaces the templates in every string value, not in keys. `copy` is `{i}` inside generate.
    private func substitute(_ value: JSONValue, copy: Int?) -> JSONValue {
        switch value {
        case .string(let text): return .string(substitute(text, copy: copy))
        case .array(let elements): return .array(elements.map { substitute($0, copy: copy) })
        case .object(let members): return .object(members.mapValues { substitute($0, copy: copy) })
        default: return value
        }
    }

    private func substitute(_ text: String, copy: Int?) -> String {
        guard text.contains("{") else { return text }
        var result = text.replacingOccurrences(of: "{ns}", with: namespace)
        for (index, uuid) in uuids.enumerated() { result = result.replacingOccurrences(of: "{uuid\(index + 1)}", with: uuid) }
        if let copy { result = result.replacingOccurrences(of: "{i}", with: String(copy)) }
        while let open = result.range(of: "{repeat:"), let close = result.range(of: "}", range: open.upperBound..<result.endIndex) {
            let parts = result[open.upperBound..<close.lowerBound].split(separator: ":")
            guard parts.count == 2, let count = Int(parts[1]) else { break }
            result.replaceSubrange(open.lowerBound..<close.upperBound, with: String(repeating: String(parts[0]), count: count))
        }
        return result
    }

    private func randomUUID() -> String {
        var bytes = (0..<16).map { _ in UInt8.random(in: 0...255, using: &random) }
        bytes[6] = bytes[6] & 0x0F | 0x40
        bytes[8] = bytes[8] & 0x3F | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let cuts = [8, 12, 16, 20]
        var text = ""
        for (index, character) in hex.enumerated() {
            if cuts.contains(index) { text.append("-") }
            text.append(character)
        }
        return text
    }

    private func filled(_ raw: JSONValue?) throws -> Data {
        guard let fill = raw?["fill"]?.intValue, let size = raw?["size"]?.intValue, (0...255).contains(fill) else {
            throw ConformanceFailure("a media body must be { fill, size }")
        }
        return Data(repeating: UInt8(fill), count: size)
    }

    /// `$var:NAME` or `$plus:NAME:N` as a number.
    private func number(_ reference: String) throws -> JSONValue {
        let parts = reference.split(separator: ":").map(String.init)
        if parts.count == 2, parts[0] == "$var", let value = variables[parts[1]] { return value }
        if parts.count == 3, parts[0] == "$plus", let base = variables[parts[1]]?.intValue, let add = Int(parts[2]) { return .int(base + add) }
        throw ConformanceFailure("\(reference) does not name a saved number")
    }

    // MARK: Checks every reply gets

    private func checkStatus(_ reply: ConformanceReply, _ expect: [String: JSONValue]) throws {
        let wanted = expect["status"]?.intValue ?? 200
        guard reply.status == wanted else {
            throw ConformanceFailure("status: expected \(wanted), got \(reply.status) \(reply.json?.compactString.prefix(300) ?? "")")
        }
        if reply.status >= 400 {
            guard let code = reply.json?["error"]?["code"]?.stringValue, reply.json?["error"]?["message"]?.stringValue != nil else {
                throw ConformanceFailure("a refusal must carry the error envelope with code and message")
            }
            guard let wantedCode = expect["error"]?.stringValue else { throw ConformanceFailure("the step expects a refusal without saying which") }
            guard code == wantedCode else { throw ConformanceFailure("error: expected \(wantedCode), got \(code)") }
        } else if expect["error"] != nil {
            throw ConformanceFailure("the step expects an error code with a status under 400")
        }
    }

    private func checkSyncReply(_ reply: [String: JSONValue], request: JSONValue) throws {
        for field in ["cursor", "minBuild", "now"] {
            guard let number = reply[field]?.intValue, number >= 0, reply[field]?.boolValue == nil else {
                throw ConformanceFailure("reply.\(field) must be an integer")
            }
        }
        for field in ["more", "reset"] {
            guard reply[field]?.boolValue != nil else { throw ConformanceFailure("reply.\(field) must be a boolean") }
        }
        let sent = (request["mutations"]?.arrayValue ?? []).map { $0["id"] }
        guard let results = reply["results"]?.arrayValue, results.map({ $0["id"] }) == sent else {
            throw ConformanceFailure("reply.results must answer each mutation, in order")
        }
        guard let records = reply["records"]?.arrayValue else { throw ConformanceFailure("reply.records must be a list") }
        let cursor = reply["cursor"]?.intValue ?? 0
        if reply["reset"] == true {
            guard cursor == 0, reply["more"] == false, records.isEmpty else {
                throw ConformanceFailure("a reset reply has cursor 0, more false and no records")
            }
        } else {
            let since = request["since"]?.intValue ?? 0
            guard cursor >= since else { throw ConformanceFailure("cursor \(cursor) is before since \(since)") }
            var previous: (Int, RecordID)?
            for record in records {
                guard let seq = record["seq"]?.intValue, let collection = record["collection"]?.stringValue,
                      let owner = record["owner"]?.stringValue, let key = record["key"]?.stringValue
                else { throw ConformanceFailure("a record lacks seq, collection, owner or key") }
                guard since < seq, seq <= cursor else { throw ConformanceFailure("a record's seq \(seq) is outside (\(since), \(cursor)]") }
                let position = (seq, RecordID(collection: collection, owner: owner, key: key))
                if let previous, !(previous < position) { throw ConformanceFailure("records are not in order of seq, collection, owner, key") }
                previous = position
            }
        }
        for record in records + results.compactMap({ $0["record"] }) {
            guard let fields = record.objectValue else { throw ConformanceFailure("a record must be an object") }
            if fields.values.contains(where: \.isNull) { throw ConformanceFailure("a field of a record is null") }
            let deleted = fields["deleted"] == true, sealed = fields["sealed"] == true
            if sealed, fields["value"] != nil || deleted { throw ConformanceFailure("a sealed record has no value and is not deleted") }
            if deleted, fields["value"] != nil || fields["notify"] != nil { throw ConformanceFailure("a tombstone has no value and no notify") }
            if !deleted, !sealed, fields["value"] == nil { throw ConformanceFailure("a readable record has a value") }
        }
    }

    // MARK: Patterns

    /// Matches a whole reply: `records` by identity, everything else as an ordinary pattern.
    private func matchReply(_ pattern: JSONValue, _ actual: JSONValue) throws {
        collectSaves(pattern, actual, records: true)
        try check(pattern, actual, at: "reply", records: true)
    }

    private func match(_ pattern: JSONValue, _ actual: JSONValue?, at path: String) throws {
        collectSaves(pattern, actual, records: false)
        try check(pattern, actual, at: path, records: false)
    }

    private func recordFor(_ pattern: JSONValue, in records: [JSONValue]) -> JSONValue? {
        let wanted = ["collection", "owner", "key"].map { resolved(pattern[$0]) }
        return records.first { record in ["collection", "owner", "key"].map { record[$0] } == wanted }
    }

    /// A pattern field that names an identity: `$a` and `$b` become the member's id.
    private func resolved(_ value: JSONValue?) -> JSONValue? {
        switch value?.stringValue {
        case "$a": return .string(backend.memberA)
        case "$b": return .string(backend.memberB)
        default: return value
        }
    }

    /// A step's `$save` operators all take effect before its other operators are checked.
    private func collectSaves(_ pattern: JSONValue, _ actual: JSONValue?, records: Bool) {
        switch pattern {
        case .string(let text) where text.hasPrefix("$save:"):
            if let actual { variables[String(text.dropFirst("$save:".count))] = actual }
        case .object(let members):
            for (key, sub) in members {
                if records, key == "records", let patterns = sub.arrayValue, let listed = actual?["records"]?.arrayValue {
                    for pattern in patterns { collectSaves(pattern, recordFor(pattern, in: listed), records: false) }
                } else {
                    collectSaves(sub, actual?[key], records: false)
                }
            }
        case .array(let elements):
            for (index, sub) in elements.enumerated() {
                let entries = actual?.arrayValue ?? []
                collectSaves(sub, index < entries.count ? entries[index] : nil, records: false)
            }
        default: break
        }
    }

    private func check(_ pattern: JSONValue, _ actual: JSONValue?, at path: String, records: Bool) throws {
        func fail(_ what: String) -> ConformanceFailure {
            ConformanceFailure("\(path): \(what); got \(actual.map { String($0.compactString.prefix(200)) } ?? "nothing")")
        }
        if let text = pattern.stringValue, text.hasPrefix("$") {
            let parts = text.split(separator: ":", maxSplits: 2).map(String.init)
            switch parts[0] {
            case "$absent":
                if actual != nil { throw fail("must be absent") }
            case "$any", "$save":
                if actual == nil { throw fail("must be present") }
            case "$int":
                guard let number = actual?.intValue, number >= 0 else { throw fail("must be an integer, 0 or more") }
            case "$a":
                if actual != .string(backend.memberA) { throw fail("must be member a") }
            case "$b":
                if actual != .string(backend.memberB) { throw fail("must be member b") }
            case "$var", "$plus":
                let wanted = try number(text)
                if actual != wanted { throw fail("must be \(wanted.compactString)") }
            case "$gt":
                let floor = parts.count > 1 ? (Int(parts[1]) ?? variables[parts[1]]?.intValue) : nil
                guard let floor, let number = actual?.intValue, number > floor else { throw fail("must be greater than \(parts.last ?? "?")") }
            case "$device":
                guard parts.count > 1, let saved = devices[parts[1]] else { throw fail("names a device that was not saved") }
                if actual != .string(saved.id) { throw fail("must be the id of device \(parts[1])") }
            default:
                throw ConformanceFailure("\(path): an operator this runner does not know: \(text)")
            }
            return
        }
        switch pattern {
        case .object(let members):
            guard let actualMembers = actual?.objectValue else { throw fail("must be an object") }
            for (key, sub) in members {
                let field = "\(path).\(key)"
                if records, key == "records", let patterns = sub.arrayValue {
                    let listed = actualMembers["records"]?.arrayValue ?? []
                    guard listed.count == patterns.count else {
                        throw ConformanceFailure("\(field): expected \(patterns.count) records, got \(listed.count): \(String(JSONValue.array(listed).compactString.prefix(400)))")
                    }
                    for pattern in patterns {
                        guard let record = recordFor(pattern, in: listed) else {
                            throw ConformanceFailure("\(field): no record \(["collection", "owner", "key"].map { resolved(pattern[$0])?.compactString ?? "?" })")
                        }
                        try check(pattern, record, at: "\(field)[\(record["key"]?.stringValue ?? "?")]", records: false)
                    }
                } else if key == "value" || key == "notify", !(sub.stringValue?.hasPrefix("$") ?? false) {
                    // The whole field must be equal as JSON, no more and no less.
                    guard actualMembers[key] == sub else {
                        throw ConformanceFailure("\(field): expected \(String(sub.compactString.prefix(200))), got \(actualMembers[key].map { String($0.compactString.prefix(200)) } ?? "nothing")")
                    }
                } else {
                    try check(sub, actualMembers[key], at: field, records: false)
                }
            }
        case .array(let elements):
            guard let entries = actual?.arrayValue, entries.count == elements.count else { throw fail("must be a list of \(elements.count)") }
            for (index, sub) in elements.enumerated() { try check(sub, entries[index], at: "\(path)[\(index)]", records: false) }
        default:
            if actual != pattern { throw fail("must be \(pattern.compactString)") }
        }
    }

    // MARK: Leaving the space as it was found

    /// As a and then as b: pull from 0 and delete every live record of this scenario that the
    /// member can address, and the setup record, in requests of at most 50.
    private func cleanUp() async throws {
        for (letter, member) in [("a", backend.memberA), ("b", backend.memberB)] {
            var mine: [JSONValue] = []
            var reply = try await sync(.standard(letter), body: ["since": 0], step: "clean-up")
            while true {
                for record in reply["records"]?.arrayValue ?? [] where record["deleted"] != true {
                    let collection = record["collection"]?.stringValue ?? ""
                    let owner = record["owner"]?.stringValue ?? ""
                    let isOurs = collection.hasPrefix(namespace) || (collection == "conformance.setup" && record["key"]?.stringValue == namespace)
                    guard isOurs, owner == member || (owner.isEmpty && letter == "a") else { continue }
                    mine.append([
                        "id": .string("c\(mine.count)"), "op": "delete", "collection": .string(collection),
                        "key": record["key"] ?? "", "own": .bool(!owner.isEmpty),
                    ])
                }
                guard reply["more"] == true else { break }
                reply = try await sync(.standard(letter), body: ["since": reply["cursor"] ?? 0], step: "clean-up")
            }
            var start = 0
            while start < mine.count {
                let batch = Array(mine[start..<min(start + 50, mine.count)])
                start += 50
                _ = try await sync(.standard(letter), body: ["since": .int(backend.knownCursor), "mutations": .array(batch)], step: "clean-up")
            }
        }
        // A device a failed scenario left behind is removed too.
        for (_, saved) in devices {
            _ = try? await backend.send(ConformanceRequest(method: "DELETE", route: .device(saved.id), credential: .standard("a")))
        }
    }

    private func sync(_ credential: ConformanceCredential, body: JSONValue, step: String) async throws -> JSONValue {
        let reply = try await backend.send(ConformanceRequest(method: "POST", route: .sync, credential: credential, json: body))
        guard reply.status == 200, let json = reply.json else {
            throw ConformanceFailure("\(step): status \(reply.status) \(reply.json?.compactString.prefix(200) ?? "")")
        }
        return json
    }
}

// MARK: The in-memory backend

/// Scenarios against `InMemoryRecordsServer`: a new server per scenario and a clock the runner moves.
final class InMemoryConformanceBackend: ConformanceBackend, @unchecked Sendable {
    let capabilities: Set<String> = ["fresh", "clock"]
    let memberA = "0b9f6c1e-2a4d-4c7b-8e15-3d2a9f4c6b01"
    let memberB = "e3a1c2d4-5b6f-4a7e-9c80-1f2e3d4c5b02"
    let spaceID: String? = nil
    let invite: String? = nil
    var knownCursor = 0
    /// Makes every put drop its `once` flag, so a test can see the runner catch a broken server.
    var breaksOnceRule = false
    private let lock = NSLock()
    private var millis = 1_797_786_000_000
    private(set) var server = InMemoryRecordsServer()

    private var now: Date {
        lock.withLock { Date(timeIntervalSince1970: Double(millis) / 1000) }
    }

    func begin() async throws {
        server = InMemoryRecordsServer(now: { [unowned self] in self.now })
        knownCursor = 0
    }

    func wait(milliseconds: Int) async throws {
        lock.withLock { millis += milliseconds }
    }

    func send(_ request: ConformanceRequest) async throws -> ConformanceReply {
        guard case .standard(let letter) = request.credential else {
            throw ConformanceFailure("the in-memory server has no credentials to get wrong")
        }
        let caller = InMemoryRecordsServer.Caller(member: MemberID(letter == "a" ? memberA : memberB))
        func parameter(_ name: String) -> String? { request.query.first { $0.0 == name }?.1 }
        switch (request.method, request.route) {
        case ("POST", .sync):
            var body = request.json ?? .null
            if breaksOnceRule, var object = body.objectValue, let mutations = object["mutations"]?.arrayValue {
                object["mutations"] = .array(mutations.map { mutation in
                    guard var fields = mutation.objectValue else { return mutation }
                    fields["once"] = nil
                    return .object(fields)
                })
                body = .object(object)
            }
            let response = server.sync(as: caller, body: body)
            return ConformanceReply(status: response.status, json: response.body)
        case ("PUT", .media(let id)):
            let response = server.putMedia(
                as: caller, id: id, collection: parameter("collection"), key: parameter("key"), gate: parameter("gate"),
                contentType: request.contentType, bytes: request.bytes ?? Data()
            )
            return ConformanceReply(status: response.status, json: response.body)
        case ("GET", .media(let id)):
            let response = server.getMedia(as: caller, id: id)
            return ConformanceReply(status: response.status, json: response.body, bytes: response.bytes, contentType: response.contentType)
        case ("DELETE", .media(let id)):
            let response = server.deleteMedia(as: caller, id: id)
            return ConformanceReply(status: response.status, json: response.body)
        default:
            throw ConformanceFailure("the in-memory server has no such route")
        }
    }
}
