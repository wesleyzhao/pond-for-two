import Foundation
import PondCore

// The documents the photo feed keeps. The store itself, and the documents about the space
// and who is holding the phone, are in PondCore.

extension Store {
    /// The last good manifest and the ETag to revalidate it with.
    public struct CachedManifest: Hashable, Codable, Sendable {
        public let manifest: Manifest
        public let etag: String

        public init(manifest: Manifest, etag: String) {
            self.manifest = manifest
            self.etag = etag
        }
    }

    /// Which photos of which story reels have been watched. Reels regenerate daily, so a reel
    /// nobody has opened for a few days is forgotten.
    public struct StorySeen: Hashable, Codable, Sendable {
        public static let retention: TimeInterval = 3 * 86_400

        private struct Reel: Hashable, Codable, Sendable {
            var photos: Set<PhotoKey>
            var lastSeen: Date

            func isRemembered(at now: Date) -> Bool {
                now.timeIntervalSince(lastSeen) <= StorySeen.retention
            }
        }

        private var reels: [String: Reel] = [:]

        public init() {}

        /// The watched photos of `reel`; none once it was last watched more than `retention` before `now`.
        public func seenPhotos(in reel: String, at now: Date) -> Set<PhotoKey> {
            guard let entry = reels[reel], entry.isRemembered(at: now) else { return [] }
            return entry.photos
        }

        /// Records a watched photo and drops reels last watched more than `retention` before `now`.
        public mutating func markSeen(_ photo: PhotoKey, in reel: String, at now: Date) {
            // Forgotten reels go first, so watching one again starts it from nothing.
            reels = reels.filter { $0.value.isRemembered(at: now) }
            reels[reel, default: Reel(photos: [], lastSeen: now)].photos.insert(photo)
            reels[reel]?.lastSeen = now
        }
    }

    /// What today's stories were dealt from. The tray is dealt once a day, so the likes it leans
    /// on are the ones of that moment: a like made later must not swap reels that were already
    /// watched for new ones.
    public struct StoryDeal: Hashable, Codable, Sendable {
        public let member: MemberID
        public let day: DayStamp
        public let libraryVersion: String
        public let likedKeys: Set<PhotoKey>

        public init(member: MemberID, day: DayStamp, libraryVersion: String, likedKeys: Set<PhotoKey>) {
            self.member = member
            self.day = day
            self.libraryVersion = libraryVersion
            self.likedKeys = likedKeys
        }
    }

    /// Small preferences that must survive a relaunch.
    public struct Settings: Hashable, Codable, Sendable {
        public var feedMode: FeedMode
        /// When the previous day's visit began; photos added after this are "new".
        public var lastVisit: Date?
        /// When today's visit began. It becomes `lastVisit` on the first open of another day.
        public var visitStart: Date?
        /// The server's time on the newest activity that has been on screen; newer activity is unread.
        public var lastSeenActivity: Date?

        public init(
            feedMode: FeedMode = .forYou, lastVisit: Date? = nil, visitStart: Date? = nil, lastSeenActivity: Date? = nil
        ) {
            self.feedMode = feedMode
            self.lastVisit = lastVisit
            self.visitStart = visitStart
            self.lastSeenActivity = lastSeenActivity
        }
    }
}

extension Store.Document where Value == Store.CachedManifest {
    public static var manifest: Self { Self(name: "manifest") }
}

extension Store.Document where Value == SocialState {
    /// The single file earlier builds kept for whoever held the phone last. It is only read, once,
    /// to move it to its owner's file; see `socialState(of:)`.
    public static var socialState: Self { Self(name: "social") }
}

extension Store.Document where Value == [Post.ID: FeedContext.Impression] {
    /// Feed impressions by feed item id.
    public static var impressions: Self { Self(name: "impressions") }
}

extension Store.Document where Value == Store.StorySeen {
    public static var storySeen: Self { Self(name: "stories-seen") }
}

extension Store.Document where Value == Store.StoryDeal {
    public static var storyDeal: Self { Self(name: "stories-deal") }
}

extension Store.Document where Value == Store.Settings {
    public static var settings: Self { Self(name: "settings") }
}
