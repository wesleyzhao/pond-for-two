import Foundation

/// A clock a test moves by hand, with the timers that wait on it.
///
/// `@unchecked Sendable`: the phones and the server read it from any thread. The time and the
/// list of timers are read and written only while `lock` is held; a timer's work runs after
/// the lock is released.
public final class WorldClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date
    private var timers: [(due: Date, order: Int, work: @Sendable () async -> Void)] = []
    private var scheduled = 0

    /// A clock that shows `start` until it is moved.
    public init(start: Date) {
        current = start
    }

    /// The time the clock shows.
    public var now: Date { lock.withLock { current } }

    /// Moves the clock without running any timer: for stepping time between two edits.
    public func tick(_ seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }

    func schedule(after seconds: TimeInterval, _ work: @escaping @Sendable () async -> Void) {
        lock.withLock {
            scheduled += 1
            timers.append((current.addingTimeInterval(max(0, seconds)), scheduled, work))
        }
    }

    /// Moves the clock forward, running each timer that comes due at its own time, in order,
    /// and waiting for it to finish. Timers started by those timers run too, if they are due.
    /// Tests call `PondWorld.advance(by:)`, which also brings every phone's `records` up to date.
    public func advance(by seconds: TimeInterval) async {
        let target = now.addingTimeInterval(seconds)
        while true {
            let next: (@Sendable () async -> Void)? = lock.withLock {
                let due = timers.indices.filter { timers[$0].due <= target }
                    .min { (timers[$0].due, timers[$0].order) < (timers[$1].due, timers[$1].order) }
                guard let due else { return nil }
                let timer = timers.remove(at: due)
                current = max(current, timer.due)
                return timer.work
            }
            guard let next else { break }
            await next()
        }
        lock.withLock { current = max(current, target) }
    }

    /// How many timers are waiting.
    public var pendingTimers: Int { lock.withLock { timers.count } }
}

/// A made-up space for tests, demo mode and snapshots: one in-memory server and the phones of
/// its members, each with its own store on disk, on a clock the test controls.
///
///     let world = PondWorld()
///     world.phone(0).records.put(GroceryItem(name: "Oat milk"), in: Grocery.items, key: "a")
///     await world.settle()
///     world.phone(1).records.all(Grocery.items)   // has the oat milk
///
/// Nothing is sent until `settle()` (or a phone's `sync()`), so a test decides the order in
/// which the phones talk to the server. Timers (retries, `hurry`) fire only in `advance(by:)`.
@MainActor
public final class PondWorld {
    /// One member's phone.
    @MainActor
    public final class Phone {
        /// The member holding the phone.
        public nonisolated let me: MemberID
        /// What the phone's mini apps use. Replaced by `relaunch()`.
        public private(set) var records: Records
        /// The phone's network. `plan`, `hold` and `syncRequests` are on it.
        public nonisolated let api: InMemoryRecordsAPI
        /// The phone's disk. It survives `relaunch()`.
        public nonisolated let store: Store
        private let world: PondWorld
        private let build: Int
        private var taken: [RecordNotice] = []
        /// For tests of a disk that fails: when set, the next `relaunch()` opens the phone's
        /// records over this instead of the folder in `store`.
        var disk: (any RecordsDisk)?

        init(world: PondWorld, me: MemberID, device: String, store: Store, build: Int) {
            self.world = world
            self.me = me
            self.store = store
            self.build = build
            api = InMemoryRecordsAPI(server: world.server, member: me, device: device)
            records = Phone.launch(world: world, api: api, disk: RecordSync.disk(in: store, for: me), me: me, build: build)
        }

        private static func launch(world: PondWorld, api: InMemoryRecordsAPI, disk: any RecordsDisk, me: MemberID, build: Int) -> Records {
            let clock = world.clock
            let random = world.random
            let engine = RecordSync(
                api: api, disk: disk, space: world.space, me: me, build: build, options: world.options,
                clock: { clock.now }, timer: { clock.schedule(after: $0, $1) }, random: random
            )
            return Records(engine, autoSync: false)
        }

        /// The sync engine under `records`.
        public var engine: RecordSync { records.engine }

        /// True: no request of this phone reaches the server, as in a tunnel.
        public var isOffline: Bool {
            get { api.isOffline }
            set { api.isOffline = newValue }
        }

        /// The next request never reaches the server.
        public func dropNextRequest() { api.plan([.lostRequest]) }

        /// The server does the next request's work, and the answer never arrives.
        public func dropNextReply() { api.plan([.lostReply]) }

        /// Quits the app and opens it again: new objects over the same disk. Whatever was only
        /// in memory is gone; a request on its way may still reach the server.
        public func relaunch() {
            taken += records.engine.takeNotices()
            records = Phone.launch(world: world, api: api, disk: disk ?? RecordSync.disk(in: store, for: me), me: me, build: build)
        }

        /// Sends what is waiting and pulls what changed, once.
        public func sync() async {
            await records.sync()
        }

        /// Every notification this phone would have shown so far, oldest first.
        public var notices: [RecordNotice] {
            taken += records.engine.takeNotices()
            return taken
        }
    }

    /// The server both phones talk to. Its limits can be lowered.
    public nonisolated let server: InMemoryRecordsServer
    /// The time on every phone and on the server.
    public nonisolated let clock: WorldClock
    /// The space's id.
    public nonisolated let space = "world"
    /// The options a phone is launched with. A change applies to a phone from its next
    /// `relaunch()`; `init(options:)` sets them for the first launch.
    public var options: RecordSyncOptions
    /// The members, in the order `phone(_:)` counts them.
    public nonisolated let members: [MemberID]
    private var phones: [Phone] = []
    private nonisolated let root: URL
    nonisolated let random: @Sendable () -> Double
    private let build: Int

    /// - Parameters:
    ///   - members: how many members the space has. Two, as a couple, unless a test says otherwise.
    ///   - start: what the clock shows at first: noon UTC on 20 December 2026 unless said.
    ///   - build: the build number every phone runs.
    ///   - options: the sync options of every phone, for tests that lower a limit.
    ///   - random: the spread after a rate limit, 0..<1. Fixed so that a test knows the time.
    public init(
        members: Int = 2, start: Date = Date(timeIntervalSince1970: 1_797_768_000), build: Int = 100,
        options: RecordSyncOptions = RecordSyncOptions(), random: @escaping @Sendable () -> Double = { 0.5 }
    ) {
        self.options = options
        let clock = WorldClock(start: start)
        self.clock = clock
        self.build = build
        self.random = random
        server = InMemoryRecordsServer(now: { clock.now })
        self.members = (0..<members).map { MemberID(String(format: "00000000-0000-4000-8000-%012d", $0 + 1)) }
        root = FileManager.default.temporaryDirectory.appendingPathComponent("pond-world-\(UUID().uuidString.lowercased())")
        phones = self.members.indices.map { addPhone(for: $0) }
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// The phone of member `index`: 0 and 1 in a couple's space.
    public func phone(_ index: Int) -> Phone {
        phones[index]
    }

    /// Another phone for a member who already has one (their iPad): its own disk, its own device.
    /// It is not counted by `phone(_:)`, and `settle()` syncs it too.
    public func secondPhone(for index: Int) -> Phone {
        let phone = addPhone(for: index)
        extras.append(phone)
        return phone
    }

    private var extras: [Phone] = []
    private var made = 0

    private func addPhone(for index: Int) -> Phone {
        made += 1
        let store = Store(directory: root.appendingPathComponent("phone-\(made)"))
        return Phone(world: self, me: members[index], device: "device-\(made)", store: store, build: build)
    }

    /// Every phone made so far.
    public var allPhones: [Phone] { phones + extras }

    /// Syncs every phone that is online, again and again, until none of them has anything left
    /// to send or to learn. Phones that are offline, rate limited or refused are left as they are.
    public func settle() async {
        for _ in 0..<50 {
            var changed = false
            for phone in allPhones where !phone.isOffline {
                let before = (server.seq, phone.records.pendingCount, phone.engine.snapshot().state.cursor)
                await phone.sync()
                let after = (server.seq, phone.records.pendingCount, phone.engine.snapshot().state.cursor)
                if before != after { changed = true }
            }
            if !changed { break }
        }
        refresh()
    }

    /// Moves the clock forward and runs the timers that come due: retries after a failure, the
    /// end of a rate limit, the ticks of `hurry`.
    public func advance(by seconds: TimeInterval) async {
        await clock.advance(by: seconds)
        refresh()
    }

    /// What a phone's `records` show follows its engine a moment later, as in the app. A timer
    /// can have synced any phone, so after the world has moved every phone is brought up to
    /// date here: what a test reads next is never an older state.
    private func refresh() {
        for phone in allPhones { phone.records.refresh() }
    }
}

// MARK: A mini app's model in the world

extension PondWorld {
    /// The space as a phone would have fetched it. The first two members are named Juno and
    /// Miles, as the demo couple is; any further one is "Member 3" and so on.
    public nonisolated var profile: Space {
        let names = ["Juno", "Miles"]
        let people = members.enumerated().map { index, id in
            let name = index < names.count ? names[index] : "Member \(index + 1)"
            return Member(id: id, name: name, handle: name.lowercased().filter { $0 != " " })
        }
        return Space(id: space, name: "Juno & Miles", handle: "junoandmiles", members: people)
    }
}

extension PondWorld.Phone {
    /// What the shell would hand one mini app's model on this phone: this phone's records, a
    /// folder of the mini app's own on this phone's disk, the world's clock and the made-up
    /// couple. This is how a mini app's model is made in a test, a snapshot or a preview:
    ///
    ///     let mine = GroceryModel(world.phone(0).context(for: Grocery.id))
    ///
    /// The phone's time zone is UTC and there is no network: a request through `transport`
    /// fails as it does on a phone that is offline. After `relaunch()` the phone has new
    /// records, so make a new context, and a new model from it, as the app does at launch.
    public func context(for app: MiniAppID) -> MiniAppContext {
        let clock = world.clock
        let profile = world.profile
        // The secret is never sent anywhere: the world's server is reached without it.
        let invite = Invite("\(world.space).world")!
        return MiniAppContext(
            session: Session(baseURL: URL(string: "https://pond.example.test")!, invite: invite, me: me),
            records: records, store: store.miniApp(app), transport: NoNetwork(),
            now: { clock.now }, timeZone: { TimeZone(secondsFromGMT: 0)! },
            space: { profile }
        )
    }
}

/// The network of a phone in a `PondWorld`: there is none.
private struct NoNetwork: HTTPTransport {
    func send(_ request: HTTPRequest) async throws -> HTTPResponse {
        throw APIError.transport("A phone in a PondWorld has no network.")
    }
}
