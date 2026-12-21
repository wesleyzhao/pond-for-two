import Foundation

// The shapes that cross the wire on `POST /v1/records/sync`, exactly as docs/RECORDS.md
// sections 1.3, 2.1 and 2.2 define them. Mini apps do not use these: they read and write through
// `Records` with a `RecordCollection`. They are public for the transports, the in-memory server
// and tests.

/// What names one record inside a space: its collection, its owner and its key (section 1.1).
public struct RecordID: Hashable, Codable, Sendable, Comparable, CustomStringConvertible {
    /// `<miniapp>.<name>`, for example `lift.days`.
    public let collection: String
    /// A member id, or `""` for a record that belongs to the space.
    public let owner: String
    /// The key the client chose.
    public let key: String

    /// The owner is a member id, or `""` for a record of the space.
    public init(collection: String, owner: String, key: String) {
        self.collection = collection
        self.owner = owner
        self.key = key
    }

    /// The order of a reply's records within one `seq`: collection, then owner, then key, as bytes.
    public static func < (lhs: RecordID, rhs: RecordID) -> Bool {
        if lhs.collection != rhs.collection { return lhs.collection.utf8.lexicographicallyPrecedes(rhs.collection.utf8) }
        if lhs.owner != rhs.owner { return lhs.owner.utf8.lexicographicallyPrecedes(rhs.owner.utf8) }
        return lhs.key.utf8.lexicographicallyPrecedes(rhs.key.utf8)
    }

    /// `<collection>/<owner>/<key>`, the first half of a notification's identity (section 7.6).
    public var description: String { "\(collection)/\(owner)/\(key)" }
}

/// What the other phone may show as a notification when a record reaches it (section 1.5).
/// Written by the sender; it travels even while the record is sealed, which makes it the teaser.
public struct Notify: Hashable, Codable, Sendable {
    /// 1 to 100 UTF-16 code units.
    public var title: String
    /// 1 to 300 UTF-16 code units.
    public var body: String
    /// Where a tap goes, for example `pond://questions/2026-12-20`. 1 to 500 UTF-16 code units.
    public var link: String

    /// All three are needed; the server refuses a notify with an empty one.
    public init(title: String, body: String, link: String) {
        self.title = title
        self.body = body
        self.link = link
    }
}

/// A record as the server sends it (section 1.3): in `records` and inside a result.
public struct WireRecord: Hashable, Codable, Sendable {
    /// `<miniapp>.<name>`.
    public var collection: String
    /// A member id, or `""` for the space's record.
    public var owner: String
    /// The key the client chose.
    public var key: String
    /// Present only when the record has a gate.
    public var gate: String?
    /// True for every record with a gate.
    public var once: Bool
    /// True: this is a tombstone. It has no value and no notify.
    public var deleted: Bool
    /// True: the gate hides the value from this member until they have posted under it too.
    public var sealed: Bool
    /// Present exactly when the record is neither deleted nor sealed. Always a JSON object.
    public var value: JSONValue?
    /// What the other phone may show when this record reaches it.
    public var notify: Notify?
    /// The member who made the stored edit.
    public var by: String
    /// The server's time of the stored edit, in milliseconds since 1970.
    public var at: Int
    /// The space counter when the record was last written or sent again. A higher one is newer.
    public var seq: Int

    /// A record as a reply carries it.
    public init(
        collection: String, owner: String, key: String, gate: String? = nil, once: Bool = false,
        deleted: Bool = false, sealed: Bool = false, value: JSONValue? = nil, notify: Notify? = nil,
        by: String, at: Int, seq: Int
    ) {
        self.collection = collection
        self.owner = owner
        self.key = key
        self.gate = gate
        self.once = once
        self.deleted = deleted
        self.sealed = sealed
        self.value = value
        self.notify = notify
        self.by = by
        self.at = at
        self.seq = seq
    }

    /// Which record this is.
    public var id: RecordID { RecordID(collection: collection, owner: owner, key: key) }

    /// `<collection>/<owner>/<key>@<at>`: one notification is shown per such string (section 7.6).
    public var noticeID: String { "\(id)@\(at)" }

    /// Reads a record as section 1.3 writes it: `gate`, `value` and `notify` may be absent.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        collection = try c.decode(String.self, forKey: .collection)
        owner = try c.decode(String.self, forKey: .owner)
        key = try c.decode(String.self, forKey: .key)
        gate = try c.decodeIfPresent(String.self, forKey: .gate)
        once = try c.decode(Bool.self, forKey: .once)
        deleted = try c.decode(Bool.self, forKey: .deleted)
        sealed = try c.decode(Bool.self, forKey: .sealed)
        value = try c.decodeIfPresent(JSONValue.self, forKey: .value)
        notify = try c.decodeIfPresent(Notify.self, forKey: .notify)
        by = try c.decode(String.self, forKey: .by)
        at = try c.decode(Int.self, forKey: .at)
        seq = try c.decode(Int.self, forKey: .seq)
        // A record this build cannot use must not be half-applied: the whole reply fails to decode.
        if deleted || sealed {
            value = nil
        } else if value?.objectValue == nil {
            throw DecodingError.dataCorruptedError(forKey: .value, in: c, debugDescription: "A live, readable record has an object as its value")
        }
        if deleted { notify = nil }
    }
}

/// One edit a phone asks for: a put or a delete of one record (section 2.1).
public struct RecordMutation: Hashable, Codable, Sendable {
    /// Write the record, or remove it.
    public enum Op: String, Hashable, Codable, Sendable {
        /// Write the record with the mutation's value.
        case put
        /// Remove the record. The mutation has no value.
        case delete
    }

    /// Ties the result to this mutation within one request. The same id is sent again on a retry.
    public var id: String
    /// Put or delete.
    public var op: Op
    /// `<miniapp>.<name>`.
    public var collection: String
    /// The key of the record.
    public var key: String
    /// True: the caller's own record. False: the space's record.
    public var own: Bool
    /// How many milliseconds ago the member made the edit, by the phone's reckoning.
    public var age: Int
    /// Put only. Needs `own`. Implies `once`.
    public var gate: String?
    /// Put only.
    public var once: Bool
    /// Required for a put: a JSON object.
    public var value: JSONValue?
    /// Put only.
    public var notify: Notify?

    /// A mutation as section 2.1 lists its fields.
    public init(
        id: String, op: Op, collection: String, key: String, own: Bool = false, age: Int = 0,
        gate: String? = nil, once: Bool = false, value: JSONValue? = nil, notify: Notify? = nil
    ) {
        self.id = id
        self.op = op
        self.collection = collection
        self.key = key
        self.own = own
        self.age = age
        self.gate = gate
        self.once = once
        self.value = value
        self.notify = notify
    }

    enum CodingKeys: String, CodingKey { case id, op, collection, key, own, age, gate, once, value, notify }

    /// Reads a mutation as section 2.1 writes it, with the defaults of the fields left out.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        op = try c.decode(Op.self, forKey: .op)
        collection = try c.decode(String.self, forKey: .collection)
        key = try c.decode(String.self, forKey: .key)
        own = try c.decodeIfPresent(Bool.self, forKey: .own) ?? false
        age = Int((try c.decodeIfPresent(Double.self, forKey: .age) ?? 0).rounded())
        gate = try c.decodeIfPresent(String.self, forKey: .gate)
        once = try c.decodeIfPresent(Bool.self, forKey: .once) ?? false
        value = try c.decodeIfPresent(JSONValue.self, forKey: .value)
        notify = try c.decodeIfPresent(Notify.self, forKey: .notify)
    }

    /// A delete carries no gate, once, value or notify: the server would ignore them.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(op, forKey: .op)
        try c.encode(collection, forKey: .collection)
        try c.encode(key, forKey: .key)
        try c.encode(own, forKey: .own)
        try c.encode(age, forKey: .age)
        guard op == .put else { return }
        try c.encodeIfPresent(gate, forKey: .gate)
        try c.encode(once, forKey: .once)
        try c.encodeIfPresent(value, forKey: .value)
        try c.encodeIfPresent(notify, forKey: .notify)
    }
}

/// The body of `POST /v1/records/sync` (section 2.1).
public struct SyncRequest: Hashable, Codable, Sendable {
    /// The cursor of the previous reply, or 0 for "everything".
    public var since: Int
    /// The page size, 1 to 500. The app never sends it; tests do.
    public var limit: Int?
    /// Oldest first, at most 50.
    public var mutations: [RecordMutation]

    /// A plain pull when `mutations` is empty.
    public init(since: Int, limit: Int? = nil, mutations: [RecordMutation] = []) {
        self.since = since
        self.limit = limit
        self.mutations = mutations
    }
}

/// What became of one mutation (sections 1.7 and 2.2).
public struct MutationResult: Hashable, Codable, Sendable {
    /// What became of a mutation.
    public enum Status: Hashable, Sendable {
        /// Stored.
        case applied
        /// What the mutation asks for is already so.
        case unchanged
        /// Refused because of what is stored: a `once` record, or a newer edit.
        case conflict
        /// Will never be accepted as sent.
        case rejected
        /// A status a later server knows and this build does not.
        case unknown(String)
    }

    /// The id of the mutation this answers.
    public var id: String
    /// What became of it.
    public var status: Status
    /// Only when rejected: `invalid`, `too_large` or `quota`.
    public var code: String?
    /// Only when rejected: for people and logs.
    public var message: String?
    /// The record with the mutation's identity as stored after this mutation. Absent when
    /// rejected, and for a delete of something that never existed.
    public var record: WireRecord?

    /// One result of a reply.
    public init(id: String, status: Status, code: String? = nil, message: String? = nil, record: WireRecord? = nil) {
        self.id = id
        self.status = status
        self.code = code
        self.message = message
        self.record = record
    }
}

extension MutationResult.Status: Codable {
    /// Reads a status. One this build does not know is kept as `unknown`, not an error.
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "applied": self = .applied
        case "unchanged": self = .unchanged
        case "conflict": self = .conflict
        case "rejected": self = .rejected
        default: self = .unknown(raw)
        }
    }

    /// Writes the status as it is spelled on the wire.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// The status as it is spelled on the wire.
    public var rawValue: String {
        switch self {
        case .applied: return "applied"
        case .unchanged: return "unchanged"
        case .conflict: return "conflict"
        case .rejected: return "rejected"
        case .unknown(let raw): return raw
        }
    }
}

/// The reply to a sync request (section 2.2). Every field is always present.
public struct SyncReply: Hashable, Codable, Sendable {
    /// Send this as `since` next time. 0 in a reset reply.
    public var cursor: Int
    /// True: there is more after `cursor`; ask again now.
    public var more: Bool
    /// True: the server does not know the cursor it was sent. Forget what is held and pull from 0.
    public var reset: Bool
    /// A build with a lower number shows "Update Pond" and stops sending mutations.
    public var minBuild: Int
    /// The server's clock for this request, in milliseconds since 1970.
    public var now: Int
    /// One per mutation, in the order of the request.
    public var results: [MutationResult]
    /// What changed after `since`, as this member may see it, ordered by `seq`.
    public var records: [WireRecord]

    /// A reply as section 2.2 lists its fields.
    public init(
        cursor: Int, more: Bool = false, reset: Bool = false, minBuild: Int = 0, now: Int,
        results: [MutationResult] = [], records: [WireRecord] = []
    ) {
        self.cursor = cursor
        self.more = more
        self.reset = reset
        self.minBuild = minBuild
        self.now = now
        self.results = results
        self.records = records
    }
}
