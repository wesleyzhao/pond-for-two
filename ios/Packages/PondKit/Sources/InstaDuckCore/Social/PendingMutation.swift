import Foundation
import PondCore

/// Something the current member did that the server has not confirmed yet.
public struct PendingMutation: Identifiable, Hashable, Codable, Sendable {
    public enum Action: Hashable, Codable, Sendable {
        case setLike(photo: PhotoKey, on: Bool)
        case setSave(photo: PhotoKey, on: Bool)
        case putComment(Comment)
        case deleteComment(id: String)
        case setCommentLike(comment: String, on: Bool)
        /// Empty text clears the caption.
        case setCaption(photo: PhotoKey, text: String)
    }

    public enum Delivery: String, Hashable, Codable, Sendable {
        /// Never sent. A later opposite action may cancel it without telling the server.
        case queued
        /// A request went out and may have reached the server, whatever the app heard back.
        case attempted
    }

    public let id: UUID
    public let createdAt: Date
    public let action: Action
    public internal(set) var delivery: Delivery
    /// How many times the server answered this write with an error that says nothing final
    /// about it (a 5xx, an answer from the host in front of the API). A phone without a
    /// connection, a rate limit and a refused session do not count: they are not about the write.
    public internal(set) var failedAttempts: Int
    /// When the first of those answers came. Nil while there has been none.
    public internal(set) var firstFailedAt: Date?

    public init(id: UUID, createdAt: Date, _ action: Action) {
        self.id = id
        self.createdAt = createdAt
        self.action = action
        self.delivery = .queued
        self.failedAttempts = 0
        self.firstFailedAt = nil
    }

    enum CodingKeys: String, CodingKey { case id, createdAt, action, delivery, failedAttempts, firstFailedAt }

    /// A file written before failed attempts were counted has neither field: it reads as none.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        action = try c.decode(Action.self, forKey: .action)
        delivery = try c.decode(Delivery.self, forKey: .delivery)
        failedAttempts = try c.decodeIfPresent(Int.self, forKey: .failedAttempts) ?? 0
        firstFailedAt = try c.decodeIfPresent(Date.self, forKey: .firstFailedAt)
    }
}

extension PendingMutation.Action {
    /// The single thing an action changes. Two actions with the same target overwrite each other.
    enum Target: Hashable {
        case like(PhotoKey), save(PhotoKey), comment(String), commentLike(String), caption(PhotoKey)
    }

    var target: Target {
        switch self {
        case .setLike(let photo, _): return .like(photo)
        case .setSave(let photo, _): return .save(photo)
        case .putComment(let comment): return .comment(comment.id)
        case .deleteComment(let id): return .comment(id)
        case .setCommentLike(let comment, _): return .commentLike(comment)
        case .setCaption(let photo, _): return .caption(photo)
        }
    }

    /// Whether `earlier`, still unsent, has no point once this action is queued: it changes the
    /// same thing, or it is a like on the comment this action deletes.
    func supersedes(_ earlier: Self) -> Bool {
        if earlier.target == target { return true }
        if case .deleteComment(let id) = self, case .setCommentLike(id, _) = earlier { return true }
        return false
    }
}
