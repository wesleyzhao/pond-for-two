import Foundation
import PondCore

/// Owns the social state: applies the member's actions optimistically, sends them to the
/// server, pulls what the other member did, and keeps the copy on disk current.
///
/// The app may be killed at any point. Whatever was in the outbox is on disk and is sent again
/// on the next launch, which is safe because every write is idempotent on the server.
///
/// The outbox goes out oldest first and stops at a write the server could not take. So that one
/// write the server keeps failing on cannot hold back every later one for good, such failures
/// are counted on the write, and once there have been enough of them over a long enough time,
/// while the server answers everything else, the write is set aside (`SocialState.parked`) and
/// the ones behind it go out.
public actor SyncEngine {
    /// How long a write the server keeps failing on stays at the head of the outbox.
    public struct Patience: Hashable, Sendable {
        /// The server must have failed on the write at least this many times,
        public var attempts: Int
        /// and its first failure must be at least this long ago.
        public var time: TimeInterval

        public init(attempts: Int, time: TimeInterval) {
            self.attempts = attempts
            self.time = time
        }

        /// Eight failures over an hour or more. A deploy that breaks writes for a few minutes
        /// parks nothing; a write the server can never take stops blocking within the hour.
        public static let standard = Patience(attempts: 8, time: 3600)
    }

    /// Every new state, starting with the one loaded from disk. Meant for a single consumer;
    /// a slow consumer skips intermediate states and always ends on the latest.
    public nonisolated let states: AsyncStream<SocialState>
    public private(set) var state: SocialState

    private let api: any APIClient
    private let store: Store
    private let document: Store.Document<SocialState>
    private let now: @Sendable () -> Date
    private let patience: Patience
    private let continuation: AsyncStream<SocialState>.Continuation
    private var running: Task<Void, Error>?
    /// Set by `stop()`, for good: nothing is sent, changed or saved afterwards.
    private var isStopped = false
    /// Whether the next pull has to fetch everything, as the first one after launch does.
    private var needsFullPull = true

    /// Resumes from the state saved for `me`. Every member has a file of their own, so what
    /// someone else did on this phone is neither read nor overwritten.
    public init(
        me: MemberID, api: any APIClient, store: Store, patience: Patience = .standard,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let document = Store.Document.socialState(of: me)
        let state = SyncEngine.saved(in: document, for: me, store) ?? SocialState(me: me)
        self.state = state
        self.api = api
        self.store = store
        self.document = document
        self.now = now
        self.patience = patience
        (states, continuation) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.yield(state)
    }

    deinit {
        continuation.finish()
    }

    private static func saved(in document: Store.Document<SocialState>, for me: MemberID, _ store: Store) -> SocialState? {
        if let state = store.load(document), state.me == me { return state }
        // Earlier builds kept one file for whoever held the phone last. It moves to its owner's
        // file the first time that member is back, outbox included.
        guard let old = store.load(.socialState), old.me == me else { return nil }
        if (try? store.save(old, to: document)) != nil { try? store.remove(.socialState) }
        return old
    }

    /// Applies actions to the state right away and queues them for the next `sync()`.
    @discardableResult
    public func enqueue(_ actions: [PendingMutation.Action]) -> SocialState {
        update { state in
            for action in actions {
                state.enqueue(PendingMutation(id: UUID(), createdAt: now(), action))
            }
        }
        return state
    }

    /// Like `enqueue(_:)`, but the actions are chosen against the engine's own state, so two
    /// taps in quick succession cannot both decide from the same stale copy.
    @discardableResult
    public func enqueue(_ actions: @Sendable (SocialState) -> [PendingMutation.Action]) -> SocialState {
        enqueue(actions(state))
    }

    /// Sends the outbox, then pulls. Calls never overlap: a call made while a sync is running
    /// waits for that one and shares its outcome. Throws what stopped the sync, if anything;
    /// when it returns normally the outbox has been sent.
    ///
    /// A write that is set aside in this call does not make it throw: the ones behind it are
    /// sent, and only a failure among those is thrown. After `stop()` it does nothing.
    public func sync() async throws {
        guard !isStopped else { return }
        if let running { return try await running.value }
        let task = Task {
            // Cleared before the task finishes, so nobody can join a sync that is already over.
            defer { running = nil }
            try await flushThenPull()
        }
        running = task
        try await task.value
    }

    /// Makes the next pull a full one, as after launch. For when the app comes back to the
    /// foreground, which can be days after it was launched, and for when the member asks for a
    /// refresh: a full pull repairs whatever the incremental ones missed.
    public func pullEverythingNext() {
        needsFullPull = true
    }

    /// Forgets a write that was set aside, once the member has seen it.
    public func dismissParked(_ id: PendingMutation.ID) {
        update { $0.dismissParked(id) }
    }

    /// Queues what a write that was set aside did again, as a new write made now, for the next
    /// `sync()`.
    public func retryParked(_ id: PendingMutation.ID) {
        guard let parked = state.parked.first(where: { $0.id == id }) else { return }
        update { $0.retryParked(id, as: PendingMutation(id: UUID(), createdAt: now(), parked.action)) }
    }

    /// Stops the engine for good, for when the space it belongs to is left. Returns once the
    /// request in flight, if any, has returned: from then on the engine sends nothing, changes
    /// nothing and writes no file, so its files can be removed and stay removed. The stream of
    /// states ends.
    public func stop() async {
        isStopped = true
        if let running {
            running.cancel()
            _ = try? await running.value
        }
        continuation.finish()
    }

    private func flushThenPull() async throws {
        // A write that keeps failing must not also stop the other member's likes from arriving.
        var flushFailure: Error?
        do { try await flush() } catch { flushFailure = error }
        try await pull()
        if let flushFailure {
            // The pull was just answered, so the server is up and the phone is online. A write
            // it has failed on for long enough is in the way of everything behind it.
            guard let head = state.pending.first, isHopeless(head) else { throw flushFailure }
            update { $0.park(head.id) }
        }
        // Whatever was enqueued during the pull goes out now, so a caller that joined this sync
        // after tapping is not left waiting for the next one.
        try await flush()
    }

    /// Oldest first. Stops at the first mutation the server could not take right now, which
    /// stays queued; one the server refuses outright is dropped so it cannot block the rest.
    private func flush() async throws {
        while !isStopped, let next = state.pending.first {
            try Task.checkCancellation()
            update { $0.markAttempted(next.id) }
            do {
                try await api.send(next.action, age: max(0, now().timeIntervalSince(next.createdAt)))
                update { $0.acknowledge(next.id) }
            } catch let error as APIError where error.isRejection {
                update { $0.discard(next.id) }
            } catch let error as APIError where SyncEngine.isServerFault(error) {
                update { $0.noteFailedAttempt(next.id, at: now()) }
                throw error
            }
        }
    }

    /// Whether the server has failed on this write often enough, for long enough.
    private func isHopeless(_ mutation: PendingMutation) -> Bool {
        guard let first = mutation.firstFailedAt else { return false }
        return mutation.failedAttempts >= patience.attempts && now().timeIntervalSince(first) >= patience.time
    }

    /// An answer that says the server, or the host in front of it, could not deal with the
    /// write: a 5xx, a 4xx that is not the API's verdict on the request, an answer this build
    /// cannot read. No connection, a rate limit and a refused session are about the phone or
    /// the session and say nothing about the write, so they are never counted against it.
    static func isServerFault(_ error: APIError) -> Bool {
        switch error {
        case .server: return !error.isRejection && !error.isNotMember
        case .decoding: return true
        case .unauthorized, .notFound, .rateLimited, .transport: return false
        }
    }

    /// The first pull after launch is a full one, which repairs anything an earlier
    /// incremental pull missed. So is the first one after `pullEverythingNext()`.
    private func pull() async throws {
        repeat {
            try Task.checkCancellation()
            guard !isStopped else { return }
            let scope: SocialDelta.Scope = needsFullPull ? .full : .incremental
            // Cleared before the request goes out: a full pull asked for while this one is in
            // flight is then still owed, and the loop makes it before the sync ends. Even a full
            // one in flight does not count, since it may have been answered before whatever the
            // new one is meant to repair.
            needsFullPull = false
            do {
                let delta = try await api.social(since: scope == .full ? 0 : state.cursor)
                if scope == .incremental, delta.cursor < state.cursor {
                    // The server's sequence is behind ours: it started again on a new or restored
                    // database. Nothing held here can be merged with that, so start over.
                    needsFullPull = true
                } else {
                    update { $0.apply(delta, scope) }
                }
            } catch {
                if scope == .full { needsFullPull = true }
                throw error
            }
        } while needsFullPull
    }

    private func update(_ change: (inout SocialState) -> Void) {
        guard !isStopped else { return }
        let before = state
        change(&state)
        guard state != before else { return }
        // Best effort: memory stays authoritative and the next change rewrites the whole file.
        try? store.save(state, to: document)
        continuation.yield(state)
    }
}

extension Store.Document where Value == SocialState {
    /// What `member` sees and still has to send. One file per member, so switching who holds
    /// the phone leaves the other member's unsent likes and comments where they are.
    public static func socialState(of member: MemberID) -> Self {
        // Escaped like a URL path segment, so no id can name a file outside the store.
        Self(name: socialStatePrefix + HTTPAPIClient.segment(member.rawValue))
    }

    /// What the name of every member's file starts with.
    static var socialStatePrefix: String { "social-" }
}

extension Store {
    /// Forgets what every member did and still had to send on this phone, for when the space
    /// itself is forgotten.
    public func removeSocialStates() throws {
        let prefixes = [Document<SocialState>.socialStatePrefix, Document<SocialState>.socialState.name + "."]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where prefixes.contains(where: file.lastPathComponent.hasPrefix) {
            try FileManager.default.removeItem(at: file)
        }
    }
}
