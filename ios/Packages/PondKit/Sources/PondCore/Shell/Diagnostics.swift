import Foundation

/// What "Diagnostics" in Pond settings shows: the few facts that say why something has not
/// arrived, in words someone can read out or copy into a message.
public struct Diagnostics: Hashable, Sendable {
    /// One row: what it is and what it is now.
    public struct Line: Identifiable, Hashable, Sendable {
        public let label: String
        public let value: String
        public var id: String { label }

        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    /// One change the server did not take, kept on the phone.
    public struct Failure: Identifiable, Hashable, Sendable {
        public let id: String
        /// What it was a change to, by the name the couple knows: "Ripple", "Pond settings".
        public let what: String
        /// When the phone learned of it, and why, in words: "Dec 20, 2:14 PM · The space is full".
        public let detail: String
        /// The same for whoever is helping, with the exact place and the server's own word:
        /// "Ripple (daily.posts), Dec 20, 2:14 PM, quota".
        public let copied: String

        public init(id: String, what: String, detail: String, copied: String) {
            self.id = id
            self.what = what
            self.detail = detail
            self.copied = copied
        }
    }

    public var lines: [Line]
    public var failures: [Failure]

    public init(lines: [Line], failures: [Failure]) {
        self.lines = lines
        self.failures = failures
    }

    /// - Parameters:
    ///   - version: the app's version as its bundle writes it, "1.0.0".
    ///   - build: the build's number.
    ///   - server: the backend's address.
    ///   - status: how sync stands; nil while nobody holds the phone.
    ///   - lastSynced: when the phone last heard from the server.
    ///   - waiting: how many changes have not been confirmed by the server.
    ///   - titles: the name of each mini app this build has, by its id.
    ///   - zone: the couple's time zone, in which the times are written.
    public init(
        version: String, build: Int, server: URL, status: SyncStatus?, lastSynced: Date?, waiting: Int,
        failures: [RecordFailure], titles: [MiniAppID: String] = [:], now: Date, zone: TimeZone
    ) {
        lines = [
            Line(label: "Version", value: "\(version) (\(build))"),
            Line(label: "Server", value: server.host ?? server.absoluteString),
            Line(label: "Sync", value: Self.words(for: status, now: now, zone: zone)),
            Line(label: "Last sync", value: lastSynced.map { StampStyle.text(for: $0, now: now, in: zone) } ?? "Not yet"),
            Line(label: "Waiting changes", value: "\(waiting)"),
            Line(label: "Time zone", value: zone.identifier),
        ]
        self.failures = failures.map { failure in
            let collection = failure.record.collection
            let what = Self.name(of: collection, titles: titles)
            let when = StampStyle.text(for: failure.at, now: now, in: zone)
            return Failure(
                id: failure.id, what: what, detail: "\(when) · \(Self.reason(failure.code))",
                copied: "\(what == collection ? what : "\(what) (\(collection))"), \(when), \(failure.code)"
            )
        }
    }

    /// What a collection's records are called on screen: the name of the mini app whose id
    /// starts the collection's name, "Pond settings" for the shell's own, and the collection's
    /// name itself when this build has no such mini app.
    static func name(of collection: String, titles: [MiniAppID: String]) -> String {
        let owner = collection.prefix { $0 != "." }
        if collection == PondSettings.apps.name { return "Pond settings" }
        return titles[MiniAppID(String(owner))] ?? collection
    }

    /// Why the server did not take a change, in words. The server's own word for it is only
    /// in what "Copy" copies.
    static func reason(_ code: String) -> String {
        switch code {
        case "conflict": return "A newer change replaced it"
        case "quota": return "The space is full"
        case "needs_update": return "Needs a newer Pond"
        default: return "Pond couldn't send it"
        }
    }

    /// Everything as plain text, one fact per line, for "Copy".
    public var text: String {
        var rows = lines.map { "\($0.label): \($0.value)" }
        if !failures.isEmpty {
            rows.append("Couldn't be saved: \(failures.count)")
            rows += failures.map { "  \($0.copied)" }
        }
        return rows.joined(separator: "\n")
    }

    static func words(for status: SyncStatus?, now: Date, zone: TimeZone) -> String {
        switch status {
        case nil: return "Not signed in"
        case .idle: return "Up to date"
        case .waiting: return "Waiting to send"
        case .syncing: return "Syncing"
        case .offline: return "Can't reach the server"
        case .rateLimited(let until): return "Paused until \(StampStyle.text(for: until, now: now, in: zone))"
        case .needsUpdate: return "Needs a newer Pond"
        case .refused(let refusal):
            switch refusal {
            case .unauthorized: return "The invite stopped working"
            case .notMember: return "Not a member of this space"
            case .deviceRequired: return "This phone has to join again"
            }
        }
    }
}
