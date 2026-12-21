import Foundation

/// The records the shell itself keeps for the space, in the collection `pond.settings`.
public enum PondSettings {
    /// Key `apps`: the couple's order of mini apps and the ones they turned off. It belongs to
    /// the space, so both phones show the same pond.
    public struct Apps: Hashable, Codable, Sendable {
        public var order: [MiniAppID]
        public var hidden: [MiniAppID]

        public init(order: [MiniAppID] = [], hidden: [MiniAppID] = []) {
            self.order = order
            self.hidden = hidden
        }
    }

    /// Key `prefs`: the couple's home time zone, an IANA name such as "America/Los_Angeles".
    public struct Prefs: Hashable, Codable, Sendable {
        public var zone: String?

        public init(zone: String? = nil) {
            self.zone = zone
        }
    }

    public static let apps = RecordCollection<Apps>("pond.settings")
    public static let prefs = RecordCollection<Prefs>("pond.settings")
    public static let appsKey = "apps"
    public static let prefsKey = "prefs"
}

/// Which mini apps are shown, in which order: a pure function of the mini apps this build has
/// and the couple's `pond.settings` / `apps` record.
///
/// The first mini app a build registers is its home: the one the app opens in. It is always
/// on, whatever a record says, so a couple cannot arrange their way out of the app.
public struct ShellArrangement: Hashable, Sendable {
    /// Every mini app this build has, on or off, in the couple's order.
    public let order: [MiniAppID]
    /// The mini apps that are on, in the couple's order. Never empty when any is registered.
    public let enabled: [MiniAppID]
    /// The ones the couple turned off, in the couple's order.
    public let hidden: [MiniAppID]
    /// The mini app the app opens in. Nil only when none is registered.
    public let home: MiniAppID?

    /// Ids the record names that this build does not have are ignored; mini apps the record
    /// does not list come last, in the order they were registered; a second mention of an id
    /// is ignored; and the home mini app is on even when the record turns it off.
    public static func resolve(registered: [MiniAppID], record: PondSettings.Apps?) -> ShellArrangement {
        let ordered = order(registered: registered, listed: record?.order ?? [])
        let home = registered.first
        let off = Set(record?.hidden ?? []).subtracting(home.map { [$0] } ?? [])
        return ShellArrangement(
            order: ordered,
            enabled: ordered.filter { !off.contains($0) },
            hidden: ordered.filter { off.contains($0) },
            home: home
        )
    }

    /// The record to write for a new order and a new set of hidden mini apps. The home mini
    /// app is never written as hidden. Ids in `previous` that this build does not have are
    /// kept, after the known ones, so a phone on an older build does not erase what a newer
    /// one arranged.
    public static func record(
        order: [MiniAppID], hidden: Set<MiniAppID>, registered: [MiniAppID], previous: PondSettings.Apps?
    ) -> PondSettings.Apps {
        let known = Set(registered)
        let ordered = Self.order(registered: registered, listed: order)
        let off = ordered.filter { hidden.contains($0) && $0 != registered.first }
        let unknownOrder = unique((previous?.order ?? []).filter { !known.contains($0) })
        let unknownHidden = unique((previous?.hidden ?? []).filter { !known.contains($0) })
        return PondSettings.Apps(order: ordered + unknownOrder, hidden: off + unknownHidden)
    }

    /// `order` with the mini apps at `offsets` taken out and put back before the one that
    /// stood at `destination`: what a list's drag handle reports. Offsets outside the list
    /// are ignored.
    public static func moving(_ order: [MiniAppID], fromOffsets offsets: IndexSet, toOffset destination: Int) -> [MiniAppID] {
        let picked = offsets.filter { order.indices.contains($0) }
        guard !picked.isEmpty else { return order }
        let destination = min(max(destination, 0), order.count)
        let moved = picked.map { order[$0] }
        var rest: [MiniAppID] = []
        var insertAt = 0
        for (index, id) in order.enumerated() where !picked.contains(index) {
            if index < destination { insertAt += 1 }
            rest.append(id)
        }
        rest.insert(contentsOf: moved, at: insertAt)
        return rest
    }

    private static func order(registered: [MiniAppID], listed: [MiniAppID]) -> [MiniAppID] {
        let known = Set(registered)
        let first = unique(listed.filter { known.contains($0) })
        return first + unique(registered).filter { !first.contains($0) }
    }

    private static func unique(_ ids: [MiniAppID]) -> [MiniAppID] {
        var seen: Set<MiniAppID> = []
        return ids.filter { seen.insert($0).inserted }
    }
}

/// One row of "Mini apps" in Pond settings: a mini app this build has, on or off.
public struct MiniAppSetting: Identifiable, Hashable, Sendable {
    public let id: MiniAppID
    /// The mini app's name.
    public let title: String
    /// An SF Symbol name.
    public let symbol: String
    public let isOn: Bool
    /// True for the mini app the app opens in. It is always on.
    public let isHome: Bool

    public init(id: MiniAppID, title: String, symbol: String, isOn: Bool, isHome: Bool) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.isOn = isOn
        self.isHome = isHome
    }

    /// What VoiceOver says for the row's switch: "Ripple, One photo a day, together".
    public func spokenLabel(line: String) -> String {
        line.isEmpty ? title : "\(title), \(line)"
    }
}
