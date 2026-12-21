import Foundation

/// One edit the member made that the server has not answered yet (docs/RECORDS.md, section 7.1):
/// the fields of a mutation without `age`, the phone's clock time of the edit, and the media
/// that must be uploaded before it is sent.
public struct OutboxEntry: Identifiable, Hashable, Codable, Sendable {
    /// A photo this entry's value mentions, and whether its bytes have reached the server.
    public struct Upload: Hashable, Codable, Sendable {
        /// The media id the value mentions.
        public let id: String
        /// `image/heic` or `image/jpeg`.
        public let contentType: String
        /// True once the server has the bytes.
        public internal(set) var done: Bool
    }

    /// The mutation id: a lower-case UUID, the same on every retry.
    public let id: String
    /// Put or delete.
    public let op: RecordMutation.Op
    /// `<miniapp>.<name>`.
    public let collection: String
    /// The key of the record.
    public let key: String
    /// True: the member's own record. False: the space's.
    public let own: Bool
    /// The gate the record is written with, if it is sealed.
    public let gate: String?
    /// True: the record is written once.
    public let once: Bool
    /// The value to store, with its `v`. Nil for a delete.
    public internal(set) var value: JSONValue?
    /// What the other phone may show when the record reaches it.
    public internal(set) var notify: Notify?
    /// The phone's clock when the member made the edit. `age` is counted from it.
    public internal(set) var editedAt: Date
    /// The media the value mentions that this phone has to upload first.
    public internal(set) var uploads: [Upload]
    /// How often this entry, sent alone, got an error answer from the server while a plain pull
    /// right after worked. At most one is counted per step of the backoff.
    public internal(set) var attempts: Int
    /// The phone's clock when the first of those attempts was counted.
    public internal(set) var failingSince: Date?

    init(
        id: String, op: RecordMutation.Op, collection: String, key: String, own: Bool, gate: String? = nil,
        once: Bool = false, value: JSONValue? = nil, notify: Notify? = nil, editedAt: Date, uploads: [Upload] = []
    ) {
        self.id = id
        self.op = op
        self.collection = collection
        self.key = key
        self.own = own
        self.gate = gate
        self.once = once
        self.value = value
        self.notify = notify
        self.editedAt = editedAt
        self.uploads = uploads
        attempts = 0
    }

    /// The mutation as it goes on the wire `now`: `age` is recomputed for every request.
    func mutation(at now: Date) -> RecordMutation {
        RecordMutation(
            id: id, op: op, collection: collection, key: key, own: own,
            age: max(0, Int((now.timeIntervalSince(editedAt) * 1000).rounded())),
            gate: gate, once: once, value: value, notify: notify
        )
    }
}

/// An edit that did not go through: the server kept another version, or will never take this
/// one. Kept on the phone, however many there are, until the mini app dismisses it, sends it
/// again with `Records.retry`, or the member edits the record again.
public struct RecordFailure: Identifiable, Hashable, Codable, Sendable {
    /// Why the edit did not go through.
    public enum Kind: String, Hashable, Codable, Sendable {
        /// The server kept what it had: the record is written once, or the other edit was newer.
        /// The record now shows what won.
        case conflict
        /// The server (or this phone, for media) will never accept the edit as it was made.
        case rejected
    }

    /// The mutation id of the edit.
    public var id: String { entry.id }
    /// Lost to another version, or refused.
    public let kind: Kind
    /// `conflict`, or why it was rejected: `quota` (the space is full), `invalid` and `too_large`
    /// (bugs in the app), `needs_update` (a newer build wrote the record), `server_error` (the
    /// server kept failing on this one edit for a long time), or the code of a refused upload.
    public let code: String
    /// For logs. Never shown as it is and never parsed.
    public let message: String
    /// The edit as it was queued. `entry.value` is what the member wrote, so a mini app can
    /// show it or send it again. It is nil for a delete, and for a put this phone refused
    /// before it had a value to queue (a key that is not a key, a value that is not a JSON
    /// object, a value over the size limit, a record a newer build wrote).
    public let entry: OutboxEntry
    /// Which record the edit was for.
    public let record: RecordID
    /// The phone's clock when it learned of the failure.
    public let at: Date

    /// True when the space has no room left: the one rejection to tell the member about.
    public var isSpaceFull: Bool { kind == .rejected && code == "quota" }
}

/// A notification the shell may show: a record with `notify` arrived from the other member
/// (section 7.6). At most one per `id`, however often the record is sent again.
public struct RecordNotice: Identifiable, Hashable, Sendable {
    /// `<collection>/<owner>/<key>@<at>`: the notification's identity.
    public let id: String
    /// The record that arrived.
    public let record: RecordID
    /// What to show.
    public let notify: Notify
    /// Who wrote the record.
    public let by: MemberID
    /// The server's time of the edit.
    public let at: Date
    /// True when the record arrived sealed: the notice is the teaser.
    public let isSealed: Bool
}

/// One record as a mini app sees it: the newest edit in the outbox if there is one, otherwise
/// what the server last sent (section 7.1). A deleted record has no view.
public struct RecordView: Hashable, Sendable {
    /// Which record this is.
    public let id: RecordID
    /// The raw value. Nil while the record is sealed.
    public let value: JSONValue?
    /// True: the other member wrote it and it is hidden until this member writes theirs.
    public let isSealed: Bool
    /// The gate the record was created with, if any.
    public let gate: String?
    /// True: the record is written once.
    public let once: Bool
    /// What the record was last written with for the other phone to show.
    public let notify: Notify?
    /// Who made the edit shown.
    public let by: String
    /// The server's time of the edit, or the phone's while the edit is still in the outbox.
    public let at: Date
    /// The id of the outbox entry this view comes from, when it is not confirmed yet.
    public let pending: String?
    /// Changes whenever the view of this record does: what a cache compares.
    let stamp: UInt64

    /// True while this member's edit has not been confirmed.
    public var isPending: Bool { pending != nil }
}

/// Everything a phone keeps for one member of one space (section 7.1): the cursor, the records
/// the server last sent, the outbox, and the edits that failed. A value: `RecordSync` owns the
/// copy that counts and hands out snapshots.
public struct RecordsState: Sendable {
    /// The space these records belong to.
    public let space: String
    /// The member whose view of the space this is.
    public let me: MemberID
    /// Where the next pull starts. 0 at first and after a reset.
    public internal(set) var cursor = 0
    /// Edits not yet answered, in the order the member made them.
    public internal(set) var outbox: [OutboxEntry] = []
    /// Edits that were refused or lost to another version, oldest first. None is dropped to
    /// make room: a failure is the only place its edit's value still lives.
    public internal(set) var failures: [RecordFailure] = []
    /// The newest `minBuild` the server sent (section 7.7).
    public internal(set) var minBuild = 0
    /// After a `429`: no mutation is sent before this time by the phone's clock (section 7.5).
    /// Kept on disk, so that a relaunch does not send them early either.
    public internal(set) var rateLimitedUntil: Date?

    /// The wire records last received, by identity. Never holds a tombstone.
    var held: [RecordID: WireRecord] = [:]
    /// The newest thing the server has told this phone in this epoch: the highest of the
    /// cursors and of the `seq` of every record and tombstone a reply carried. What is held
    /// reflects nothing newer. It is above `cursor` only in the middle of a paged pull.
    var mark = 0
    /// False until this phone has pulled the whole space once, to the reply that ends the
    /// chain: everything before that is history and is not announced (section 7.6). It is
    /// never false again, whatever makes the phone start over.
    var hasPulledEverything = false
    /// Set while the phone pulls again what it had already, until that pull has ended: how
    /// far the delta had brought it before (`cursor` as it was). The phone pulls again after
    /// it started over, and after a launch whose cursor on disk is behind the one it had.
    /// What the pull brings at or below this number is not news; what is above it is announced.
    ///
    /// It is the cursor and not `mark`: `mark` also counts a record the phone was sent only
    /// in a result, which has not come through the delta yet and so was never announced. No
    /// record of the delta is above the cursor of its reply (section 1.10).
    var heardBefore: Int?
    /// The notices already produced, newest last.
    var noticed: [String] = []
    /// Media to delete on the server, each tried once (section 7.2).
    var mediaDeletes: [String] = []
    /// Uploads whose bytes on this phone are of no more use: their edit was answered, given
    /// up on, or replaced. Kept on disk until the bytes are removed.
    var spentUploads: [String] = []
    /// Names the life of the held records. A reset starts a new one, and files of an older one
    /// are not read.
    var epoch = UUID().uuidString

    /// `held` with the outbox applied, by collection.
    private var views: [String: [RecordID: RecordView]] = [:]
    private var stamps: UInt64 = 0
    /// What has to be written to disk.
    var dirtyCollections: Set<String> = []
    var isSyncDocumentDirty = false
    /// The collections whose file of held records is on disk in this epoch: written by this
    /// launch, or listed by the sync document it started from. Only these are read at the
    /// next launch. A collection whose first file could not be written is not among them, so
    /// that whatever older file has its name is never taken for it.
    var filed: Set<String> = []
    /// Files of held records that are no longer to be read, to remove from disk: those of the
    /// epoch a reset ended, and those a launch found incomplete.
    var abandonedFiles: [String] = []

    static let maxNoticed = 300

    init(space: String, me: MemberID) {
        self.space = space
        self.me = me
    }

    // MARK: Reading

    /// The live records of one collection as the member sees them, every owner's.
    public func records(in collection: String) -> [RecordID: RecordView] {
        views[collection] ?? [:]
    }

    /// One record as the member sees it. Nil: there is none, or a delete is waiting.
    public func record(_ id: RecordID) -> RecordView? {
        views[id.collection]?[id]
    }

    /// The collections that have at least one visible record.
    public var collections: [String] {
        views.filter { !$0.value.isEmpty }.keys.sorted()
    }

    /// The newest failure of an edit to `record`, if it has not been dismissed.
    public func failure(for record: RecordID) -> RecordFailure? {
        failures.last { $0.record == record }
    }

    /// Whether the server has confirmed the record: it is held, whatever the outbox says.
    public func isHeld(_ id: RecordID) -> Bool { held[id] != nil }

    func identity(of entry: OutboxEntry) -> RecordID {
        RecordID(collection: entry.collection, owner: entry.own ? me.rawValue : "", key: entry.key)
    }

    // MARK: The outbox

    struct Enqueued {
        /// Uploads of an entry the new one replaced that nothing mentions any more.
        var droppedUploads: [OutboxEntry.Upload] = []
    }

    /// Appends an edit, or lets it take the place of the member's previous edit to the same
    /// record when section 7.3 allows that. `inFlight` are the ids of a request on its way.
    mutating func enqueue(_ new: OutboxEntry, inFlight: Set<String>) -> Enqueued {
        let identity = identity(of: new)
        var result = Enqueued()
        failures.removeAll { $0.record == identity }
        if new.op == .put, let index = outbox.lastIndex(where: { self.identity(of: $0) == identity }) {
            let earlier = outbox[index]
            if earlier.op == .put, !earlier.once, earlier.gate == nil, !new.once, new.gate == nil, !inFlight.contains(earlier.id) {
                // The entry keeps its place and its id and takes the new value, notify and time.
                let kept = earlier.uploads.filter { upload in
                    !new.uploads.contains { $0.id == upload.id } && (new.value?.mentions(upload.id) ?? false)
                }
                result.droppedUploads = earlier.uploads.filter { upload in
                    !kept.contains { $0.id == upload.id } && !new.uploads.contains { $0.id == upload.id }
                }
                mediaDeletes += result.droppedUploads.filter(\.done).map(\.id)
                outbox[index].value = new.value
                outbox[index].notify = new.notify
                outbox[index].editedAt = new.editedAt
                outbox[index].uploads = new.uploads + kept
                outbox[index].attempts = 0
                outbox[index].failingSince = nil
                isSyncDocumentDirty = true
                refresh([identity])
                return result
            }
        }
        outbox.append(new)
        isSyncDocumentDirty = true
        refresh([identity])
        return result
    }

    /// The first entries of the outbox as mutations: at most `cap`, fewer when their JSON would
    /// pass `maxBytes` (but at least one), and none past an entry still waiting for an upload.
    func batch(cap: Int, maxBytes: Int, now: Date) -> [RecordMutation] {
        var batch: [RecordMutation] = []
        var bytes = 0
        for entry in outbox.prefix(max(cap, 1)) {
            guard entry.uploads.allSatisfy(\.done) else { break }
            let mutation = entry.mutation(at: now)
            // The mutation's own JSON, plus the comma that joins it to the next.
            let size = ((try? JSONValue(encoding: mutation))?.compactByteCount ?? (entry.value?.compactByteCount ?? 0) + 4_096) + 1
            if !batch.isEmpty, bytes + size > maxBytes { break }
            bytes += size
            batch.append(mutation)
        }
        return batch
    }

    mutating func markUploaded(_ upload: String, of entry: String) {
        guard let index = outbox.firstIndex(where: { $0.id == entry }),
              let slot = outbox[index].uploads.firstIndex(where: { $0.id == upload }) else { return }
        outbox[index].uploads[slot].done = true
        isSyncDocumentDirty = true
    }

    /// Counts one more failed try of an entry that was sent alone. Returns how many there
    /// have been and when the first was, or nil when the entry is no longer in the outbox.
    mutating func countAttempt(of entry: String, now: Date) -> (attempts: Int, since: Date)? {
        guard let index = outbox.firstIndex(where: { $0.id == entry }) else { return nil }
        outbox[index].attempts += 1
        let since = outbox[index].failingSince ?? now
        outbox[index].failingSince = since
        isSyncDocumentDirty = true
        return (outbox[index].attempts, since)
    }

    /// Takes an entry out of the outbox for good and records why. Returns the entry.
    @discardableResult
    mutating func park(_ entry: String, code: String, message: String, now: Date) -> OutboxEntry? {
        guard let index = outbox.firstIndex(where: { $0.id == entry }) else { return nil }
        let parked = outbox.remove(at: index)
        fail(parked, .rejected, code: code, message: message, now: now)
        cleanUpMedia(of: parked)
        refresh([identity(of: parked)])
        isSyncDocumentDirty = true
        return parked
    }

    /// Records an edit this phone will not queue (too large, a bad key, a record a newer build
    /// wrote), so the mini app hears of it the way it hears of the server's refusals.
    mutating func refuse(_ entry: OutboxEntry, code: String, message: String, now: Date) {
        let identity = identity(of: entry)
        failures.removeAll { $0.record == identity }
        fail(entry, .rejected, code: code, message: message, now: now)
        isSyncDocumentDirty = true
    }

    private mutating func fail(_ entry: OutboxEntry, _ kind: RecordFailure.Kind, code: String, message: String, now: Date) {
        // Every failure is kept: the outbox the entry came from had no limit either.
        failures.append(RecordFailure(kind: kind, code: code, message: message, entry: entry, record: identity(of: entry), at: now))
    }

    /// After a conflict or a rejection: the media uploaded for the entry that the record now
    /// held does not mention is of no use to anyone (section 7.2).
    private mutating func cleanUpMedia(of entry: OutboxEntry) {
        let kept = held[identity(of: entry)]?.value
        mediaDeletes += entry.uploads.filter { $0.done && !(kept?.mentions($0.id) ?? false) }.map(\.id)
    }

    mutating func dismiss(_ failure: String) {
        let before = failures.count
        failures.removeAll { $0.id == failure }
        if failures.count != before { isSyncDocumentDirty = true }
    }

    /// Takes a failure out of the list and returns its edit as a new outbox entry, made `now`
    /// under a new id. Nil, changing nothing, when there is no such failure or its edit cannot
    /// be sent as it is: a put this phone refused before it had a value, an edit with photos
    /// (the phone no longer keeps their bytes), or a record the member has edited since.
    mutating func entryToRetry(_ failure: String, id: String, now: Date) -> OutboxEntry? {
        guard let index = failures.firstIndex(where: { $0.id == failure }) else { return nil }
        let old = failures[index].entry
        guard old.op == .delete || old.value != nil, old.uploads.isEmpty else { return nil }
        // A newer edit of the same record is waiting: that one is what the member wants now.
        let record = failures[index].record
        guard !outbox.contains(where: { identity(of: $0) == record }) else { return nil }
        failures.remove(at: index)
        isSyncDocumentDirty = true
        return OutboxEntry(
            id: id, op: old.op, collection: old.collection, key: old.key, own: old.own, gate: old.gate,
            once: old.once, value: old.value, notify: old.notify, editedAt: now
        )
    }

    mutating func limitRate(until: Date?) {
        guard rateLimitedUntil != until else { return }
        rateLimitedUntil = until
        isSyncDocumentDirty = true
    }

    mutating func spend(_ uploads: [OutboxEntry.Upload]) {
        guard !uploads.isEmpty else { return }
        spentUploads += uploads.map(\.id)
        isSyncDocumentDirty = true
    }

    /// The uploads whose bytes can be removed now, handed out once: those no entry of the
    /// outbox still has to send. The list on disk is not rewritten for this; removing the
    /// same bytes again at the next launch does nothing.
    mutating func takeSpentUploads() -> [String] {
        let waiting = Set(outbox.flatMap { $0.uploads.filter { !$0.done }.map(\.id) })
        defer { spentUploads = [] }
        return spentUploads.filter { !waiting.contains($0) }
    }

    mutating func takeMediaDeletes() -> [String] {
        guard !mediaDeletes.isEmpty else { return [] }
        defer {
            mediaDeletes = []
            isSyncDocumentDirty = true
        }
        return mediaDeletes
    }

    /// Forgets everything that came from the server and starts a new epoch, as a reset reply
    /// asks (section 1.11). The outbox, the failures and the notices already made stay, and
    /// so does the cursor the phone had, for the notices of the pull that follows. The
    /// files of the epoch that ends are never read again; they are listed for removal.
    private mutating func startOver() {
        abandonedFiles += Set(held.keys.map(\.collection)).union(filed).union(dirtyCollections).sorted()
        // The highest there was: a phone that starts over twice in a row has not forgotten
        // what it knew before the first time. The cursor, not the mark: a record that came
        // only in a result is still to be announced when the delta brings it.
        heardBefore = max(heardBefore ?? 0, cursor)
        held = [:]
        cursor = 0
        mark = 0
        epoch = UUID().uuidString
        filed = []
        dirtyCollections = []
        isSyncDocumentDirty = true
    }

    /// The files to remove from disk, handed out once.
    mutating func takeAbandonedFiles() -> [String] {
        defer { abandonedFiles = [] }
        return abandonedFiles
    }

    // MARK: A reply

    struct Applied {
        var notices: [RecordNotice] = []
        /// Entries that left the outbox with this reply, whatever became of them.
        var finished: [OutboxEntry] = []
        var reset = false
        var more = false
        /// A result had a status this build does not know: stop sending, ask for an update.
        var sawUnknownStatus = false
    }

    /// Handles a decoded reply as section 7.2 says: results, then a reset or the records and
    /// the cursor, then `minBuild`. `sent` are the ids of the mutations the request carried.
    /// Throws, changing nothing, when `results` does not answer exactly those.
    mutating func apply(_ reply: SyncReply, sent: [String], now: Date) throws -> Applied {
        guard reply.results.map(\.id) == sent else {
            throw APIError.decoding("The reply's results do not answer the mutations sent, one each and in order.")
        }
        var applied = Applied()
        var touched: Set<RecordID> = []

        for result in reply.results {
            guard let index = outbox.firstIndex(where: { $0.id == result.id }) else {
                // An entry that is no longer here was answered all the same: keep what the server holds.
                if let record = result.record, merge(record) { touched.insert(record.id) }
                continue
            }
            let entry = outbox[index]
            if case .unknown = result.status {
                applied.sawUnknownStatus = true
                continue
            }
            outbox.remove(at: index)
            isSyncDocumentDirty = true
            applied.finished.append(entry)
            touched.insert(identity(of: entry))
            if let record = result.record, merge(record) { touched.insert(record.id) }
            switch result.status {
            case .applied, .unchanged, .unknown:
                break
            case .conflict:
                fail(entry, .conflict, code: "conflict", message: "", now: now)
                cleanUpMedia(of: entry)
            case .rejected:
                // A code this build does not know is handled as `invalid`: the entry is parked.
                fail(entry, .rejected, code: result.code ?? "invalid", message: result.message ?? "", now: now)
                cleanUpMedia(of: entry)
            }
        }

        if reply.reset {
            // Forget everything that came from the server; the outbox stays.
            applied.reset = true
            touched.formUnion(held.keys)
            startOver()
        } else {
            for record in reply.records {
                let arrives = merge(record)
                if arrives { touched.insert(record.id) }
                if let notice = notice(for: record) { applied.notices.append(notice) }
            }
            if cursor != reply.cursor {
                cursor = reply.cursor
                isSyncDocumentDirty = true
            }
            applied.more = reply.more
            if !reply.more, !hasPulledEverything || heardBefore != nil {
                // The phone has the whole space now. From here on the delta is news.
                hasPulledEverything = true
                heardBefore = nil
                isSyncDocumentDirty = true
            }
        }
        if !reply.reset {
            let newest = (reply.records.map(\.seq) + reply.results.compactMap { $0.record?.seq } + [cursor]).max() ?? cursor
            if newest > mark {
                mark = newest
                isSyncDocumentDirty = true
            }
        }
        if minBuild != reply.minBuild {
            minBuild = reply.minBuild
            isSyncDocumentDirty = true
        }
        refresh(touched)
        return applied
    }

    /// The merge rule of section 7.2. True when what is held changed.
    private mutating func merge(_ record: WireRecord) -> Bool {
        let id = record.id
        if let current = held[id] {
            guard record.seq >= current.seq else { return false }
            if record == current { return false }
            held[id] = record.deleted ? nil : record
        } else {
            // A tombstone for something not held is ignored.
            guard !record.deleted else { return false }
            held[id] = record
        }
        dirtyCollections.insert(id.collection)
        return true
    }

    /// Whether a record that arrived through the delta is to be announced (section 7.6).
    private mutating func notice(for record: WireRecord) -> RecordNotice? {
        guard let notify = record.notify, !record.deleted, record.by != me.rawValue, hasPulledEverything else { return nil }
        // While the phone pulls again what it had: only what is above the cursor it had.
        // The rest the delta had brought before, announced or not.
        if let heardBefore, record.seq <= heardBefore { return nil }
        let id = record.noticeID
        guard !noticed.contains(id) else { return nil }
        noticed.append(id)
        if noticed.count > Self.maxNoticed { noticed.removeFirst(noticed.count - Self.maxNoticed) }
        isSyncDocumentDirty = true
        return RecordNotice(
            id: id, record: record.id, notify: notify, by: MemberID(record.by),
            at: Date(timeIntervalSince1970: Double(record.at) / 1000), isSealed: record.sealed
        )
    }

    // MARK: The view

    /// Rebuilds the view of these records from what is held and the outbox.
    private mutating func refresh(_ ids: Set<RecordID>) {
        for id in ids {
            let view = makeView(id)
            if view?.value == views[id.collection]?[id]?.value, view?.pending == views[id.collection]?[id]?.pending,
               view?.isSealed == views[id.collection]?[id]?.isSealed, view?.at == views[id.collection]?[id]?.at,
               view?.notify == views[id.collection]?[id]?.notify, view?.by == views[id.collection]?[id]?.by,
               (view == nil) == (views[id.collection]?[id] == nil) { continue }
            views[id.collection, default: [:]][id] = view
        }
    }

    private mutating func makeView(_ id: RecordID) -> RecordView? {
        stamps += 1
        if let entry = outbox.last(where: { identity(of: $0) == id }) {
            guard entry.op == .put else { return nil }
            return RecordView(
                id: id, value: entry.value, isSealed: false, gate: entry.gate, once: entry.once || entry.gate != nil,
                notify: entry.notify, by: me.rawValue, at: entry.editedAt, pending: entry.id, stamp: stamps
            )
        }
        guard let record = held[id] else { return nil }
        return RecordView(
            id: id, value: record.value, isSealed: record.sealed, gate: record.gate, once: record.once,
            notify: record.notify, by: record.by, at: Date(timeIntervalSince1970: Double(record.at) / 1000),
            pending: nil, stamp: stamps
        )
    }

    // MARK: Disk

    /// The cursor, the outbox and everything else that is not a held record.
    struct SyncDocument: Codable {
        var space: String
        var member: String
        var epoch: String
        var cursor: Int
        var minBuild: Int
        var outbox: [OutboxEntry]
        var failures: [RecordFailure]
        var noticed: [String]
        var mediaDeletes: [String]
        /// The collections that have a file of held records in this epoch (`filed`).
        var collections: [String]
        var rateLimitedUntil: Date?
        var spentUploads: [String]?
        /// `mark` as it was when `cursor` was: no listed file may be newer than this.
        /// Optional so that a document written without it still decodes, outbox and all.
        var mark: Int?
        /// `hasPulledEverything`. Optional for the same reason; a document without it is
        /// taken to be of a phone that has pulled everything when its cursor is past 0.
        var hasPulledEverything: Bool?
        /// `heardBefore`: set only until the pull that brings again what the phone had has ended.
        var heardBefore: Int?
        /// The state's own `cursor` when this document was written: how far the delta had
        /// brought the phone. It is past `cursor` above while a file of held records could
        /// not be written.
        var heard: Int?
    }

    /// The held records of one collection.
    struct CollectionDocument: Codable {
        var epoch: String
        /// `mark` when the file was written: the newest thing its records can reflect.
        var mark: Int
        var records: [WireRecord]
    }

    /// The document to save. `cursor` and `mark` are the ones the files of held records on
    /// disk stand for, which are behind this state's while one of them could not be written.
    func syncDocument(cursor: Int, mark: Int) -> SyncDocument {
        SyncDocument(
            space: space, member: me.rawValue, epoch: epoch, cursor: cursor,
            minBuild: minBuild, outbox: outbox, failures: failures, noticed: noticed, mediaDeletes: mediaDeletes,
            collections: filed.sorted(), rateLimitedUntil: rateLimitedUntil,
            spentUploads: spentUploads.isEmpty ? nil : spentUploads, mark: mark,
            hasPulledEverything: hasPulledEverything, heardBefore: heardBefore, heard: self.cursor
        )
    }

    func collectionDocument(_ collection: String) -> CollectionDocument {
        CollectionDocument(
            epoch: epoch, mark: mark, records: held.values.filter { $0.collection == collection }.sorted { $0.id < $1.id }
        )
    }

    /// The state a relaunch starts from. A document of another space or member is not used.
    init(space: String, me: MemberID, document: SyncDocument?, collection: (String) -> CollectionDocument?) {
        self.init(space: space, me: me)
        guard let document, document.space == space, document.member == me.rawValue else { return }
        epoch = document.epoch
        cursor = document.cursor
        minBuild = document.minBuild
        outbox = document.outbox
        failures = document.failures
        noticed = document.noticed
        mediaDeletes = document.mediaDeletes
        rateLimitedUntil = document.rateLimitedUntil
        spentUploads = document.spentUploads ?? []
        mark = document.mark ?? document.cursor
        hasPulledEverything = document.hasPulledEverything ?? (document.cursor > 0)
        heardBefore = document.heardBefore
        // The delta had brought the phone further than the cursor on disk stands for: a file
        // of held records could not be written. The next pull brings that again, used or not
        // as the files are below, and it was not news the first time either (section 7.6).
        if let heard = document.heard, heard > cursor { heardBefore = max(heardBefore ?? 0, heard) }
        // The files are used only when they and the cursor are a state this phone was in:
        //
        // - Every listed file must be there, readable and of this epoch. Going back to 0
        //   with the other files kept would not do: a pull from 0 carries no tombstones
        //   (section 1.10), so a record the other member deleted meanwhile would stay here
        //   for good.
        // - No file may be newer than the cursor stands for (the app was killed between a
        //   file and this document, or another file could not be written). The next pull
        //   would bring the cursor level, unless the server's data was put back from a
        //   backup meanwhile: then it answers a reset only to a cursor that is ahead of it
        //   (section 1.11), and this one, being behind the files, might not be.
        //   This is also what keeps files from being used with a cursor of 0, the first
        //   case again: a file with a record in it has a mark above 0.
        var complete = true
        for name in document.collections {
            guard let file = collection(name), file.epoch == epoch, file.mark <= mark else { complete = false; break }
            for record in file.records where !record.deleted { held[record.id] = record }
        }
        filed = Set(document.collections)
        if !complete {
            // As after a reset: nothing held, a new epoch, and the pull from 0 brings what exists.
            // What it brings that is newer than the cursor the phone had was written while
            // the app was closed, or was known only from a result, and is announced (section 7.6).
            startOver()
        }
        refresh(Set(held.keys).union(outbox.map(identity(of:))))
    }
}
