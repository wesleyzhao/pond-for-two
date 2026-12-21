import Foundation

/// Stable identity of one person in a space.
public struct MemberID: RawRepresentable, Hashable, Codable, Sendable, Comparable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }
    public static func < (lhs: MemberID, rhs: MemberID) -> Bool { lhs.rawValue < rhs.rawValue }
    public var description: String { rawValue }
}

/// One of the people in a space.
public struct Member: Identifiable, Hashable, Codable, Sendable {
    public let id: MemberID
    public var name: String
    public var handle: String
    public var avatarKey: PhotoKey?

    public init(id: MemberID, name: String, handle: String, avatarKey: PhotoKey? = nil) {
        self.id = id
        self.name = name
        self.handle = handle
        self.avatarKey = avatarKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(MemberID.self, forKey: .id),
            name: try c.decode(String.self, forKey: .name),
            handle: try c.decodeIfPresent(String.self, forKey: .handle) ?? "",
            avatarKey: try c.decodeIfPresent(PhotoKey.self, forKey: .avatarKey)
        )
    }
}

/// One couple: the shared profile and the people in it.
public struct Space: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var handle: String
    public var bio: String
    public var avatarKey: PhotoKey?
    public var anniversary: DayStamp?
    public var members: [Member]

    public init(
        id: String, name: String, handle: String, bio: String = "", avatarKey: PhotoKey? = nil,
        anniversary: DayStamp? = nil, members: [Member]
    ) {
        self.id = id
        self.name = name
        self.handle = handle
        self.bio = bio
        self.avatarKey = avatarKey
        self.anniversary = anniversary
        self.members = members
    }

    public func member(_ id: MemberID) -> Member? { members.first { $0.id == id } }

    /// The members other than `me`.
    public func others(than me: MemberID) -> [Member] { members.filter { $0.id != me } }

    enum CodingKeys: String, CodingKey { case id, name, handle, bio, avatarKey, anniversary, members }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            name: try c.decode(String.self, forKey: .name),
            handle: try c.decodeIfPresent(String.self, forKey: .handle) ?? "",
            bio: try c.decodeIfPresent(String.self, forKey: .bio) ?? "",
            avatarKey: try c.decodeIfPresent(PhotoKey.self, forKey: .avatarKey),
            anniversary: try c.decodeIfPresent(String.self, forKey: .anniversary).flatMap(DayStamp.init(wire:)),
            members: try c.decode([Member].self, forKey: .members)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(handle, forKey: .handle)
        try c.encode(bio, forKey: .bio)
        try c.encodeIfPresent(avatarKey, forKey: .avatarKey)
        try c.encodeIfPresent(anniversary?.description, forKey: .anniversary)
        try c.encode(members, forKey: .members)
    }
}

extension DayStamp {
    /// Parses the wire form `YYYY-MM-DD`. A longer ISO timestamp is accepted too, because
    /// Postgres drivers like to turn a date column into one.
    init?(wire: String) {
        let parts = wire.prefix(10).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let year = parts[0], let month = parts[1], let day = parts[2],
              (1...12).contains(month), (1...31).contains(day) else { return nil }
        self.init(year: year, month: month, day: day)
    }
}
