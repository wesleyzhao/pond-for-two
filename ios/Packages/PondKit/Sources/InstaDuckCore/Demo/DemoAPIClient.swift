import Foundation
import PondCore

/// The whole backend in memory, for demo mode, screenshots and UI tests. It behaves like the
/// real server (global sequence, soft deletes, incremental pulls) and starts with a partner who
/// has already liked, commented and captioned, so every screen has something to show.
public actor DemoAPIClient: APIClient {
    private let me = DemoContent.me
    private let now: Date
    private var library: Manifest
    private var profile: Space
    private var rows: Rows

    /// A server frozen at `now`, seen through the eyes of `DemoContent.me`.
    public init(now: Date, timeZone: TimeZone = .current) {
        self.now = now
        library = DemoContent.manifest(now: now, timeZone: timeZone)
        profile = DemoContent.space(now: now)
        rows = Rows.scripted(photos: library.photos, now: now)
    }

    // MARK: Manifest

    public func manifest(ifNoneMatch etag: String?) -> ManifestFetch {
        let current = "\"\(library.version)\""
        return etag == current ? .notModified : .manifest(library, etag: current)
    }

    public func refreshManifest() -> String {
        library.version
    }

    public func addAlbum(url: String) {
        let albums = library.albums + [Manifest.Album(id: "demo-album-\(library.albums.count + 1)", title: "Shared album \(library.albums.count + 1)", count: 0)]
        library = Manifest(
            version: "\(library.version)+\(albums.count)", generatedAt: now, albums: albums, photos: library.photos
        )
    }

    /// Demo photos are not tied to an album, so only the list of albums changes.
    public func removeAlbum(id: String) throws {
        guard library.albums.contains(where: { $0.id == id }) else { throw APIError.notFound }
        let albums = library.albums.filter { $0.id != id }
        library = Manifest(
            version: "\(library.version)-\(id)", generatedAt: now, albums: albums, photos: library.photos
        )
    }

    // MARK: Social

    public func social(since cursor: Int) -> SocialDelta {
        func changed<Key, Row>(_ table: [Key: Stamped<Row>]) -> [Row] {
            table.values.filter { $0.seq > cursor }.sorted { $0.seq < $1.seq }.map(\.row)
        }
        return SocialDelta(
            cursor: rows.seq, likes: changed(rows.likes), saves: changed(rows.saves), comments: changed(rows.comments),
            commentLikes: changed(rows.commentLikes), captions: changed(rows.captions)
        )
    }

    public func setLike(photo: PhotoKey, on: Bool) {
        rows.setLike(photo, by: me, on: on, at: now)
    }

    public func setSave(photo: PhotoKey, on: Bool) {
        rows.setSave(photo, on: on, at: now)
    }

    public func putComment(_ comment: Comment) throws {
        guard !comment.text.isEmpty else {
            throw APIError.server(status: 400, code: "invalid", message: "A comment needs some text.")
        }
        rows.put(comment)
    }

    public func deleteComment(id: Comment.ID) throws {
        guard case .put(let comment)? = rows.comments[id]?.row else { return }
        guard comment.author == me else {
            throw APIError.server(status: 403, code: "forbidden", message: "Only the author can delete a comment.")
        }
        rows.comments[id] = rows.stamp(.deleted(id: id))
    }

    public func setCommentLike(comment: Comment.ID, on: Bool) throws {
        guard case .put? = rows.comments[comment]?.row else { throw APIError.notFound }
        rows.setCommentLike(comment, by: me, on: on)
    }

    /// The scripted partner never writes while the demo runs, so no caption is ever too old.
    public func setCaption(photo: PhotoKey, text: String, age: TimeInterval) {
        rows.setCaption(photo, text)
    }

    // MARK: Space

    public func space() -> Space {
        profile
    }

    public func updateSpace(_ patch: SpacePatch) {
        profile.name = patch.name ?? profile.name
        profile.handle = patch.handle ?? profile.handle
        profile.bio = patch.bio ?? profile.bio
        profile.avatarKey = patch.avatarKey ?? profile.avatarKey
        profile.anniversary = patch.clearsAnniversary ? nil : patch.anniversary ?? profile.anniversary
    }

    public func updateMember(_ id: MemberID, _ patch: MemberPatch) throws {
        guard let index = profile.members.firstIndex(where: { $0.id == id }) else { throw APIError.notFound }
        profile.members[index].name = patch.name ?? profile.members[index].name
        profile.members[index].handle = patch.handle ?? profile.members[index].handle
        profile.members[index].avatarKey = patch.avatarKey ?? profile.members[index].avatarKey
    }

    /// Renames the demo couple; the library and its history stay.
    public func createSpace(_ draft: SpaceDraft) -> CreatedSpace {
        profile.name = draft.name
        for (index, name) in draft.memberNames.prefix(profile.members.count).enumerated() {
            profile.members[index].name = name
        }
        return CreatedSpace(space: profile, invite: DemoContent.session.invite)
    }
}

private struct Stamped<Row> {
    let row: Row
    let seq: Int
}

/// The server's tables: one row per thing, each stamped from one global sequence on every write.
private struct Rows {
    var seq = 0
    var likes: [String: Stamped<SocialDelta.Like>] = [:]
    var saves: [PhotoKey: Stamped<SocialDelta.Save>] = [:]
    var comments: [Comment.ID: Stamped<SocialDelta.CommentChange>] = [:]
    var commentLikes: [String: Stamped<SocialDelta.CommentLike>] = [:]
    var captions: [PhotoKey: Stamped<SocialDelta.Caption>] = [:]

    mutating func stamp<Row>(_ row: Row) -> Stamped<Row> {
        seq += 1
        return Stamped(row: row, seq: seq)
    }

    mutating func setLike(_ photo: PhotoKey, by member: MemberID, on: Bool, at: Date) {
        likes["\(member)/\(photo)"] = stamp(SocialDelta.Like(photo: photo, member: member, on: on, at: at))
    }

    mutating func setSave(_ photo: PhotoKey, on: Bool, at: Date) {
        saves[photo] = stamp(SocialDelta.Save(photo: photo, on: on, at: at))
    }

    mutating func put(_ comment: Comment) {
        comments[comment.id] = stamp(.put(comment))
    }

    mutating func setCommentLike(_ comment: Comment.ID, by member: MemberID, on: Bool) {
        commentLikes["\(member)/\(comment)"] = stamp(SocialDelta.CommentLike(comment: comment, member: member, on: on))
    }

    mutating func setCaption(_ photo: PhotoKey, _ text: String) {
        captions[photo] = stamp(SocialDelta.Caption(photo: photo, text: text))
    }

    /// What the couple did before the demo starts. `photos` is the demo library, oldest first.
    static func scripted(photos: [Photo], now: Date) -> Rows {
        let me = DemoContent.me, partner = DemoContent.partner
        var rows = Rows()
        var random = SeededRandom("demo-social")

        for photo in photos {
            let reactedAt = min(now.addingTimeInterval(-3600), photo.addedAt.addingTimeInterval(7200))
            if random.unit() < 0.4 { rows.setLike(photo.key, by: partner, on: true, at: reactedAt) }
            if random.unit() < 0.3 { rows.setLike(photo.key, by: me, on: true, at: reactedAt) }
            if random.unit() < 0.08 { rows.setSave(photo.key, on: true, at: reactedAt) }
        }

        // Indexed from the newest photo, so the latest posts and the Activity tab are the liveliest.
        let newestFirst = Array(photos.reversed())
        let script: [(photo: Int, author: MemberID, minutesAgo: Double, text: String)] = [
            (0, partner, 12, "ok this one is going on the fridge"),
            (0, me, 9, "only if I get to pick the magnet"),
            (1, partner, 95, "you were so proud of that pasta"),
            (6, partner, 60 * 26, "can we go back next weekend?"),
            (6, me, 60 * 25, "already looked at trains"),
            (8, me, 60 * 24 * 6, "the light that afternoon!"),
            (13, partner, 60 * 24 * 20, "still my lock screen"),
            (16, partner, 60 * 24 * 70, "best breakfast of the year"),
            (29, partner, 60 * 24 * 152, "the deer that stole your map"),
            (40, me, 60 * 24 * 150, "my feet still hurt"),
            (40, partner, 60 * 24 * 149, "worth it"),
            (47, me, 60 * 24 * 154, "I would move here tomorrow"),
            (64, partner, 60 * 24 * 157, "first ramen, 20 minutes after landing"),
            (70, partner, 60 * 24 * 290, "take me back"),
        ]
        for (index, line) in script.enumerated() {
            let comment = Comment(
                id: "demo-comment-\(index + 1)", photo: newestFirst[line.photo].key,
                author: line.author, text: line.text, createdAt: now.addingTimeInterval(-60 * line.minutesAgo)
            )
            rows.put(comment)
            if index % 3 != 2 {
                rows.setCommentLike(comment.id, by: line.author == me ? partner : me, on: true)
            }
        }

        for (photo, minutesAgo) in [(0, 14.0), (1, 100), (2, 60 * 5)] {
            rows.setLike(newestFirst[photo].key, by: partner, on: true, at: now.addingTimeInterval(-60 * minutesAgo))
        }
        rows.setCaption(newestFirst[49].key, "Six days, four cities, one very tired pair of shoes.")
        return rows
    }
}
