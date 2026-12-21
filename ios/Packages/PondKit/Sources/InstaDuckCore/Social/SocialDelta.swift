import Foundation
import PondCore

/// One `GET /v1/social` response: every social row that changed after the requested cursor.
public struct SocialDelta: Hashable, Sendable {
    /// Whether a delta is the whole truth or only what changed.
    public enum Scope: Hashable, Sendable {
        /// Pulled with `since=0`: replaces everything known about the server.
        case full
        /// Pulled since a cursor: merged into what is already known.
        case incremental
    }

    public struct Like: Hashable, Sendable {
        public let photo: PhotoKey
        public let member: MemberID
        public let on: Bool
        public let at: Date
        public init(photo: PhotoKey, member: MemberID, on: Bool, at: Date) {
            self.photo = photo
            self.member = member
            self.on = on
            self.at = at
        }
    }

    /// The caller's own saves; nobody sees anyone else's.
    public struct Save: Hashable, Sendable {
        public let photo: PhotoKey
        public let on: Bool
        public let at: Date
        public init(photo: PhotoKey, on: Bool, at: Date) {
            self.photo = photo
            self.on = on
            self.at = at
        }
    }

    public enum CommentChange: Hashable, Sendable {
        case put(Comment)
        case deleted(id: String)
    }

    public struct CommentLike: Hashable, Sendable {
        public let comment: String
        public let member: MemberID
        public let on: Bool
        public init(comment: String, member: MemberID, on: Bool) {
            self.comment = comment.lowercased()
            self.member = member
            self.on = on
        }
    }

    /// Empty text means the caption was cleared.
    public struct Caption: Hashable, Sendable {
        public let photo: PhotoKey
        public let text: String
        public init(photo: PhotoKey, text: String) {
            self.photo = photo
            self.text = text
        }
    }

    public var cursor: Int
    public var likes: [Like]
    public var saves: [Save]
    public var comments: [CommentChange]
    public var commentLikes: [CommentLike]
    public var captions: [Caption]

    public init(
        cursor: Int, likes: [Like] = [], saves: [Save] = [], comments: [CommentChange] = [],
        commentLikes: [CommentLike] = [], captions: [Caption] = []
    ) {
        self.cursor = cursor
        self.likes = likes
        self.saves = saves
        self.comments = comments
        self.commentLikes = commentLikes
        self.captions = captions
    }
}

extension SocialDelta: Decodable {
    enum CodingKeys: String, CodingKey { case cursor, likes, saves, comments, commentLikes, captions }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // A row this build cannot read is skipped rather than failing the pull: one bad row must
        // not stop every other like and comment from arriving.
        func rows<Row: Decodable>(_ key: CodingKeys) throws -> [Row] {
            try c.decodeIfPresent([Lossy<Row>].self, forKey: key)?.compactMap(\.value) ?? []
        }
        self.init(
            cursor: try c.decode(Int.self, forKey: .cursor),
            likes: try rows(.likes), saves: try rows(.saves), comments: try rows(.comments),
            commentLikes: try rows(.commentLikes), captions: try rows(.captions)
        )
    }
}

private enum RowKeys: String, CodingKey { case id, photo, member, comment, text, on, at, deleted }

private extension KeyedDecodingContainer where Key == RowKeys {
    func date(_ key: RowKeys) throws -> Date {
        Date(timeIntervalSince1970: try decode(Double.self, forKey: key) / 1000)
    }
}

extension SocialDelta.Like: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: RowKeys.self)
        self.init(
            photo: try c.decode(PhotoKey.self, forKey: .photo), member: try c.decode(MemberID.self, forKey: .member),
            on: try c.decode(Bool.self, forKey: .on), at: try c.date(.at)
        )
    }
}

extension SocialDelta.Save: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: RowKeys.self)
        self.init(photo: try c.decode(PhotoKey.self, forKey: .photo), on: try c.decode(Bool.self, forKey: .on), at: try c.date(.at))
    }
}

extension SocialDelta.CommentChange: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: RowKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        if try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false {
            self = .deleted(id: id.lowercased())
        } else {
            self = .put(Comment(
                id: id, photo: try c.decode(PhotoKey.self, forKey: .photo),
                author: try c.decode(MemberID.self, forKey: .member),
                text: try c.decode(String.self, forKey: .text), createdAt: try c.date(.at)
            ))
        }
    }
}

extension SocialDelta.CommentLike: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: RowKeys.self)
        self.init(
            comment: try c.decode(String.self, forKey: .comment), member: try c.decode(MemberID.self, forKey: .member),
            on: try c.decode(Bool.self, forKey: .on)
        )
    }
}

extension SocialDelta.Caption: Decodable {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: RowKeys.self)
        self.init(photo: try c.decode(PhotoKey.self, forKey: .photo), text: try c.decode(String.self, forKey: .text))
    }
}
