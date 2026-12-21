import Foundation

/// The plumbing every client of the backend shares: one place that adds `Authorization` and
/// `X-Member`, makes the round trip and maps what came back to `APIError`. Stateless: one value
/// can be shared freely.
public struct PondHTTP: Sendable {
    /// Who the requests are made as.
    public enum Auth: Hashable, Sendable {
        /// No credentials: only creating a space works.
        case anonymous
        /// Holding an invite but not yet knowing which member this is: enough to read the space.
        case invite(Invite)
        /// The invite and who is holding the phone: sent as `Authorization` and `X-Member`.
        case member(Invite, MemberID)
        /// A device's own token: the server derives the member from it, and no `X-Member` is sent
        /// (docs/RECORDS.md, section 4.1).
        case device(DeviceToken)
    }

    /// How long a request may take, in seconds, before it fails as a transport error.
    public static let timeout: TimeInterval = 20

    private let root: String
    private let auth: Auth
    private let transport: any HTTPTransport

    /// Requests to the backend at `baseURL`, made as `auth`.
    public init(baseURL: URL, auth: Auth, transport: any HTTPTransport = URLSessionTransport()) {
        let base = baseURL.absoluteString
        root = base.hasSuffix("/") ? String(base.dropLast()) : base
        self.auth = auth
        self.transport = transport
    }

    /// One round trip. Returns whatever HTTP status came back; throws only `.transport`.
    public func exchange(_ method: String, _ path: String, headers extra: [String: String] = [:], body: Data? = nil) async throws -> HTTPResponse {
        guard let url = URL(string: root + path) else { throw APIError.transport("Not a URL: \(root + path)") }
        var headers = extra
        headers["Accept"] = "application/json"
        switch auth {
        case .anonymous:
            break
        case .invite(let invite):
            headers["Authorization"] = "Bearer \(invite)"
        case .member(let invite, let member):
            headers["Authorization"] = "Bearer \(invite)"
            headers["X-Member"] = member.rawValue
        case .device(let token):
            headers["Authorization"] = "Bearer \(token)"
        }
        do {
            return try await transport.send(HTTPRequest(method: method, url: url, headers: headers, body: body, timeout: Self.timeout))
        } catch {
            throw APIError.transport(error.localizedDescription)
        }
    }

    /// Returns a 2xx response as it is and throws the `APIError` any other status stands for.
    public func checked(_ response: HTTPResponse) throws -> HTTPResponse {
        switch response.status {
        case 200..<300: return response
        case 401: throw APIError.unauthorized
        case 429: throw APIError.rateLimited
        default:
            struct Envelope: Decodable {
                struct Failure: Decodable { let code: String; let message: String }
                let error: Failure
            }
            let failure = (try? JSONDecoder().decode(Envelope.self, from: response.body))?.error
            // Only the API's own 404 says "there is no such thing". The host's 404 page (no
            // deployment, no route to the function) says nothing about what was asked for.
            if response.status == 404, failure?.code == "not_found" { throw APIError.notFound }
            throw APIError.server(status: response.status, code: failure?.code ?? "", message: failure?.message ?? "")
        }
    }

    /// The response's body as JSON of the type asked for. Throws `APIError.decoding` when it is not.
    public func decode<Value: Decodable>(_ response: HTTPResponse) throws -> Value {
        do { return try JSONDecoder().decode(Value.self, from: response.body) } catch {
            throw APIError.decoding(String(describing: error))
        }
    }

    /// Percent-encodes everything outside RFC 3986 "unreserved", so a key can never add a path
    /// segment or a query to the URL it is placed in.
    public static func segment(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
