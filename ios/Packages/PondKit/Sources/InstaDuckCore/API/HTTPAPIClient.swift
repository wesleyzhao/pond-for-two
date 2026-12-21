import Foundation
import PondCore

/// `APIClient` over HTTP. Stateless: one value can be shared freely.
public struct HTTPAPIClient: APIClient {
    /// Who the requests are made as.
    public typealias Auth = PondHTTP.Auth

    public static let timeout: TimeInterval = PondHTTP.timeout

    /// Adds the credentials, makes the round trip and maps errors, the same way for every client.
    private let http: PondHTTP
    /// The space's own endpoints are PondCore's; this client only passes them on.
    private let spaceAPI: HTTPSpaceAPI

    public init(baseURL: URL, auth: Auth, transport: any HTTPTransport = URLSessionTransport()) {
        http = PondHTTP(baseURL: baseURL, auth: auth, transport: transport)
        spaceAPI = HTTPSpaceAPI(baseURL: baseURL, auth: auth, transport: transport)
    }

    public init(session: Session, transport: any HTTPTransport = URLSessionTransport()) {
        self.init(baseURL: session.baseURL, auth: .member(session.invite, session.me), transport: transport)
    }

    // MARK: Manifest

    public func manifest(ifNoneMatch etag: String?) async throws -> ManifestFetch {
        let response = try await exchange("GET", "/v1/manifest", headers: etag.map { ["If-None-Match": $0] } ?? [:])
        if response.status == 304 { return .notModified }
        let manifest: Manifest = try decode(try checked(response))
        return .manifest(manifest, etag: response.header("ETag") ?? "\"\(manifest.version)\"")
    }

    public func refreshManifest() async throws -> String {
        struct Refreshed: Decodable { let version: String }
        let refreshed: Refreshed = try decode(try await call("POST", "/v1/manifest/refresh"))
        return refreshed.version
    }

    // MARK: Social

    public func social(since cursor: Int) async throws -> SocialDelta {
        try decode(try await call("GET", "/v1/social?since=\(cursor)"))
    }

    public func setLike(photo: PhotoKey, on: Bool) async throws {
        try await call(on ? "PUT" : "DELETE", "/v1/likes/\(Self.segment(photo.rawValue))")
    }

    public func setSave(photo: PhotoKey, on: Bool) async throws {
        try await call(on ? "PUT" : "DELETE", "/v1/saves/\(Self.segment(photo.rawValue))")
    }

    public func putComment(_ comment: Comment) async throws {
        try await call("PUT", "/v1/comments/\(Self.segment(comment.id))", json: ["photo": comment.photo.rawValue, "text": comment.text])
    }

    public func deleteComment(id: Comment.ID) async throws {
        try await call("DELETE", "/v1/comments/\(Self.segment(id))")
    }

    public func setCommentLike(comment: Comment.ID, on: Bool) async throws {
        try await call(on ? "PUT" : "DELETE", "/v1/comments/\(Self.segment(comment))/like")
    }

    public func setCaption(photo: PhotoKey, text: String, age: TimeInterval) async throws {
        // Whole milliseconds, like every other time on the wire.
        struct Body: Encodable { let text: String; let age: Int }
        // A clock that was set back makes the age negative: that caption counts as written now.
        let milliseconds = min((age > 0 ? age : 0) * 1000, Self.maxAge).rounded()
        let body = Body(text: text, age: Int(milliseconds))
        try await call("PUT", "/v1/captions/\(Self.segment(photo.rawValue))", json: body)
    }

    /// A century in milliseconds: far more than any real age, and small enough to always fit an `Int`.
    private static let maxAge: Double = 100 * 365 * 86_400 * 1000

    // MARK: Space

    public func space() async throws -> Space {
        try await spaceAPI.space()
    }

    public func updateSpace(_ patch: SpacePatch) async throws {
        try await spaceAPI.updateSpace(patch)
    }

    public func updateMember(_ id: MemberID, _ patch: MemberPatch) async throws {
        try await spaceAPI.updateMember(id, patch)
    }

    public func createSpace(_ draft: SpaceDraft) async throws -> CreatedSpace {
        try await spaceAPI.createSpace(draft)
    }

    public func addAlbum(url: String) async throws {
        try await call("POST", "/v1/albums", json: ["url": url])
    }

    public func removeAlbum(id: String) async throws {
        try await call("DELETE", "/v1/albums/\(Self.segment(id))")
    }

    // MARK: Plumbing

    @discardableResult
    private func call(_ method: String, _ path: String) async throws -> HTTPResponse {
        try checked(try await exchange(method, path))
    }

    @discardableResult
    private func call(_ method: String, _ path: String, json: some Encodable) async throws -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body: Data
        do { body = try encoder.encode(json) } catch { throw APIError.transport("Could not encode the request: \(error)") }
        return try checked(try await exchange(method, path, headers: ["Content-Type": "application/json"], body: body))
    }

    private func exchange(_ method: String, _ path: String, headers: [String: String] = [:], body: Data? = nil) async throws -> HTTPResponse {
        try await http.exchange(method, path, headers: headers, body: body)
    }

    private func checked(_ response: HTTPResponse) throws -> HTTPResponse {
        try http.checked(response)
    }

    private func decode<Value: Decodable>(_ response: HTTPResponse) throws -> Value {
        try http.decode(response)
    }

    static func segment(_ raw: String) -> String {
        PondHTTP.segment(raw)
    }
}
