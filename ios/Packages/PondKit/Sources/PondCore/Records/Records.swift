import Foundation
import Observation

/// What a mini app reads and writes: typed records that are on screen at once, kept on disk,
/// and synced with the other phone in the background.
///
/// Reading is synchronous and observable: a SwiftUI view that calls `all`, `mine`, `of` or `get`
/// in its body is drawn again when those records change. Writing is synchronous too: `put`,
/// `update` and `delete` show their effect immediately, mark the record `isPending`, and never
/// fail for want of a network. What the server later refuses comes back in `failures`.
@MainActor
@Observable
public final class Records {
    /// The member holding this phone.
    public nonisolated let me: MemberID
    /// The sync engine underneath, for the shell: when to sync, notifications, media.
    public nonisolated let engine: RecordSync
    private var snapshot: RecordsSnapshot
    @ObservationIgnored private let autoSync: Bool
    @ObservationIgnored private var decoded: [RecordID: Decoded] = [:]
    @ObservationIgnored private var listener: Listener?

    private struct Decoded {
        let stamp: UInt64
        let version: Int
        let type: ObjectIdentifier
        let value: Any?
        let needsUpdate: Bool
    }

    private final class Listener: Sendable {
        let task: Task<Void, Never>
        init(_ task: Task<Void, Never>) { self.task = task }
        deinit { task.cancel() }
    }

    /// - Parameter autoSync: true (the app): every edit starts a sync. False: nothing is sent
    ///   until `sync()` is called, which keeps tests in charge of the order of events.
    public init(_ engine: RecordSync, autoSync: Bool = true) {
        self.engine = engine
        me = engine.me
        self.autoSync = autoSync
        snapshot = engine.snapshot()
        let changes = engine.changes()
        listener = Listener(Task { [weak self] in
            for await _ in changes { self?.refresh() }
        })
    }

    /// Takes the engine's state as it is now. The facade does this by itself after every
    /// change, a moment later; `PondWorld` calls it so that a test never reads an old state.
    func refresh() {
        snapshot = engine.snapshot()
        // Decoded values of records that are gone are of no use; start over now and then.
        if decoded.count > 256, decoded.count > 4 * snapshot.state.collections.reduce(0, { $0 + snapshot.state.records(in: $1).count }) {
            decoded = [:]
        }
    }

    // MARK: Reading

    /// Every record of the collection that exists, whoever owns it, ordered by key.
    public func all<Value>(_ collection: RecordCollection<Value>) -> [Record<Value>] {
        snapshot.state.records(in: collection.name).values
            .sorted { $0.id < $1.id }
            .map { typed($0, collection) }
    }

    /// This member's own records of the collection.
    public func mine<Value>(_ collection: RecordCollection<Value>) -> [Record<Value>] {
        of(me, collection)
    }

    /// The records of the collection one member owns.
    public func of<Value>(_ member: MemberID, _ collection: RecordCollection<Value>) -> [Record<Value>] {
        all(collection).filter { $0.id.owner == member.rawValue }
    }

    /// The record `put` with this key writes: the space's for a shared collection, this
    /// member's for an owned one. Nil when there is none, or it was deleted.
    public func get<Value>(_ collection: RecordCollection<Value>, key: String) -> Record<Value>? {
        snapshot.state.record(identity(collection, key)).map { typed($0, collection) }
    }

    /// One member's record under a key of an owned collection.
    public func get<Value>(_ collection: RecordCollection<Value>, key: String, of member: MemberID) -> Record<Value>? {
        snapshot.state.record(RecordID(collection: collection.name, owner: member.rawValue, key: key)).map { typed($0, collection) }
    }

    private func identity<Value>(_ collection: RecordCollection<Value>, _ key: String) -> RecordID {
        RecordID(collection: collection.name, owner: collection.ownership == .own ? me.rawValue : "", key: key)
    }

    private func typed<Value>(_ view: RecordView, _ collection: RecordCollection<Value>) -> Record<Value> {
        let hit: Decoded
        if let cached = decoded[view.id], cached.stamp == view.stamp, cached.version == collection.version, cached.type == ObjectIdentifier(Value.self) {
            hit = cached
        } else {
            var value: Value?
            var needsUpdate = false
            if let raw = view.value {
                if (raw["v"]?.intValue ?? 1) > collection.version { needsUpdate = true } else { value = try? raw.decode(Value.self) }
            }
            hit = Decoded(stamp: view.stamp, version: collection.version, type: ObjectIdentifier(Value.self), value: value, needsUpdate: needsUpdate)
            decoded[view.id] = hit
        }
        return Record(
            id: view.id, value: hit.value as? Value, isSealed: view.isSealed, needsUpdate: hit.needsUpdate,
            isPending: view.isPending, failure: snapshot.state.failure(for: view.id), editedAt: view.at, editedBy: MemberID(view.by)
        )
    }

    // MARK: Writing

    /// Writes a record. The new value is visible at once and is sent when the phone can.
    ///
    /// Fields of the stored value that this build's `Value` does not know are kept, so an older
    /// build does not erase what a newer one added.
    ///
    /// - Parameters:
    ///   - gate: for a `.sealed` collection, what the two members' records must share to be
    ///     shown to each other. Nil: the key. Ignored for other collections.
    ///   - notify: what the other phone may show as a notification when the record arrives.
    ///   - attachments: photos the value mentions by id. They are uploaded first.
    /// - Returns: false when the edit was not queued because it could never be accepted: the
    ///   value is over 60,000 bytes or not a JSON object, the key or gate has characters a key
    ///   may not have, or a newer build wrote the record. The reason is in `failures`.
    @discardableResult
    public func put<Value>(
        _ value: Value, in collection: RecordCollection<Value>, key: String, gate: String? = nil,
        notify: Notify? = nil, attachments: [Attachment] = []
    ) -> Bool {
        refresh()
        let id = identity(collection, key)
        let gate = collection.rule == .sealed ? (gate ?? key) : nil
        var entry = OutboxEntry(
            id: UUID().uuidString.lowercased(), op: .put, collection: collection.name, key: key,
            own: collection.ownership == .own, gate: gate, once: collection.rule != .newestWins,
            notify: notify, editedAt: engine.clock()
        )
        guard let refusal = prepare(&entry, value, collection, id: id, attachments: attachments) else {
            engine.enqueue(entry, attachments: attachments.filter { attachment in entry.uploads.contains { $0.id == attachment.id } })
            changed()
            return true
        }
        engine.refuse(entry, code: refusal.code, message: refusal.message)
        refresh()
        return false
    }

    /// Fills in the entry's value. Returns why the edit cannot be queued, if it cannot.
    private func prepare<Value>(
        _ entry: inout OutboxEntry, _ value: Value, _ collection: RecordCollection<Value>, id: RecordID, attachments: [Attachment]
    ) -> (code: String, message: String)? {
        guard InMemoryRecordsServer.isKey(entry.key), entry.gate.map(InMemoryRecordsServer.isKey) ?? true else {
            return ("invalid", "The key or the gate has characters a key may not have.")
        }
        guard case .object(var members)? = try? JSONValue(encoding: value) else {
            return ("invalid", "The value does not encode as a JSON object.")
        }
        if let current = snapshot.state.record(id)?.value?.objectValue {
            if (current["v"]?.intValue ?? 1) > collection.version {
                return ("needs_update", "A newer build wrote this record.")
            }
            // What this build's type reads and writes back is the type's to change, absent
            // fields included. Everything else in the stored value belongs to a newer build.
            let known = (try? JSONValue(encoding: JSONValue.object(current).decode(Value.self)))?.objectValue.map { Set($0.keys) } ?? []
            for (name, kept) in current where !known.contains(name) && members[name] == nil { members[name] = kept }
        }
        members["v"] = .int(collection.version)
        let encoded = JSONValue.object(members)
        guard encoded.compactByteCount <= engine.options.valueBytes else {
            return ("too_large", "The value is \(encoded.compactByteCount) bytes; at most \(engine.options.valueBytes) are sent.")
        }
        entry.value = encoded
        entry.uploads = attachments.filter { encoded.mentions($0.id) }.map {
            OutboxEntry.Upload(id: $0.id, contentType: $0.contentType, done: false)
        }
        return nil
    }

    /// Changes the record `get(collection, key:)` returns and writes it back.
    ///
    /// - Parameter default: what to start from when there is no such record: the change is
    ///   made to it and the result is written as a new record. Nil: a missing record is not
    ///   created. It is never used in place of a record that exists and cannot be read.
    /// - Returns: false when nothing was written: there is no such record and no `default`,
    ///   the record is sealed or cannot be read by this build, or the write was not queued
    ///   (see `put`).
    @discardableResult
    public func update<Value>(
        in collection: RecordCollection<Value>, key: String, default: Value? = nil, notify: Notify? = nil,
        _ change: (inout Value) -> Void
    ) -> Bool {
        refresh()
        let current = get(collection, key: key)
        guard var value = current?.value ?? (current == nil ? `default` : nil) else { return false }
        change(&value)
        return put(value, in: collection, key: key, notify: notify)
    }

    /// Deletes the record `get(collection, key:)` returns. It is gone from every read at once.
    /// - Returns: false when the delete was not queued: a newer build wrote the record, or the
    ///   key has characters a key may not have.
    @discardableResult
    public func delete<Value>(from collection: RecordCollection<Value>, key: String) -> Bool {
        refresh()
        let id = identity(collection, key)
        let entry = OutboxEntry(
            id: UUID().uuidString.lowercased(), op: .delete, collection: collection.name, key: key,
            own: collection.ownership == .own, editedAt: engine.clock()
        )
        var refusal: (code: String, message: String)?
        if !InMemoryRecordsServer.isKey(key) {
            refusal = ("invalid", "The key has characters a key may not have.")
        } else if (snapshot.state.record(id)?.value?["v"]?.intValue ?? 1) > collection.version {
            refusal = ("needs_update", "A newer build wrote this record.")
        }
        if let refusal {
            engine.refuse(entry, code: refusal.code, message: refusal.message)
            refresh()
            return false
        }
        engine.enqueue(entry)
        changed()
        return true
    }

    private func changed() {
        refresh()
        if autoSync { Task { [engine] in await engine.syncIfDue() } }
    }

    // MARK: How sync stands

    /// For a "saved" line: idle, waiting, syncing, offline, and the states that need the member.
    ///
    /// It is worked out from the clock when it is read, and a view that reads it is drawn
    /// again when records change and when a sync starts or ends, not by the clock alone.
    /// The end of a rate limit starts a sync, so `rateLimited(until:)` does not outstay it.
    public var status: SyncStatus { snapshot.status(at: engine.clock()) }

    /// How many edits have not been confirmed by the server.
    public var pendingCount: Int { snapshot.state.outbox.count }

    /// When the phone last heard from the server.
    public var lastSyncedAt: Date? { snapshot.lastSyncedAt }

    /// The server's clock when it last answered, since launch: a time that has surely come,
    /// whatever this phone's clock says.
    public var serverTime: Date? { snapshot.serverTime }

    /// Edits that did not go through, oldest first: a `conflict` (the record shows what won) or
    /// a rejection (`isSpaceFull` is the one to tell the member about). Each stays, with the
    /// value the member wrote, until it is dismissed, sent again with `retry`, or the member
    /// edits the same record again. The list is not capped: a mini app that never dismisses
    /// its failures lets it grow.
    public var failures: [RecordFailure] { snapshot.state.failures }

    /// The failures of one collection.
    public func failures<Value>(in collection: RecordCollection<Value>) -> [RecordFailure] {
        failures.filter { $0.record.collection == collection.name }
    }

    /// Forgets a failure the member has seen.
    public func dismiss(_ failure: RecordFailure) {
        engine.dismiss(failure.id)
        refresh()
    }

    /// Sends the edit of a failure again, as if the member had made it now, and forgets the
    /// failure: "Try again" after `server_error` or a full space, "Use mine" after a conflict
    /// with a newer edit.
    /// - Returns: false, changing nothing, when the edit cannot be sent as it is: this phone
    ///   refused it before it had a value, it has photos (their bytes are no longer on the
    ///   phone: `put` it again with its attachments), or the member has edited the record since.
    @discardableResult
    public func retry(_ failure: RecordFailure) -> Bool {
        guard engine.retry(failure.id) else { return false }
        changed()
        return true
    }

    /// Sends what is waiting and pulls what changed, and returns when that is done or has
    /// failed (`status` says which). The app calls it on launch, on coming to the front and on
    /// pull to refresh.
    public func sync() async {
        await engine.sync()
        refresh()
    }

    /// For a screen that is waiting for the other member: syncs now and every 5 seconds for up
    /// to 2 minutes. Call it again to start the 2 minutes afresh, `relax()` when the screen
    /// goes. Returns at once: a view calls it from `onAppear` without a task.
    public func hurry() {
        engine.hurry()
        refresh()
    }

    /// Ends `hurry`.
    public func relax() {
        engine.relax()
        refresh()
    }

    /// True while `hurry` is in effect. A view that reads it is drawn again when `hurry` and
    /// `relax` are called and when the two minutes are over (at the tick that finds them over,
    /// so up to 5 seconds late).
    public var isHurrying: Bool {
        // Read through the snapshot so that the view observes it: every event of the engine
        // replaces the snapshot.
        _ = snapshot
        return engine.isHurrying
    }

    /// One event after every change to records, failures or status, for code that is not a view.
    public nonisolated func changes() -> AsyncStream<Void> { engine.changes() }

    /// The bytes of a photo a record mentions by id. Nil: there is no such photo (show a
    /// placeholder). Throws `APIError` when the phone could not ask.
    public func media(_ id: String) async throws -> MediaObject? {
        try await engine.media(id)
    }
}
