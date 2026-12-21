import Foundation
import PondCore

/// The made-up couple's pond, served from memory: what `-demo 1` and the snapshot tests run.
///
/// It lives in the photo feed's module because the made-up couple and the server that answers
/// for their space are the feed's demo content. It cannot name another mini app: no mini app's
/// module imports another's. A mini app that keeps everything in records needs nothing from
/// here but `environment`: the app's registry registers its usual descriptor beside
/// `instaDuck`, and what the made-up couple should already have in it is written to `records`.
public struct DemoPond: Sendable {
    /// The shell's environment: the space and the records answer from memory.
    public var environment: PondEnvironment
    /// The photo feed over the same made-up server.
    public var instaDuck: MiniAppDescriptor<InstaDuckModel>
    /// The server that holds the made-up couple's records: empty at first. What is written to
    /// it (`InMemoryRecordsAPI(server:member:device:)`) reaches every mini app at its first sync.
    public let records: InMemoryRecordsServer

    /// - Parameters:
    ///   - signedIn: skips "who is holding this phone?" by saving the demo session first.
    ///   - server: what answers the space's and the feed's requests. Nil: a fresh `DemoAPIClient`.
    ///   - records: what keeps the synced records. Nil: a fresh one. A caller that wants to
    ///     play the server's part (ask for a newer build, say) passes its own and keeps it.
    public init(
        store: Store, signedIn: Bool, server: (any APIClient)? = nil, records: InMemoryRecordsServer? = nil,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        let server = server ?? DemoAPIClient(now: now())
        let records = records ?? InMemoryRecordsServer(now: now)
        self.records = records
        if signedIn { try? store.save(DemoContent.session, to: .session) }
        environment = PondEnvironment(
            store: store,
            baseURL: DemoContent.session.baseURL,
            builtInInvite: DemoContent.session.invite,
            space: { _, _ in server },
            records: { InMemoryRecordsAPI(server: records, member: $0.me, device: "demo") },
            now: now
        )
        instaDuck = InstaDuck.descriptor(api: { _, _ in server })
    }
}
