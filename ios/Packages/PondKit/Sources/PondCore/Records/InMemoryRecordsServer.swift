import Foundation

/// The records half of the backend, in memory: one space, its records and its media, with the
/// same observable behaviour as the real server (docs/RECORDS.md, section 2.6).
///
/// It is driven at the level of the contract: a caller, a request as JSON, and back a status and
/// a JSON reply (or bytes, for media). It has no credentials and no devices, so it never answers
/// `401`, `403 not_member` or `403 device_required`. It leaves out the 4,000,000-byte body limit
/// and the 1,000,000-byte page budget. Its value size is measured on its own compact JSON, which
/// is what `JSON.stringify` writes.
///
/// Tests, demo mode and snapshots run against it; `docs/conformance/records.json` is what keeps
/// it honest. One server is one space: a test that wants a fresh space makes a new server.
///
/// `@unchecked Sendable`: phones on any thread call it. Everything it stores that changes is
/// read and written only while its lock is held, and each request is handled under the lock
/// from start to end, as the real server handles one inside a transaction.
public final class InMemoryRecordsServer: @unchecked Sendable {
    /// Who a request is made as. There are no credentials here: the test says who is calling.
    public struct Caller: Hashable, Sendable {
        /// The member the request is made as.
        public var member: MemberID
        /// The device id, `""` by default, so each member is one writer (section 1.7).
        public var device: String

        /// A caller with the invite form has the device `""`.
        public init(member: MemberID, device: String = "") {
            self.member = member
            self.device = device
        }
    }

    /// Every number the server enforces, with the contract's values. A test lowers the ones it
    /// wants to reach (the 50,000-record quota with 3 records, say).
    public struct Limits: Hashable, Sendable {
        /// Most mutations in one request; more is `400`.
        public var mutationsPerRequest = 50
        /// Most bytes of a value as compact JSON; more is `too_large`.
        public var valueBytes = 65_536
        /// Most levels of nesting in a value.
        public var valueDepth = 32
        /// Most live records in the space; a put that would make one more is `quota`.
        public var liveRecords = 50_000
        /// A mutation costs 2 of these and a media delete 1.
        public var writeUnitsPerHour = 3_000
        /// How many records a pull returns when the request names no `limit`.
        public var defaultPageSize = 500
        /// Most bytes of one media object.
        public var mediaBytes = 600_000
        /// Uploads the space may make in a clock hour, all its members together.
        public var uploadsPerHour = 60
        /// Most bytes of media the space may hold.
        public var mediaBytesPerSpace = 200_000_000
        /// The real server counts every space; this one has only its own.
        public var mediaBytesTotal = 350_000_000
        /// Media older than this that no live record names is removed by the next upload.
        public var unnamedMediaLifetime = 604_800_000

        /// The contract's limits.
        public init() {}
    }

    /// A status and a JSON body, as a route answers. `body` is nil for `204`.
    public struct Response: Hashable, Sendable {
        /// The HTTP status.
        public var status: Int
        /// The JSON body: a reply, or the error envelope. Nil for an answer without one.
        public var body: JSONValue?

        /// `error.code` of the error envelope, when this is a refusal.
        public var errorCode: String? { body?["error"]?["code"]?.stringValue }
        /// The envelope's `error.message`, when the answer is a refusal.
        public var errorMessage: String? { body?["error"]?["message"]?.stringValue }
    }

    /// The answer to `GET /v1/media/:id`: the bytes and their type, or a refusal.
    public struct MediaResponse: Hashable, Sendable {
        /// The HTTP status.
        public var status: Int
        /// The media's content type, on a `200`.
        public var contentType: String?
        /// The media's bytes, on a `200`.
        public var bytes: Data
        /// The error envelope, when this is a refusal.
        public var body: JSONValue?

        /// The envelope's `error.code`, when the answer is a refusal.
        public var errorCode: String? { body?["error"]?["code"]?.stringValue }
    }

    /// One sync request the server was sent, for tests that assert what a phone put on the wire.
    public struct SyncCall: Hashable, Sendable {
        /// Who sent it.
        public var caller: Caller
        /// The request's `since`, when it had one that is an integer.
        public var since: Int?
        /// The ids of the request's mutations, in order.
        public var mutationIDs: [String]
        /// The HTTP status it was answered with.
        public var status: Int
    }

    /// Everything the server holds, so a test can put an older copy back and see a reset.
    public struct Snapshot: Sendable {
        fileprivate var rows: [RecordID: Row]
        fileprivate var counter: Int
        fileprivate var media: [String: Media]
    }

    fileprivate struct Row: Sendable {
        var gate: String?
        var once: Bool
        var deleted: Bool
        var value: JSONValue
        var notify: JSONValue?
        var editedAt: Int
        var editedBy: String
        var editedDevice: String
        var seq: Int
    }

    fileprivate struct Media: Sendable {
        var owner: String
        var collection: String
        var key: String
        var gate: String?
        var contentType: String
        var bytes: Data
        var createdAt: Int
    }

    private let lock = NSLock()
    private let clock: @Sendable () -> Date
    private var _limits = Limits()
    private var _minBuild = 0
    private var rows: [RecordID: Row] = [:]
    private var counter = 0
    private var media: [String: Media] = [:]
    /// Units spent per bucket in the clock hour that starts at `window`.
    private var buckets: [String: (window: Int, count: Int)] = [:]
    private var calls: [SyncCall] = []

    /// - Parameter now: the server's clock. A test supplies one it controls.
    public init(now: @escaping @Sendable () -> Date = { Date() }) {
        clock = now
    }

    /// The limits in force. Lower one to see what a phone does at the limit.
    public var limits: Limits {
        get { locked { _limits } }
        set { locked { _limits = newValue } }
    }

    /// What every reply carries as `minBuild` (section 1.15). 0 unless a test raises it.
    public var minBuild: Int {
        get { locked { _minBuild } }
        set { locked { _minBuild = newValue } }
    }

    /// The space counter: the `seq` of the last applied mutation.
    public var seq: Int { locked { counter } }

    /// Every sync request so far, refused ones included, oldest first.
    public var syncCalls: [SyncCall] { locked { calls } }

    /// The ids of the media the server holds.
    public var mediaIDs: Set<String> { locked { Set(media.keys) } }

    /// A copy of everything the server holds now.
    public func snapshot() -> Snapshot {
        locked { Snapshot(rows: rows, counter: counter, media: media) }
    }

    /// Puts an older copy back, as restoring the database from a backup does.
    public func restore(_ snapshot: Snapshot) {
        locked {
            rows = snapshot.rows
            counter = snapshot.counter
            media = snapshot.media
        }
    }

    private func locked<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    private func nowMillis() -> Int {
        Int((clock().timeIntervalSince1970 * 1000).rounded(.down))
    }

    // MARK: POST /v1/records/sync

    /// One sync request, applied atomically (sections 1 and 2). `body` is the request body as
    /// it would be parsed from the wire, whatever JSON it is.
    public func sync(as caller: Caller, body: JSONValue) -> Response {
        locked {
            let response = syncLocked(as: caller, body: body)
            let mutations = body["mutations"]?.arrayValue ?? []
            calls.append(SyncCall(
                caller: caller, since: body["since"]?.intValue,
                mutationIDs: mutations.compactMap { $0["id"]?.stringValue }, status: response.status
            ))
            return response
        }
    }

    private func syncLocked(as caller: Caller, body: JSONValue) -> Response {
        // The envelope (section 2.1), in the contract's order.
        guard let request = body.objectValue else { return Self.refusal(400, "invalid_request", "body: must be a JSON object") }
        guard let since = request["since"].flatMap(Self.integer) else {
            return Self.refusal(400, "invalid_request", "body.since: must be a cursor from an earlier reply, or 0")
        }
        var limit = _limits.defaultPageSize
        if let raw = request["limit"] {
            guard let given = Self.integer(raw), (1...500).contains(given) else {
                return Self.refusal(400, "invalid_request", "body.limit: must be an integer from 1 to 500")
            }
            limit = given
        }
        var mutations: [[String: JSONValue]] = []
        if let raw = request["mutations"] {
            guard let list = raw.arrayValue else { return Self.refusal(400, "invalid_request", "body.mutations: must be an array") }
            guard list.count <= _limits.mutationsPerRequest else {
                return Self.refusal(400, "invalid_request", "body.mutations: at most \(_limits.mutationsPerRequest) in one request")
            }
            for (index, entry) in list.enumerated() {
                guard let mutation = entry.objectValue else {
                    return Self.refusal(400, "invalid_request", "body.mutations[\(index)]: must be an object")
                }
                guard let id = mutation["id"]?.stringValue, Self.isMutationID(id) else {
                    return Self.refusal(400, "invalid_request", "body.mutations[\(index)].id: must be 1 to 64 of A-Z a-z 0-9 . _ : -")
                }
                mutations.append(mutation)
            }
            let ids = mutations.compactMap { $0["id"]?.stringValue }
            guard Set(ids).count == ids.count else {
                return Self.refusal(400, "invalid_request", "body.mutations: two mutations have the same id")
            }
        }

        let now = nowMillis()
        if !mutations.isEmpty, !spend("writes", 2 * mutations.count, limit: _limits.writeUnitsPerHour, now: now) {
            return Self.refusal(429, "rate_limited", "This space has made too many changes this hour.")
        }

        // B: the counter before this request's own writes decides a reset (section 1.11).
        let before = counter
        let me = caller.member.rawValue
        let results = mutations.map { apply($0, as: caller, now: now) }

        var reply: [String: JSONValue] = [
            "minBuild": .int(_minBuild), "now": .int(now), "results": .array(results),
        ]
        if since > before {
            reply["cursor"] = 0
            reply["more"] = false
            reply["reset"] = true
            reply["records"] = []
            return Response(status: 200, body: .object(reply))
        }

        // The delta (section 1.10).
        let candidates = rows.filter { $0.value.seq > since && !($0.value.deleted && since == 0) }
            .sorted { ($0.value.seq, $0.key) < ($1.value.seq, $1.key) }
        var records: [JSONValue] = []
        var more = false
        var cursor = counter
        if let last = candidates.prefix(limit).last?.value.seq {
            // Records with one seq stay together, so a page can run past `limit`.
            records = candidates.filter { $0.value.seq <= last }.map { wire($0.key, $0.value, for: me) }
            more = candidates.contains { $0.value.seq > last }
            if more { cursor = last }
        }
        reply["cursor"] = .int(cursor)
        reply["more"] = .bool(more)
        reply["reset"] = false
        reply["records"] = .array(records)
        return Response(status: 200, body: .object(reply))
    }

    /// Checks one mutation on its own, then decides it against what is stored (section 1.7).
    private func apply(_ mutation: [String: JSONValue], as caller: Caller, now: Int) -> JSONValue {
        let id = mutation["id"] ?? ""
        func rejected(_ code: String, _ message: String) -> JSONValue {
            ["id": id, "status": "rejected", "code": .string(code), "message": .string(message)]
        }
        // Checks 1 to 5: for puts and deletes alike.
        guard let op = mutation["op"]?.stringValue, op == "put" || op == "delete" else {
            return rejected("invalid", "op: must be \"put\" or \"delete\"")
        }
        guard let collection = mutation["collection"]?.stringValue, Self.isCollection(collection) else {
            return rejected("invalid", "collection: must be <miniapp>.<name>")
        }
        guard let key = mutation["key"]?.stringValue, Self.isKey(key) else {
            return rejected("invalid", "key: must be 1 to 120 of A-Z a-z 0-9 . _ : / -")
        }
        var own = false
        if let raw = mutation["own"] {
            guard let flag = raw.boolValue else { return rejected("invalid", "own: must be a boolean") }
            own = flag
        }
        var age = 0.0
        if let raw = mutation["age"] {
            guard let number = raw.doubleValue, number.isFinite, number >= 0 else {
                return rejected("invalid", "age: must be a number, 0 or more")
            }
            age = number
        }
        // t = now - min(round(age), now), rounding half up as Math.round does.
        let time = now - Int(min((age + 0.5).rounded(.down), Double(now)))
        let owner = own ? caller.member.rawValue : ""
        let identity = RecordID(collection: collection, owner: owner, key: key)
        let me = caller.member.rawValue
        let stored = rows[identity]
        let isOwnEdit = stored.map { $0.editedBy == me && $0.editedDevice == caller.device } ?? false

        func result(_ status: String, _ row: Row?) -> JSONValue {
            var result: [String: JSONValue] = ["id": id, "status": .string(status)]
            if let row { result["record"] = wire(identity, row, sealed: false) }
            return .object(result)
        }

        if op == "delete" {
            guard var row = stored, !row.deleted else { return result("unchanged", stored) }
            if row.editedAt > time, !isOwnEdit { return result("conflict", row) }
            counter += 1
            row.deleted = true
            row.value = [:]
            row.notify = nil
            row.editedAt = max(row.editedAt, time)
            row.editedBy = me
            row.editedDevice = caller.device
            row.seq = counter
            rows[identity] = row
            // Media goes with its record: every uploader's for the space's record, the owner's otherwise.
            media = media.filter { !($0.value.collection == collection && $0.value.key == key && (owner.isEmpty || $0.value.owner == owner)) }
            return result("applied", row)
        }

        // Checks 6 to 12: a put.
        var gate: String?
        if let raw = mutation["gate"] {
            guard let text = raw.stringValue, Self.isKey(text) else {
                return rejected("invalid", "gate: must be 1 to 120 of A-Z a-z 0-9 . _ : / -")
            }
            gate = text
        }
        if gate != nil, !own { return rejected("invalid", "gate: only an owned record can have a gate") }
        var once = false
        if let raw = mutation["once"] {
            guard let flag = raw.boolValue else { return rejected("invalid", "once: must be a boolean") }
            once = flag
        }
        guard let value = mutation["value"], value.objectValue != nil else {
            return rejected("invalid", "value: must be a JSON object")
        }
        guard value.depth <= _limits.valueDepth else { return rejected("invalid", "value: nested more than \(_limits.valueDepth) levels") }
        guard !value.anyText(Self.hasForbiddenText) else { return rejected("invalid", "value: text cannot contain U+0000") }
        var notify: JSONValue?
        if let raw = mutation["notify"] {
            guard let checked = Self.notify(raw) else {
                return rejected("invalid", "notify: must be { title, body, link } of 1 to 100, 300 and 500 characters")
            }
            notify = checked
        }
        guard value.compactByteCount <= _limits.valueBytes else {
            return rejected("too_large", "value: more than \(_limits.valueBytes) bytes")
        }

        let effectiveOnce = once || gate != nil
        func isFull() -> Bool { rows.values.lazy.filter { !$0.deleted }.count >= _limits.liveRecords }
        if let row = stored {
            if row.once {
                if !row.deleted, effectiveOnce, row.gate == gate, row.value == value { return result("unchanged", row) }
                return result("conflict", row)
            }
            if effectiveOnce { return rejected("invalid", "once: the rules of a record are fixed when it is created") }
            if !row.deleted, row.value == value { return result("unchanged", row) }
            if row.editedAt > time, !isOwnEdit { return result("conflict", row) }
            if row.deleted, isFull() { return rejected("quota", "This space is full.") }
        } else if isFull() {
            return rejected("quota", "This space is full.")
        }

        counter += 1
        var row = stored ?? Row(
            gate: gate, once: effectiveOnce, deleted: false, value: value, notify: nil,
            editedAt: time, editedBy: me, editedDevice: caller.device, seq: counter
        )
        row.value = value
        row.notify = notify
        row.deleted = false
        row.editedAt = max(row.editedAt, time)
        row.editedBy = me
        row.editedDevice = caller.device
        row.seq = counter
        rows[identity] = row
        if stored == nil, let gate {
            // The gate bump: the other owners' live records under this gate are sent again, so the
            // one who just posted receives them in full.
            for (other, var revealed) in rows
            where other.collection == collection && other.owner != owner && revealed.gate == gate && !revealed.deleted {
                revealed.seq = counter
                rows[other] = revealed
            }
        }
        return result("applied", row)
    }

    /// A record as `me` may see it (section 1.9).
    private func wire(_ identity: RecordID, _ row: Row, for me: String) -> JSONValue {
        var sealed = false
        if let gate = row.gate, identity.owner != me, !row.deleted {
            sealed = !rows.contains { $0.key.collection == identity.collection && $0.key.owner == me && $0.value.gate == gate }
        }
        return wire(identity, row, sealed: sealed)
    }

    private func wire(_ identity: RecordID, _ row: Row, sealed: Bool) -> JSONValue {
        var record: [String: JSONValue] = [
            "collection": .string(identity.collection), "owner": .string(identity.owner), "key": .string(identity.key),
            "once": .bool(row.once), "deleted": .bool(row.deleted), "sealed": .bool(sealed),
            "by": .string(row.editedBy), "at": .int(row.editedAt), "seq": .int(row.seq),
        ]
        if let gate = row.gate { record["gate"] = .string(gate) }
        if !row.deleted, !sealed { record["value"] = row.value }
        if !row.deleted, let notify = row.notify { record["notify"] = notify }
        return .object(record)
    }

    // MARK: Media

    /// `PUT /v1/media/:id` (section 3.1). `collection`, `key` and `gate` are the query
    /// parameters and `contentType` the header; nil means it was not sent.
    public func putMedia(
        as caller: Caller, id: String, collection: String?, key: String?, gate: String? = nil,
        contentType: String?, bytes: Data
    ) -> Response {
        locked {
            guard Self.isUUID(id) else { return Self.refusal(400, "invalid_request", "id: must be a UUID") }
            guard let collection, Self.isCollection(collection) else {
                return Self.refusal(400, "invalid_request", "collection: must be <miniapp>.<name>")
            }
            guard let key, Self.isKey(key) else { return Self.refusal(400, "invalid_request", "key: must be 1 to 120 of A-Z a-z 0-9 . _ : / -") }
            if let gate, !Self.isKey(gate) { return Self.refusal(400, "invalid_request", "gate: must be 1 to 120 of A-Z a-z 0-9 . _ : / -") }
            let now = nowMillis()
            guard spend("media", 1, limit: _limits.uploadsPerHour, now: now) else {
                return Self.refusal(429, "rate_limited", "This space has uploaded too much this hour.")
            }
            let type = (contentType ?? "").trimmingCharacters(in: CharacterSet(charactersIn: " ")).lowercased()
            guard type == "image/heic" || type == "image/jpeg" else {
                return Self.refusal(415, "unsupported_type", "Content-Type: must be image/heic or image/jpeg")
            }
            guard !bytes.isEmpty else { return Self.refusal(400, "invalid_request", "body: is empty") }
            guard bytes.count <= _limits.mediaBytes else { return Self.refusal(413, "too_large", "body: more than \(_limits.mediaBytes) bytes") }

            // The sweep runs first, so the room it frees counts (section 3.5).
            let cutoff = now - _limits.unnamedMediaLifetime
            media = media.filter { _, object in
                object.createdAt >= cutoff || rows.contains { identity, row in
                    !row.deleted && identity.collection == object.collection && identity.key == object.key
                        && (identity.owner.isEmpty || identity.owner == object.owner)
                }
            }
            let stored = id.lowercased()
            if let existing = media[stored] {
                guard existing.bytes == bytes else { return Self.refusal(409, "conflict", "This media id is used for other bytes.") }
                return Response(status: 200, body: ["id": .string(stored), "size": .int(existing.bytes.count)])
            }
            let held = media.values.reduce(0) { $0 + $1.bytes.count }
            guard held + bytes.count <= _limits.mediaBytesPerSpace, held + bytes.count <= _limits.mediaBytesTotal else {
                return Self.refusal(409, "quota", "There is no room left for media.")
            }
            media[stored] = Media(
                owner: caller.member.rawValue, collection: collection, key: key, gate: gate,
                contentType: type, bytes: bytes, createdAt: now
            )
            return Response(status: 201, body: ["id": .string(stored), "size": .int(bytes.count)])
        }
    }

    /// `GET /v1/media/:id` (section 3.2).
    public func getMedia(as caller: Caller, id: String) -> MediaResponse {
        locked {
            func refused(_ refusal: Response) -> MediaResponse {
                MediaResponse(status: refusal.status, contentType: nil, bytes: Data(), body: refusal.body)
            }
            guard Self.isUUID(id) else { return refused(Self.refusal(400, "invalid_request", "id: must be a UUID")) }
            guard let object = media[id.lowercased()] else { return refused(Self.refusal(404, "not_found", "There is no such media.")) }
            let me = caller.member.rawValue
            let readable = object.gate == nil || object.owner == me || rows.contains {
                $0.key.collection == object.collection && $0.key.owner == me && $0.value.gate == object.gate
            }
            guard readable else { return refused(Self.refusal(403, "sealed", "Post under this gate to see this.")) }
            return MediaResponse(status: 200, contentType: object.contentType, bytes: object.bytes, body: nil)
        }
    }

    /// `DELETE /v1/media/:id` (section 3.3).
    public func deleteMedia(as caller: Caller, id: String) -> Response {
        locked {
            guard Self.isUUID(id) else { return Self.refusal(400, "invalid_request", "id: must be a UUID") }
            guard spend("writes", 1, limit: _limits.writeUnitsPerHour, now: nowMillis()) else {
                return Self.refusal(429, "rate_limited", "This space has made too many changes this hour.")
            }
            if let object = media[id.lowercased()] {
                guard object.owner == caller.member.rawValue else {
                    return Self.refusal(403, "forbidden", "Only the member who uploaded this can delete it.")
                }
                media[id.lowercased()] = nil
            }
            return Response(status: 204, body: nil)
        }
    }

    // MARK: Budgets

    /// Spends `cost` from a bucket of the clock hour `now` is in. False when the bucket is then
    /// over `limit`; the units stay spent either way.
    private func spend(_ bucket: String, _ cost: Int, limit: Int, now: Int) -> Bool {
        let window = now - now % 3_600_000
        var entry = buckets[bucket] ?? (window, 0)
        if entry.window != window { entry = (window, 0) }
        entry.count += cost
        buckets[bucket] = entry
        return entry.count <= limit
    }

    // MARK: Patterns

    private static func refusal(_ status: Int, _ code: String, _ message: String) -> Response {
        Response(status: status, body: ["error": ["code": .string(code), "message": .string(message)]])
    }

    /// An integer of the contract: no fraction, 0 to 2^53 - 1. `7.0` counts, as it does for the
    /// server's JSON parser.
    private static func integer(_ value: JSONValue) -> Int? {
        guard let number = value.intValue, (0...9_007_199_254_740_991).contains(number) else { return nil }
        return number
    }

    private static func isLower(_ byte: UInt8) -> Bool { (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) }
    private static func isDigit(_ byte: UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }
    private static func isLetter(_ byte: UInt8) -> Bool {
        isLower(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
    }

    /// `^[a-z][a-z0-9]{1,23}\.[a-z][a-z0-9-]{0,39}$`
    static func isCollection(_ text: String) -> Bool {
        let parts = text.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false).map(Array.init)
        guard parts.count == 2 else { return false }
        let app = parts[0], name = parts[1]
        guard (2...24).contains(app.count), isLower(app[0]), app.allSatisfy({ isLower($0) || isDigit($0) }) else { return false }
        guard (1...40).contains(name.count), isLower(name[0]) else { return false }
        return name.allSatisfy { isLower($0) || isDigit($0) || $0 == UInt8(ascii: "-") }
    }

    /// `^[A-Za-z0-9._:/-]{1,120}$`: the pattern of a key and of a gate.
    static func isKey(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard (1...120).contains(bytes.count) else { return false }
        return bytes.allSatisfy { isLetter($0) || isDigit($0) || "._:/-".utf8.contains($0) }
    }

    /// `^[A-Za-z0-9._:-]{1,64}$`
    static func isMutationID(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard (1...64).contains(bytes.count) else { return false }
        return bytes.allSatisfy { isLetter($0) || isDigit($0) || "._:-".utf8.contains($0) }
    }

    /// 8-4-4-4-12 hex digits, in either letter case.
    static func isUUID(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 36 else { return false }
        for (index, byte) in bytes.enumerated() {
            if [8, 13, 18, 23].contains(index) {
                guard byte == UInt8(ascii: "-") else { return false }
            } else {
                let lower = byte | 0x20
                guard isDigit(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(lower) && isLetter(byte) else { return false }
            }
        }
        return true
    }

    /// U+0000 is the one thing Swift text can hold that a value may not. (An unpaired surrogate,
    /// the other forbidden thing, cannot exist in a Swift string.)
    private static func hasForbiddenText(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.value == 0 }
    }

    /// The notify to store: exactly title, body and link, or nil when it is not valid.
    private static func notify(_ raw: JSONValue) -> JSONValue? {
        guard raw.objectValue != nil else { return nil }
        var kept: [String: JSONValue] = [:]
        for (field, longest) in [("title", 100), ("body", 300), ("link", 500)] {
            guard let text = raw[field]?.stringValue, (1...longest).contains(text.utf16.count), !hasForbiddenText(text) else { return nil }
            kept[field] = .string(text)
        }
        return .object(kept)
    }
}
