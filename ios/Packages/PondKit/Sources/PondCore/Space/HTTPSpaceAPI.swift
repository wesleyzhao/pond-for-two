import Foundation

/// `SpaceAPI` over HTTP: the four endpoints a space's session rests on. Stateless: one value
/// can be shared freely.
public struct HTTPSpaceAPI: SpaceAPI {
    private let http: PondHTTP

    /// Requests to the backend at `baseURL`, made as `auth`.
    public init(baseURL: URL, auth: PondHTTP.Auth, transport: any HTTPTransport = URLSessionTransport()) {
        http = PondHTTP(baseURL: baseURL, auth: auth, transport: transport)
    }

    public func space() async throws -> Space {
        try http.decode(try http.checked(try await http.exchange("GET", "/v1/space")))
    }

    public func updateSpace(_ patch: SpacePatch) async throws {
        try await send("PATCH", "/v1/space", json: patch)
    }

    public func updateMember(_ id: MemberID, _ patch: MemberPatch) async throws {
        try await send("PATCH", "/v1/members/\(PondHTTP.segment(id.rawValue))", json: patch)
    }

    public func createSpace(_ draft: SpaceDraft) async throws -> CreatedSpace {
        try http.decode(try await send("POST", "/v1/spaces", json: draft))
    }

    @discardableResult
    private func send(_ method: String, _ path: String, json: some Encodable) async throws -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body: Data
        do { body = try encoder.encode(json) } catch { throw APIError.transport("Could not encode the request: \(error)") }
        return try http.checked(try await http.exchange(method, path, headers: ["Content-Type": "application/json"], body: body))
    }
}
