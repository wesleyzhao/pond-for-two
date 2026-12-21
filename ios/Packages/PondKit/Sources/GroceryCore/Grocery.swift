// Not for copying into a real mini app: this `#if DEBUG` and the `#endif` on the last line.
// They are here because the shopping list is an example and not a feature. The app links this
// module in every build, so without them its code would ride along in the build that goes to
// TestFlight, where nothing can reach it. With them a release build of this module is empty.
#if DEBUG
import Foundation
import Observation
import PondCore

// The worked example of the extension guide (docs/design/lean.md, section 8): a shopping list
// the two of you share. It is a whole mini app in one file, written exactly as a real one is:
// a value, a collection, a descriptor and a model that the shell makes from a `MiniAppContext`.
// It is compiled and tested with everything else, so the guide cannot go stale, and both it
// and its screen (ios/Pond/MiniApps/Grocery) are in debug builds only.

/// One thing to buy. Stored as a record; add fields only as optionals, so a phone on an older
/// build keeps what it does not know. `Records` writes the version field "v" itself.
public struct GroceryItem: Codable, Equatable, Sendable {
    public var name: String
    /// Ticked off: it is in the basket.
    public var done: Bool

    public init(name: String, done: Bool = false) {
        self.name = name
        self.done = done
    }
}

/// The mini app's identity and its records.
public enum Grocery {
    public static let id: MiniAppID = "grocery"

    /// One list for the space: either of you adds, ticks and removes, and the newest edit of
    /// an item wins. The key is a UUID made on the phone that added the item.
    public static let items = RecordCollection<GroceryItem>("grocery.items")

    /// What the shell registers: the name and glyph on the switcher's tile, and how the model
    /// is made for whoever holds the phone.
    public static let descriptor = MiniAppDescriptor(id: id, title: "Groceries", symbol: "cart") { GroceryModel($0) }

    /// The longest name an item keeps. A pasted paragraph is cut here, not refused.
    public static let nameLimit = 80
}

/// The list as its screen reads it. Reading is plain and observable: a view that reads `items`
/// is drawn again when either phone changes the list. Writing never waits for the network:
/// `Records` shows the change at once and sends it when it can.
@MainActor
@Observable
public final class GroceryModel: MiniAppModel {
    @ObservationIgnored private let context: MiniAppContext

    public init(_ context: MiniAppContext) {
        self.context = context
    }

    /// What is still to buy first, then what is ticked off, each in alphabetical order. A
    /// record this build cannot read (a newer build wrote it) is left out.
    public var items: [Record<GroceryItem>] {
        context.records.all(Grocery.items)
            .filter { $0.value != nil }
            .sorted { GroceryModel.order($0) < GroceryModel.order($1) }
    }

    private static func order(_ item: Record<GroceryItem>) -> (Int, String, String) {
        (item.value?.done == true ? 1 : 0, item.value?.name.lowercased() ?? "", item.key)
    }

    /// How many items are not ticked off yet.
    public var remaining: Int {
        items.filter { $0.value?.done == false }.count
    }

    /// The switcher's line. No badge: a list is never "your move".
    public var summary: MiniAppSummary {
        let left = remaining
        return MiniAppSummary(line: left == 0 ? "Nothing to buy" : "\(left) to buy")
    }

    /// Adds an item. The other phone may show "Juno added Oat milk." when it arrives.
    /// - Returns: false when there was nothing to add: the name was empty or only spaces.
    @discardableResult
    public func add(_ name: String) -> Bool {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Grocery.nameLimit))
        guard !name.isEmpty else { return false }
        // Before the space has been fetched the member has no name yet, and a notification
        // with an empty line would be refused together with the item.
        let who = context.me.name
        let notify = who.isEmpty ? nil : Notify(title: Grocery.descriptor.title, body: "\(who) added \(name).", link: "pond://\(Grocery.id)")
        return context.records.put(GroceryItem(name: name), in: Grocery.items, key: UUID().uuidString.lowercased(), notify: notify)
    }

    /// Ticks an item off, or back on.
    public func toggle(_ key: String) {
        context.records.update(in: Grocery.items, key: key) { $0.done.toggle() }
    }

    /// Takes an item off the list for both of you.
    public func remove(_ key: String) {
        context.records.delete(from: Grocery.items, key: key)
    }

    /// Takes everything that is ticked off from the list: the shopping is done.
    public func clearDone() {
        for item in items where item.value?.done == true { remove(item.key) }
    }

    /// `pond://grocery` is the list itself; there is nothing deeper to open.
    public func open(_ link: DeepLink) -> Bool {
        link.path.isEmpty
    }
}
#endif
