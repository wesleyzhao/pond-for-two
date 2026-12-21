import Foundation

/// One kind of record a mini app keeps, and the rules every record of it is written with
/// (docs/RECORDS.md, sections 1.2 and 8). Declare each once, as a constant:
///
///     static let items = RecordCollection<GroceryItem>("grocery.items")
///     static let photos = RecordCollection<DailyPhoto>("daily.photos", ownership: .own, rule: .sealed)
///
/// `Value` is the mini app's own type. It is stored as a JSON object with a top-level `"v"`,
/// which `Records` writes; the type does not need a field for it. Change `Value` only by adding
/// optional fields: a phone on an older build keeps the fields it does not know when it writes.
public struct RecordCollection<Value: Codable & Sendable>: Hashable, Sendable {
    /// Whose the records are.
    public enum Ownership: Hashable, Sendable {
        /// One record per key for the space. Either member writes it.
        case shared
        /// One record per key for each member. Only that member writes theirs; both read both.
        case own
    }

    /// What happens when a record is written again.
    public enum Rule: Hashable, Sendable {
        /// The newest edit wins.
        case newestWins
        /// Written one time. A later, different write is refused and the record stays as it was.
        case once
        /// Written one time, and hidden from the other member until they have written theirs
        /// with the same gate (by default the same key: the day). Needs `.own`.
        case sealed
    }

    /// `<miniapp>.<name>`, for example `grocery.items`.
    public let name: String
    /// Whose the records are: the space's, or each member's own.
    public let ownership: Ownership
    /// What happens when a record is written again.
    public let rule: Rule
    /// The `"v"` this build writes and the highest it reads. Raise it only when an older build
    /// must not touch the records: it will show them as "update to see this" and never write them.
    public let version: Int

    /// Stops the program when the name does not have the form `<miniapp>.<name>` (lower-case
    /// letters, digits, and `-` in the second part), when `.sealed` is asked for shared records,
    /// or when `version` is less than 1: each is a mistake in the mini app's code.
    public init(_ name: String, ownership: Ownership = .shared, rule: Rule = .newestWins, version: Int = 1) {
        precondition(InMemoryRecordsServer.isCollection(name), "\"\(name)\" is not a collection name: use <miniapp>.<name>.")
        precondition(rule != .sealed || ownership == .own, "Only a member's own record can be sealed.")
        precondition(version >= 1, "A collection's version starts at 1.")
        self.name = name
        self.ownership = ownership
        self.rule = rule
        self.version = version
    }
}

/// One record as a mini app reads it.
public struct Record<Value: Sendable>: Identifiable, Sendable {
    /// Which record this is: collection, owner and key.
    public let id: RecordID
    /// The value. Nil while the record is sealed, when a newer build wrote it (`needsUpdate`),
    /// and when what is stored does not decode as `Value` (a bug in some build).
    public let value: Value?
    /// True: the other member has written this, and it stays hidden until this member has
    /// written theirs. `editedAt` says when they did.
    public let isSealed: Bool
    /// True: a newer build wrote this record in a shape this build must not touch. Show
    /// "Update Pond to see this". Writing it is refused.
    public let needsUpdate: Bool
    /// True while this member's edit has not been confirmed by the server. It is safe on disk.
    public let isPending: Bool
    /// This member's last edit to the record did not go through, and they have not been told
    /// yet: the server kept another version (`conflict`), or refused the edit.
    public let failure: RecordFailure?
    /// When the edit shown was made: the server's time, or the phone's while it is pending.
    public let editedAt: Date
    /// Who made the edit shown.
    public let editedBy: MemberID

    /// The key the mini app chose for the record.
    public var key: String { id.key }
    /// The member the record belongs to. Nil: it is the space's.
    public var owner: MemberID? { id.owner.isEmpty ? nil : MemberID(id.owner) }
}

extension Record: Equatable where Value: Equatable {}

extension RecordFailure {
    /// What the member wrote in the edit that failed, as the collection's type: for showing
    /// it again, or for putting it back in a field to edit. Nil for a delete, for an edit this
    /// phone refused before it had a value, for a failure of another collection, and when the
    /// value does not decode as `Value`.
    public func value<Value>(in collection: RecordCollection<Value>) -> Value? {
        guard record.collection == collection.name else { return nil }
        return try? entry.value?.decode(Value.self)
    }
}
