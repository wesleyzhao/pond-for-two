import Foundation

/// The credential for a space, shared between its members as `<spaceId>.<secret>`.
public struct Invite: Hashable, Codable, Sendable, LosslessStringConvertible {
    public let spaceID: String
    public let secret: String

    /// Parses a pasted invite. Surrounding whitespace is ignored; anything else that is not
    /// exactly two non-empty parts joined by one dot, each made only of characters that are
    /// legal in a Bearer token, is rejected.
    public init?(_ string: String) {
        let parts = string.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2, parts.allSatisfy({ !$0.isEmpty && $0.unicodeScalars.allSatisfy(Invite.allowed.contains) })
        else { return nil }
        spaceID = String(parts[0])
        secret = String(parts[1])
    }

    public var description: String { "\(spaceID).\(secret)" }

    private static let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_~+/=")

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let invite = Invite(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Malformed invite")
        }
        self = invite
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// Everything needed to talk to the backend as one member of one space.
public struct Session: Hashable, Codable, Sendable {
    public let baseURL: URL
    public let invite: Invite
    public let me: MemberID

    public init(baseURL: URL, invite: Invite, me: MemberID) {
        self.baseURL = baseURL
        self.invite = invite
        self.me = me
    }
}
