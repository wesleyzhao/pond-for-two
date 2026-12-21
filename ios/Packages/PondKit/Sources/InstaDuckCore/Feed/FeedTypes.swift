import Foundation
import PondCore

public enum FeedMode: String, Hashable, Codable, Sendable, CaseIterable {
    /// New photos, memories and a daily mix first, then everything else.
    case forYou
    /// The timeline, newest first.
    case latest
    /// The timeline, oldest first.
    case oldest
}

/// One row of the feed.
public enum FeedEntry: Identifiable, Hashable, Sendable {
    case post(Post)
    /// The "you're all caught up" divider between the curated top of For You and the rest.
    case caughtUp

    public var id: String {
        switch self {
        case .post(let post): return post.id
        case .caughtUp: return "caught-up"
        }
    }
}

/// Everything besides the library that decides what For You looks like. Snapshot it when a
/// feed is built: the same context always produces the same feed.
public struct FeedContext: Hashable, Sendable {
    /// How often, and when last, a post was on screen.
    public struct Impression: Hashable, Codable, Sendable {
        public var count: Int
        public var lastSeen: Date
        public init(count: Int, lastSeen: Date) {
            self.count = count
            self.lastSeen = lastSeen
        }
    }

    public var now: Date
    /// The viewer's time zone; "today" and the part of day are read off their clock.
    public var timeZone: TimeZone
    /// Pull-to-refresh count since the app started; each pull reshuffles.
    public var refreshCount: Int
    /// Photos added after this are new to the viewer: when their previous day's visit began, or
    /// on their first day, when they first opened the app. Nil shows nothing as new.
    public var lastVisit: Date?
    public var impressions: [Post.ID: Impression]
    public var likedKeys: Set<PhotoKey>

    public init(
        now: Date, timeZone: TimeZone, refreshCount: Int = 0, lastVisit: Date? = nil,
        impressions: [Post.ID: Impression] = [:], likedKeys: Set<PhotoKey> = []
    ) {
        self.now = now
        self.timeZone = timeZone
        self.refreshCount = refreshCount
        self.lastVisit = lastVisit
        self.impressions = impressions
        self.likedKeys = likedKeys
    }
}
