import Foundation

/// How sync stands, for a "saved" line or a banner. One value at a time, the most important first.
public enum SyncStatus: Hashable, Sendable {
    /// Why the server will not talk to this phone. Nothing is dropped; the shell has to act.
    public enum Refusal: Hashable, Sendable {
        /// The credential stopped working: the invite was replaced, or the device was removed.
        case unauthorized
        /// The phone's member is not in the space: ask again who is holding the phone.
        case notMember
        /// The server wants a device token for records: enroll, then `setAPI`.
        case deviceRequired
    }

    /// Everything the member did is on the server.
    case idle
    /// Edits are waiting to be sent and nothing is wrong.
    case waiting
    /// A sync is running.
    case syncing
    /// The last sync failed: no network, or the server is in trouble. It retries by itself.
    case offline
    /// The space wrote too much this hour. Edits wait until `until`; reading goes on.
    case rateLimited(until: Date)
    /// This build is too old to write: "Update Pond". Edits are kept for the updated build.
    case needsUpdate
    /// The server will not talk to this phone until the shell has acted. Edits are kept.
    case refused(Refusal)
}

/// When and how a sync is retried, and the client's own limits. The defaults are the contract's
/// (docs/RECORDS.md, sections 7.3 and 7.5); tests lower them.
public struct RecordSyncOptions: Hashable, Sendable {
    /// Most mutations in one request.
    public var mutationsPerRequest = 50
    /// A request carries fewer mutations when their JSON would pass this many bytes.
    public var requestBytes = 1_000_000
    /// A value over this many bytes of compact JSON is refused on the phone.
    public var valueBytes = 60_000
    /// `limit` of every request. Nil: the server's default page.
    public var pageSize: Int?
    /// The first wait after a failure, in seconds. It doubles up to `longestBackoff`.
    public var firstBackoff: TimeInterval = 2
    /// The longest wait between two tries, in seconds.
    public var longestBackoff: TimeInterval = 300
    /// An edit is given up on (parked as `server_error`, so the edits behind it can go) only
    /// when, sent alone, it got an error answer from the server this many times while plain
    /// pulls worked, one try per step of the backoff, and `parkAfter` has passed as well.
    public var attemptsBeforeParking = 8
    /// The least time, in seconds, between the first of those tries and giving up: an hour.
    /// A write path that is down for a while must not turn every waiting edit into a failure.
    public var parkAfter: TimeInterval = 3_600
    /// Most requests in one sync. The rest waits for the next one.
    public var requestsPerSync = 200
    /// `hurry` syncs this often, in seconds, for this long.
    public var hurryInterval: TimeInterval = 5
    /// How long `hurry` lasts, in seconds.
    public var hurryDuration: TimeInterval = 120

    /// The contract's numbers.
    public init() {}
}

/// The numbers behind `SyncStatus`.
struct SyncHealth: Sendable {
    var isSyncing = false
    var isFailing = false
    var refusal: SyncStatus.Refusal?
    var sawUnknownStatus = false
    var lastSyncedAt: Date?
    /// The server's clock in the last reply applied.
    var serverTime: Date?
    /// `syncIfDue` does nothing before this.
    var retryAt: Date?
    /// Syncs in a row that ended with something to try again. The wait doubles with each.
    var failures = 0
}

/// A consistent copy of what a phone holds, with how sync stands.
public struct RecordsSnapshot: Sendable {
    /// The cursor, the records, the outbox and the failures.
    public let state: RecordsState
    let health: SyncHealth
    let build: Int

    /// True when this build may not write: the server asked for a newer one (section 7.7), or
    /// answered with a status this build does not know.
    public var needsUpdate: Bool { build < state.minBuild || health.sawUnknownStatus }
    /// When a reply was last applied.
    public var lastSyncedAt: Date? { health.lastSyncedAt }
    /// The server's clock when it answered the last reply applied (`SyncReply.now`): a time
    /// that has surely come, whatever this phone's clock says. Nil until a reply since launch.
    public var serverTime: Date? { health.serverTime }

    /// The one line to show about sync, as of `now`.
    public func status(at now: Date) -> SyncStatus {
        if needsUpdate { return .needsUpdate }
        if let refusal = health.refusal { return .refused(refusal) }
        if health.isSyncing { return .syncing }
        if let until = state.rateLimitedUntil, until > now, !state.outbox.isEmpty { return .rateLimited(until: until) }
        if health.isFailing { return .offline }
        return state.outbox.isEmpty ? .idle : .waiting
    }
}

/// Bytes on disk: an upload that is waiting, or media already fetched.
struct StoredMedia: Codable, Sendable {
    var contentType: String
    var data: Data
}

extension Store.Document where Value == RecordsState.SyncDocument {
    static var recordsSync: Self { Self(name: "_sync") }
}

extension Store.Document where Value == RecordsState.CollectionDocument {
    static func records(_ collection: String) -> Self { Self(name: collection) }
}

extension Store.Document where Value == StoredMedia {
    static func upload(_ id: String) -> Self { Self(name: "_up-\(id)") }
    static func media(_ id: String) -> Self { Self(name: "_media-\(id)") }
}

/// Where a phone's records are kept: `Store` in the app. A protocol so that a test can put a
/// disk that fails in front of it.
protocol RecordsDisk: Sendable {
    func load<Value>(_ document: Store.Document<Value>) -> Value?
    func save<Value>(_ value: Value, to document: Store.Document<Value>) throws
    func remove<Value>(_ document: Store.Document<Value>) throws
}

extension Store: RecordsDisk {}

/// A disk that can be closed: afterwards nothing is written to or removed from the disk
/// underneath, and nothing is read from it. For leaving a space, whose files are removed once
/// its sync has stopped and must not come back.
///
/// `@unchecked Sendable`: `isClosed` is read and written only inside `lock`.
private final class ClosableDisk: RecordsDisk, @unchecked Sendable {
    private let disk: any RecordsDisk
    private let lock = NSLock()
    private var isClosed = false

    init(_ disk: any RecordsDisk) { self.disk = disk }

    func close() { lock.withLock { isClosed = true } }

    func load<Value>(_ document: Store.Document<Value>) -> Value? {
        lock.withLock { isClosed ? nil : disk.load(document) }
    }

    func save<Value>(_ value: Value, to document: Store.Document<Value>) throws {
        try lock.withLock { if !isClosed { try disk.save(value, to: document) } }
    }

    func remove<Value>(_ document: Store.Document<Value>) throws {
        try lock.withLock { if !isClosed { try disk.remove(document) } }
    }
}

/// The one copy of a phone's records that counts, behind a lock so that a view can read it and
/// an edit can be queued without waiting for the network. Every change is written to disk
/// before the call that made it returns; a write that fails is tried again with the next change.
///
/// `@unchecked Sendable`: every stored property that changes is read and written only inside
/// `lock`, and `store` is immutable.
final class RecordsCore: @unchecked Sendable {
    var store: any RecordsDisk { disk }
    private let disk: ClosableDisk
    private let lock = NSLock()
    private var state: RecordsState
    private var health = SyncHealth()
    private var inFlight: Set<String> = []
    private var notices: [RecordNotice] = []
    private var listeners: [UUID: AsyncStream<Void>.Continuation] = [:]
    /// The cursor the files of held records on disk stand for, and the state's `mark` then.
    private var savedCursor: Int
    private var savedMark: Int
    private var hurryUntil: Date?
    private var hurryGeneration = 0
    private var isStopped = false

    init(store: any RecordsDisk, space: String, me: MemberID) {
        disk = ClosableDisk(store)
        state = RecordsState(space: space, me: me, document: store.load(.recordsSync)) { store.load(.records($0)) }
        savedCursor = state.cursor
        savedMark = state.mark
        lock.withLock { persist() }
    }

    /// Removes the files of held records that are not to be read again: before the sync
    /// document that no longer lists them is written, so an app killed in between finds the
    /// old document with files missing and starts over once more. A file that cannot be
    /// removed stays behind unread: it is of an epoch that has ended.
    private func removeAbandonedFiles() {
        for name in state.takeAbandonedFiles() { try? store.remove(.records(name)) }
    }

    /// Removes the bytes of uploads that are of no more use, once the sync document that
    /// says so is on disk: the other order, with the app killed in between, would leave an
    /// entry in the outbox waiting for bytes that are gone. The document lists them, so an
    /// app killed before this ran removes them at its next launch.
    private func removeSpentUploads() {
        guard !state.spentUploads.isEmpty, !state.isSyncDocumentDirty else { return }
        for id in state.takeSpentUploads() { try? store.remove(.upload(id)) }
    }

    func read<Result>(_ body: (RecordsState, SyncHealth) -> Result) -> Result {
        lock.withLock { body(state, health) }
    }

    /// Closes the disk, for good: whatever changes afterwards stays in memory. Taken inside
    /// `lock`, so a change that is being written finishes first. Ends every stream of changes.
    func stop() {
        let told: [AsyncStream<Void>.Continuation] = lock.withLock {
            disk.close()
            isStopped = true
            defer { listeners = [:] }
            return Array(listeners.values)
        }
        for listener in told { listener.finish() }
    }

    /// Changes the state, writes what changed to disk, then tells whoever is listening.
    @discardableResult
    func mutate<Result>(_ body: (inout RecordsState, inout SyncHealth) throws -> Result) rethrows -> Result {
        let (result, told): (Result, [AsyncStream<Void>.Continuation]) = try lock.withLock {
            let result = try body(&state, &health)
            persist()
            return (result, Array(listeners.values))
        }
        for listener in told { listener.yield() }
        return result
    }

    /// Held records first, the cursor after: a crash in between leaves a cursor that is behind
    /// the files, which the next launch sees (a file's `mark` is above the document's) and
    /// answers by starting over. The other order could skip records for good, unseen.
    /// For the same reason the cursor that is saved moves forward only when every file of held
    /// records was written; the outbox and the rest of the sync document are saved regardless.
    private func persist() {
        removeAbandonedFiles()
        defer { removeSpentUploads() }
        guard state.isSyncDocumentDirty || !state.dirtyCollections.isEmpty else { return }
        for name in state.dirtyCollections.sorted() {
            do {
                // A collection that became empty keeps its file, with no records in it: that
                // the records are gone is something the server said, and the file's `mark`
                // says how new that is. A missing file could not.
                try store.save(state.collectionDocument(name), to: .records(name))
                state.filed.insert(name)
                state.dirtyCollections.remove(name)
            } catch {
                // Left dirty: the next change tries again.
            }
        }
        if state.dirtyCollections.isEmpty {
            savedCursor = state.cursor
            savedMark = state.mark
        }
        do {
            try store.save(state.syncDocument(cursor: savedCursor, mark: savedMark), to: .recordsSync)
            state.isSyncDocumentDirty = false
        } catch {
            state.isSyncDocumentDirty = true
        }
    }

    func snapshot(build: Int) -> RecordsSnapshot {
        lock.withLock { RecordsSnapshot(state: state, health: health, build: build) }
    }

    /// One event per change, at most one waiting: a listener reads the newest snapshot.
    func changes() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let isOver = lock.withLock {
            if !isStopped { listeners[id] = continuation }
            return isStopped
        }
        if isOver { continuation.finish() }
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            self.lock.withLock { _ = self.listeners.removeValue(forKey: id) }
        }
        return stream
    }

    func takeNotices() -> [RecordNotice] {
        lock.withLock {
            defer { notices = [] }
            return notices
        }
    }

    // MARK: Edits

    func enqueue(_ entry: OutboxEntry, attachments: [Attachment]) {
        mutate { state, _ in
            for attachment in attachments {
                try? store.save(StoredMedia(contentType: attachment.contentType, data: attachment.data), to: .upload(attachment.id))
            }
            let enqueued = state.enqueue(entry, inFlight: inFlight)
            state.spend(enqueued.droppedUploads)
        }
    }

    func park(_ entry: String, code: String, message: String, now: Date) {
        mutate { state, _ in
            guard let parked = state.park(entry, code: code, message: message, now: now) else { return }
            state.spend(parked.uploads)
        }
    }

    /// Queues the edit of a failure again, as made `now`. False when it cannot be sent as it is.
    func retry(_ failure: String, now: Date) -> Bool {
        mutate { state, _ in
            guard let entry = state.entryToRetry(failure, id: UUID().uuidString.lowercased(), now: now) else { return false }
            _ = state.enqueue(entry, inFlight: inFlight)
            return true
        }
    }

    // MARK: Hurry

    /// Starts `hurry` or makes it last until `until`. Returns the number its ticks carry when
    /// it was not on already, nil when ticks are running.
    func hurry(until: Date, now: Date) -> Int? {
        lock.withLock {
            let wasOn = hurryUntil.map { $0 > now } ?? false
            hurryUntil = until
            guard !wasOn else { return nil }
            hurryGeneration += 1
            return hurryGeneration
        }
    }

    func relax() {
        lock.withLock {
            hurryUntil = nil
            hurryGeneration += 1
        }
        tell()
    }

    /// Tells whoever is listening that something changed which is not in the state: `hurry`
    /// began or ended.
    func tell() {
        for listener in lock.withLock({ Array(listeners.values) }) { listener.yield() }
    }

    func isHurrying(now: Date) -> Bool {
        lock.withLock { hurryUntil.map { $0 > now } ?? false }
    }

    /// Whether ticks numbered `generation` are still the ones that count.
    func isCurrentHurry(_ generation: Int) -> Bool {
        lock.withLock { generation == hurryGeneration }
    }

    // MARK: One request

    /// Builds the next request and marks its mutations as in flight, in one step.
    func begin(cap: Int, maxBytes: Int, limit: Int?, now: Date) -> (request: SyncRequest, sent: [String]) {
        mutate { state, _ in
            let batch = cap > 0 ? state.batch(cap: cap, maxBytes: maxBytes, now: now) : []
            inFlight = Set(batch.map(\.id))
            return (SyncRequest(since: state.cursor, limit: limit, mutations: batch), batch.map(\.id))
        }
    }

    func abandon() {
        lock.withLock { inFlight = [] }
    }

    /// Applies a reply. `endsBackoff` is false for a reply that proves less than "sync works":
    /// the plain pull made after a push or an upload failed. It must not start the waits afresh.
    func finish(_ reply: SyncReply, sent: [String], now: Date, endsBackoff: Bool) throws -> RecordsState.Applied {
        defer { abandon() }
        return try mutate { state, health in
            let applied = try state.apply(reply, sent: sent, now: now)
            inFlight = []
            notices += applied.notices
            health.lastSyncedAt = now
            health.serverTime = Date(timeIntervalSince1970: Double(reply.now) / 1000)
            health.refusal = nil
            if endsBackoff {
                health.failures = 0
                health.isFailing = false
                health.retryAt = nil
            }
            if applied.sawUnknownStatus { health.sawUnknownStatus = true }
            for entry in applied.finished {
                let kept = state.record(state.identity(of: entry))?.value
                for upload in entry.uploads {
                    // The member's own photo is shown from the phone, never fetched back.
                    if kept?.mentions(upload.id) == true, let bytes = store.load(.upload(upload.id)) {
                        try? store.save(bytes, to: .media(upload.id))
                    }
                    state.spend([upload])
                }
            }
            return applied
        }
    }

    // MARK: Media

    func upload(_ id: String) -> StoredMedia? { store.load(.upload(id)) }

    func cachedMedia(_ id: String) -> MediaObject? {
        guard let stored = store.load(.media(id)) ?? store.load(.upload(id)) else { return nil }
        return MediaObject(data: stored.data, contentType: stored.contentType)
    }

    func cache(_ object: MediaObject, as id: String) {
        try? store.save(StoredMedia(contentType: object.contentType, data: object.data), to: .media(id))
    }
}

/// Keeps one member's records on one phone in step with the server: sends the outbox in order,
/// pulls what changed, and survives every failure the contract names without losing an edit
/// (docs/RECORDS.md, section 7).
///
/// One per signed-in member. Mini apps do not use it directly: they use `Records`, which reads
/// and writes through it. The shell decides when to call `sync()`.
public actor RecordSync {
    /// Runs `work` after this many seconds. The default waits on the real clock; `PondWorld`
    /// supplies one a test moves by hand.
    public typealias Timer = @Sendable (_ seconds: TimeInterval, _ work: @escaping @Sendable () async -> Void) -> Void

    /// The space the records belong to.
    public nonisolated let space: String
    /// The member holding the phone.
    public nonisolated let me: MemberID
    /// The app's build number, compared with the server's `minBuild`.
    public nonisolated let build: Int
    /// The limits and waits this engine was made with.
    public nonisolated let options: RecordSyncOptions
    nonisolated let core: RecordsCore
    nonisolated let clock: @Sendable () -> Date
    private let timer: Timer
    private let random: @Sendable () -> Double
    private var api: any RecordsAPI
    /// The sync that is running.
    private var running: Task<Void, Never>?
    /// The one sync that starts when the running one ends, for everyone who asked meanwhile.
    private var following: Task<Void, Never>?
    private var followingIsForced = false
    /// Set by `stop()`, for good.
    private var isStopped = false
    /// Most mutations in a request after the server failed on one: halved by each such
    /// failure, doubled by each request with mutations that is answered, up to the limit.
    private var serverCap: Int
    private var missingMedia: Set<String> = []

    /// - Parameters:
    ///   - store: the phone's store. Records are kept in `records/<member>/` inside it, and what
    ///     is found there is loaded before this returns.
    ///   - space: the space id. What the store holds for another space is not used.
    ///   - build: the app's build number, the one it sends when it enrolls.
    ///   - random: a number in 0..<1, for the spread after a rate limit.
    public init(
        api: any RecordsAPI, store: Store, space: String, me: MemberID, build: Int,
        options: RecordSyncOptions = RecordSyncOptions(),
        clock: @escaping @Sendable () -> Date = { Date() },
        timer: @escaping Timer = RecordSync.realTimer,
        random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) }
    ) {
        self.init(
            api: api, disk: Self.disk(in: store, for: me), space: space, me: me, build: build,
            options: options, clock: clock, timer: timer, random: random
        )
    }

    /// The same over any disk: for tests of what happens when the phone's storage fails.
    init(
        api: any RecordsAPI, disk: any RecordsDisk, space: String, me: MemberID, build: Int,
        options: RecordSyncOptions = RecordSyncOptions(),
        clock: @escaping @Sendable () -> Date = { Date() },
        timer: @escaping Timer = RecordSync.realTimer,
        random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) }
    ) {
        self.api = api
        self.space = space
        self.me = me
        self.build = build
        self.options = options
        self.clock = clock
        self.timer = timer
        self.random = random
        serverCap = options.mutationsPerRequest
        let core = RecordsCore(store: disk, space: space, me: me)
        self.core = core
        // A rate limit that was in force when the app was closed still is: sync when it ends.
        let now = clock()
        if let until = core.read({ state, _ in state.rateLimitedUntil }), until > now {
            timer(until.timeIntervalSince(now)) { [weak self] in await self?.syncIfDue() }
        }
    }

    /// Where the records of `me` are kept inside a phone's store.
    static func disk(in store: Store, for me: MemberID) -> Store {
        Store(directory: store.directory.appendingPathComponent("records").appendingPathComponent(PondHTTP.segment(me.rawValue)))
    }

    /// Waits on the real clock.
    public static let realTimer: Timer = { seconds, work in
        Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            await work()
        }
    }

    // MARK: Reading and writing, without waiting

    /// What the phone holds right now.
    public nonisolated func snapshot() -> RecordsSnapshot { core.snapshot(build: build) }

    /// One event after every change to what `snapshot()` returns.
    public nonisolated func changes() -> AsyncStream<Void> { core.changes() }

    /// The notifications that became due since the last call (section 7.6). Each is returned once.
    public nonisolated func takeNotices() -> [RecordNotice] { core.takeNotices() }

    /// Queues an edit. It is visible in `snapshot()` and on disk when this returns. `attachments`
    /// are the media the entry's uploads name; they are uploaded before the edit is sent.
    public nonisolated func enqueue(_ entry: OutboxEntry, attachments: [Attachment] = []) {
        core.enqueue(entry, attachments: attachments)
    }

    /// Records an edit that is not queued because it could never be accepted.
    nonisolated func refuse(_ entry: OutboxEntry, code: String, message: String) {
        let now = clock()
        core.mutate { state, _ in state.refuse(entry, code: code, message: message, now: now) }
    }

    /// Forgets a failure the member has seen.
    public nonisolated func dismiss(_ failure: RecordFailure.ID) {
        core.mutate { state, _ in state.dismiss(failure) }
    }

    /// Queues the edit of a failure again, as if the member had made it now, and forgets the
    /// failure. For "Try again" after `server_error` or a full space, and for "Use mine" after
    /// a conflict.
    /// - Returns: false, changing nothing, when there is no such failure or its edit cannot be
    ///   sent as it is: this phone refused it before it had a value, it has photos (their bytes
    ///   are no longer on the phone: put it again with its attachments), or the member has
    ///   edited the record since.
    @discardableResult
    public nonisolated func retry(_ failure: RecordFailure.ID) -> Bool {
        core.retry(failure, now: clock())
    }

    // MARK: Syncing

    /// Sends what is waiting and pulls what changed, now, whatever went wrong before. Returns
    /// when there is nothing left to do or a request failed; `snapshot().status(at:)` says which.
    public func sync() async {
        await run(force: true)
    }

    /// Stops this sync for good, for when the space it belongs to is left. Returns once the
    /// request in flight, if any, has returned. From then on nothing is sent and nothing is
    /// written to the phone's disk, so the member's `records/` folder can be removed and stays
    /// removed. An edit made afterwards is held in memory only and goes nowhere.
    ///
    /// The request in flight is cancelled first, so a connection that has stalled does not
    /// hold this up for the length of its timeout. A request that can no longer be taken back
    /// is still waited for.
    public func stop() async {
        isStopped = true
        // The streams end first: ending `hurry` would otherwise tell them of one more change.
        core.stop()
        core.relax()
        // The round in flight sees `isStopped` when its request returns and sends no other.
        running?.cancel()
        await running?.value
        await following?.value
    }

    /// The same, unless an earlier failure said to wait and the wait is not over. For timers and
    /// for the sync after every edit, so that a phone without a network does not spin.
    public func syncIfDue() async {
        await run(force: false)
    }

    /// Uses another transport from now on: after the shell enrolled a device or the member
    /// signed in again. Clears a refusal.
    public func setAPI(_ api: any RecordsAPI) {
        self.api = api
        core.mutate { _, health in
            health.refusal = nil
            health.retryAt = nil
        }
    }

    /// Syncs now and then every few seconds for two minutes: for a screen that is waiting for
    /// the other member. Calling it again starts the two minutes afresh. The ticks keep to the
    /// waits of a failing sync, as `syncIfDue` does.
    public nonisolated func hurry() {
        let now = clock()
        guard let generation = core.hurry(until: now.addingTimeInterval(options.hurryDuration), now: now) else { return }
        core.tell()
        timer(0) { [weak self] in await self?.hurryTick(generation) }
    }

    /// Ends `hurry` early: the screen went away.
    public nonisolated func relax() {
        core.relax()
    }

    /// True while `hurry` is in effect.
    public nonisolated var isHurrying: Bool { core.isHurrying(now: clock()) }

    private func hurryTick(_ generation: Int) async {
        guard core.isCurrentHurry(generation) else { return }
        guard core.isHurrying(now: clock()) else {
            // The two minutes are over: one event, so that a view showing `isHurrying` is drawn again.
            core.tell()
            return
        }
        await syncIfDue()
        guard core.isCurrentHurry(generation) else { return }
        timer(options.hurryInterval) { [weak self] in await self?.hurryTick(generation) }
    }

    /// One sync at a time (section 7.3). A caller that arrives during one needs a sync that
    /// starts after it arrived, because its edit may have missed the request being built: one
    /// such sync serves everyone who is waiting, and is forced if any of them asked for that.
    private func run(force: Bool) async {
        guard !isStopped else { return }
        guard running != nil || following != nil else {
            let task = Task { await self.round(force: force) }
            running = task
            await task.value
            if running == task { running = nil }
            return
        }
        followingIsForced = followingIsForced || force
        if following == nil {
            let current = running
            following = Task {
                await current?.value
                await self.follow()
            }
        }
        await following?.value
    }

    /// Starts the sync the waiting callers share. Nothing here suspends before `running` is
    /// set, so there is no moment at which a new caller could start a second sync beside it.
    private func follow() async {
        let force = followingIsForced
        followingIsForced = false
        following = nil
        guard !isStopped else { return }
        let task = Task { await self.round(force: force) }
        running = task
        await task.value
        if running == task { running = nil }
    }

    private enum Outcome {
        case done
        case retryLater
        case refused(SyncStatus.Refusal)
    }

    private func round(force: Bool) async {
        // A sync made before the wait of a failure is over (a forced one) sends everything as
        // usual but is not a step of the backoff, so it counts no attempt towards parking.
        let isDue = core.read { $1.retryAt }.map { clock() >= $0 } ?? true
        if !force, !isDue { return }
        core.mutate { _, health in health.isSyncing = true }
        let outcome = await exchange(countsAttempts: isDue)
        let now = clock()
        let wait: TimeInterval? = core.mutate { _, health in
            health.isSyncing = false
            switch outcome {
            case .done:
                return nil
            case .retryLater:
                health.isFailing = true
            case .refused(let refusal):
                health.refusal = refusal
            }
            health.failures += 1
            let wait = min(options.firstBackoff * pow(2, Double(min(health.failures, 30) - 1)), options.longestBackoff)
            health.retryAt = now.addingTimeInterval(wait)
            return wait
        }
        if let wait, !isStopped { timer(wait) { [weak self] in await self?.syncIfDue() } }
    }

    /// The requests of one sync, each decided by the answer to the one before (section 7.5).
    private func exchange(countsAttempts: Bool) async -> Outcome {
        /// Lowered by a 400 or a 413, for the rest of this sync.
        var cap = options.mutationsPerRequest
        var pushing = true
        /// Something is left to try again later. From then on a reply does not end the backoff.
        var failed = false
        /// The entries of a request or an upload the server failed on, while a plain pull asks
        /// whether the server works at all.
        var suspects: [String]?

        for _ in 0..<options.requestsPerSync {
            if isStopped { return .done }
            await deleteAbandonedMedia()

            let now = clock()
            var mayPush = pushing && core.mutate { state, health in
                // Over, or further away than a rate limit can be: the phone's clock was wrong
                // when it was set.
                if let until = state.rateLimitedUntil, now >= until || until.timeIntervalSince(now) > 3_660 {
                    state.limitRate(until: nil)
                }
                return state.minBuild <= build && !health.sawUnknownStatus && state.rateLimitedUntil == nil
            }
            if mayPush {
                switch await upload(cap: min(cap, serverCap)) {
                case .ready:
                    break
                case .parked:
                    continue
                case .rateLimited:
                    waitForNextHour(from: now)
                    mayPush = false
                    pushing = false
                case .failed(let suspect):
                    // The entries ahead of the one whose upload failed still go, in this one
                    // request: a batch stops by itself at an entry that waits for its upload.
                    pushing = false
                    failed = true
                    suspects = suspect.map { [$0] }
                }
            }

            let (request, sent) = core.begin(
                cap: mayPush ? min(cap, serverCap) : 0, maxBytes: options.requestBytes, limit: options.pageSize, now: clock()
            )
            do {
                let reply = try await api.sync(request)
                // Nothing of a reply is used before all of it has decoded and its results match.
                let applied = try core.finish(reply, sent: sent, now: clock(), endsBackoff: !failed)
                if !reply.records.isEmpty || !reply.results.isEmpty || reply.reset { missingMedia = [] }
                if applied.sawUnknownStatus { pushing = false }
                if !sent.isEmpty { serverCap = min(options.mutationsPerRequest, serverCap * 2) }
                if let suspected = suspects {
                    // The server works, so the trouble is in what it failed on.
                    suspects = nil
                    if judge(suspected, countsAttempt: countsAttempts) {
                        // The entry is out of the way: what was behind it goes now.
                        pushing = true
                        failed = false
                        continue
                    }
                }
                if applied.reset || applied.more { continue }
                // More of the outbox goes at once; a request that sent nothing ends the sync.
                if !sent.isEmpty, pushing, core.read({ state, _ in !state.outbox.isEmpty }) { continue }
                await deleteAbandonedMedia()
                return failed ? .retryLater : .done
            } catch {
                core.abandon()
                guard let failure = error as? APIError else { return .retryLater }
                switch failure {
                // Only the API's own "invalid_request" speaks about the mutations. A 400 without
                // the envelope comes from whatever stands in front of the API.
                case .server(400, "invalid_request", _) where sent.count > 1:
                    cap = 1
                case .server(400, "invalid_request", let message) where sent.count == 1:
                    core.park(sent[0], code: "invalid", message: message, now: clock())
                case .server(413, _, _) where sent.count > 1:
                    cap = max(1, sent.count / 2)
                case .server(413, _, let message) where sent.count == 1:
                    core.park(sent[0], code: "too_large", message: message, now: clock())
                case .rateLimited where !sent.isEmpty:
                    waitForNextHour(from: clock())
                    pushing = false
                case .unauthorized:
                    return .refused(.unauthorized)
                case .server(403, "not_member", _):
                    return .refused(.notMember)
                case .server(403, "device_required", _):
                    return .refused(.deviceRequired)
                case .server where !sent.isEmpty, .decoding where !sent.isEmpty:
                    // The server answered, and not with a reply. Nothing is dropped and the
                    // mutations are not sent again in this sync: one plain pull asks whether
                    // the server works at all, and the next step of the backoff tries again.
                    suspects = sent
                    pushing = false
                    failed = true
                default:
                    return .retryLater
                }
            }
        }
        return failed ? .retryLater : .done
    }

    /// What to make of entries the server failed on, once a plain pull right after has worked.
    /// Several: the next request with mutations carries half as many, which finds the one at
    /// fault in a few steps. One alone: an attempt is counted, and the entry is parked when it
    /// has failed often enough and for long enough (`RecordSyncOptions.attemptsBeforeParking`
    /// and `parkAfter`). Returns true when it parked the entry.
    private func judge(_ suspected: [String], countsAttempt: Bool) -> Bool {
        if suspected.count > 1 {
            serverCap = max(1, suspected.count / 2)
            return false
        }
        guard countsAttempt, let only = suspected.first else { return false }
        let now = clock()
        guard let (attempts, since) = core.mutate({ state, _ in state.countAttempt(of: only, now: now) }) else { return false }
        let elapsed = now.timeIntervalSince(since)
        guard attempts >= options.attemptsBeforeParking, elapsed >= options.parkAfter else { return false }
        core.park(only, code: "server_error", message: "The server failed on this edit \(attempts) times in \(Int(elapsed)) s.", now: now)
        return true
    }

    /// Media uploaded for an edit that lost or was refused: asked to be deleted once, whatever
    /// the answer (section 7.2). The server's weekly sweep takes what this misses.
    private func deleteAbandonedMedia() async {
        guard !isStopped else { return }
        for id in core.mutate({ state, _ in state.takeMediaDeletes() }) { try? await api.deleteMedia(id) }
    }

    /// No mutations until the next clock hour by the phone's clock, plus up to a minute.
    private func waitForNextHour(from now: Date) {
        guard !isStopped else { return }
        let nextHour = (floor(now.timeIntervalSince1970 / 3600) + 1) * 3600
        let until = Date(timeIntervalSince1970: nextHour + random() * 60)
        core.mutate { state, _ in state.limitRate(until: until) }
        timer(until.timeIntervalSince(now)) { [weak self] in await self?.syncIfDue() }
    }

    private enum Uploads {
        case ready, parked, rateLimited
        /// To be tried again later. `suspect` is the entry when the server answered the upload
        /// with an error, so the trouble may be that one upload; nil when there was no answer.
        case failed(suspect: String?)
    }

    /// Uploads the media of the entries the next request would carry, in order (section 7.4).
    private func upload(cap: Int) async -> Uploads {
        let waiting: [(entry: OutboxEntry, upload: OutboxEntry.Upload)] = core.read { state, _ in
            state.outbox.prefix(cap).flatMap { entry in entry.uploads.filter { !$0.done }.map { (entry, $0) } }
        }
        for (entry, upload) in waiting {
            // The member may have edited the record again while an earlier upload was on its way.
            let stillWanted = core.read { state, _ in
                state.outbox.first { $0.id == entry.id }?.uploads.contains { $0.id == upload.id && !$0.done } ?? false
            }
            guard stillWanted else { continue }
            if isStopped { return .failed(suspect: nil) }
            guard let stored = core.upload(upload.id) else {
                core.park(entry.id, code: "media_missing", message: "The bytes of \(upload.id) are not on the phone.", now: clock())
                return .parked
            }
            do {
                try await api.putMedia(
                    Attachment(id: upload.id, data: stored.data, contentType: stored.contentType),
                    for: MediaAddress(collection: entry.collection, key: entry.key, gate: entry.gate)
                )
                core.mutate { state, _ in state.markUploaded(upload.id, of: entry.id) }
            } catch APIError.rateLimited {
                return .rateLimited
            } catch APIError.server(let status, let code, let message)
                where status == 413 || ([400, 409, 415].contains(status) && !code.isEmpty) {
                // The API's own refusal, or "too large" from anyone. Other answers without the
                // envelope come from whatever stands in front of the API and are tried again.
                core.park(entry.id, code: code.isEmpty ? "too_large" : code, message: message, now: clock())
                return .parked
            } catch APIError.server, APIError.decoding {
                return .failed(suspect: entry.id)
            } catch {
                return .failed(suspect: nil)
            }
        }
        return .ready
    }

    // MARK: Media

    /// The bytes of a media id a record mentions: from the phone when they are there (they
    /// never change), otherwise from the server, once. Nil when there is no such media, or it
    /// is sealed: show a placeholder; the question is not asked again until a record changes.
    /// Throws `APIError` when the server could not be asked.
    public func media(_ id: String) async throws -> MediaObject? {
        let id = id.lowercased()
        if let cached = core.cachedMedia(id) { return cached }
        if missingMedia.contains(id) { return nil }
        do {
            let object = try await api.media(id)
            core.cache(object, as: id)
            return object
        } catch APIError.notFound {
            missingMedia.insert(id)
            return nil
        } catch APIError.server(403, "sealed", _) {
            missingMedia.insert(id)
            return nil
        }
    }
}
