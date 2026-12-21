import Foundation
import PondCore

/// Something the other member did, for the Activity tab.
public struct Activity: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case like
        case comment(Comment)
    }

    public let id: String
    public let member: MemberID
    public let photo: PhotoKey
    public let at: Date
    public let kind: Kind
}

/// Likes, saves, comments and captions as the current member should see them: what the server
/// last said, with their own unconfirmed actions applied on top. The single source of truth for the UI.
public struct SocialState: Hashable, Sendable {
    public let me: MemberID
    /// Where the next incremental pull starts.
    public private(set) var cursor: Int
    /// The outbox, oldest first.
    public private(set) var pending: [PendingMutation]
    /// Writes the server kept failing on, set aside so the ones behind them could go, oldest
    /// first. Their effect is not shown. Each stays, with what the member did, until it is sent
    /// again (`retryParked`), dismissed, or the member does something else to the same thing.
    public private(set) var parked: [PendingMutation]
    private var server: Ledger
    /// `server` with `pending` applied. Derived, kept so reads cost nothing while scrolling.
    private var view: Ledger {
        didSet { commentIDs = view.commentIDsByPhoto }
    }
    /// The comments in `view` by photo, so asking about one post never walks every comment there is.
    private var commentIDs: [PhotoKey: Set<Comment.ID>] = [:]

    public init(me: MemberID) {
        self.me = me
        cursor = 0
        pending = []
        parked = []
        server = Ledger()
        view = Ledger()
    }

    // MARK: Reading

    /// Everyone who likes any of `photos`, in an order that never depends on who tapped first.
    public func likers(of photos: [PhotoKey]) -> [MemberID] {
        Set(photos.flatMap { view.likes[$0].map { Array($0.keys) } ?? [] }).sorted()
    }

    /// A post is liked by me when I like any of its photos.
    public func isLiked(_ photos: [PhotoKey]) -> Bool {
        photos.contains { view.likes[$0]?[me] != nil }
    }

    /// A post is saved when any of its photos is.
    public func isSaved(_ photos: [PhotoKey]) -> Bool {
        photos.contains { view.saves[$0] != nil }
    }

    /// Everything I like, most recently liked first.
    public var likedPhotos: [PhotoKey] {
        view.likes.compactMap { photo, likers in likers[me].map { (at: $0, photo: photo) } }
            .sorted { ($0.at, $0.photo) > ($1.at, $1.photo) }
            .map(\.photo)
    }

    /// Everything I saved, most recently saved first.
    public var savedPhotos: [PhotoKey] {
        view.saves.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.map(\.key)
    }

    /// Comments on any of `photos`, oldest first.
    public func comments(for photos: [PhotoKey]) -> [Comment] {
        Set(photos).flatMap { commentIDs[$0] ?? [] }.compactMap { view.comments[$0] }
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    public func commentCount(for photos: [PhotoKey]) -> Int {
        Set(photos).reduce(0) { $0 + (commentIDs[$1]?.count ?? 0) }
    }

    public func commentLikers(of comment: Comment.ID) -> [MemberID] {
        (view.commentLikes[comment] ?? []).sorted()
    }

    public func isCommentLiked(_ comment: Comment.ID) -> Bool {
        view.commentLikes[comment]?.contains(me) ?? false
    }

    /// The caption of a post: the first one found on its photos, in post order.
    public func caption(for photos: [PhotoKey]) -> String? {
        photos.lazy.compactMap { view.captions[$0] }.first
    }

    /// What everyone else did, newest first.
    public func activity() -> [Activity] {
        var items: [Activity] = []
        for (photo, likers) in view.likes {
            for (member, at) in likers where member != me {
                items.append(Activity(id: "like:\(member):\(photo)", member: member, photo: photo, at: at, kind: .like))
            }
        }
        for comment in view.comments.values where comment.author != me {
            items.append(Activity(
                id: "comment:\(comment.id)", member: comment.author, photo: comment.photo,
                at: comment.createdAt, kind: .comment(comment)
            ))
        }
        return items.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
    }

    /// How many activity items are newer than the last time the Activity tab was opened.
    public func unreadActivityCount(since lastSeen: Date?) -> Int {
        guard let lastSeen else { return activity().count }
        return activity().prefix { $0.at > lastSeen }.count
    }

    // MARK: Post-level actions

    /// What to enqueue when a post's heart changes. Liking likes one photo (`tapped`, or the
    /// first) unless the post is already liked; unliking removes my like from every photo in it.
    public func likeActions(for photos: [PhotoKey], on: Bool, tapped: PhotoKey? = nil) -> [PendingMutation.Action] {
        if on {
            guard !isLiked(photos), let photo = tapped ?? photos.first else { return [] }
            return [.setLike(photo: photo, on: true)]
        }
        return photos.filter { view.likes[$0]?[me] != nil }.map { .setLike(photo: $0, on: false) }
    }

    /// What to enqueue when a post's bookmark changes; mirrors `likeActions`.
    public func saveActions(for photos: [PhotoKey], on: Bool) -> [PendingMutation.Action] {
        if on {
            guard !isSaved(photos), let photo = photos.first else { return [] }
            return [.setSave(photo: photo, on: true)]
        }
        return photos.filter { view.saves[$0] != nil }.map { .setSave(photo: $0, on: false) }
    }

    // MARK: Changing

    /// Applies an action optimistically. An earlier action that was never sent and that this one
    /// makes pointless (same target, or a like on the comment being deleted) is replaced, and
    /// nothing is queued at all when the outcome already matches what the server will hold. An
    /// action that may have reached the server is never cancelled this way.
    public mutating func enqueue(_ mutation: PendingMutation) {
        var kept: [PendingMutation] = []
        var slot: Int?
        for earlier in pending {
            guard earlier.delivery == .queued, mutation.action.supersedes(earlier.action) else {
                kept.append(earlier)
                continue
            }
            if earlier.action.target == mutation.action.target { slot = kept.count }
        }
        // The replacement keeps the place of what it replaces instead of going to the back: a like
        // queued behind a new comment must still reach the server after that comment once it is edited.
        var queue = kept
        queue.insert(mutation, at: slot ?? kept.count)
        view = server.applying(queue, by: me)
        pending = view == server.applying(kept, by: me) ? kept : queue
        // What the member does now to the same thing is the last word on it: an older try
        // that was set aside has nothing left to say.
        parked.removeAll { $0.action.target == mutation.action.target }
    }

    /// Records that a request for this mutation is about to go out.
    public mutating func markAttempted(_ id: PendingMutation.ID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[index].delivery = .attempted
    }

    /// The server accepted this mutation: it becomes part of server truth and leaves the outbox.
    public mutating func acknowledge(_ id: PendingMutation.ID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        let mutation = pending.remove(at: index)
        server.apply(mutation.action, by: me, at: mutation.createdAt)
        view = server.applying(pending, by: me)
    }

    /// The server refused this mutation for good: it leaves the outbox and its effect is undone.
    public mutating func discard(_ id: PendingMutation.ID) {
        pending.removeAll { $0.id == id }
        view = server.applying(pending, by: me)
    }

    /// The server answered this mutation with an error that says nothing final about it.
    public mutating func noteFailedAttempt(_ id: PendingMutation.ID, at now: Date) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        pending[index].failedAttempts += 1
        if pending[index].firstFailedAt == nil { pending[index].firstFailedAt = now }
    }

    /// Sets a mutation aside: it leaves the outbox, so the ones behind it can go, its effect is
    /// undone, and it is kept in `parked` with what the member did.
    public mutating func park(_ id: PendingMutation.ID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        parked.append(pending.remove(at: index))
        view = server.applying(pending, by: me)
    }

    /// Forgets a parked mutation the member has seen.
    public mutating func dismissParked(_ id: PendingMutation.ID) {
        parked.removeAll { $0.id == id }
    }

    /// Queues what a parked mutation did again, as `replacement`: a new mutation made now,
    /// with nothing counted against it. Returns false, changing nothing, when no parked
    /// mutation has this id.
    @discardableResult
    public mutating func retryParked(_ id: PendingMutation.ID, as replacement: PendingMutation) -> Bool {
        guard let index = parked.firstIndex(where: { $0.id == id }), parked[index].action == replacement.action else { return false }
        parked.remove(at: index)
        enqueue(replacement)
        return true
    }

    /// Takes in a pull. Pending mutations stay applied on top.
    public mutating func apply(_ delta: SocialDelta, _ scope: SocialDelta.Scope) {
        switch scope {
        case .full:
            server = Ledger()
            cursor = delta.cursor
        case .incremental:
            cursor = max(cursor, delta.cursor)
        }
        server.merge(delta)
        view = server.applying(pending, by: me)
    }
}

extension SocialState: Codable {
    enum CodingKeys: String, CodingKey { case me, cursor, pending, parked, server }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        me = try c.decode(MemberID.self, forKey: .me)
        cursor = try c.decode(Int.self, forKey: .cursor)
        pending = try c.decode([PendingMutation].self, forKey: .pending)
        // A file written before writes could be set aside has no such list.
        parked = try c.decodeIfPresent([PendingMutation].self, forKey: .parked) ?? []
        server = try c.decode(Ledger.self, forKey: .server)
        view = server.applying(pending, by: me)
        commentIDs = view.commentIDsByPhoto
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(me, forKey: .me)
        try c.encode(cursor, forKey: .cursor)
        try c.encode(pending, forKey: .pending)
        try c.encode(parked, forKey: .parked)
        try c.encode(server, forKey: .server)
    }
}

/// One consistent set of social facts. Empty containers are never stored, so two ledgers holding
/// the same facts are always equal.
private struct Ledger: Hashable, Codable, Sendable {
    var likes: [PhotoKey: [MemberID: Date]] = [:]
    var saves: [PhotoKey: Date] = [:]
    var comments: [Comment.ID: Comment] = [:]
    var commentLikes: [Comment.ID: Set<MemberID>] = [:]
    var captions: [PhotoKey: String] = [:]

    mutating func setLike(_ photo: PhotoKey, by member: MemberID, at: Date?) {
        var likers = likes[photo] ?? [:]
        likers[member] = at
        likes[photo] = likers.isEmpty ? nil : likers
    }

    mutating func setCommentLike(_ comment: Comment.ID, by member: MemberID, on: Bool) {
        var likers = commentLikes[comment] ?? []
        if on { likers.insert(member) } else { likers.remove(member) }
        commentLikes[comment] = likers.isEmpty ? nil : likers
    }

    mutating func removeComment(_ id: Comment.ID) {
        comments[id] = nil
        commentLikes[id] = nil
    }

    mutating func setCaption(_ photo: PhotoKey, _ text: String) {
        captions[photo] = text.isEmpty ? nil : text
    }

    /// The effect of one of my own actions. Turning on something that is already on keeps its
    /// original time, which is what makes a repeated action a no-op.
    mutating func apply(_ action: PendingMutation.Action, by me: MemberID, at: Date) {
        switch action {
        case .setLike(let photo, let on):
            setLike(photo, by: me, at: on ? likes[photo]?[me] ?? at : nil)
        case .setSave(let photo, let on):
            saves[photo] = on ? saves[photo] ?? at : nil
        case .putComment(let comment):
            comments[comment.id] = comment
        case .deleteComment(let id):
            removeComment(id)
        case .setCommentLike(let comment, let on):
            setCommentLike(comment, by: me, on: on)
        case .setCaption(let photo, let text):
            setCaption(photo, text)
        }
    }

    var commentIDsByPhoto: [PhotoKey: Set<Comment.ID>] {
        var index: [PhotoKey: Set<Comment.ID>] = [:]
        for comment in comments.values { index[comment.photo, default: []].insert(comment.id) }
        return index
    }

    func applying(_ mutations: [PendingMutation], by me: MemberID) -> Ledger {
        var copy = self
        for mutation in mutations { copy.apply(mutation.action, by: me, at: mutation.createdAt) }
        return copy
    }

    mutating func merge(_ delta: SocialDelta) {
        for like in delta.likes { setLike(like.photo, by: like.member, at: like.on ? like.at : nil) }
        for save in delta.saves { saves[save.photo] = save.on ? save.at : nil }
        // Comment likes go in before comments so a tombstone in the same pull also clears its likes.
        for like in delta.commentLikes { setCommentLike(like.comment, by: like.member, on: like.on) }
        for change in delta.comments {
            switch change {
            case .put(let comment): comments[comment.id] = comment
            case .deleted(let id): removeComment(id)
            }
        }
        for caption in delta.captions { setCaption(caption.photo, caption.text) }
    }
}
