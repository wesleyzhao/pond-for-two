import Foundation

/// Bytes a record refers to: a photo. It is uploaded before the record that names it, and the
/// record's value mentions it by `id` (docs/RECORDS.md, sections 3 and 7.4).
public struct Attachment: Hashable, Sendable {
    /// A lower-case UUID, new for every upload: the bytes under an id never change.
    public let id: String
    /// The bytes, as they will be stored and served.
    public let data: Data
    /// `image/heic` or `image/jpeg`.
    public let contentType: String

    /// A new attachment gets a new id unless one is given.
    public init(id: String = Attachment.newID(), data: Data, contentType: String) {
        self.id = id.lowercased()
        self.data = data
        self.contentType = contentType
    }

    /// A random lower-case UUID, for the attachment and for the value that mentions it.
    public static func newID() -> String { UUID().uuidString.lowercased() }
}

/// The record a media object is uploaded for. It must be the collection, key and gate of the
/// record whose value will mention the media (section 3.4).
public struct MediaAddress: Hashable, Codable, Sendable {
    /// The record's collection.
    public var collection: String
    /// The record's key.
    public var key: String
    /// The record's gate, when it has one.
    public var gate: String?

    /// The record the media is for.
    public init(collection: String, key: String, gate: String? = nil) {
        self.collection = collection
        self.key = key
        self.gate = gate
    }
}

/// Media as the server returns it.
public struct MediaObject: Hashable, Codable, Sendable {
    /// The bytes.
    public var data: Data
    /// `image/heic` or `image/jpeg`.
    public var contentType: String

    /// Media with its content type.
    public init(data: Data, contentType: String) {
        self.data = data
        self.contentType = contentType
    }
}

/// The wire for records and their media. Two implementations: `HTTPRecordsAPI` talks to the
/// backend, `InMemoryRecordsAPI` to an `InMemoryRecordsServer` (tests, demo mode, snapshots).
///
/// Every call throws `APIError` and nothing else. Implementations never retry: `RecordSync`
/// decides what a failure means (section 7.5).
public protocol RecordsAPI: Sendable {
    /// `POST /v1/records/sync`: pushes mutations and pulls what changed.
    func sync(_ request: SyncRequest) async throws -> SyncReply
    /// `PUT /v1/media/:id`. Returns normally for `201` (stored) and for `200` (these same bytes
    /// were already there), so an upload is safe to repeat.
    func putMedia(_ attachment: Attachment, for address: MediaAddress) async throws
    /// `GET /v1/media/:id`.
    func media(_ id: String) async throws -> MediaObject
    /// `DELETE /v1/media/:id`. Returns normally whether or not there was such media.
    func deleteMedia(_ id: String) async throws
}

/// `RecordsAPI` over HTTP, on the stack every other client of the backend uses.
public struct HTTPRecordsAPI: RecordsAPI {
    private let http: PondHTTP

    /// Records over HTTP with the credential given: the invite and a member, or a device token.
    public init(baseURL: URL, auth: PondHTTP.Auth, transport: any HTTPTransport = URLSessionTransport()) {
        http = PondHTTP(baseURL: baseURL, auth: auth, transport: transport)
    }

    /// Records as the member of `session`, with the invite form of the credential.
    public init(session: Session, transport: any HTTPTransport = URLSessionTransport()) {
        self.init(baseURL: session.baseURL, auth: .member(session.invite, session.me), transport: transport)
    }

    /// `POST /v1/records/sync`.
    public func sync(_ request: SyncRequest) async throws -> SyncReply {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let body: Data
        do { body = try encoder.encode(request) } catch { throw APIError.transport("Could not encode the request: \(error)") }
        let response = try await http.exchange("POST", "/v1/records/sync", headers: ["Content-Type": "application/json"], body: body)
        // A reply is used only after all of it has decoded.
        return try http.decode(try http.checked(response))
    }

    /// `PUT /v1/media/:id`, with the record it is for in the query.
    public func putMedia(_ attachment: Attachment, for address: MediaAddress) async throws {
        var query = "collection=\(PondHTTP.segment(address.collection))&key=\(PondHTTP.segment(address.key))"
        if let gate = address.gate { query += "&gate=\(PondHTTP.segment(gate))" }
        let response = try await http.exchange(
            "PUT", "/v1/media/\(PondHTTP.segment(attachment.id))?\(query)",
            headers: ["Content-Type": attachment.contentType], body: attachment.data
        )
        _ = try http.checked(response)
    }

    /// `GET /v1/media/:id`.
    public func media(_ id: String) async throws -> MediaObject {
        let response = try http.checked(try await http.exchange("GET", "/v1/media/\(PondHTTP.segment(id))"))
        return MediaObject(data: response.body, contentType: response.header("Content-Type") ?? "application/octet-stream")
    }

    /// `DELETE /v1/media/:id`.
    public func deleteMedia(_ id: String) async throws {
        _ = try http.checked(try await http.exchange("DELETE", "/v1/media/\(PondHTTP.segment(id))"))
    }
}

/// `RecordsAPI` for one member's phone against an `InMemoryRecordsServer`, with a network in
/// between that a test can break: offline, a lost request, a lost reply, an error status.
///
/// `@unchecked Sendable`: the sync engine calls it from its actor while a test changes the
/// faults from the main actor. The faults, the log of requests and the requests being held
/// are read and written only while `lock` is held.
public final class InMemoryRecordsAPI: RecordsAPI, @unchecked Sendable {
    /// What happens to one request.
    public enum Fault: Hashable, Sendable {
        /// It arrives and is answered.
        case none
        /// It never reaches the server.
        case lostRequest
        /// The server does the work and the answer never arrives.
        case lostReply
        /// The server answers this status, with this error code, without doing the work.
        /// An empty code is an answer without the error envelope, as a host's own page is.
        case status(Int, code: String)
    }

    /// The server the requests go to.
    public let server: InMemoryRecordsServer
    /// Who the requests are made as.
    public let caller: InMemoryRecordsServer.Caller
    private let lock = NSLock()
    private var offline = false
    private var planned: [Fault] = []
    private var held = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var sent: [SyncRequest] = []

    /// A phone of `member`. `device` tells two phones of one member apart.
    public init(server: InMemoryRecordsServer, member: MemberID, device: String = "") {
        self.server = server
        caller = InMemoryRecordsServer.Caller(member: member, device: device)
    }

    /// While true no request reaches the server: each fails as a phone without a network does.
    public var isOffline: Bool {
        get { lock.withLock { offline } }
        set { lock.withLock { offline = newValue } }
    }

    /// What happens to the next requests, one fault each, oldest first. Requests after the plan
    /// runs out arrive normally. Replaces an earlier plan.
    public func plan(_ faults: [Fault]) {
        lock.withLock { planned = faults }
    }

    /// Every sync request this phone has put on the wire, lost ones included, oldest first.
    public var syncRequests: [SyncRequest] { lock.withLock { sent } }

    /// Makes every request wait, before it reaches the server, until `release()`. Lets a test
    /// act while a request is in flight.
    public func hold() {
        lock.withLock { held = true }
    }

    /// Lets the waiting requests go on, and stops holding new ones.
    public func release() {
        let resumed: [CheckedContinuation<Void, Never>] = lock.withLock {
            held = false
            defer { waiting = [] }
            return waiting
        }
        for continuation in resumed { continuation.resume() }
    }

    /// How many requests are waiting between `hold()` and `release()`.
    public var heldRequests: Int { lock.withLock { waiting.count } }

    /// One request through the network. `work` runs when the request reaches the server.
    private func travel<Answer>(_ work: () -> Answer) async throws -> Answer {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let waits = lock.withLock {
                if held { waiting.append(continuation) }
                return held
            }
            if !waits { continuation.resume() }
        }
        let fault: Fault? = lock.withLock {
            if offline { return nil }
            return planned.isEmpty ? Fault.none : planned.removeFirst()
        }
        switch fault {
        case nil: throw APIError.transport("The Internet connection appears to be offline.")
        case .lostRequest: throw APIError.transport("The request timed out.")
        case .status(let status, let code):
            throw Self.error(status: status, code: code, message: code.isEmpty ? "" : "Planned by the test.")
        case .lostReply:
            _ = work()
            throw APIError.transport("The request timed out.")
        case .some(.none):
            return work()
        }
    }

    /// The error `PondHTTP.checked` makes of a refusal.
    private static func error(status: Int, code: String, message: String) -> APIError {
        switch status {
        case 401: return .unauthorized
        case 429: return .rateLimited
        case 404 where code == "not_found": return .notFound
        default: return .server(status: status, code: code, message: message)
        }
    }

    private static func checked(_ response: InMemoryRecordsServer.Response) throws {
        guard !(200..<300).contains(response.status) else { return }
        throw error(status: response.status, code: response.errorCode ?? "", message: response.errorMessage ?? "")
    }

    /// One sync request through the test's network.
    public func sync(_ request: SyncRequest) async throws -> SyncReply {
        lock.withLock { sent.append(request) }
        let body: JSONValue
        do { body = try JSONValue(encoding: request) } catch { throw APIError.transport("Could not encode the request: \(error)") }
        let response = try await travel { server.sync(as: caller, body: body) }
        try Self.checked(response)
        do { return try (response.body ?? .null).decode(SyncReply.self) } catch { throw APIError.decoding(String(describing: error)) }
    }

    /// One upload through the test's network.
    public func putMedia(_ attachment: Attachment, for address: MediaAddress) async throws {
        let response = try await travel {
            server.putMedia(
                as: caller, id: attachment.id, collection: address.collection, key: address.key, gate: address.gate,
                contentType: attachment.contentType, bytes: attachment.data
            )
        }
        try Self.checked(response)
    }

    /// One download through the test's network.
    public func media(_ id: String) async throws -> MediaObject {
        let response = try await travel { server.getMedia(as: caller, id: id) }
        guard response.status == 200 else {
            throw Self.error(status: response.status, code: response.errorCode ?? "", message: "")
        }
        return MediaObject(data: response.bytes, contentType: response.contentType ?? "application/octet-stream")
    }

    /// One media delete through the test's network.
    public func deleteMedia(_ id: String) async throws {
        try Self.checked(try await travel { server.deleteMedia(as: caller, id: id) })
    }
}
