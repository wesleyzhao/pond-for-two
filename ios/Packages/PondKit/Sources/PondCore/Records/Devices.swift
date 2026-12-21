import Foundation

/// A device's own credential, `<spaceId>.<deviceId>.<secret>` (docs/RECORDS.md, section 4.1).
/// The server issues it once, when the device enrolls, and derives the member from it.
public struct DeviceToken: Hashable, Codable, Sendable, LosslessStringConvertible {
    /// The space the device belongs to.
    public let spaceID: String
    /// The device's id, which the server made.
    public let deviceID: String
    /// The secret: 43 characters only this device and the server's hash of them know.
    public let secret: String

    /// Parses a token. Anything that is not exactly three non-empty parts joined by dots, each
    /// made only of characters that are legal in a Bearer token, is rejected.
    public init?(_ string: String) {
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(DeviceToken.allowed.contains) })
        else { return nil }
        spaceID = String(parts[0])
        deviceID = String(parts[1])
        secret = String(parts[2])
    }

    /// The token as it is sent after `Bearer`.
    public var description: String { "\(spaceID).\(deviceID).\(secret)" }

    private static let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_~+/=")

    /// Reads the token from the one string it is on the wire. Throws when it is not a token.
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let token = DeviceToken(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Malformed device token")
        }
        self = token
    }

    /// Writes the token as the one string it is on the wire.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// One enrolled phone of the space, as Pond settings lists it (section 4.5).
public struct Device: Identifiable, Hashable, Codable, Sendable {
    /// The device's id, a UUID the server made.
    public let id: String
    /// The member this device belongs to.
    public let member: MemberID
    /// For people: "Theo's iPhone".
    public var name: String
    /// What kind of device: the app sends `ios`.
    public var platform: String
    /// The app's build number on that device, as it last reported it.
    public var build: Int
    /// Milliseconds since 1970, by the server's clock.
    public let createdAt: Int
    /// When the device's token was last used, refreshed at most hourly.
    public var seenAt: Int
    /// True for the device whose token made the request.
    public var current: Bool

    /// A device as the server describes it.
    public init(id: String, member: MemberID, name: String, platform: String, build: Int, createdAt: Int, seenAt: Int, current: Bool) {
        self.id = id
        self.member = member
        self.name = name
        self.platform = platform
        self.build = build
        self.createdAt = createdAt
        self.seenAt = seenAt
        self.current = current
    }
}

/// What `POST /v1/devices` answers: the device and its token. The token can never be read again.
public struct EnrolledDevice: Hashable, Decodable, Sendable {
    /// The new device.
    public let device: Device
    /// Its token. The server returns it this once and can never show it again: keep it.
    public let token: DeviceToken

    /// What `POST /v1/devices` answers.
    public init(device: Device, token: DeviceToken) {
        self.device = device
        self.token = token
    }
}

/// Fields to change on the caller's own device. `nil` leaves a field as it is.
public struct DevicePatch: Hashable, Sendable {
    /// What to do with the token Apple gave this device for push.
    public enum PushToken: Hashable, Sendable {
        /// Store this token.
        case set(String)
        /// Forget the token the server has.
        case clear
    }

    /// A new name for people to read: "Theo's iPhone".
    public var name: String?
    /// The build the app is now.
    public var build: Int?
    /// Nil: leave the push token as it is.
    public var pushToken: PushToken?

    /// Only the fields given are changed.
    public init(name: String? = nil, build: Int? = nil, pushToken: PushToken? = nil) {
        self.name = name
        self.build = build
        self.pushToken = pushToken
    }
}

extension DevicePatch: Encodable {
    enum CodingKeys: String, CodingKey { case name, build, pushToken }

    /// Writes only the fields that are to change; a push token to forget is written as `null`.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(build, forKey: .build)
        switch pushToken {
        case .set(let token): try c.encode(token, forKey: .pushToken)
        // An explicit null is how the server is told to forget the token.
        case .clear: try c.encodeNil(forKey: .pushToken)
        case nil: break
        }
    }
}

/// The device routes of docs/RECORDS.md, section 4, as plain calls. Which credential each needs
/// is the caller's business: enrolling takes the invite, the other three a device token. The
/// enrollment flow and where the token is kept belong to the shell.
public struct HTTPDevicesAPI: Sendable {
    private let http: PondHTTP

    /// `auth` is the invite for `enroll`, a device token for the rest.
    public init(baseURL: URL, auth: PondHTTP.Auth, transport: any HTTPTransport = URLSessionTransport()) {
        http = PondHTTP(baseURL: baseURL, auth: auth, transport: transport)
    }

    /// `POST /v1/devices`. Not idempotent: every successful call makes a new device.
    public func enroll(member: MemberID, name: String, platform: String = "ios", build: Int) async throws -> EnrolledDevice {
        struct Body: Encodable {
            let member: String, name: String, platform: String, build: Int
        }
        let body = Body(member: member.rawValue, name: name, platform: platform, build: build)
        return try http.decode(try await call("POST", "/v1/devices", json: body))
    }

    /// `GET /v1/devices`: every device of the space, both members', oldest first.
    public func devices() async throws -> [Device] {
        struct Listing: Decodable { let devices: [Device] }
        let listing: Listing = try http.decode(try http.checked(try await http.exchange("GET", "/v1/devices")))
        return listing.devices
    }

    /// `PATCH /v1/devices/me`. The patch must change at least one field.
    public func updateDevice(_ patch: DevicePatch) async throws -> Device {
        struct Reply: Decodable { let device: Device }
        let reply: Reply = try http.decode(try await call("PATCH", "/v1/devices/me", json: patch))
        return reply.device
    }

    /// `DELETE /v1/devices/:id`. Either member's device may remove any device of the space.
    public func removeDevice(id: String) async throws {
        _ = try http.checked(try await http.exchange("DELETE", "/v1/devices/\(PondHTTP.segment(id))"))
    }

    private func call(_ method: String, _ path: String, json: some Encodable) async throws -> HTTPResponse {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let body: Data
        do { body = try encoder.encode(json) } catch { throw APIError.transport("Could not encode the request: \(error)") }
        return try http.checked(try await http.exchange(method, path, headers: ["Content-Type": "application/json"], body: body))
    }
}
