import Foundation

/// Fields to change on the space profile. `nil` leaves a field as it is.
public struct SpacePatch: Hashable, Sendable {
    public var name: String?
    public var handle: String?
    public var bio: String?
    public var avatarKey: PhotoKey?
    public var anniversary: DayStamp?
    /// Removes the anniversary, which `nil` cannot say. Wins over `anniversary` when both are set.
    public var clearsAnniversary: Bool

    public init(
        name: String? = nil, handle: String? = nil, bio: String? = nil,
        avatarKey: PhotoKey? = nil, anniversary: DayStamp? = nil, clearsAnniversary: Bool = false
    ) {
        self.name = name
        self.handle = handle
        self.bio = bio
        self.avatarKey = avatarKey
        self.anniversary = anniversary
        self.clearsAnniversary = clearsAnniversary
    }
}

/// Fields to change on one member. `nil` leaves a field as it is.
public struct MemberPatch: Hashable, Encodable, Sendable {
    public var name: String?
    public var handle: String?
    public var avatarKey: PhotoKey?

    public init(name: String? = nil, handle: String? = nil, avatarKey: PhotoKey? = nil) {
        self.name = name
        self.handle = handle
        self.avatarKey = avatarKey
    }
}

/// What is needed to start a new space: a name for the two and each one's name.
public struct SpaceDraft: Hashable, Sendable {
    public var name: String
    public var memberNames: [String]
    /// Links to shared Google Photos albums. Empty unless someone has one at hand: a space
    /// needs none, and the photo feed asks for its album on its own first screen.
    public var albumURLs: [String]

    public init(name: String, memberNames: [String], albumURLs: [String] = []) {
        self.name = name
        self.memberNames = memberNames
        self.albumURLs = albumURLs
    }
}

/// A freshly created space and the invite that opens it.
public struct CreatedSpace: Hashable, Decodable, Sendable {
    public let space: Space
    public let invite: Invite

    public init(space: Space, invite: Invite) {
        self.space = space
        self.invite = invite
    }
}

/// The space's own endpoints: the ones every mini app's session rests on. Every write is
/// idempotent, so repeating a call whose outcome is unknown is always safe. Implementations
/// never retry.
public protocol SpaceAPI: Sendable {
    func space() async throws -> Space
    func updateSpace(_ patch: SpacePatch) async throws
    func updateMember(_ id: MemberID, _ patch: MemberPatch) async throws
    func createSpace(_ draft: SpaceDraft) async throws -> CreatedSpace
}

/// Why a call to the backend failed.
public enum APIError: Error, Hashable, Sendable {
    /// 401: the invite is wrong or was revoked.
    case unauthorized
    /// The API's own 404: the thing the request names does not exist.
    case notFound
    case rateLimited
    /// Any other non-success status, with the API's error code and message. Both are empty when
    /// the answer did not come from the API itself but from whatever stands in front of it.
    case server(status: Int, code: String, message: String)
    /// The request never got an HTTP answer (offline, timeout, TLS).
    case transport(String)
    /// The answer was not the JSON this build expects.
    case decoding(String)

    /// The code the API answers with when the path is not one of its routes: the deployment is
    /// wrong, not the request.
    public static let noRouteCode = "no_route"
    /// The code the API answers with when the invite is right but the member the phone says it
    /// is does not belong to the space: the session is wrong, not the request.
    public static let notMemberCode = "not_member"

    /// True when the invite opened the space and the member was not found in it.
    public var isNotMember: Bool {
        if case .server(_, APIError.notMemberCode, _) = self { return true }
        return false
    }

    /// True when the API looked at the request and will never accept it, so sending it again is
    /// pointless. A bad invite is not such a case: the request itself may be fine. Neither is a
    /// 4xx that says nothing about the request: one without an error code comes from the host
    /// (no deployment, a blocked or oversized request), "no such route" from a bad deploy, and
    /// "not a member" is about who is asking.
    public var isRejection: Bool {
        switch self {
        case .notFound: return true
        case .server(let status, let code, _):
            return (400..<500).contains(status) && !code.isEmpty
                && code != APIError.noRouteCode && code != APIError.notMemberCode
        case .unauthorized, .rateLimited, .transport, .decoding: return false
        }
    }
}

extension SpacePatch: Encodable {
    enum CodingKeys: String, CodingKey { case name, handle, bio, avatarKey, anniversary }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(handle, forKey: .handle)
        try c.encodeIfPresent(bio, forKey: .bio)
        try c.encodeIfPresent(avatarKey, forKey: .avatarKey)
        if clearsAnniversary {
            // An explicit null is how the server is told to remove the date.
            try c.encodeNil(forKey: .anniversary)
        } else {
            try c.encodeIfPresent(anniversary?.description, forKey: .anniversary)
        }
    }
}

extension SpaceDraft: Encodable {
    enum CodingKeys: String, CodingKey { case name, members, albumUrls }

    public func encode(to encoder: Encoder) throws {
        struct NewMember: Encodable { let name: String }
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(memberNames.map(NewMember.init), forKey: .members)
        try c.encode(albumURLs, forKey: .albumUrls)
    }
}
