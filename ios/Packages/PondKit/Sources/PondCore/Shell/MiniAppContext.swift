import Foundation

/// Everything a mini app may reach. The shell makes one for each mini app for each person who
/// holds the phone; a test of a mini app's model makes its own, over a `PondWorld` phone's
/// records.
@MainActor
public final class MiniAppContext {
    /// The backend's address, the invite and who is holding the phone.
    public let session: Session
    /// The member's synced records.
    public let records: Records
    /// This mini app's files on this phone that are not synced. A folder of its own,
    /// `apps/<id>/`; the shell removes it when the space is left.
    ///
    /// The folder belongs to the mini app, not to the member: the models of everyone who has
    /// held this phone are handed the same one. A file that is one member's needs the member
    /// in its name, as the photo feed's `social-<member>` has; a file without one is read and
    /// overwritten by whoever holds the phone.
    public let store: Store
    /// The network, for a mini app with endpoints of its own.
    public let transport: any HTTPTransport
    public let now: @Sendable () -> Date
    /// The phone's own time zone.
    public let timeZone: @Sendable () -> TimeZone

    private let currentSpace: @MainActor () -> Space?
    private let homeZone: @MainActor () -> TimeZone?
    private let refused: @MainActor (APIError) async -> Bool
    private let spaceRefresh: @MainActor () async -> Void
    private let changed: @MainActor () -> Void

    /// - Parameters:
    ///   - space: the space as the phone last heard of it; asked every time it is read.
    ///   - spaceTimeZone: the couple's home zone when they have set one.
    ///   - sessionWasRefused: what `sessionWasRefused(_:)` does.
    ///   - refreshSpace: what `refreshSpace()` does.
    ///   - notificationsChanged: what `notificationsChanged()` does.
    public init(
        session: Session,
        records: Records,
        store: Store,
        transport: any HTTPTransport = URLSessionTransport(),
        now: @escaping @Sendable () -> Date = { Date() },
        timeZone: @escaping @Sendable () -> TimeZone = { .current },
        space: @escaping @MainActor () -> Space? = { nil },
        spaceTimeZone: @escaping @MainActor () -> TimeZone? = { nil },
        sessionWasRefused: @escaping @MainActor (APIError) async -> Bool = { _ in false },
        refreshSpace: @escaping @MainActor () async -> Void = {},
        notificationsChanged: @escaping @MainActor () -> Void = {}
    ) {
        self.session = session
        self.records = records
        self.store = store
        self.transport = transport
        self.now = now
        self.timeZone = timeZone
        currentSpace = space
        homeZone = spaceTimeZone
        refused = sessionWasRefused
        spaceRefresh = refreshSpace
        changed = notificationsChanged
    }

    /// The space as the phone last heard of it. Nil only before it was ever fetched.
    public var space: Space? { currentSpace() }

    /// The member holding the phone. With a name only once the space is known.
    public var me: Member {
        space?.member(session.me) ?? Member(id: session.me, name: "", handle: "")
    }

    /// The other member, when the space has one.
    public var partner: Member? {
        space?.others(than: session.me).first
    }

    public func member(_ id: MemberID) -> Member? {
        space?.member(id)
    }

    /// The couple's home time zone, from the shared record `pond.settings` / `prefs`; the
    /// phone's own zone until they have set one.
    public var spaceTimeZone: TimeZone { homeZone() ?? timeZone() }

    /// The day it is in the couple's home zone: the same key on both phones.
    public var today: DayStamp { DayStamp(now(), in: spaceTimeZone) }

    /// For a mini app whose own request was answered with 401 or "not a member". The mini app
    /// does not end the session: the shell asks the space itself, and only that answer decides.
    /// Returns when it has, without waiting for anything to stop: a model may wait for the
    /// request that called this in its own `stop()`.
    /// - Returns: true when this session is not, or no longer, the one in use: the answer
    ///   ended it, it had ended before, or someone else holds the phone now. The model drops
    ///   what it was doing with the refused answer. If the session was ended, the model's
    ///   `stop()` follows; it may not have been called yet.
    @discardableResult
    public func sessionWasRefused(_ error: APIError) async -> Bool {
        await refused(error)
    }

    /// Asks the server for the space again: names, avatars, members. For a pull to refresh;
    /// the shell asks by itself every few seconds while the app is in front. Returns when the
    /// answer is in. Like `sessionWasRefused(_:)` it waits for nothing to stop, so a model may
    /// wait for it in its own `stop()`.
    public func refreshSpace() async {
        await spaceRefresh()
    }

    /// What `notifications(from:)` would return has changed: the shell asks again.
    public func notificationsChanged() {
        changed()
    }
}
