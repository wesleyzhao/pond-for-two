import Foundation

/// Names a mini app: "instaduck", "daily". Lower-case letters and digits, so it can be the host
/// of a `pond://` link, the first part of a collection name and a folder on disk.
public struct MiniAppID: RawRepresentable, Hashable, Codable, Sendable, Comparable, CustomStringConvertible, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public init(stringLiteral value: String) { self.rawValue = value }

    public static func < (lhs: MiniAppID, rhs: MiniAppID) -> Bool { lhs.rawValue < rhs.rawValue }
    public var description: String { rawValue }

    /// True when the id is 1 to 32 lower-case ASCII letters and digits.
    public var isWellFormed: Bool {
        (1...32).contains(rawValue.utf8.count) && rawValue.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) }
    }
}

/// What the switcher shows for a mini app that is not on screen.
public struct MiniAppSummary: Hashable, Sendable {
    /// How many things are waiting for the member. 0: no badge.
    public var badge: Int
    /// One line, such as "Juno answered. Your turn."
    public var line: String?

    public init(badge: Int = 0, line: String? = nil) {
        self.badge = badge
        self.line = line
    }
}

/// A link addressed to one mini app: `pond://<id>/<path>?<query>`.
public struct DeepLink: Hashable, Sendable {
    public let app: MiniAppID
    /// The path's parts, without empty ones: `pond://daily/2026-12-20` has `["2026-12-20"]`.
    public let path: [String]
    /// The query's items by name. Of two with the same name the last one counts.
    public let query: [String: String]

    public init(app: MiniAppID, path: [String] = [], query: [String: String] = [:]) {
        self.app = app
        self.path = path
        self.query = query
    }

    /// Nil unless the scheme is `pond` and the host is a well-formed mini app id.
    public init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.scheme?.lowercased() == "pond",
              let host = parts.host?.lowercased() else { return nil }
        let app = MiniAppID(host)
        guard app.isWellFormed else { return nil }
        self.app = app
        path = parts.path.split(separator: "/").map(String.init)
        var query: [String: String] = [:]
        for item in parts.queryItems ?? [] { query[item.name] = item.value ?? "" }
        self.query = query
    }
}

/// A local notification a mini app wants pending.
public struct PlannedNotification: Identifiable, Hashable, Sendable {
    /// Stable: planning the same id again replaces the earlier one.
    public let id: String
    /// When to show it. Nil: now.
    public let fireAt: Date?
    public let title: String
    public let body: String
    /// Where a tap leads.
    public let link: DeepLink

    public init(id: String, fireAt: Date?, title: String, body: String, link: DeepLink) {
        self.id = id
        self.fireAt = fireAt
        self.title = title
        self.body = body
        self.link = link
    }
}

/// What the shell asks of a mini app's model. There is one model per mini app for each person
/// who has held this phone since the app started ("seat"), made by the mini app's descriptor
/// from a `MiniAppContext`. Every requirement has a default, so the smallest mini app
/// implements none of them.
///
/// The order of calls for one model: `start()`, then `setActive(_:)` with whether the app is
/// in front, then `load()`. The shell calls neither `setActive` nor `load` before `start()`
/// has returned. When the person holding the phone changes, the model of the one who left gets
/// `setActive(false)` and is kept; if they are picked again it gets `start()`, `setActive`,
/// `load()` again. The same three follow when the couple turn a mini app off and on again, so
/// `start()` is called more than once on one model and has to bear that. `stop()` comes once,
/// last. A `load()` that is still out when it comes must write nothing when its answer
/// arrives: the mini app's folder may be gone by then.
///
/// The shell waits for `start()` and never for `load()`: `setActive(false)`, the next
/// `start()`, a second `load()` and `stop()` may each come while a `load()` is still waiting
/// for the server. A model whose `start()` had not returned when its mini app was turned off,
/// or when the phone changed hands, hears nothing more of that start: it was not told the app
/// was in front, so there is nothing to take back.
///
/// What is not here yet. There is no call for forgetting: when the space is left the shell
/// calls `stop()` and then removes the mini app's folder and the member's records itself.
/// Nothing runs while the app is in the background: a mini app is not asked to refresh there.
@MainActor
public protocol MiniAppModel: AnyObject, Sendable {
    /// For the switcher: unread count and one line.
    var summary: MiniAppSummary { get }
    /// The seat is opening: read what the phone holds, so the first screen is drawn from it.
    /// The shell waits for this before it shows the mini app. No network here.
    func start() async
    /// Ask the server for what changed, once, and return when the answer is in or has failed.
    /// The shell calls it right after `start()`, beside the space check and the record sync.
    func load() async
    /// True while the app is in the foreground and this seat is the one in use. A mini app
    /// that polls does so only while active.
    func setActive(_ active: Bool)
    /// A link addressed to this mini app. False when it is not understood.
    func open(_ link: DeepLink) -> Bool
    /// The local notifications this mini app wants pending from `now` on.
    func notifications(from now: Date) -> [PlannedNotification]
    /// This model will not be used again: the space is being left, or its session was refused.
    /// Stop everything that sends or saves, and return once the last request has returned.
    /// When the space is being left, the shell removes the mini app's files (`context.store`)
    /// and the member's records after this returns, so nothing may be written afterwards.
    ///
    /// What `stop()` may wait for: the model's own requests and anything its `MiniAppContext`
    /// offers, also a request that is at that moment inside `context.sessionWasRefused(_:)`
    /// or `context.refreshSpace()`. Neither of those waits for a model to stop, so there is
    /// no circle. A request that can stall should be cancelled first and then waited for:
    /// leaving a space shows the launch screen until every `stop()` has returned.
    func stop() async
}

extension MiniAppModel {
    public var summary: MiniAppSummary { MiniAppSummary() }
    public func start() async {}
    public func load() async {}
    public func setActive(_ active: Bool) {}
    public func open(_ link: DeepLink) -> Bool { false }
    public func notifications(from now: Date) -> [PlannedNotification] { [] }
    public func stop() async {}
}

/// A mini app's identity and how its model is made. Declared in the mini app's Core target.
public struct MiniAppDescriptor<Model: MiniAppModel>: Sendable {
    public let id: MiniAppID
    /// The name on the switcher's tile.
    public let title: String
    /// An SF Symbol name.
    public let symbol: String
    /// Makes the model for one seat.
    public let make: @MainActor @Sendable (MiniAppContext) -> Model
    /// Says which files directly in the phone's folder are this mini app's: the ones a build
    /// from before mini apps had folders of their own kept there. It is asked with a file's
    /// name, extension included. Before the shell makes the first model it moves every file
    /// claimed here into the mini app's folder (`MiniAppContext.store`), unless a file of that
    /// name is already there, and it removes the ones that stayed behind when the space is left.
    public let claimsEarlierFile: @Sendable (String) -> Bool

    /// - Parameter claimsEarlierFile: see the property. Only the photo feed has such files; a
    ///   mini app that never kept a file outside its folder leaves it out.
    public init(
        id: MiniAppID, title: String, symbol: String,
        claimsEarlierFile: @escaping @Sendable (String) -> Bool = { _ in false },
        make: @escaping @MainActor @Sendable (MiniAppContext) -> Model
    ) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.claimsEarlierFile = claimsEarlierFile
        self.make = make
    }
}

/// A descriptor with the model's type erased: what `ShellModel` holds.
public struct AnyMiniApp: Identifiable, Sendable {
    public let id: MiniAppID
    public let title: String
    public let symbol: String
    let make: @MainActor @Sendable (MiniAppContext) -> any MiniAppModel
    let claimsEarlierFile: @Sendable (String) -> Bool

    public init<Model>(_ descriptor: MiniAppDescriptor<Model>) {
        id = descriptor.id
        title = descriptor.title
        symbol = descriptor.symbol
        claimsEarlierFile = descriptor.claimsEarlierFile
        let make = descriptor.make
        self.make = { make($0) }
    }
}

extension AnyMiniApp: Hashable {
    /// Two are the same mini app when their ids are.
    public static func == (lhs: AnyMiniApp, rhs: AnyMiniApp) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
