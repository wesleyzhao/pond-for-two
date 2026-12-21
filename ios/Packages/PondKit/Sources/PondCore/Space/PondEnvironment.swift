import Foundation

/// Everything Pond reaches outside itself, so tests and demo mode can swap it.
public struct PondEnvironment: Sendable {
    /// The phone's disk. The space layer keeps its own documents at the top; each member's
    /// records are under `records/` and each mini app's files under `apps/<id>/`.
    public var store: Store
    /// Where the backend lives.
    public var baseURL: URL
    /// The space this build opens without asking for an invite, if it ships with one.
    public var builtInInvite: Invite?
    /// The network every request goes through, handed to mini apps with endpoints of their own.
    public var transport: any HTTPTransport
    /// The space's endpoints, as whoever is asking.
    public var space: @Sendable (URL, PondHTTP.Auth) -> any SpaceAPI
    /// The records endpoints for one signed-in member.
    public var records: @Sendable (Session) -> any RecordsAPI
    public var now: @Sendable () -> Date
    /// The phone's own time zone.
    public var timeZone: @Sendable () -> TimeZone
    /// How often, while the app is in front, the shell asks for the space and syncs records.
    public var pollInterval: TimeInterval
    /// This build's number. A build lower than the space's minimum does not write records.
    public var build: Int

    /// With nothing but `store` and `baseURL`, the real backend over `URLSession`. `space` and
    /// `records` default to the HTTP clients over `transport`.
    public init(
        store: Store,
        baseURL: URL,
        builtInInvite: Invite? = nil,
        transport: any HTTPTransport = URLSessionTransport(),
        space: (@Sendable (URL, PondHTTP.Auth) -> any SpaceAPI)? = nil,
        records: (@Sendable (Session) -> any RecordsAPI)? = nil,
        now: @escaping @Sendable () -> Date = { Date() },
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        pollInterval: TimeInterval = 20,
        build: Int = 0
    ) {
        self.store = store
        self.baseURL = baseURL
        self.builtInInvite = builtInInvite
        self.transport = transport
        self.space = space ?? { HTTPSpaceAPI(baseURL: $0, auth: $1, transport: transport) }
        self.records = records ?? { HTTPRecordsAPI(session: $0, transport: transport) }
        self.now = now
        self.timeZone = timeZone
        self.pollInterval = pollInterval
        self.build = build
    }
}

extension Store {
    /// The files one mini app keeps on this phone that are not synced: a folder of its own, so
    /// no mini app can read another's and leaving a space removes them all at once.
    public func miniApp(_ id: MiniAppID) -> Store {
        Store(directory: Store.miniAppsFolder(in: self).appendingPathComponent(id.rawValue))
    }

    static func miniAppsFolder(in store: Store) -> URL { store.directory.appendingPathComponent("apps") }
    static func recordsFolder(in store: Store) -> URL { store.directory.appendingPathComponent("records") }

    /// Whether a file directly in the phone's folder is one of the space layer's own documents,
    /// or what was moved aside of one that could not be read. No mini app can claim these.
    static func isSpaceLayerFile(_ name: String) -> Bool {
        var base = Substring(name)
        for ending in [".json", ".corrupt"] where base.hasSuffix(ending) { base = base.dropLast(ending.count) }
        let own = [Document<Session>.session.name, Document<Space>.space.name, Document<PendingJoin>.pendingJoin.name,
                   Document<RefusedSession>.refusedSession.name]
        return own.contains(String(base))
    }

    /// A session the server refused at the space check, kept because the invite in it may exist
    /// nowhere else: the phone asks again with it at the next launch and each time the app
    /// comes to the front, and is back in the space the moment the server accepts it again.
    public struct RefusedSession: Hashable, Codable, Sendable {
        public let session: Session
        /// When the server refused it.
        public let at: Date

        public init(session: Session, at: Date) {
            self.session = session
            self.at = at
        }
    }
}

extension Store.Document where Value == Store.RefusedSession {
    public static var refusedSession: Self { Self(name: "refused-session") }
}
